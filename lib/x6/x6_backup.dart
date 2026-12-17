/// Keeps the X6 device key out of Kelivo backups and provider share codes.
///
/// The key is issued per device by the X6 sign-in; a backup restored or a
/// share code imported elsewhere must sign in again instead of carrying it.
library;

import 'dart:convert';

import 'x6_flags.dart';
import 'x6_lines.dart';

/// Kelivo's settings key for the provider map (`SettingsProvider`).
const x6ProviderConfigsSettingsKey = 'provider_configs_v1';

/// Removes every X6 provider's API key(s) from an exported settings map, in
/// place. [settings] holds `provider_configs_v1` either as the JSON string
/// stored in preferences or as an already decoded map. No-op unless
/// [x6Build].
void x6StripBackupSecrets(Map<String, dynamic> settings) {
  if (!x6Build) return;
  final raw = settings[x6ProviderConfigsSettingsKey];
  if (raw is String) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is Map && _strip(decoded)) {
      settings[x6ProviderConfigsSettingsKey] = jsonEncode(decoded);
    }
  } else if (raw is Map) {
    _strip(raw);
  }
}

bool _strip(Map<dynamic, dynamic> providers) {
  var changed = false;
  for (final entry in providers.entries) {
    final cfg = entry.value;
    if (cfg is Map && x6IsX6ProviderEntry(entry.key, cfg)) {
      _clearKeys(cfg);
      changed = true;
    }
  }
  return changed;
}

void _clearKeys(Map<dynamic, dynamic> cfg) {
  cfg['apiKey'] = '';
  if (cfg.containsKey('apiKeys')) cfg['apiKeys'] = null;
  cfg['multiKeyEnabled'] = false;
}

/// Whether the provider [key] / [cfg] (a `ProviderConfig` JSON map) is an X6
/// provider whose key must not travel: the X6 provider id, or a base URL on
/// `x6.ai` or on one of the build's X6 line hosts.
bool x6IsX6ProviderEntry(Object? key, Map<dynamic, dynamic> cfg) {
  if (key == x6ProviderKey || cfg['id'] == x6ProviderKey) return true;
  final base = cfg['baseUrl'];
  if (base is! String || base.trim().isEmpty) return false;
  final host = (Uri.tryParse(base.trim())?.host ?? '').toLowerCase();
  if (host == 'x6.ai' || host.endsWith('.x6.ai')) return true;
  if (base.toLowerCase().contains('x6.ai')) return true;
  return host.isNotEmpty && _lineHosts().contains(host);
}

Set<String> _lineHosts() {
  final hosts = <String>{};
  for (final line in x6Lines) {
    for (final origin in [() => line.origin, () => line.harnessOrigin]) {
      try {
        final h = Uri.parse(origin()).host.toLowerCase();
        if (h.isNotEmpty) hosts.add(h);
      } catch (_) {
        // An unusable build address matches nothing.
      }
    }
  }
  return hosts;
}

/// The provider row payload ([providerKey], `ProviderConfig` JSON) with the
/// X6 key(s) cleared, for the SQLite snapshot of a backup; null when the row
/// is not an X6 provider (or [x6Build] is off, or it does not parse).
String? x6StripProviderPayload(String providerKey, String payload) {
  if (!x6Build) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(payload);
  } on FormatException {
    return null;
  }
  if (decoded is! Map || !x6IsX6ProviderEntry(providerKey, decoded)) {
    return null;
  }
  _clearKeys(decoded);
  return jsonEncode(decoded);
}
