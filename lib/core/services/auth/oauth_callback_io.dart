import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'oauth_callback_types.dart';
import 'oauth_pkce.dart';
// X6 Chat: own callback scheme and callback-page copy.
import '../../../x6/x6_flags.dart';

const _mobileOAuthChannel = MethodChannel('app.oauth');

Future<OAuthCallback> openOAuthCallback(
  Uri authorizationServer, {
  Uri? loopbackRedirect,
  String? expectedState,
}) async {
  if (loopbackRedirect != null) {
    if (loopbackRedirect.scheme != 'http' ||
        !{'localhost', '127.0.0.1', '::1'}.contains(loopbackRedirect.host) ||
        loopbackRedirect.userInfo.isNotEmpty ||
        loopbackRedirect.hasQuery ||
        loopbackRedirect.hasFragment ||
        loopbackRedirect.port > 65535) {
      throw ArgumentError.value(loopbackRedirect, "loopbackRedirect");
    }
    final server = await HttpServer.bind(
      loopbackRedirect.host == '::1'
          ? InternetAddress.loopbackIPv6
          : InternetAddress.loopbackIPv4,
      loopbackRedirect.port,
    );
    return _IoOAuthCallback(
      server,
      redirectUri: loopbackRedirect.replace(port: server.port),
      expectedState: expectedState,
      mobileCallback: Platform.isAndroid
          ? _AndroidOAuthCallback(authorizationServer, completionOnly: true)
          : Platform.isIOS
          ? _IosOAuthCallback(authorizationServer)
          : null,
    );
  }
  if (Platform.isAndroid) {
    return _AndroidOAuthCallback(authorizationServer);
  }
  if (Platform.isIOS) {
    return _IosOAuthCallback(authorizationServer);
  }
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  return _IoOAuthCallback(server, expectedState: expectedState);
}

@visibleForTesting
OAuthCallback createAndroidOAuthCallbackForTesting(Uri authorizationServer) =>
    _AndroidOAuthCallback(authorizationServer);

@visibleForTesting
Future<OAuthCallback> createMobileLoopbackOAuthCallbackForTesting(
  OAuthCallback mobileCallback,
) async => _IoOAuthCallback(
  await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
  mobileCallback: mobileCallback,
);

final class _AndroidOAuthCallback implements OAuthCallback {
  _AndroidOAuthCallback(Uri authorizationServer, {this.completionOnly = false})
    : redirectUri = Uri(
        scheme: x6OAuthCallbackScheme,
        // A stable route can be listed in a Client ID Metadata Document.
        // Each attempt is bound to its own random OAuth state and session ID.
        host: 'mcp-oauth-callback',
        path: '/authorize',
      );

  @override
  final Uri redirectUri;
  final bool completionOnly;
  final String _sessionId = oauthRandomString(24);

  @override
  Future<Uri> authorize(
    Uri authorizationUrl,
    Duration timeout,
    OAuthUrlLauncher launchAuthorizationUrl,
  ) async {
    try {
      final value = await _mobileOAuthChannel
          .invokeMethod<String>('authenticate', {
            'url': authorizationUrl.toString(),
            'redirectUri': redirectUri.toString(),
            'completionOnly': completionOnly,
            'sessionId': _sessionId,
          })
          .timeout(timeout);
      if (value == null) {
        throw const OAuthCallbackException(
          'authorization session returned no callback URL',
        );
      }
      return Uri.parse(value);
    } on TimeoutException {
      await close();
      rethrow;
    } on PlatformException catch (error) {
      throw OAuthCallbackException(
        error.message ?? 'authorization session failed',
        cancelled: error.code == 'authorization_cancelled',
        detached: error.code == 'browser_detached',
      );
    }
  }

  @override
  Future<Uri> waitForCallback(Duration timeout) {
    throw UnsupportedError('Android OAuth callbacks are handled by the app');
  }

  @override
  Future<void> close() => _mobileOAuthChannel.invokeMethod<void>('cancel', {
    'sessionId': _sessionId,
  });
}

final class _IosOAuthCallback implements OAuthCallback {
  _IosOAuthCallback(Uri authorizationServer)
    : redirectUri = Uri(
        scheme: x6OAuthCallbackScheme,
        path: '/oauth/callback/authorize',
      );

  @override
  final Uri redirectUri;
  final String _sessionId = oauthRandomString(24);

  @override
  Future<Uri> authorize(
    Uri authorizationUrl,
    Duration timeout,
    OAuthUrlLauncher launchAuthorizationUrl,
  ) async {
    try {
      final value = await _mobileOAuthChannel
          .invokeMethod<String>('authenticate', {
            'url': authorizationUrl.toString(),
            'callbackScheme': redirectUri.scheme,
            'sessionId': _sessionId,
          })
          .timeout(timeout);
      if (value == null) {
        throw const OAuthCallbackException(
          'authorization session returned no callback URL',
        );
      }
      return Uri.parse(value);
    } on TimeoutException {
      await close();
      rethrow;
    } on PlatformException catch (error) {
      throw OAuthCallbackException(
        error.message ?? 'authorization session failed',
        cancelled: error.code == 'authorization_cancelled',
      );
    }
  }

  @override
  Future<Uri> waitForCallback(Duration timeout) {
    throw UnsupportedError('iOS OAuth callbacks are handled by the system');
  }

  @override
  Future<void> close() => _mobileOAuthChannel.invokeMethod<void>('cancel', {
    'sessionId': _sessionId,
  });
}

final class _IoOAuthCallback implements OAuthCallback {
  _IoOAuthCallback(
    HttpServer server, {
    Uri? redirectUri,
    String? expectedState,
    this.mobileCallback,
  }) : _server = server,
       _state = expectedState,
       _redirectUri =
           redirectUri ??
           Uri(
             scheme: 'http',
             host: InternetAddress.loopbackIPv4.address,
             port: server.port,
             path: '/callback',
           ) {
    _callback.future.ignore();
    _subscription = _server.listen(_handleRequest);
  }

  final HttpServer _server;
  final Uri _redirectUri;
  final OAuthCallback? mobileCallback;
  String? _state;
  final Completer<Uri> _callback = Completer<Uri>();
  late final StreamSubscription<HttpRequest> _subscription;
  bool _closed = false;

  @override
  Uri get redirectUri => _redirectUri;

  @override
  Future<Uri> authorize(
    Uri authorizationUrl,
    Duration timeout,
    OAuthUrlLauncher launchAuthorizationUrl,
  ) async {
    final states = authorizationUrl.queryParametersAll['state'];
    if (states == null ||
        states.length != 1 ||
        states.single.isEmpty ||
        (_state != null && _state != states.single)) {
      throw const OAuthCallbackException(
        'authorization state is required or mismatched',
      );
    }
    _state = states.single;
    final deadline = DateTime.now().add(timeout);
    if (mobileCallback case final mobile? when x6Build) {
      // X6 Chat: the code arrives on the loopback connection, so that alone
      // finishes the sign-in. The native callback only closes the browser and
      // brings the app back; some browsers never open the custom scheme, and
      // closing the tab by hand would otherwise cancel a sign-in that already
      // has its code (users stuck on "signing in").
      // The native window ends with the custom-scheme URI, a cancellation
      // (tab closed), or a failure to open at all (no Custom Tabs browser,
      // as on some vivo/iQOO phones).
      final native = mobile
          .authorize(authorizationUrl, timeout, launchAuthorizationUrl)
          .then<Object?>((uri) => uri, onError: (Object error) => error);
      final first = await Future.any<Object?>([
        waitForCallback(timeout),
        native,
      ]);
      if (_callback.isCompleted) return _callback.future;
      if (first is OAuthCallbackException && first.detached) {
        // Domestic OEM browser bounced the Custom Tab to its own singleTask
        // browser window. Keep the loopback server open until the user finishes
        // authorizing or explicitly cancels in the app, but do not restart the
        // original timeout.
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          throw TimeoutException('authorization timed out');
        }
        return waitForCallback(remaining);
      }
      if (first is OAuthCallbackException && !first.cancelled) {
        // Could not open the in-app browser window: fall back to the system
        // default browser and wait on the loopback alone. The user switches
        // back to the app by hand after approving.
        if (!await launchAuthorizationUrl(authorizationUrl)) {
          throw const OAuthCallbackException(
            'could not open the authorization URL',
          );
        }
        return waitForCallback(timeout);
      }
      // Closed before the loopback was reached; give a late request a moment.
      try {
        return await _callback.future.timeout(
          const Duration(milliseconds: 500),
        );
      } on TimeoutException {
        if (first is Object && first is! Uri) throw first;
        throw const OAuthCallbackException(
          'authorization cancelled',
          cancelled: true,
        );
      }
    }
    if (mobileCallback case final mobile?) {
      // The provider returns to its registered loopback URL. That local page
      // redirects to the native callback to dismiss the browser and resume us.
      final results = await Future.wait([
        waitForCallback(timeout),
        mobile.authorize(authorizationUrl, timeout, launchAuthorizationUrl),
      ], eagerError: true);
      final native = results[1];
      final expected = mobile.redirectUri;
      if (native.scheme != expected.scheme ||
          native.host != expected.host ||
          native.port != expected.port ||
          native.path != expected.path ||
          native.hasFragment ||
          native.queryParametersAll['state']?.length != 1 ||
          native.queryParameters['state'] != _state) {
        throw const OAuthCallbackException('authorization callback mismatch');
      }
      return results.first;
    }
    if (!await launchAuthorizationUrl(authorizationUrl)) {
      throw const OAuthCallbackException(
        'could not open the authorization URL',
      );
    }
    return waitForCallback(timeout);
  }

  @override
  Future<Uri> waitForCallback(Duration timeout) =>
      _callback.future.timeout(timeout);

  Future<void> _handleRequest(HttpRequest request) async {
    final callbackPath = redirectUri.path.isEmpty ? '/' : redirectUri.path;
    if (request.uri.path != callbackPath) {
      request.response
        ..statusCode = HttpStatus.notFound
        ..write('Not Found');
      await request.response.close();
      return;
    }

    // A fixed port may still receive redirects from a cancelled login. Check
    // the nonce before completing the listener, including before authorize().
    {
      final Map<String, List<String>> params;
      try {
        params = request.uri.queryParametersAll;
      } on FormatException {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }
      final codes = params['code'];
      final errors = params['error'];
      final validResult =
          (codes?.length == 1 && codes!.single.isNotEmpty && errors == null) ||
          (errors?.length == 1 && errors!.single.isNotEmpty && codes == null);
      if (_closed || _callback.isCompleted) {
        request.response.statusCode = HttpStatus.gone;
        await request.response.close();
        return;
      }
      if (request.method != 'GET' ||
          _state == null ||
          params['state']?.length != 1 ||
          params['state']?.single != _state ||
          (params['iss'] != null && params['iss']!.length != 1) ||
          !validResult) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }
    }

    if (mobileCallback case final mobile? when x6Build) {
      // X6 Chat: a page instead of a bare 302, so a browser that refuses an
      // automatic jump to the app still offers a tap-to-return button (a tap
      // is a user gesture every browser honours).
      final back = mobile.redirectUri
          .replace(queryParameters: {'state': _state!})
          .toString();
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
        ..headers.set('Referrer-Policy', 'no-referrer')
        ..write(
          _x6ReturnPage(
            back,
            failed: request.uri.queryParameters['error']?.isNotEmpty == true,
          ),
        );
      await request.response.flush();
      await request.response.close();
      if (!_callback.isCompleted) {
        _callback.complete(redirectUri.replace(query: request.uri.query));
      }
      return;
    }
    if (mobileCallback case final mobile?) {
      // Keep the authorization code on the loopback connection. The custom
      // URI only signals completion of this particular browser session.
      request.response
        ..statusCode = HttpStatus.found
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
        ..headers.set('Referrer-Policy', 'no-referrer')
        ..headers.set(
          HttpHeaders.locationHeader,
          mobile.redirectUri.replace(queryParameters: {'state': _state!}),
        );
      _callback.complete(redirectUri.replace(query: request.uri.query));
      await request.response.close();
      return;
    }

    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..write(_callbackPage());
    await request.response.close();
    if (!_callback.isCompleted) {
      _callback.complete(redirectUri.replace(query: request.uri.query));
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_callback.isCompleted) {
      _callback.completeError(
        const OAuthCallbackException(
          'authorization cancelled',
          cancelled: true,
        ),
      );
    }
    try {
      await mobileCallback?.close();
    } finally {
      await _subscription.cancel();
      await _server.close(force: true);
    }
  }
}

String _callbackPage() {
  final app = x6Branding ? x6AppName : 'Kelivo';
  return '''<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>$app</title></head>
<body><p>Authorization received. You may close this window and return to $app.</p>
</body></html>''';
}

String _x6ReturnPage(String back, {bool failed = false}) {
  final href = const HtmlEscape(HtmlEscapeMode.attribute).convert(back);
  final js = jsonEncode(back);
  final heading = failed
      ? '<p>授权未完成</p><p>已取消授权，请返回 $x6AppName。</p>'
      : '<p>授权成功，正在返回 $x6AppName…</p><p>Signed in. Returning to $x6AppName…</p>';
  return '''<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>$x6AppName</title>
<style>body{font-family:system-ui,sans-serif;text-align:center;padding:48px 24px;color:#222}a{display:inline-block;margin-top:20px;padding:12px 28px;border-radius:10px;background:#1a56db;color:#fff;text-decoration:none;font-size:17px}</style></head>
<body>$heading
<a href="$href">返回 $x6AppName / Back to $x6AppName</a>
<p style="margin-top:16px;font-size:13px;color:#666">如未自动跳转，请点击上方按钮或手动切回 $x6AppName。</p>
<script>try{location.replace($js);}catch(_){}</script>
</body></html>''';
}
