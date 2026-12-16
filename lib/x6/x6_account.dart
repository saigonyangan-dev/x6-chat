/// The signed-in X6 account (device identity + harness session).
///
/// Stored as one JSON value in the platform keystore (flutter_secure_storage,
/// already a Kelivo dependency). The data-plane API key itself is the X6
/// provider's `apiKey`, kept where Kelivo keeps every provider key.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class X6Account {
  const X6Account({
    required this.lineId,
    required this.deviceId,
    required this.deviceName,
    this.refreshToken = '',
    this.accessToken = '',
    this.accessExpiresAt,
    this.keyPrefix,
    this.apiKeyId,
    this.connectedAt,
    this.modelsSyncedAt,
  });

  final String lineId;
  final String deviceId;
  final String deviceName;
  final String refreshToken;
  final String accessToken;
  final DateTime? accessExpiresAt;
  final String? keyPrefix;
  final String? apiKeyId;
  final DateTime? connectedAt;
  final DateTime? modelsSyncedAt;

  /// Whether a device key was issued (signed in).
  bool get connected => connectedAt != null;

  bool accessUsable(DateTime now) =>
      accessToken.isNotEmpty &&
      (accessExpiresAt == null ||
          now.add(const Duration(minutes: 1)).isBefore(accessExpiresAt!));

  X6Account copyWith({
    String? lineId,
    String? deviceId,
    String? deviceName,
    String? refreshToken,
    String? accessToken,
    Object? accessExpiresAt = _keep,
    Object? keyPrefix = _keep,
    Object? apiKeyId = _keep,
    Object? connectedAt = _keep,
    Object? modelsSyncedAt = _keep,
  }) => X6Account(
    lineId: lineId ?? this.lineId,
    deviceId: deviceId ?? this.deviceId,
    deviceName: deviceName ?? this.deviceName,
    refreshToken: refreshToken ?? this.refreshToken,
    accessToken: accessToken ?? this.accessToken,
    accessExpiresAt: identical(accessExpiresAt, _keep)
        ? this.accessExpiresAt
        : accessExpiresAt as DateTime?,
    keyPrefix: identical(keyPrefix, _keep)
        ? this.keyPrefix
        : keyPrefix as String?,
    apiKeyId: identical(apiKeyId, _keep) ? this.apiKeyId : apiKeyId as String?,
    connectedAt: identical(connectedAt, _keep)
        ? this.connectedAt
        : connectedAt as DateTime?,
    modelsSyncedAt: identical(modelsSyncedAt, _keep)
        ? this.modelsSyncedAt
        : modelsSyncedAt as DateTime?,
  );

  /// Signed out: keeps the device identity (the server reuses it), drops the
  /// session.
  X6Account signedOut() =>
      X6Account(lineId: lineId, deviceId: deviceId, deviceName: deviceName);

  Map<String, Object?> toJson() => {
    'lineId': lineId,
    'deviceId': deviceId,
    'deviceName': deviceName,
    'refreshToken': refreshToken,
    'accessToken': accessToken,
    if (accessExpiresAt != null)
      'accessExpiresAt': accessExpiresAt!.toUtc().toIso8601String(),
    'keyPrefix': ?keyPrefix,
    'apiKeyId': ?apiKeyId,
    if (connectedAt != null)
      'connectedAt': connectedAt!.toUtc().toIso8601String(),
    if (modelsSyncedAt != null)
      'modelsSyncedAt': modelsSyncedAt!.toUtc().toIso8601String(),
  };

  static X6Account? fromJson(Object? json) {
    if (json is! Map) return null;
    String? s(String k) => json[k] is String ? json[k] as String : null;
    DateTime? t(String k) => DateTime.tryParse(s(k) ?? '');
    final deviceId = s('deviceId');
    if (deviceId == null || deviceId.isEmpty) return null;
    return X6Account(
      lineId: s('lineId') ?? 'cn',
      deviceId: deviceId,
      deviceName: s('deviceName') ?? 'X6 Chat',
      refreshToken: s('refreshToken') ?? '',
      accessToken: s('accessToken') ?? '',
      accessExpiresAt: t('accessExpiresAt'),
      keyPrefix: s('keyPrefix'),
      apiKeyId: s('apiKeyId'),
      connectedAt: t('connectedAt'),
      modelsSyncedAt: t('modelsSyncedAt'),
    );
  }
}

const Object _keep = Object();

/// Where the account JSON lives.
abstract interface class X6AccountStore {
  Future<X6Account?> read();
  Future<void> write(X6Account account);
}

/// Platform keystore (Android Keystore-backed encrypted preferences).
class X6SecureAccountStore implements X6AccountStore {
  const X6SecureAccountStore();

  static const _key = 'x6chat.account.v1';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<X6Account?> read() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return null;
      return X6Account.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(X6Account account) =>
      _storage.write(key: _key, value: jsonEncode(account.toJson()));
}

/// In-memory store (tests).
class X6MemoryAccountStore implements X6AccountStore {
  X6Account? value;

  @override
  Future<X6Account?> read() async => value;

  @override
  Future<void> write(X6Account account) async => value = account;
}
