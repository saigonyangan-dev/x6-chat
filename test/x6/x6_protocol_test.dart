import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/utils/provider_url.dart';
import 'package:Kelivo/x6/x6_flags.dart';
import 'package:Kelivo/x6/x6_lines.dart';
import 'package:Kelivo/x6/x6_setup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final catalog = <Map<String, Object?>>[
    {'id': 'claude-fable-5-2', 'name': 'Claude Fable 5.2'},
    {'id': 'claude-sonnet-5-5'},
    {'id': 'gpt-6-sol'},
    {'id': 'glm-5.3'},
    {'id': 'gpt-image-2'},
  ];

  ProviderConfig build({ProviderConfig? existing}) => x6BuildProviderConfig(
    line: x6LineCn,
    apiKey: 'test-key',
    catalog: catalog,
    rules: null,
    existing: existing,
  );

  test('one X6 provider, base URL {origin}/v1, models in catalog order', () {
    final cfg = build();
    expect(cfg.id, x6ProviderKey);
    expect(cfg.name, x6ProviderName);
    expect(cfg.enabled, isTrue);
    expect(cfg.baseUrl, 'https://api.cn.example.invalid/v1');
    expect(cfg.providerType, ProviderKind.openai);
    expect(cfg.models, [
      'claude-fable-5-2',
      'claude-sonnet-5-5',
      'gpt-6-sol',
      'glm-5.3',
      'gpt-image-2',
    ]);
    expect(
      (cfg.modelOverrides['gpt-image-2'] as Map).containsKey('type'),
      isFalse,
      reason: 'non-chat models keep Kelivo\'s type guess',
    );
  });

  test('forModelProtocol routes each model to its protocol and URL', () {
    final cfg = build();
    final claude = cfg.forModelProtocol('claude-fable-5-2');
    expect(claude.providerType, ProviderKind.claude);
    expect(resolveRequestUrl(claude), 'https://api.cn.example.invalid/v1/messages');

    final gpt = cfg.forModelProtocol('gpt-6-sol');
    expect(gpt.providerType, ProviderKind.openai);
    expect(gpt.useResponseApi, isTrue);
    expect(resolveRequestUrl(gpt), 'https://api.cn.example.invalid/v1/responses');

    final glm = cfg.forModelProtocol('glm-5.3');
    expect(glm.useResponseApi, isFalse);
    expect(resolveRequestUrl(glm), 'https://api.cn.example.invalid/v1/chat/completions');
  });

  test('global line uses its own origin', () {
    final cfg = x6BuildProviderConfig(
      line: x6LineGlobal,
      apiKey: 'k',
      catalog: catalog,
      rules: null,
    );
    expect(
      resolveRequestUrl(cfg.forModelProtocol('claude-sonnet-5-5')),
      'https://api.global.example.invalid/v1/messages',
    );
  });

  test('other providers are untouched by the X6 hook', () {
    final other = ProviderConfig.defaultsFor('OpenAI').copyWith(
      modelOverrides: {
        'claude-x': {'x6Protocol': 'messages'},
      },
    );
    expect(identical(other.forModelProtocol('claude-x'), other), isTrue);
  });

  test('re-sync keeps user choices and drops vanished disabled models', () {
    final first = build().copyWith(
      disabledModels: {'glm-5.3', 'gone-model'},
      modelOverrides: {
        ...build().modelOverrides,
        'glm-5.3': {
          ...build().modelOverrides['glm-5.3'] as Map,
          'sampling': 'never',
        },
      },
    );
    final again = build(existing: first);
    expect(again.disabledModels, {'glm-5.3'});
    expect((again.modelOverrides['glm-5.3'] as Map)['sampling'], 'never');
  });

  test('default model: Claude Sonnet, then Claude, then GPT', () {
    expect(x6PickDefaultModel(build().models), 'claude-sonnet-5-5');
    expect(x6PickDefaultModel(['glm-5.3', 'gpt-6-sol']), 'gpt-6-sol');
    expect(x6PickDefaultModel(['gpt-image-2', 'glm-5.3']), 'glm-5.3');
    expect(x6PickDefaultModel([]), isNull);
  });
}
