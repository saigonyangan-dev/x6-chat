/// X6 Harness OAuth + device credential client: a Dart port of the X6 core
/// plugin's `harness-client` (`@x6_ai/dsh-plugin-x6-core` lib/index.js:
/// `buildAuthorizeUrl`, `exchangeToken`, `issueDeviceCredential`,
/// `refreshSession`, `fetchWallet`, `acquireDeviceSecret`, `listModels`).
///
/// Flow: open `GET {harness}/auth/authorize?redirect_uri&code_challenge(S256)
/// &state&device_name&locale` in the browser (no client_id) → the browser comes
/// back to the loopback `redirect_uri` with `code` + `state` →
/// `POST {harness}/auth/token {code, code_verifier, redirect_uri}` → access +
/// refresh token → `POST {harness}/devices/credential {device_id, device_name,
/// project_id:""}` (Bearer access) → `secret` is the data-plane API key.
/// Every harness response is an envelope `{code: "ok", data}`.
///
/// Nothing here logs a token or a key.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'x6_lines.dart';

/// Loopback callback path (same as the plugin's `OAUTH_CALLBACK_PATH`).
const x6OAuthCallbackPath = '/x6/oauth/callback';

/// Preferred loopback port (X6 Harness uses 3080); a random one when taken.
const x6OAuthPreferredPort = 3080;

/// The plugin's user-facing copy for harness error codes.
const _userMessages = {
  'harness.code_invalid': '授权码无效或已过期，请重新授权。',
  'harness.pkce_mismatch': '授权校验失败，请重新登录。',
  'harness.invalid_redirect_uri': '回跳地址无效。',
  'harness.authorize_request_expired': '授权请求已过期，请重新打开授权页。',
  'harness.session_revoked': '会话已失效，请重新登录。',
  'harness.invalid_input': '请求参数无效。',
  'tenant.no_project_available': '账号暂无可用项目，请前往控制台创建项目。',
  'common.too_many_requests': '请求过于频繁，请稍后重试。',
  'common.unauthenticated': '未授权，请重新登录。',
  'common.upstream_unavailable': '服务暂时不可用，请稍后重试。',
};

class X6AuthException implements Exception {
  const X6AuthException(this.message, {this.code, this.status});

  final String message;
  final String? code;
  final int? status;

  /// The refresh token is gone or revoked: sign in again.
  bool get sessionRevoked =>
      code == 'harness.session_revoked' ||
      code == 'wallet.session_revoked' ||
      code == 'common.unauthenticated';

  @override
  String toString() => message;
}

class X6Tokens {
  const X6Tokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
  });

  final String accessToken;
  final String refreshToken;

  /// Seconds; 0 when the server did not say.
  final int expiresIn;
}

class X6DeviceCredential {
  const X6DeviceCredential({
    required this.secret,
    this.apiKeyId,
    this.keyPrefix,
  });

  /// The data-plane API key; empty when the server withholds the plaintext
  /// (a key that already exists for this device id).
  final String secret;
  final String? apiKeyId;
  final String? keyPrefix;
}

class X6Wallet {
  const X6Wallet({
    this.name,
    this.availableBalance,
    this.currency,
    this.pointsRemaining,
    this.planName,
    this.subscriptionActive = false,
  });

  final String? name;
  final String? availableBalance;
  final String? currency;
  final String? pointsRemaining;
  final String? planName;
  final bool subscriptionActive;
}

String? _str(Object? v) => switch (v) {
  null => null,
  final String s => s.trim().isEmpty ? null : s.trim(),
  final num n => n.toString(),
  _ => v.toString(),
};

/// `zh*` → zh-CN, anything else → en-US (plugin `localeHeaders`).
String? x6NormalizeLocale(String? locale) => locale == null || locale.isEmpty
    ? null
    : (locale.startsWith('zh') ? 'zh-CN' : 'en-US');

/// The authorize URL the browser opens (plugin `buildAuthorizeUrl`).
Uri x6BuildAuthorizeUrl(
  X6Line line, {
  required String redirectUri,
  required String codeChallenge,
  required String state,
  String? deviceName,
  String? locale,
}) {
  final base = Uri.parse('${line.harnessBase}/auth/authorize');
  final loc = x6NormalizeLocale(locale);
  return base.replace(
    queryParameters: {
      'redirect_uri': redirectUri,
      'code_challenge': codeChallenge,
      'code_challenge_method': 'S256',
      'state': state,
      if (deviceName != null && deviceName.isNotEmpty)
        'device_name': deviceName,
      'locale': ?loc,
    },
  );
}

class X6AuthClient {
  X6AuthClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  /// Lives as long as the app (one [X6Service]).
  final http.Client _client;
  final Duration timeout;

  Map<String, String> _headers({String? locale, String? bearer}) {
    final loc = x6NormalizeLocale(locale);
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (loc != null) 'Accept-Language': loc,
      'X-Locale': ?loc,
      if (bearer != null) 'Authorization': 'Bearer $bearer',
    };
  }

  /// The envelope's `data`, or an [X6AuthException] with the user copy.
  Map<String, Object?> _envelope(http.Response response) {
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    if (body is! Map) {
      throw X6AuthException(
        'X6 返回了无法识别的响应（HTTP ${response.statusCode}）。',
        status: response.statusCode,
      );
    }
    final code = _str(body['code']);
    if (code != 'ok') {
      throw X6AuthException(
        _userMessages[code] ?? _str(body['message']) ?? '授权失败，请重试。',
        code: code,
        status: response.statusCode,
      );
    }
    final data = body['data'];
    return data is Map
        ? {for (final e in data.entries) '${e.key}': e.value}
        : {};
  }

  Future<Map<String, Object?>> _post(
    String url,
    Map<String, Object?> body, {
    String? locale,
    String? bearer,
  }) async {
    final response = await _client
        .post(
          Uri.parse(url),
          headers: _headers(locale: locale, bearer: bearer),
          body: jsonEncode(body),
        )
        .timeout(timeout);
    return _envelope(response);
  }

  X6Tokens _tokens(Map<String, Object?> data) {
    final access = _str(data['access_token']);
    if (access == null) {
      throw const X6AuthException('X6 未返回访问令牌，请重新登录。');
    }
    return X6Tokens(
      accessToken: access,
      refreshToken: _str(data['refresh_token']) ?? '',
      expiresIn: (data['expires_in'] is num)
          ? (data['expires_in']! as num).toInt()
          : 0,
    );
  }

  /// `POST /auth/token`.
  Future<X6Tokens> exchangeToken(
    X6Line line, {
    required String code,
    required String codeVerifier,
    required String redirectUri,
    String? locale,
  }) async => _tokens(
    await _post('${line.harnessBase}/auth/token', {
      'code': code,
      'code_verifier': codeVerifier,
      'redirect_uri': redirectUri,
    }, locale: locale),
  );

  /// `POST /auth/refresh` (the old refresh token is revoked).
  Future<X6Tokens> refresh(
    X6Line line,
    String refreshToken, {
    String? locale,
  }) async => _tokens(
    await _post('${line.harnessBase}/auth/refresh', {
      'refresh_token': refreshToken,
    }, locale: locale),
  );

  /// `POST /devices/credential`.
  Future<X6DeviceCredential> issueDeviceCredential(
    X6Line line,
    String accessToken, {
    required String deviceId,
    required String deviceName,
    String? locale,
  }) async {
    final data = await _post(
      '${line.harnessBase}/devices/credential',
      {'device_id': deviceId, 'device_name': deviceName, 'project_id': ''},
      locale: locale,
      bearer: accessToken,
    );
    return X6DeviceCredential(
      secret: _str(data['secret']) ?? '',
      apiKeyId: _str(data['api_key_id']),
      keyPrefix: _str(data['key_prefix']),
    );
  }

  /// Plugin `acquireDeviceSecret`: when the server withholds the plaintext for
  /// [deviceId], ask once more under a fresh id from [rotateDeviceId].
  /// Returns the credential and the device id it was issued for.
  Future<(X6DeviceCredential, String)> acquireDeviceSecret(
    X6Line line,
    String accessToken, {
    required String deviceId,
    required String deviceName,
    required String Function() rotateDeviceId,
    String? locale,
  }) async {
    var id = deviceId;
    var credential = await issueDeviceCredential(
      line,
      accessToken,
      deviceId: id,
      deviceName: deviceName,
      locale: locale,
    );
    if (credential.secret.isEmpty) {
      id = rotateDeviceId();
      credential = await issueDeviceCredential(
        line,
        accessToken,
        deviceId: id,
        deviceName: deviceName,
        locale: locale,
      );
    }
    if (credential.secret.isEmpty) {
      throw const X6AuthException('未能获取 API Key，请重新登录。');
    }
    return (credential, id);
  }

  /// `GET /wallet?device_id=…`.
  Future<X6Wallet> wallet(
    X6Line line,
    String accessToken, {
    required String deviceId,
    String? locale,
  }) async {
    final url = Uri.parse(
      '${line.harnessBase}/wallet',
    ).replace(queryParameters: {'device_id': deviceId});
    final response = await _client
        .get(
          url,
          headers: _headers(locale: locale, bearer: accessToken),
        )
        .timeout(timeout);
    final data = _envelope(response);
    return X6Wallet(
      name: _str(data['name']),
      availableBalance: _str(data['available_balance']),
      currency: _str(data['currency']),
      pointsRemaining: _str(data['points_remaining']),
      planName: _str(data['plan_name']),
      subscriptionActive: data['subscription_active'] == true,
    );
  }

  /// `GET {origin}/v1/models` with the device key: the raw `data` entries.
  /// Throws on 401/403 (bad key) and other failures.
  Future<List<Map<String, Object?>>> listModels(
    X6Line line,
    String apiKey,
  ) async {
    final response = await _client
        .get(
          Uri.parse('${line.dataPlaneBase}/models'),
          headers: {'Authorization': 'Bearer $apiKey'},
        )
        .timeout(timeout);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw X6AuthException(
        'API Key 无效或已过期，请重新登录 X6。',
        status: response.statusCode,
        code: 'common.unauthenticated',
      );
    }
    if (response.statusCode != 200) {
      throw X6AuthException(
        '无法获取模型列表（HTTP ${response.statusCode}）。',
        status: response.statusCode,
      );
    }
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    final data = body is Map ? body['data'] : null;
    return [
      if (data is List)
        for (final m in data)
          if (m is Map) {for (final e in m.entries) '${e.key}': e.value},
    ];
  }
}
