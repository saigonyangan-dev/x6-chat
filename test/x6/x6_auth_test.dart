import 'dart:convert';

import 'package:Kelivo/x6/x6_auth.dart';
import 'package:Kelivo/x6/x6_lines.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _ok(Object data) => http.Response(
  jsonEncode({'code': 'ok', 'data': data}),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('authorize URL matches the X6 core plugin (no client_id)', () {
    final url = x6BuildAuthorizeUrl(
      x6LineCn,
      redirectUri: 'http://127.0.0.1:3080/x6/oauth/callback',
      codeChallenge: 'CHALLENGE',
      state: 'STATE',
      deviceName: 'X6 Chat · Pixel 9',
      locale: 'zh-Hans-CN',
    );
    expect(url.scheme, 'https');
    expect(url.host, 'harness.cn.example.invalid');
    expect(url.path, '/harness/v1/auth/authorize');
    expect(url.queryParameters, {
      'redirect_uri': 'http://127.0.0.1:3080/x6/oauth/callback',
      'code_challenge': 'CHALLENGE',
      'code_challenge_method': 'S256',
      'state': 'STATE',
      'device_name': 'X6 Chat · Pixel 9',
      'locale': 'zh-CN',
    });
    expect(url.queryParameters.containsKey('client_id'), isFalse);
  });

  test('global line and English locale', () {
    final url = x6BuildAuthorizeUrl(
      x6LineGlobal,
      redirectUri: 'http://127.0.0.1:5000/x6/oauth/callback',
      codeChallenge: 'c',
      state: 's',
      locale: 'en',
    );
    expect(url.host, 'harness.global.example.invalid');
    expect(url.queryParameters['locale'], 'en-US');
    expect(url.queryParameters.containsKey('device_name'), isFalse);
  });

  test('token exchange posts code, verifier and redirect_uri', () async {
    late Map<String, Object?> sent;
    final client = X6AuthClient(
      client: MockClient((req) async {
        expect(
          req.url.toString(),
          'https://harness.cn.example.invalid/harness/v1/auth/token',
        );
        expect(req.method, 'POST');
        sent = jsonDecode(req.body) as Map<String, Object?>;
        return _ok({
          'access_token': 'A',
          'refresh_token': 'R',
          'expires_in': 900,
        });
      }),
    );
    final t = await client.exchangeToken(
      x6LineCn,
      code: 'CODE',
      codeVerifier: 'VERIFIER',
      redirectUri: 'http://127.0.0.1:3080/x6/oauth/callback',
    );
    expect(sent, {
      'code': 'CODE',
      'code_verifier': 'VERIFIER',
      'redirect_uri': 'http://127.0.0.1:3080/x6/oauth/callback',
    });
    expect(t.accessToken, 'A');
    expect(t.refreshToken, 'R');
    expect(t.expiresIn, 900);
  });

  test('error envelope maps to the plugin copy', () async {
    final client = X6AuthClient(
      client: MockClient(
        (req) async => http.Response(
          jsonEncode({'code': 'harness.code_invalid', 'message': 'x'}),
          400,
        ),
      ),
    );
    expect(
      () => client.exchangeToken(
        x6LineCn,
        code: 'c',
        codeVerifier: 'v',
        redirectUri: 'r',
      ),
      throwsA(
        isA<X6AuthException>()
            .having((e) => e.code, 'code', 'harness.code_invalid')
            .having((e) => e.message, 'message', contains('授权码无效')),
      ),
    );
  });

  test('device secret: rotates the device id once when withheld', () async {
    final ids = <String>[];
    final client = X6AuthClient(
      client: MockClient((req) async {
        expect(req.url.path, '/harness/v1/devices/credential');
        expect(req.headers['Authorization'], 'Bearer ACCESS');
        final body = jsonDecode(req.body) as Map;
        expect(body['project_id'], '');
        ids.add(body['device_id'] as String);
        return _ok({
          'created': ids.length > 1,
          'secret': ids.length > 1 ? 'sk-secret' : '',
          'api_key_id': 'kid',
          'key_prefix': 'sk-x6',
        });
      }),
    );
    final (cred, id) = await client.acquireDeviceSecret(
      x6LineCn,
      'ACCESS',
      deviceId: 'dev-1',
      deviceName: 'n',
      rotateDeviceId: () => 'dev-2',
    );
    expect(ids, ['dev-1', 'dev-2']);
    expect(id, 'dev-2');
    expect(cred.secret, 'sk-secret');
    expect(cred.keyPrefix, 'sk-x6');
  });

  test('refresh posts refresh_token to /auth/refresh', () async {
    final client = X6AuthClient(
      client: MockClient((req) async {
        expect(req.url.path, '/harness/v1/auth/refresh');
        expect(jsonDecode(req.body), {'refresh_token': 'R1'});
        return _ok({'access_token': 'A2', 'refresh_token': 'R2'});
      }),
    );
    final t = await client.refresh(x6LineCn, 'R1');
    expect(t.refreshToken, 'R2');
  });

  test('models: 401 is a bad key', () async {
    final client = X6AuthClient(
      client: MockClient((req) async {
        expect(req.url.toString(), 'https://api.cn.example.invalid/v1/models');
        return http.Response('{}', 401);
      }),
    );
    expect(
      () => client.listModels(x6LineCn, 'k'),
      throwsA(isA<X6AuthException>().having((e) => e.status, 'status', 401)),
    );
  });
}
