// X6 Chat Android sign-in: the loopback code alone finishes the sign-in, and a
// phone without a Custom Tabs browser falls back to the system browser.
import 'dart:async';
import 'dart:io';

import 'package:Kelivo/core/services/auth/oauth_callback_io.dart';
import 'package:Kelivo/core/services/auth/oauth_callback_types.dart';
import 'package:flutter_test/flutter_test.dart';

class _Native implements OAuthCallback {
  @override
  final redirectUri = Uri.parse('ai.x6.chat://mcp-oauth-callback/authorize');
  late Future<Uri> Function(Uri) open;

  @override
  Future<Uri> authorize(Uri url, Duration timeout, OAuthUrlLauncher launch) =>
      open(url);

  @override
  Future<Uri> waitForCallback(Duration timeout) => throw UnimplementedError();

  @override
  Future<void> close() async {}
}

Future<HttpClientResponse> _hit(HttpClient client, Uri uri) async {
  final request = await client.getUrl(uri);
  request.followRedirects = false;
  return request.close();
}

void main() {
  late HttpClient client;
  setUp(() => client = HttpClient()..findProxy = (_) => 'DIRECT');
  tearDown(() => client.close(force: true));

  test('no Custom Tabs browser: opens the system browser and finishes on the '
      'loopback code', () async {
    final native = _Native()
      ..open = (_) async => throw const OAuthCallbackException(
        'No browser supporting Custom Tabs is available.',
      );
    final callback = await createMobileLoopbackOAuthCallbackForTesting(native);
    addTearDown(callback.close);
    var launched = 0;
    final result = await callback.authorize(
      Uri.parse('https://auth.example/authorize?state=s1'),
      const Duration(seconds: 5),
      (url) async {
        launched++;
        scheduleMicrotask(() async {
          final r = await _hit(
            client,
            callback.redirectUri.replace(query: 'code=c1&state=s1'),
          );
          expect(r.statusCode, HttpStatus.ok);
          final body = await r.transform(const SystemEncoding().decoder).join();
          expect(body, contains('ai.x6.chat://mcp-oauth-callback/authorize'));
          expect(body, isNot(contains('c1')));
        });
        return true;
      },
    );
    expect(launched, 1);
    expect(result.queryParameters['code'], 'c1');
  });

  test('custom scheme never fires: the loopback code still finishes', () async {
    final never = Completer<Uri>();
    final native = _Native()..open = (_) => never.future;
    final callback = await createMobileLoopbackOAuthCallbackForTesting(native);
    addTearDown(callback.close);
    final pending = callback.authorize(
      Uri.parse('https://auth.example/authorize?state=s2'),
      const Duration(seconds: 5),
      (_) async => true,
    );
    final r = await _hit(
      client,
      callback.redirectUri.replace(query: 'code=c2&state=s2'),
    );
    await r.drain<void>();
    final result = await pending.timeout(const Duration(seconds: 2));
    expect(result.queryParameters['code'], 'c2');
  });

  test('tab closed before approving: reported as cancelled', () async {
    final native = _Native()
      ..open = (_) async =>
          throw const OAuthCallbackException('closed', cancelled: true);
    final callback = await createMobileLoopbackOAuthCallbackForTesting(native);
    addTearDown(callback.close);
    await expectLater(
      callback.authorize(
        Uri.parse('https://auth.example/authorize?state=s3'),
        const Duration(seconds: 5),
        (_) async => true,
      ),
      throwsA(
        isA<OAuthCallbackException>().having(
          (e) => e.cancelled,
          'cancelled',
          true,
        ),
      ),
    );
  });

  test('OEM browser detached fast-bounce: keeps loopback alive without '
      'launching a second browser', () async {
    final native = _Native()
      ..open = (_) async => throw const OAuthCallbackException(
        'Authorization continued in an external browser window.',
        detached: true,
      );
    final callback = await createMobileLoopbackOAuthCallbackForTesting(native);
    addTearDown(callback.close);
    var fallbackLaunched = 0;
    final pending = callback.authorize(
      Uri.parse('https://auth.example/authorize?state=s4'),
      const Duration(seconds: 5),
      (_) async {
        fallbackLaunched++;
        return true;
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final r = await _hit(
      client,
      callback.redirectUri.replace(query: 'code=c4&state=s4'),
    );
    expect(r.statusCode, HttpStatus.ok);
    await r.drain<void>();
    final result = await pending.timeout(const Duration(seconds: 2));
    expect(fallbackLaunched, 0);
    expect(result.queryParameters['code'], 'c4');
  });
  test('loopback error callback shows cancelled copy, not success', () async {
    final never = Completer<Uri>();
    final native = _Native()..open = (_) => never.future;
    final callback = await createMobileLoopbackOAuthCallbackForTesting(native);
    addTearDown(callback.close);
    final pending = callback.authorize(
      Uri.parse('https://auth.example/authorize?state=s5'),
      const Duration(seconds: 5),
      (_) async => true,
    );
    final r = await _hit(
      client,
      callback.redirectUri.replace(query: 'error=access_denied&state=s5'),
    );
    expect(r.statusCode, HttpStatus.ok);
    final body = await r.transform(const SystemEncoding().decoder).join();
    expect(body, contains('授权未完成'));
    expect(body, isNot(contains('授权成功')));
    final result = await pending.timeout(const Duration(seconds: 2));
    expect(result.queryParameters['error'], 'access_denied');
  });

  test(
    'detached wait uses the remaining deadline, not a fresh timeout',
    () async {
      final native = _Native()
        ..open = (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          throw const OAuthCallbackException(
            'Authorization continued in an external browser window.',
            detached: true,
          );
        };
      final callback = await createMobileLoopbackOAuthCallbackForTesting(
        native,
      );
      addTearDown(callback.close);
      final sw = Stopwatch()..start();
      await expectLater(
        callback.authorize(
          Uri.parse('https://auth.example/authorize?state=s6'),
          const Duration(milliseconds: 900),
          (_) async => true,
        ),
        throwsA(isA<TimeoutException>()),
      );
      sw.stop();
      // A fresh full timeout after the 400ms detach would take ~1.3s.
      expect(sw.elapsedMilliseconds, lessThan(1250));
    },
  );
}
