// X6 sign-in edge cases, the sign-out / sync race, token refresh.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/auth/oauth_callback_types.dart';
import 'package:Kelivo/x6/x6_account.dart';
import 'package:Kelivo/x6/x6_auth.dart';
import 'package:Kelivo/x6/x6_flags.dart';
import 'package:Kelivo/x6/x6_lines.dart';
import 'package:Kelivo/x6/x6_rules.dart';
import 'package:Kelivo/x6/x6_service.dart';
import 'package:Kelivo/x6/x6_setup.dart';
import 'package:Kelivo/x6/x6_strings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/business_test_harness.dart';

/// Plays the browser; [reply] builds the loopback URL it comes back with.
class _Callback implements OAuthCallback {
  _Callback(this.redirectUri, this.reply) {
    // Like the real loopback callback: a close nobody waits on is not an
    // unhandled error.
    _cancelled.future.ignore();
  }

  @override
  final Uri redirectUri;
  final FutureOr<Uri> Function(Uri redirect, String state) reply;
  bool closed = false;
  final _cancelled = Completer<Uri>();

  @override
  Future<Uri> authorize(
    Uri authorizationUrl,
    Duration timeout,
    OAuthUrlLauncher launchAuthorizationUrl,
  ) async {
    final state = authorizationUrl.queryParameters['state']!;
    return Future.any([
      Future(() => reply(redirectUri, state)),
      _cancelled.future,
    ]);
  }

  @override
  Future<Uri> waitForCallback(Duration timeout) => throw UnimplementedError();

  @override
  Future<void> close() async {
    closed = true;
    if (!_cancelled.isCompleted) {
      _cancelled.completeError(
        const OAuthCallbackException(
          'authorization cancelled',
          cancelled: true,
        ),
      );
    }
  }
}

class _NoNetworkRules extends X6RulesStore {
  @override
  Future<X6RulesDoc?> loadOffline() async => null;
  @override
  Future<X6RulesDoc?> refresh() async => null;
}

http.Response _ok(Object data) =>
    http.Response(jsonEncode({'code': 'ok', 'data': data}), 200);

http.Response _err(String code, [int status = 401]) =>
    http.Response(jsonEncode({'code': code, 'message': code}), status);

final _models = http.Response(
  jsonEncode({
    'data': [
      {'id': 'glm-5.3'},
      {'id': 'claude-sonnet-5-5'},
    ],
  }),
  200,
);

/// Answers token / credential / models like the X6 harness.
Future<http.Response> _harness(http.Request req) async {
  switch (req.url.path) {
    case '/harness/v1/auth/token':
      return _ok({
        'access_token': 'A',
        'refresh_token': 'R',
        'expires_in': 900,
      });
    case '/harness/v1/devices/credential':
      return _ok({'secret': 'sk-device', 'key_prefix': 'sk-x6'});
    case '/v1/models':
      return _models;
  }
  return http.Response('not found', 404);
}

Future<SettingsProvider> _settings() async {
  final harness = await createBusinessTestHarness();
  final settings = SettingsProvider(harness.preferences);
  await settings.loaded;
  addTearDown(settings.dispose);
  return settings;
}

/// A signed-in state without going through the browser.
Future<X6MemoryAccountStore> _signedIn(
  SettingsProvider settings, {
  String accessToken = 'A',
  DateTime? accessExpiresAt,
  String refreshToken = 'R',
}) async {
  final store = X6MemoryAccountStore()
    ..value = X6Account(
      lineId: 'cn',
      deviceId: 'dev-1',
      deviceName: 'X6 Chat · test',
      accessToken: accessToken,
      refreshToken: refreshToken,
      accessExpiresAt: accessExpiresAt,
      connectedAt: DateTime.now(),
    );
  await settings.setProviderConfig(
    x6ProviderKey,
    x6ProviderWithKey(line: x6LineCn, apiKey: 'sk-device'),
  );
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  X6Service service(
    http.Client client, {
    X6AccountStore? store,
    FutureOr<Uri> Function(Uri redirect, String state)? reply,
    void Function(_Callback)? onCallback,
  }) => X6Service(
    store: store ?? X6MemoryAccountStore(),
    client: X6AuthClient(client: client),
    rules: _NoNetworkRules(),
    openCallback: (redirect, state) async {
      final cb = _Callback(
        redirect,
        reply ??
            (r, s) => r.replace(queryParameters: {'code': 'CODE', 'state': s}),
      );
      onCallback?.call(cb);
      return cb;
    },
  );

  test('a callback whose state does not match is rejected', () async {
    final settings = await _settings();
    final s = service(
      MockClient(_harness),
      reply: (r, _) =>
          r.replace(queryParameters: {'code': 'CODE', 'state': 'other'}),
    );
    await expectLater(
      s.login(settings),
      throwsA(
        isA<X6AuthException>().having(
          (e) => e.message,
          'message',
          X6Strings.stateMismatch,
        ),
      ),
    );
    expect(X6Service.hasProvider(settings), isFalse);
    expect(s.busy, isFalse);
  });

  test('an error on the callback fails the sign-in with its code', () async {
    final settings = await _settings();
    final calls = <String>[];
    final s = service(
      MockClient((req) async {
        calls.add(req.url.path);
        return _harness(req);
      }),
      reply: (r, state) => r.replace(
        queryParameters: {'error': 'access_denied', 'state': state},
      ),
    );
    await expectLater(
      s.login(settings),
      throwsA(
        isA<X6AuthException>().having((e) => e.code, 'code', 'access_denied'),
      ),
    );
    expect(calls, isEmpty, reason: 'no token exchange after an error');
    expect(X6Service.hasProvider(settings), isFalse);
  });

  test('cancelling while the browser is open ends the sign-in', () async {
    final settings = await _settings();
    final waiting = Completer<Uri>();
    late _Callback cb;
    final s = service(
      MockClient(_harness),
      reply: (_, _) => waiting.future,
      onCallback: (c) => cb = c,
    );
    final login = s.login(settings);
    await pumpEventQueue();
    expect(s.busy, isTrue);
    await s.cancelLogin();
    await expectLater(
      login,
      throwsA(
        isA<OAuthCallbackException>().having(
          (e) => e.cancelled,
          'cancelled',
          isTrue,
        ),
      ),
    );
    expect(cb.closed, isTrue);
    expect(s.busy, isFalse);
    expect(X6Service.hasProvider(settings), isFalse);
  });

  test('a second sign-in while one runs fails with x6.busy', () async {
    final settings = await _settings();
    final waiting = Completer<Uri>();
    final s = service(MockClient(_harness), reply: (_, _) => waiting.future);
    final first = s.login(settings);
    await expectLater(
      s.login(settings),
      throwsA(isA<X6AuthException>().having((e) => e.code, 'code', 'x6.busy')),
    );
    await s.cancelLogin();
    await expectLater(first, throwsA(isA<OAuthCallbackException>()));
  });

  test('busy is taken before the first await of login', () async {
    final settings = await _settings();
    final waiting = Completer<Uri>();
    final s = service(MockClient(_harness), reply: (_, _) => waiting.future);
    final first = s.login(settings);
    expect(s.busy, isTrue, reason: 'set synchronously');
    await s.cancelLogin();
    await expectLater(first, throwsA(anything));
  });

  test('the key is stored before the model sync; a failed sync does not '
      'fail the sign-in', () async {
    final settings = await _settings();
    final s = service(
      MockClient((req) async {
        if (req.url.path == '/v1/models') return http.Response('down', 503);
        return _harness(req);
      }),
    );
    final synced = await s.login(settings);
    expect(synced, isFalse);
    final cfg = settings.providerConfigs[x6ProviderKey]!;
    expect(cfg.apiKey, 'sk-device');
    expect(cfg.enabled, isTrue);
    expect(cfg.baseUrl, 'https://api.cn.example.invalid/v1');
    expect(X6Service.hasProvider(settings), isTrue);
    expect(s.account!.connected, isTrue);
  });

  test(
    'the loopback listener falls back to a free port when 3080 is taken',
    () async {
      HttpServer? blocker;
      try {
        blocker = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          x6OAuthPreferredPort,
        );
      } on SocketException {
        // Already taken by something else: the fallback is exercised anyway.
      }
      final cb = await x6OpenLoopbackCallback(
        Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: x6OAuthPreferredPort,
          path: x6OAuthCallbackPath,
        ),
        'state-1',
      );
      try {
        expect(cb.redirectUri.port, isNot(x6OAuthPreferredPort));
        expect(cb.redirectUri.port, greaterThan(0));
        expect(cb.redirectUri.path, x6OAuthCallbackPath);
      } finally {
        await cb.close();
        await blocker?.close(force: true);
      }
    },
  );

  test(
    'signing out while a model sync is loading discards its result',
    () async {
      final settings = await _settings();
      final store = await _signedIn(settings);
      final gate = Completer<void>();
      final s = service(
        MockClient((req) async {
          if (req.url.path == '/v1/models') {
            await gate.future;
            return _models;
          }
          return _harness(req);
        }),
        store: store,
      );
      await s.load();
      final sync = s.syncModels(settings);
      await pumpEventQueue();
      await s.logout(settings);
      gate.complete();
      await expectLater(
        sync,
        throwsA(
          isA<X6AuthException>().having((e) => e.code, 'code', 'x6.stale'),
        ),
      );
      final cfg = settings.providerConfigs[x6ProviderKey]!;
      expect(cfg.apiKey, isEmpty, reason: 'the old key is not written back');
      expect(cfg.enabled, isFalse);
      expect(cfg.models, isEmpty);
      expect(store.value!.connected, isFalse);
      expect(store.value!.modelsSyncedAt, isNull);
    },
  );

  test(
    'concurrent callers share one token refresh (with the locale)',
    () async {
      final settings = await _settings();
      final store = await _signedIn(
        settings,
        accessToken: 'old',
        accessExpiresAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      var refreshes = 0;
      final gate = Completer<void>();
      final s = service(
        MockClient((req) async {
          switch (req.url.path) {
            case '/harness/v1/auth/refresh':
              refreshes++;
              expect(req.headers['X-Locale'], 'zh-CN');
              expect(jsonDecode(req.body), {'refresh_token': 'R'});
              await gate.future;
              return _ok({
                'access_token': 'new',
                'refresh_token': 'R2',
                'expires_in': 900,
              });
            case '/harness/v1/wallet':
              expect(req.headers['Authorization'], 'Bearer new');
              return _ok({'name': 'me', 'available_balance': 3});
          }
          return http.Response('not found', 404);
        }),
        store: store,
      );
      await s.load();
      final a = s.wallet(locale: 'zh-Hans');
      final b = s.wallet(locale: 'zh-Hans');
      await pumpEventQueue();
      gate.complete();
      final results = await Future.wait([a, b]);
      expect(refreshes, 1);
      expect(results.map((w) => w.name), ['me', 'me']);
      expect(store.value!.refreshToken, 'R2');
      expect(store.value!.accessToken, 'new');
    },
  );

  test('a revoked session clears the local tokens and notifies', () async {
    final settings = await _settings();
    final store = await _signedIn(
      settings,
      accessToken: 'old',
      accessExpiresAt: DateTime.now().subtract(const Duration(minutes: 5)),
    );
    final s = service(
      MockClient((req) async {
        if (req.url.path == '/harness/v1/auth/refresh') {
          return _err('harness.session_revoked');
        }
        return http.Response('not found', 404);
      }),
      store: store,
    );
    await s.load();
    var notified = 0;
    s.addListener(() => notified++);
    await expectLater(
      s.wallet(),
      throwsA(
        isA<X6AuthException>().having(
          (e) => e.sessionRevoked,
          'sessionRevoked',
          isTrue,
        ),
      ),
    );
    expect(notified, greaterThan(0));
    expect(store.value!.accessToken, isEmpty);
    expect(store.value!.refreshToken, isEmpty);
    expect(
      settings.providerConfigs[x6ProviderKey]!.apiKey,
      'sk-device',
      reason: 'the data-plane key is not touched',
    );
  });

  test('a token without expiry is used until the wallet says unauthenticated, '
      'then refreshed once', () async {
    final settings = await _settings();
    final store = await _signedIn(settings, accessToken: 'old');
    final seen = <String>[];
    final s = service(
      MockClient((req) async {
        switch (req.url.path) {
          case '/harness/v1/auth/refresh':
            seen.add('refresh');
            return _ok({'access_token': 'new', 'refresh_token': 'R2'});
          case '/harness/v1/wallet':
            final auth = req.headers['Authorization']!;
            seen.add(auth);
            return auth == 'Bearer old'
                ? _err('common.unauthenticated')
                : _ok({'name': 'me'});
        }
        return http.Response('not found', 404);
      }),
      store: store,
    );
    await s.load();
    final w = await s.wallet();
    expect(w.name, 'me');
    expect(seen, ['Bearer old', 'refresh', 'Bearer new']);
    expect(store.value!.accessExpiresAt, isNull);
  });

  test('a refresh that lands after sign-out is not written back', () async {
    final settings = await _settings();
    final store = await _signedIn(
      settings,
      accessToken: 'old',
      accessExpiresAt: DateTime.now().subtract(const Duration(minutes: 5)),
    );
    final gate = Completer<void>();
    final s = service(
      MockClient((req) async {
        if (req.url.path == '/harness/v1/auth/refresh') {
          await gate.future;
          return _ok({'access_token': 'new', 'refresh_token': 'R2'});
        }
        return _ok({'name': 'me'});
      }),
      store: store,
    );
    await s.load();
    final w = s.wallet();
    await pumpEventQueue();
    await s.logout(settings);
    gate.complete();
    await expectLater(w, throwsA(isA<X6AuthException>()));
    expect(store.value!.connected, isFalse);
    expect(store.value!.refreshToken, isEmpty);
  });
}
