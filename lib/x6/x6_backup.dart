/// Keeps the X6 device key out of Kelivo backups and provider share codes.
///
/// The key is issued per device by the X6 sign-in; a backup restored or a
/// share code imported elsewhere must sign in again instead of carrying it.
library;

import 'dart:convert';

import 'x6_flags.dart';

/// Kelivo's settings key for the provider map (`SettingsProvider`).
const x6ProviderConfigsSettingsKey = 'provider_configs_v1';

/// Removes the X6 provider's API key(s) from an exported settings map, in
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
  final cfg = providers[x6ProviderKey];
  if (cfg is! Map) return false;
  cfg['apiKey'] = '';
  if (cfg.containsKey('apiKeys')) cfg['apiKeys'] = null;
  cfg['multiKeyEnabled'] = false;
  return true;
}
