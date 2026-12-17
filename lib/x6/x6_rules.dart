/// X6 model rules: the signed `relay-rules.json` Relay Launcher uses, applied to the X6 provider's models.
///
/// Ported from X6 Harness (`app/lib/x6/x6_rules.dart`), trimmed to the fields
/// Kelivo maps; the
/// Kelivo-specific mapping lives in `x6_rules_apply.dart`.
///
/// Where the rules come from, in order: the build-time rules URLs → the last copy that verified
/// (app storage) → the copy bundled in the APK. Only a file whose ed25519
/// signature verifies against the embedded public key, with schema 1 and a
/// non-empty rule list, is used; anything else keeps the rules in use.
///
/// How a model is resolved is a port of `caps.Resolve` / `caps.Normalize`:
/// rules are matched case-insensitively against the normalized id (lower
/// case, no `vendor/` prefix, no `-discount` / `-default` suffix); a later
/// matching rule replaces an earlier one field by field; the `docs` layer is
/// applied below the others; a pattern that matches every family (the old
/// catch-all row) is not a model rule.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'x6_lines.dart' show X6ConfigException;
import 'x6_secret.dart';

/// The rules signing key (ed25519 public key; only files it verifies are used).
const x6RulesPublicKeyBase64 = 'RqPFcIp0hguyQb0nEaE3riamRTvJLxsK3KpLCS4K10o=';

/// Rules schema this app applies (launcher `caps.Schema`).
const x6RulesSchema = 1;

/// Where the signed rules are fetched: comma-separated URLs passed at build
/// time (X6_RULES_URLS). The signature, not the host, decides whether a file
/// is used. Empty in a build without them: the bundled or cached copy applies.
/// Only `https` URLs are used; anything else in the list is dropped.
const _sealedRulesUrls = String.fromEnvironment('X6_RULES_URLS');
final List<String> x6RulesEndpoints = x6RulesEndpointsOf(
  x6Reveal(_sealedRulesUrls),
);

/// The usable (`https`) URLs of a comma-separated rules URL list.
List<String> x6RulesEndpointsOf(String urls) => [
  for (final u in urls.split(','))
    if (_isHttpsUrl(u.trim())) u.trim(),
];

bool _isHttpsUrl(String u) {
  final uri = Uri.tryParse(u);
  return uri != null &&
      uri.scheme.toLowerCase() == 'https' &&
      uri.host.isNotEmpty;
}

/// Why the build's rules URLs cannot be used: given but empty after
/// decryption, or none of them https. Null when they can be used or the build
/// gives none (bundled / cached rules only). Never contains the URLs.
String? x6RulesConfigErrorOf(String sealed, List<String> endpoints) {
  if (sealed.trim().isEmpty || endpoints.isNotEmpty) return null;
  return x6Reveal(sealed).trim().isEmpty
      ? 'X6 规则地址不可用：构建配置解密失败，请安装官方版本。'
      : 'X6 规则地址必须是 https 地址，已拒绝使用。';
}

final String? x6RulesConfigError = x6RulesConfigErrorOf(
  _sealedRulesUrls,
  x6RulesEndpoints,
);

const _bundledAsset = 'assets/x6/relay-rules.json';

/// One model rule of the document (`rules[]`).
class X6Rule {
  X6Rule._(this.re, this.raw);

  final RegExp re;
  final Map<String, Object?> raw;

  String get layer => '${raw['layer'] ?? ''}';
  List<String> get efforts => _strings(raw['efforts']);
  int get context => _int(raw['context']);
  int get maxOutput => _int(raw['maxOutput']);
  bool? get vision => raw['vision'] is bool ? raw['vision']! as bool : null;
  bool? get tools => raw['tools'] is bool ? raw['tools']! as bool : null;
  List<String> get upstream => _strings(raw['upstream_protocol']);

  /// The rule's own wire protocol (`openai-chat-completions`, `openai-responses`,
  /// `anthropic-messages`); null or `.*` when it names none.
  String? get api {
    final a = raw['api'];
    return a is String && a.isNotEmpty && a != '.*' ? a : null;
  }

  static X6Rule? compile(Map<String, Object?> raw) {
    final match = raw['match'];
    if (match is! String) return null;
    final RegExp re;
    try {
      re = RegExp(match, caseSensitive: false);
    } on FormatException {
      return null;
    }
    // A pattern that still matches every family is the old ".*" default,
    // not a model rule (launcher compileRuleSlice).
    if (re.hasMatch('gemini-4-argon') &&
        re.hasMatch('gpt-6-sol') &&
        re.hasMatch('glm-5.4')) {
      return null;
    }
    return X6Rule._(re, raw);
  }
}

int _int(Object? v) => v is num ? v.toInt() : 0;
List<String> _strings(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is String) e,
];

/// A verified rules document.
class X6RulesDoc {
  X6RulesDoc._(this.revision, this.rules, this.source, this.catchAll);

  final String revision;
  final List<X6Rule> rules;

  /// bundled, cache, or the URL it was fetched from.
  final String source;

  /// The catch-all row's values (context, maxOutput, vision, tools), used for a
  /// model no rule names and whose catalog entry leaves a field out.
  final Map<String, Object?>? catchAll;

  static X6RulesDoc? parse(List<int> body, String source) {
    Object? json;
    try {
      json = jsonDecode(utf8.decode(body));
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final revision = json['revision'];
    final rules = json['rules'];
    if (json['schema'] != x6RulesSchema ||
        revision is! String ||
        revision.trim().isEmpty) {
      return null;
    }
    if (rules is! List ||
        rules.isEmpty ||
        json['agents'] is! List ||
        json['overrides'] is! List) {
      return null;
    }
    final compiled = <X6Rule>[];
    Map<String, Object?>? catchAll;
    for (final r in rules) {
      if (r is! Map) continue;
      final raw = {for (final e in r.entries) '${e.key}': e.value};
      final rule = X6Rule.compile(raw);
      if (rule != null) {
        compiled.add(rule);
      } else if (raw['match'] is String && raw['layer'] == 'modelRules') {
        catchAll ??= raw;
      }
    }
    if (compiled.isEmpty) return null;
    return X6RulesDoc._(revision, compiled, source, catchAll);
  }
}

/// Whether [a] is a later revision than [b] (`YYYY-MM-DD.N`, N numeric).
bool x6RevisionNewer(String a, String b) {
  List<Object> key(String r) {
    final dot = r.lastIndexOf('.');
    final n = dot < 0 ? null : int.tryParse(r.substring(dot + 1));
    return n == null ? [r, 0] : [r.substring(0, dot), n];
  }

  final ka = key(a), kb = key(b);
  final day = (ka[0] as String).compareTo(kb[0] as String);
  if (day != 0) return day > 0;
  return (ka[1] as int) > (kb[1] as int);
}

Future<bool> x6VerifyRules(List<int> body, List<int> sigFile) async {
  try {
    final sig = base64.decode(utf8.decode(sigFile).trim());
    final pub = base64.decode(x6RulesPublicKeyBase64);
    if (sig.length != 64 || pub.length != 32) return false;
    return await Ed25519().verify(
      body,
      signature: Signature(
        sig,
        publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519),
      ),
    );
  } catch (_) {
    return false;
  }
}

/// The launcher's `caps.Normalize`.
String x6NormalizeModelId(String id) {
  var s = id.trim().toLowerCase();
  final slash = s.lastIndexOf('/');
  if (slash >= 0) s = s.substring(slash + 1);
  while (true) {
    var next = s;
    if (next.endsWith('-discount')) {
      next = next.substring(0, next.length - '-discount'.length);
    }
    if (next.endsWith('-default')) {
      next = next.substring(0, next.length - '-default'.length);
    }
    if (next == s) return s;
    s = next;
  }
}

/// What the rules say about one model (launcher `caps.Fact`).
class X6ModelFact {
  List<String> efforts = const [];
  int context = 0;
  int maxOutput = 0;
  bool? vision;
  bool? tools;
  List<String> upstream = const [];

  /// The last matching rule's own `api` (not used by the launcher's resolve,
  /// only as a protocol hint after `upstream_protocol`).
  String? api;

  /// Whether any rule (other than the catch-all) named this model.
  bool matched = false;
}

/// The launcher's `caps.Resolve` for [id], over [doc]'s rules alone (no
/// probe cache, no models.dev figures: the app has neither).
X6ModelFact x6ResolveModel(X6RulesDoc doc, String id) {
  final name = x6NormalizeModelId(id);
  final out = X6ModelFact();
  // docs layer first, then the other layers on top (a vendor guide is below
  // an anchored ZCode rule and a live probe). Only the fields Kelivo maps are
  // resolved (no defaultEffort / thinking / effortField / outputField: Kelivo
  // picks the request dialect from the model family itself).
  void apply(X6Rule r) {
    out.matched = true;
    if (r.efforts.isNotEmpty) out.efforts = r.efforts;
    if (r.context > 0) out.context = r.context;
    if (r.maxOutput > 0) out.maxOutput = r.maxOutput;
    if (r.vision != null) out.vision = r.vision;
    if (r.tools != null) out.tools = r.tools;
  }

  for (final r in doc.rules) {
    if (r.layer == 'docs' && r.re.hasMatch(name)) apply(r);
  }
  for (final r in doc.rules) {
    if (r.layer != 'docs' && r.re.hasMatch(name)) apply(r);
  }
  for (final r in doc.rules) {
    if (!r.re.hasMatch(name)) continue;
    if (r.upstream.isNotEmpty) out.upstream = r.upstream;
    if (r.api != null) out.api = r.api;
  }
  return out;
}

/// Loads, verifies and caches the rules; [current] is the document in use.
class X6RulesStore {
  X6RulesStore({HttpClient Function()? client})
    : _client = client ?? HttpClient.new;

  final HttpClient Function() _client;
  X6RulesDoc? current;

  Future<File> _cacheFile(String name) async {
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/x6',
    );
    await dir.create(recursive: true);
    return File('${dir.path}/$name');
  }

  /// Writes a cache file atomically (`.tmp` then rename), so a crash never
  /// leaves a half-written copy (a mismatched pair fails verification and the
  /// bundled copy is used).
  Future<void> _writeCache(String name, List<int> bytes) async {
    final file = await _cacheFile(name);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
  }

  /// The best document available without the network: the verified cache
  /// when it is newer than the bundled copy, the bundled copy otherwise.
  Future<X6RulesDoc?> loadOffline() async {
    X6RulesDoc? best;
    try {
      final body = (await rootBundle.load(_bundledAsset)).buffer.asUint8List();
      final sig = (await rootBundle.load(
        '$_bundledAsset.sig',
      )).buffer.asUint8List();
      if (await x6VerifyRules(body, sig)) {
        best = X6RulesDoc.parse(body, 'bundled');
      }
    } catch (_) {
      // No bundled copy (tests): the cache or the network decides.
    }
    try {
      final body = await (await _cacheFile('relay-rules.json')).readAsBytes();
      final sig = await (await _cacheFile(
        'relay-rules.json.sig',
      )).readAsBytes();
      if (await x6VerifyRules(body, sig)) {
        final cached = X6RulesDoc.parse(body, 'cache');
        if (cached != null &&
            (best == null || x6RevisionNewer(cached.revision, best.revision))) {
          best = cached;
        }
      }
    } catch (_) {
      // No cache yet.
    }
    if (best != null &&
        (current == null ||
            x6RevisionNewer(best.revision, current!.revision))) {
      current = best;
    }
    return current;
  }

  Future<List<int>?> _get(Uri url) async {
    final client = _client()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(url);
      // A redirect is not followed: the rules come from the listed hosts only
      // (the signature still decides whether a body is used).
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        builder.add(chunk);
        if (builder.length > 8 << 20) return null;
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Asks each endpoint for a newer verified document. Returns the new one
  /// when it was taken (and cached), null when the one in use stays. Throws
  /// [X6ConfigException] when the build's rules URLs are unusable
  /// ([x6RulesConfigError]); the offline copy stays in use.
  Future<X6RulesDoc?> refresh() async {
    await loadOffline();
    final configError = x6RulesConfigError;
    if (configError != null) throw X6ConfigException(configError);
    for (final url in x6RulesEndpoints) {
      final body = await _get(Uri.parse(url));
      if (body == null) continue;
      final sig = await _get(Uri.parse('$url.sig'));
      if (sig == null || !await x6VerifyRules(body, sig)) continue;
      final doc = X6RulesDoc.parse(body, url);
      if (doc == null) continue;
      final cur = current;
      if (cur != null && !x6RevisionNewer(doc.revision, cur.revision)) {
        return null;
      }
      try {
        await _writeCache('relay-rules.json.sig', sig);
        await _writeCache('relay-rules.json', body);
      } catch (_) {
        // Still used for this run.
      }
      current = doc;
      return doc;
    }
    return null;
  }
}
