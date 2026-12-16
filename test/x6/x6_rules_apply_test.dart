import 'dart:io';

import 'package:Kelivo/core/models/model_spec.dart';
import 'package:Kelivo/x6/x6_rules.dart';
import 'package:Kelivo/x6/x6_rules_apply.dart';
import 'package:flutter_test/flutter_test.dart';

X6CatalogModel _m(Map<String, Object?> json) => X6CatalogModel.fromJson(json)!;

void main() {
  // The signed rules file is not in the public repository (it is copied in
  // for release builds); without it these tests are skipped.
  if (!File('assets/x6/relay-rules.json').existsSync()) {
    test('rules tests need assets/x6/relay-rules.json', () {}, skip: true);
    return;
  }
  late X6RulesDoc doc;

  setUpAll(() async {
    final body = File('assets/x6/relay-rules.json').readAsBytesSync();
    final sig = File('assets/x6/relay-rules.json.sig').readAsBytesSync();
    expect(
      await x6VerifyRules(body, sig),
      isTrue,
      reason: 'bundled rules verify',
    );
    doc = X6RulesDoc.parse(body, 'bundled')!;
  });

  test('a tampered rules file does not verify', () async {
    final body = File('assets/x6/relay-rules.json').readAsBytesSync().toList();
    final sig = File('assets/x6/relay-rules.json.sig').readAsBytesSync();
    body[body.length ~/ 2] ^= 1;
    expect(await x6VerifyRules(body, sig), isFalse);
  });

  group('vendor protocol guess', () {
    test('claude → messages, gpt/o-series → responses, rest → chat', () {
      expect(x6ProtocolForModelId('claude-sonnet-5-5'), X6Protocol.messages);
      expect(x6ProtocolForModelId('anthropic/foo'), X6Protocol.messages);
      expect(x6ProtocolForModelId('gpt-6-sol'), X6Protocol.responses);
      expect(x6ProtocolForModelId('o4-mini'), X6Protocol.responses);
      expect(x6ProtocolForModelId('glm-5.3'), X6Protocol.chat);
      expect(x6ProtocolForModelId('gemini-4-argon'), X6Protocol.chat);
    });
  });

  group('rules → Kelivo override', () {
    test('Claude: upstream_protocol anthropic → messages, vision, efforts', () {
      final plan = x6PlanModel(_m({'id': 'claude-fable-5-2'}), doc);
      expect(plan.protocol, X6Protocol.messages);
      final o = plan.override;
      expect(o[x6ProtocolOverrideKey], 'messages');
      expect(o['input'], ['text', 'image']);
      expect(o['contextWindow'], 1000000);
      expect(o['maxOutput'], 128000);
      expect(o['abilities'], containsAll(['tool', 'reasoning']));
      expect(o['reasoning'], {
        'levels': ['low', 'medium', 'high', 'xhigh', 'max'],
        'canDisable': false,
      });
    });

    test('GPT: responses', () {
      final plan = x6PlanModel(_m({'id': 'gpt-6-sol'}), doc);
      expect(plan.protocol, X6Protocol.responses);
      expect(plan.override['contextWindow'], 1050000);
      expect(plan.override['input'], ['text', 'image']);
    });

    test('Gemini: first protocol Kelivo routes (responses)', () {
      final plan = x6PlanModel(_m({'id': 'gemini-4-argon'}), doc);
      expect(plan.protocol, X6Protocol.responses);
      expect(plan.override['maxOutput'], 65536);
    });

    test('GLM 5.3: chat, no vision, provider-site maxOutput wins', () {
      final plan = x6PlanModel(_m({'id': 'glm-5.3'}), doc);
      expect(plan.protocol, X6Protocol.chat);
      expect(plan.override['input'], ['text']);
      expect(plan.override['maxOutput'], 131072);
      expect(plan.override['abilities'], ['tool', 'reasoning']);
      expect((plan.override['reasoning'] as Map)['levels'], [
        'low',
        'high',
        'max',
      ]);
    });

    test('-discount suffix resolves like the base model', () {
      final plan = x6PlanModel(_m({'id': 'glm-5.3-discount'}), doc);
      expect(plan.protocol, X6Protocol.chat);
      expect(plan.override['maxOutput'], 131072);
    });

    test('unknown model keeps the catalog and the catch-all values', () {
      final plan = x6PlanModel(
        _m({
          'id': 'acme-zeta-1',
          'name': 'Acme Zeta',
          'context_length': 32768,
          'architecture': {
            'input_modalities': ['text', 'image'],
          },
        }),
        doc,
      );
      expect(plan.protocol, X6Protocol.chat);
      expect(plan.override['contextWindow'], 32768);
      expect(plan.override['maxOutput'], 128000, reason: 'catch-all');
      expect(plan.override['input'], ['text', 'image']);
      expect(plan.override['name'], 'Acme Zeta');
      expect(plan.override['abilities'], ['tool']);
    });

    test('no rules at all: vendor guess + catalog only', () {
      final plan = x6PlanModel(
        _m({
          'id': 'claude-x',
          'max_output_tokens': 64000,
          'reasoning_efforts': ['off', 'low', 'high', 'bogus'],
        }),
        null,
      );
      expect(plan.protocol, X6Protocol.messages);
      expect(plan.override['maxOutput'], 64000);
      expect(plan.override['input'], ['text']);
      expect(plan.override['reasoning'], {
        'levels': ['low', 'high'],
        'canDisable': true,
      });
    });

    test('override parses as a Kelivo ModelSpecOverride', () {
      final plan = x6PlanModel(_m({'id': 'claude-fable-5-2'}), doc);
      final spec = ModelSpecOverride.fromJson(plan.override);
      expect(spec.type, ModelType.chat);
      expect(spec.input, [Modality.text, Modality.image]);
      expect(spec.abilities, contains(ModelAbility.reasoning));
      expect(spec.contextWindow, 1000000);
      expect(spec.maxOutput, 128000);
      expect(spec.reasoning?.levels, contains(ReasoningLevel.xhigh));
      expect(spec.extra[x6ProtocolOverrideKey], 'messages');
    });
  });
}
