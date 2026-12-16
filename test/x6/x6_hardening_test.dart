// Re-sync merge rules, protocol inference, provider restriction, and keeping
// the X6 key out of share codes and backups (X6 build).
import 'dart:convert';

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/features/provider/widgets/share_provider_sheet.dart';
import 'package:Kelivo/x6/x6_backup.dart';
import 'package:Kelivo/x6/x6_flags.dart';
import 'package:Kelivo/x6/x6_lines.dart';
import 'package:Kelivo/x6/x6_protocol.dart';
import 'package:Kelivo/x6/x6_rules_apply.dart';
import 'package:Kelivo/x6/x6_setup.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/business_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderConfig build(
    List<Map<String, Object?>> catalog, {
    ProviderConfig? existing,
  }) => x6BuildProviderConfig(
    line: x6LineCn,
    apiKey: 'k',
    catalog: catalog,
    rules: null,
    existing: existing,
  );

  group('re-sync', () {
    test(
      'managed keys follow the new plan; old values only for other keys',
      () {
        final first = build([
          {'id': 'glm-5.3', 'name': 'GLM', 'context_length': 128000},
        ]);
        final edited = first.copyWith(
          modelOverrides: {
            'glm-5.3': {
              ...first.modelOverrides['glm-5.3'] as Map,
              'contextWindow': 1,
              'abilities': ['tool', 'reasoning'],
              'x6Protocol': 'messages',
              'sampling': 'never',
              'headers': {'X-A': 'b'},
            },
          },
        );
        final again = build([
          {'id': 'glm-5.3'},
        ], existing: edited);
        final o = again.modelOverrides['glm-5.3'] as Map;
        expect(
          o.containsKey('contextWindow'),
          isFalse,
          reason: 'the new plan sets no context: the old one is dropped',
        );
        expect(o.containsKey('name'), isFalse);
        expect(o['abilities'], ['tool']);
        expect(o['x6Protocol'], 'chat');
        expect(o['sampling'], 'never');
        expect(o['headers'], {'X-A': 'b'});
      },
    );

    test('non-chat models get no type/input/output/abilities/reasoning', () {
      final cfg = build([
        {'id': 'gpt-image-2'},
        {'id': 'text-embedding-4'},
      ]);
      for (final id in ['gpt-image-2', 'text-embedding-4']) {
        final o = cfg.modelOverrides[id] as Map;
        for (final k in ['type', 'input', 'output', 'abilities', 'reasoning']) {
          expect(o.containsKey(k), isFalse, reason: '$id $k');
        }
        expect(o.containsKey('x6Protocol'), isTrue);
      }
      final stale = cfg.copyWith(
        modelOverrides: {
          'gpt-image-2': {
            'type': 'chat',
            'input': ['text'],
          },
        },
      );
      final again = build([
        {'id': 'gpt-image-2'},
      ], existing: stale);
      expect(
        (again.modelOverrides['gpt-image-2'] as Map).containsKey('type'),
        isFalse,
      );
    });
  });

  group('protocol for models without a recorded one', () {
    ProviderConfig x6(Map<String, dynamic> overrides) => x6ProviderWithKey(
      line: x6LineCn,
      apiKey: 'k',
    ).copyWith(models: overrides.keys.toList(), modelOverrides: overrides);

    test('inferred from the model id', () {
      final cfg = x6({});
      expect(x6ModelProtocol(cfg, 'claude-opus-5'), X6Protocol.messages);
      expect(x6ModelProtocol(cfg, 'anthropic/foo'), X6Protocol.messages);
      expect(x6ModelProtocol(cfg, 'gpt-6-sol'), X6Protocol.responses);
      expect(x6ModelProtocol(cfg, 'o5-mini'), X6Protocol.responses);
      expect(x6ModelProtocol(cfg, 'kimi-k3'), X6Protocol.chat);
      expect(
        cfg.forModelProtocol('claude-opus-5').providerType,
        ProviderKind.claude,
      );
    });

    test(
      'apiModelId wins over the local id; a recorded protocol wins over both',
      () {
        final cfg = x6({
          'my-alias': {'apiModelId': 'claude-sonnet-5-5'},
          'pinned': {'apiModelId': 'claude-sonnet-5-5', 'x6Protocol': 'chat'},
        });
        expect(x6ModelProtocol(cfg, 'my-alias'), X6Protocol.messages);
        expect(x6ModelProtocol(cfg, 'pinned'), X6Protocol.chat);
      },
    );
  });

  group('other providers', () {
    test('cannot be enabled through setProviderConfig', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      addTearDown(settings.dispose);
      await settings.setProviderConfig(
        'OpenAI',
        ProviderConfig.defaultsFor('OpenAI').copyWith(enabled: true),
      );
      expect(settings.providerConfigs['OpenAI']!.enabled, isFalse);
      await settings.setProviderConfig(
        x6ProviderKey,
        x6ProviderWithKey(line: x6LineCn, apiKey: 'k'),
      );
      expect(settings.providerConfigs[x6ProviderKey]!.enabled, isTrue);
    });

    test('restored enabled providers are disabled on load', () async {
      final harness = await createBusinessTestHarness();
      await harness.preferences.setString(
        'provider_configs_v1',
        jsonEncode({
          'OpenAI': ProviderConfig.defaultsFor(
            'OpenAI',
          ).copyWith(enabled: true, apiKey: 'sk-other').toJson(),
          x6ProviderKey: x6ProviderWithKey(
            line: x6LineCn,
            apiKey: 'k',
          ).toJson(),
        }),
      );
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      addTearDown(settings.dispose);
      expect(settings.providerConfigs['OpenAI']!.enabled, isFalse);
      expect(
        settings.providerConfigs['OpenAI']!.apiKey,
        'sk-other',
        reason: 'only disabled, nothing deleted',
      );
      expect(settings.providerConfigs[x6ProviderKey]!.enabled, isTrue);
      final saved =
          jsonDecode(harness.preferences.getString('provider_configs_v1')!)
              as Map;
      expect((saved['OpenAI'] as Map)['enabled'], isFalse);
    });

    test('are hidden from lists and pickers', () {
      expect(x6ProviderVisible(x6ProviderKey), isTrue);
      expect(x6ProviderVisible('OpenAI'), isFalse);
    });
  });

  group('the X6 key never leaves the device', () {
    test('share code has no X6 key; other providers keep theirs', () {
      String decode(String code) =>
          utf8.decode(base64Decode(code.substring('ai-provider:v1:'.length)));
      final x6 = x6ProviderWithKey(line: x6LineCn, apiKey: 'sk-device');
      expect(jsonDecode(decode(encodeProviderConfig(x6)))['apiKey'], '');
      final other = ProviderConfig.defaultsFor(
        'OpenAI',
      ).copyWith(apiKey: 'sk-other');
      expect(
        jsonDecode(decode(encodeProviderConfig(other)))['apiKey'],
        'sk-other',
      );
    });

    test('backup settings drop the X6 key (string and map forms)', () {
      final providers = {
        x6ProviderKey: x6ProviderWithKey(
          line: x6LineCn,
          apiKey: 'sk-device',
        ).toJson(),
        'OpenAI': ProviderConfig.defaultsFor(
          'OpenAI',
        ).copyWith(apiKey: 'sk-o').toJson(),
      };
      final asString = <String, dynamic>{
        'provider_configs_v1': jsonEncode(providers),
        'other': 1,
      };
      x6StripBackupSecrets(asString);
      final decoded = jsonDecode(asString['provider_configs_v1']) as Map;
      expect((decoded[x6ProviderKey] as Map)['apiKey'], '');
      expect((decoded['OpenAI'] as Map)['apiKey'], 'sk-o');
      expect(asString['provider_configs_v1'], isNot(contains('sk-device')));

      final asMap = <String, dynamic>{
        'provider_configs_v1': jsonDecode(jsonEncode(providers)),
      };
      x6StripBackupSecrets(asMap);
      expect(jsonEncode(asMap), isNot(contains('sk-device')));
    });
  });

  test('OAuth completion scheme is X6 Chat\'s own', () {
    expect(x6OAuthCallbackScheme, 'ai.x6.chat');
  });
}
