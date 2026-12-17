// The real public X6 catalog (GET /v1/models, 2026-12-15,
// no key needed) through the bundled rules: every model gets a protocol and
// a well-formed override, and the vendor families land where X6 Harness
// puts them.
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/models/model_spec.dart';
import 'package:Kelivo/x6/x6_lines.dart';
import 'package:Kelivo/x6/x6_rules.dart';
import 'package:Kelivo/x6/x6_rules_apply.dart';
import 'package:Kelivo/x6/x6_setup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The signed rules file is not in the public repository (it is copied in
  // for release builds); without it this test is skipped.
  final hasRules = File('assets/x6/relay-rules.json').existsSync();
  test('2026-12-15 catalog snapshot', skip: !hasRules, () async {
    final body = File('assets/x6/relay-rules.json').readAsBytesSync();
    final doc = X6RulesDoc.parse(body, 'bundled')!;
    final catalog = [
      for (final m
          in (jsonDecode(
                    File(
                      'test/x6/fixtures/x6_models_2026-12-15.json',
                    ).readAsStringSync(),
                  )
                  as Map)['data']
              as List)
        (m as Map).cast<String, Object?>(),
    ];
    expect(catalog, hasLength(49));
    final counts = <X6Protocol, int>{};
    for (final raw in catalog) {
      final m = X6CatalogModel.fromJson(raw)!;
      final plan = x6PlanModel(m, doc);
      counts[plan.protocol] = (counts[plan.protocol] ?? 0) + 1;
      final spec = ModelSpecOverride.fromJson(plan.override);
      expect(spec.contextWindow, isNotNull, reason: m.id);
      expect(spec.maxOutput, isNotNull, reason: m.id);
      if (m.id.startsWith('anthropic/')) {
        expect(plan.protocol, X6Protocol.messages, reason: m.id);
        expect(spec.input, contains(Modality.image), reason: m.id);
      }
      if (m.id.startsWith('openai/')) {
        // The rules decide (2026-12-15.2 probes gpt-6.3-astra as chat
        // first); without a rule protocol GPT goes on Responses.
        final upstream = x6ResolveModel(
          doc,
          m.id,
        ).upstream.map(x6ProtocolOfRuleName).whereType<X6Protocol>();
        expect(
          plan.protocol,
          upstream.isEmpty ? X6Protocol.responses : upstream.first,
          reason: m.id,
        );
      }
      if (m.id.startsWith('google/')) {
        // Gemini follows the rules (responses first today), never native
        // unless a rule lists gemini first.
        expect(plan.protocol, isNot(X6Protocol.gemini), reason: m.id);
      }
    }
    // ignore: avoid_print
    print('protocols: $counts');
    final cfg = x6BuildProviderConfig(
      line: x6LineCn,
      apiKey: 'k',
      catalog: catalog,
      rules: doc,
    );
    expect(
      x6PickDefaultModel(cfg.models),
      'anthropic/claude-sonnet-5-5-discount',
    );
  });
}
