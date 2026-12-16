import 'dart:convert';

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/auth/oauth_callback_types.dart';
import 'package:Kelivo/x6/x6_account.dart';
import 'package:Kelivo/x6/x6_auth.dart';
import 'package:Kelivo/x6/x6_flags.dart';
import 'package:Kelivo/x6/x6_rules.dart';
import 'package:Kelivo/x6/x6_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/business_test_harness.dart';

/// Plays the browser: returns to the loopback with a code and the state.
class _FakeCallback implements OAuthCallback {
  _FakeCallback(this.redirectUri);

  @override
  final Uri redirectUri;
  Uri? opened;
  bool closed = false;

  @override
  Future<Uri> authorize(
    Uri authorizationUrl,
    Duration timeout,
    OAuthUrlLauncher launchAuthorizationUrl,
  ) async {
    opened = authorizationUrl;
    return redirectUri.replace(
      queryParameters: {
        'code': 'CODE',
        'state': authorizationUrl.queryParameters['state']!,
      },
    );
  }

  @override
  Future<Uri> waitForCallback(Duration timeout) => throw UnimplementedError();

  @override
  Future<void> close() async => closed = true;
}

class _NoNetworkRules extends X6RulesStore {
  @override
  Future<X6RulesDoc?> loadOffline() async => null;
  @override
  Future<X6RulesDoc?> refresh() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('first launch seeds no upstream providers', () async {
    final harness = await createBusinessTestHarness();
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;
    addTearDown(settings.dispose);
    expect(settings.providerConfigs.keys, isNot(contains('KelivoIN')));
    expect(settings.providerConfigs.keys, isNot(contains('Sean AI')));
    expect(X6Service.hasProvider(settings), isFalse);
  });

  test(
    'login → token → device key → models → X6 provider + default model',
    () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      addTearDown(settings.dispose);

      final calls = <String>[];
      final mock = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        switch (req.url.path) {
          case '/harness/v1/auth/token':
            final body = jsonDecode(req.body) as Map;
            expect(body['code'], 'CODE');
            expect(
              body['redirect_uri'],
              'http://127.0.0.1:3080/x6/oauth/callback',
            );
            expect(
              (body['code_verifier'] as String).length,
              greaterThanOrEqualTo(43),
            );
            return http.Response(
              jsonEncode({
                'code': 'ok',
                'data': {
                  'access_token': 'A',
                  'refresh_token': 'R',
                  'expires_in': 900,
                },
              }),
              200,
            );
          case '/harness/v1/devices/credential':
            return http.Response(
              jsonEncode({
                'code': 'ok',
                'data': {
                  'secret': 'sk-device',
                  'key_prefix': 'sk-x6-ab',
                  'api_key_id': 'k1',
                },
              }),
              200,
            );
          case '/v1/models':
            expect(req.headers['Authorization'], 'Bearer sk-device');
            return http.Response(
              jsonEncode({
                'data': [
                  {'id': 'glm-5.3'},
                  {'id': 'gpt-6-sol'},
                  {'id': 'claude-sonnet-5-5', 'max_output_tokens': 64000},
                ],
              }),
              200,
            );
        }
        return http.Response('not found', 404);
      });
      final store = X6MemoryAccountStore();
      late _FakeCallback callback;
      final service = X6Service(
        store: store,
        client: X6AuthClient(client: mock),
        rules: _NoNetworkRules(),
        openCallback: (redirect, state) async =>
            callback = _FakeCallback(redirect),
      );

      await service.login(settings);

      final opened = callback.opened!;
      expect(opened.host, 'harness.cn.example.invalid');
      expect(opened.queryParameters['code_challenge_method'], 'S256');
      expect(callback.closed, isTrue);
      expect(calls, [
        'POST /harness/v1/auth/token',
        'POST /harness/v1/devices/credential',
        'GET /v1/models',
      ]);

      final cfg = settings.providerConfigs[x6ProviderKey]!;
      expect(cfg.apiKey, 'sk-device');
      expect(cfg.models, ['glm-5.3', 'gpt-6-sol', 'claude-sonnet-5-5']);
      expect(settings.currentModelProvider, x6ProviderKey);
      expect(settings.currentModelId, 'claude-sonnet-5-5');
      expect(X6Service.hasProvider(settings), isTrue);
      expect(store.value!.refreshToken, 'R');
      expect(store.value!.keyPrefix, 'sk-x6-ab');
      expect(
        jsonEncode(store.value!.toJson()),
        isNot(contains('sk-device')),
        reason: 'the API key lives in the provider config, not the account',
      );

      await service.logout(settings);
      expect(X6Service.hasProvider(settings), isFalse);
      expect(settings.providerConfigs[x6ProviderKey]!.enabled, isFalse);
      expect(settings.currentModelProvider, isNull);
      expect(store.value!.connected, isFalse);
      expect(store.value!.deviceId, isNotEmpty, reason: 'device id is kept');
    },
  );
}
