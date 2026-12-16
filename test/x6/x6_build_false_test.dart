// With --dart-define=X6_BUILD=false every X6 hook is a no-op (upstream
// Kelivo behaviour). Skipped in the default (X6) build.
import 'dart:convert';

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/x6/x6_backup.dart';
import 'package:Kelivo/x6/x6_flags.dart';
import 'package:Kelivo/x6/x6_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final skip = x6Build ? 'run with --dart-define=X6_BUILD=false' : false;

  test('hooks return null / leave configs alone', () {
    final cfg = ProviderConfig.defaultsFor('x6.ai').copyWith(
      apiKey: 'k',
      models: ['claude-sonnet-5-5'],
      modelOverrides: {
        'claude-sonnet-5-5': {'x6Protocol': 'messages'},
      },
    );
    expect(x6IsProvider(cfg), isFalse);
    expect(x6ModelProtocol(cfg, 'claude-sonnet-5-5'), isNull);
    expect(x6ForModelProtocol(cfg, 'claude-sonnet-5-5'), isNull);
    final other = ProviderConfig.defaultsFor('OpenAI').copyWith(enabled: true);
    expect(identical(x6RestrictProviderConfig('OpenAI', other), other), isTrue);
    expect(x6ProviderVisible('OpenAI'), isTrue);
  }, skip: skip);

  test('backups and the callback scheme are upstream\'s', () {
    final settings = <String, dynamic>{
      'provider_configs_v1': jsonEncode({
        'x6.ai': {'apiKey': 'k'},
      }),
    };
    x6StripBackupSecrets(settings);
    expect(settings['provider_configs_v1'], contains('"k"'));
    expect(x6OAuthCallbackScheme, 'psyche.kelivo');
    expect(x6HideOtherProviders, isFalse);
    expect(x6HideAddProvider, isFalse);
  }, skip: skip);
}
