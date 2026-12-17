// build3 fixes: X6 addresses must be https and usable (审计 l / L1), native
// compaction on a Gemini-routed X6 model goes back to /v1 (M1).
import 'package:Kelivo/core/services/api/native_compaction_context.dart';
import 'package:Kelivo/x6/x6_lines.dart';
import 'package:Kelivo/x6/x6_login_page.dart';
import 'package:Kelivo/x6/x6_protocol.dart';
import 'package:Kelivo/x6/x6_rules.dart';
import 'package:Kelivo/x6/x6_rules_apply.dart';
import 'package:Kelivo/x6/x6_setup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('X6 addresses', () {
    test('http origin is refused, https accepted', () {
      const http = X6Line(
        id: 't',
        label: 't',
        origin: 'http://api.example.invalid',
        harnessOrigin: 'http://harness.example.invalid',
      );
      expect(() => http.dataPlaneBase, throwsA(isA<X6ConfigException>()));
      expect(() => http.harnessBase, throwsA(isA<X6ConfigException>()));
      expect(
        x6LineCn.dataPlaneBase,
        'https://api.cn.example.invalid/v1',
        reason: 'placeholder https origin still works',
      );
    });

    test('empty origin (sealed value did not decrypt) gives a clear error', () {
      const broken = X6Line(
        id: 't',
        label: 't',
        // A sealed value too short to decrypt reveals as ''.
        origin: 'x6s1:AAA',
        harnessOrigin: '',
      );
      Object? error;
      try {
        broken.dataPlaneBase;
      } catch (e) {
        error = e;
      }
      expect(error, isA<X6ConfigException>());
      final message = (error! as X6ConfigException).message;
      expect(message, contains('解密失败'));
      expect(message, isNot(contains('x6s1:')));
      expect(x6LoginErrorText(error), message);
    });

    test('rules URLs: only https kept; unusable config explained', () {
      expect(
        x6RulesEndpointsOf(
          'http://a.example.invalid/r.json, https://b.example.invalid/r.json,,ftp://c/r',
        ),
        ['https://b.example.invalid/r.json'],
      );
      expect(x6RulesConfigErrorOf('', const []), isNull);
      expect(
        x6RulesConfigErrorOf('https://b.example.invalid/r.json', const [
          'https://b.example.invalid/r.json',
        ]),
        isNull,
      );
      expect(x6RulesConfigErrorOf('x6s1:AAA', const []), contains('解密失败'));
      expect(
        x6RulesConfigErrorOf('http://a.example.invalid/r.json', const []),
        contains('https'),
      );
    });
  });

  test('native compaction on a Gemini-routed X6 model uses /v1', () {
    final cfg = x6ProviderWithKey(line: x6LineCn, apiKey: 'k');
    final gemini = x6ConfigForProtocol(cfg, X6Protocol.gemini);
    expect(gemini.baseUrl, 'https://api.cn.example.invalid/v1beta');
    final native = nativeResponsesConfig(gemini);
    expect(native.baseUrl, 'https://api.cn.example.invalid/v1');
    expect(native.useResponseApi, isTrue);
    expect(
      nativeResponsesEndpoint(gemini).toString(),
      'https://api.cn.example.invalid/v1/responses',
    );
  });
}
