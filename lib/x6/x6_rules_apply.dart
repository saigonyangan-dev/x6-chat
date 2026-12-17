/// How one X6 catalog model (`GET /v1/models`) becomes a model of Kelivo's
/// X6 provider: which wire protocol it is sent on, and its
/// `ProviderConfig.modelOverrides` entry.
///
/// The decisions follow X6 Harness (`app/lib/x6/x6_rules_apply.dart` and
/// `x6_core_api.dart`), which follow Relay Launcher:
/// - protocol: the rule's `upstream_protocol` (first one Kelivo speaks), then
///   the rule's `api`, then the vendor guess (`classifyModelProtocol`):
///   Claude → Anthropic Messages, `gpt-*` / `o<digit>` → OpenAI Responses,
///   everything else → OpenAI Chat Completions;
/// - `context` → `contextWindow`; `maxOutput` (else the catalog's
///   `max_output_tokens`) → `maxOutput`;
/// - `vision` (else the catalog's `architecture.input_modalities`) → `input`;
/// - `tools` → the `tool` ability (on unless a rule says false);
/// - `efforts` (else the catalog's `reasoning_efforts`, else the plugin's
///   legacy guess) → the `reasoning` ability and `reasoning.levels` /
///   `reasoning.canDisable`. The reasoning dialect is left to Kelivo's own
///   model-family defaults, which know the request shape per protocol.
/// A model no rule names takes the catch-all row's values for whatever the
/// catalog leaves out, as in X6 Harness.
library;

import 'x6_rules.dart';

/// The wire protocols X6 serves and Kelivo speaks.
enum X6Protocol {
  /// Anthropic Messages (`{base}/messages`, Kelivo ProviderKind.claude).
  messages,

  /// OpenAI Responses (`{base}/responses`, openai + useResponseApi).
  responses,

  /// OpenAI Chat Completions (`{base}/chat/completions`).
  chat,

  /// Gemini native (`{origin}/v1beta/models/{id}:streamGenerateContent`,
  /// Kelivo ProviderKind.google, key in `x-goog-api-key`).
  gemini,
}

/// The override key that records a model's protocol (read by
/// `x6_protocol.dart` from `ProviderConfig.forModelProtocol`).
const x6ProtocolOverrideKey = 'x6Protocol';

X6Protocol? x6ProtocolByName(Object? name) {
  for (final p in X6Protocol.values) {
    if (p.name == name) return p;
  }
  return null;
}

final _oSeries = RegExp(r'^o\d', caseSensitive: false);

/// The X6 core plugin's `classifyModelProtocol` (vendor guess): Claude →
/// messages; GPT, o-series and Gemini (`google/`, `gemini*`) → responses;
/// everything else → chat. Never returns [X6Protocol.gemini]: only a rule that
/// lists `gemini` first puts a model on Gemini native.
X6Protocol x6ProtocolForModelId(String modelId) {
  final trimmed = modelId.trim();
  final slash = trimmed.indexOf('/');
  final vendor = (slash == -1 ? '' : trimmed.substring(0, slash)).toLowerCase();
  final name = (slash == -1 ? trimmed : trimmed.substring(slash + 1))
      .toLowerCase();
  if (vendor == 'anthropic' || name.startsWith('claude')) {
    return X6Protocol.messages;
  }
  // Gemini without a rule goes on Responses, not Gemini native: the native
  // endpoint is only used when the rules list "gemini" first (the X6 rules
  // place Gemini on responses today; native is not yet stable upstream).
  if (name.startsWith('gpt-') ||
      _oSeries.hasMatch(name) ||
      vendor == 'google' ||
      name.startsWith('gemini')) {
    return X6Protocol.responses;
  }
  return X6Protocol.chat;
}

/// A protocol name as the rules write it; null for one Kelivo's X6 provider
/// does not route.
X6Protocol? x6ProtocolOfRuleName(String p) => switch (p.toLowerCase()) {
  'chat' ||
  'openai-chat-completions' ||
  'openai-completions' => X6Protocol.chat,
  'responses' || 'openai-responses' => X6Protocol.responses,
  'anthropic' || 'messages' || 'anthropic-messages' => X6Protocol.messages,
  'gemini' ||
  'google' ||
  'gemini-native' ||
  'google-generative-ai' => X6Protocol.gemini,
  _ => null,
};

/// One `/v1/models` entry, as the X6 core plugin's `mapUpstreamModels` reads it.
class X6CatalogModel {
  const X6CatalogModel({
    required this.id,
    this.name,
    this.contextLength,
    this.maxOutputTokens,
    this.inputModalities,
    this.supportedParameters = const [],
    this.reasoningEfforts,
  });

  final String id;
  final String? name;
  final int? contextLength;
  final int? maxOutputTokens;

  /// `architecture.input_modalities`; null when the catalog leaves it out.
  final List<String>? inputModalities;
  final List<String> supportedParameters;

  /// The gateway's per-model `reasoning_efforts`; null when absent.
  final List<String>? reasoningEfforts;

  static X6CatalogModel? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.trim().isEmpty) return null;
    int? positive(Object? v) => v is num && v > 0 ? v.toInt() : null;
    List<String>? strings(Object? v) => v is List
        ? [
            for (final e in v)
              if (e is String) e,
          ]
        : null;
    final arch = json['architecture'];
    final name = json['name'];
    return X6CatalogModel(
      id: id.trim(),
      name: name is String && name.trim().isNotEmpty ? name.trim() : null,
      contextLength: positive(json['context_length']),
      maxOutputTokens: positive(json['max_output_tokens']),
      inputModalities: arch is Map ? strings(arch['input_modalities']) : null,
      supportedParameters: strings(json['supported_parameters']) ?? const [],
      reasoningEfforts: strings(json['reasoning_efforts']),
    );
  }

  /// Catalog vision: null when the catalog says nothing.
  bool? get vision {
    final m = inputModalities;
    if (m == null || m.isEmpty) return null;
    return m.contains('image');
  }
}

/// A catalog model placed on a protocol, with its Kelivo override.
class X6ModelPlan {
  const X6ModelPlan({required this.protocol, required this.override});

  final X6Protocol protocol;

  /// The `modelOverrides[id]` entry (Kelivo `ModelSpecOverride` JSON plus
  /// [x6ProtocolOverrideKey]).
  final Map<String, dynamic> override;
}

const _gatewayLevels = {'off', 'low', 'medium', 'high', 'xhigh', 'max'};

/// Kelivo `ReasoningLevel` names for X6 effort names (`none` is off).
const _effortAliases = {
  'none': 'off',
  'off': 'off',
  'minimal': 'minimal',
  'low': 'low',
  'light': 'low',
  'medium': 'medium',
  'high': 'high',
  'xhigh': 'xhigh',
  'extra_high': 'xhigh',
  'max': 'max',
};
const _levelOrder = ['minimal', 'low', 'medium', 'high', 'xhigh', 'max'];

/// The efforts a model offers: the rules first, then the gateway's
/// `reasoning_efforts`, then the plugin's legacy guess. Empty: no reasoning.
List<String> x6EffortsFor(X6CatalogModel model, X6ModelFact? fact) {
  if (fact != null && fact.efforts.isNotEmpty) return fact.efforts;
  final gateway = [
    for (final e in model.reasoningEfforts ?? const <String>[])
      if (_gatewayLevels.contains(e.trim())) e.trim(),
  ];
  if (gateway.isNotEmpty) return gateway;
  final protocol = x6ProtocolForModelId(model.id);
  if (RegExp(r'(?:^|/)gpt-[56]', caseSensitive: false).hasMatch(model.id)) {
    return const ['low', 'medium', 'high', 'xhigh', 'max'];
  }
  if (model.supportedParameters.contains('reasoning')) {
    return [
      if (protocol != X6Protocol.chat) 'off',
      'low',
      'medium',
      'high',
      if (protocol != X6Protocol.messages) 'xhigh',
      'max',
    ];
  }
  return const [];
}

/// [efforts] as [protocol] can send them. Gemini native only takes
/// low/medium/high (and off): `xhigh` / `max` fold into `high`.
List<String> x6EffortsForProtocol(List<String> efforts, X6Protocol protocol) {
  if (protocol != X6Protocol.gemini) return efforts;
  final out = <String>[];
  for (final e in efforts) {
    var n = _effortAliases[e.trim().toLowerCase()];
    if (n == null) continue;
    if (n == 'xhigh' || n == 'max') n = 'high';
    if (n == 'minimal') n = 'low';
    if (!out.contains(n)) out.add(n);
  }
  return out;
}

/// `reasoning` override for [efforts]; null when there is no level to pick.
Map<String, dynamic>? x6ReasoningOverride(List<String> efforts) {
  final names = <String>{};
  for (final e in efforts) {
    final n = _effortAliases[e.trim().toLowerCase()];
    if (n != null) names.add(n);
  }
  final levels = [
    for (final l in _levelOrder)
      if (names.contains(l)) l,
  ];
  if (levels.isEmpty) return null;
  return {'levels': levels, 'canDisable': names.contains('off')};
}

/// Places [model] and describes it for Kelivo, with [doc] (the verified rule
/// set; null only when even the bundled copy failed to load).
X6ModelPlan x6PlanModel(X6CatalogModel model, X6RulesDoc? doc) {
  final fact = doc == null ? null : x6ResolveModel(doc, model.id);
  final fallback = (fact == null || fact.matched) ? null : doc?.catchAll;

  X6Protocol? protocol;
  for (final p in fact?.upstream ?? const <String>[]) {
    protocol = x6ProtocolOfRuleName(p);
    if (protocol != null) break;
  }
  if (protocol == null && fact?.api != null) {
    protocol = x6ProtocolOfRuleName(fact!.api!);
  }
  protocol ??= x6ProtocolForModelId(model.id);

  int? positive(Object? v) => v is num && v > 0 ? v.toInt() : null;
  final context =
      positive(fact?.context) ??
      model.contextLength ??
      positive(fallback?['context']);
  final maxOutput =
      positive(fact?.maxOutput) ??
      model.maxOutputTokens ??
      positive(fallback?['maxOutput']);
  final vision =
      fact?.vision ??
      model.vision ??
      (fallback?['vision'] is bool ? fallback!['vision'] as bool : null);
  final tools =
      fact?.tools ??
      (fallback?['tools'] is bool ? fallback!['tools'] as bool : null) ??
      true;
  final reasoning = x6ReasoningOverride(
    x6EffortsForProtocol(x6EffortsFor(model, fact), protocol),
  );

  final override = <String, dynamic>{
    'type': 'chat',
    if (model.name != null && model.name != model.id) 'name': model.name,
    'input': (vision ?? false) ? ['text', 'image'] : ['text'],
    'output': ['text'],
    'abilities': [if (tools) 'tool', if (reasoning != null) 'reasoning'],
    if (context != null) 'contextWindow': context,
    if (maxOutput != null) 'maxOutput': maxOutput,
    if (reasoning != null) 'reasoning': reasoning,
    x6ProtocolOverrideKey: protocol.name,
  };
  return X6ModelPlan(protocol: protocol, override: override);
}
