/// X6 sign-in, model sync and rules for X6 Chat (one instance per app).
library;

import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../core/providers/settings_provider.dart';
import '../core/services/auth/oauth_callback.dart';
import '../core/services/auth/oauth_pkce.dart';
import 'x6_account.dart';
import 'x6_auth.dart';
import 'x6_flags.dart';
import 'x6_lines.dart';
import 'x6_rules.dart';
import 'x6_setup.dart';
import 'x6_strings.dart';

/// Opens the loopback callback ([x6OAuthPreferredPort] when free, else a
/// random port) for one sign-in attempt.
typedef X6CallbackOpener =
    Future<OAuthCallback> Function(Uri redirect, String state);

/// The default [X6CallbackOpener]: the loopback listener on [redirect]'s port,
/// or on a random free port when that one is taken.
Future<OAuthCallback> x6OpenLoopbackCallback(
  Uri redirect,
  String state, {
  X6Line line = x6LineCn,
}) async {
  final authority = Uri.parse(line.harnessBase);
  try {
    return await openOAuthCallback(
      authority,
      loopbackRedirect: redirect,
      expectedState: state,
    );
  } on SocketException {
    return openOAuthCallback(
      authority,
      loopbackRedirect: redirect.replace(port: 0),
      expectedState: state,
    );
  }
}

class X6Service extends ChangeNotifier {
  X6Service({
    X6AccountStore? store,
    X6AuthClient? client,
    X6RulesStore? rules,
    X6CallbackOpener? openCallback,
  }) : _store = store ?? const X6SecureAccountStore(),
       _client = client ?? X6AuthClient(),
       rules = rules ?? X6RulesStore(),
       _openCallback = openCallback;

  static final X6Service instance = X6Service();

  final X6AccountStore _store;
  final X6AuthClient _client;
  final X6RulesStore rules;
  final X6CallbackOpener? _openCallback;

  X6Account? _account;
  X6Account? get account => _account;
  bool _loaded = false;
  bool get loaded => _loaded;
  Future<void>? _loading;

  bool _busy = false;
  bool get busy => _busy;
  String? _status;

  /// What the running operation is doing (for the UI).
  String? get status => _status;

  static const _oauthChannel = MethodChannel('app.oauth');

  /// Android: whether a Custom Tabs browser exists for in-app sign-in. Some
  /// phones' default browsers (vivo/iQOO) have none; sign-in then goes
  /// through a browser the user picks.
  static Future<bool> hasInAppBrowser() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await _oauthChannel.invokeMethod<bool>('hasInAppBrowser') ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> _startAndroidKeepAlive() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _oauthChannel.invokeMethod<bool>('startKeepAlive');
    } catch (_) {
      // Best effort: never block login if foreground service is unavailable.
    }
  }

  static Future<void> _stopAndroidKeepAlive() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _oauthChannel.invokeMethod<void>('stopKeepAlive');
    } catch (_) {}
  }

  /// Opens the authorization page outside the app. Only reached when the
  /// in-app browser could not open (or on desktop). Android shows a browser
  /// chooser so the user can pick one that works.
  Future<bool> _fallbackLauncher(Uri uri) async {
    if (!kIsWeb && Platform.isAndroid) {
      _setBusy(true, X6Strings.statusBrowserFallback);
      try {
        final opened = await _oauthChannel.invokeMethod<bool>(
          'openInBrowserChooser',
          {'url': uri.toString(), 'title': X6Strings.browserChooserTitle},
        );
        if (opened == true) return true;
      } catch (_) {}
    }
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  OAuthCallback? _pendingCallback;
  bool _cancelRequested = false;
  bool _skipped = false;

  /// Bumped on every sign-in and sign-out; work started under an older value
  /// (a model sync, a token refresh) must not write its result back.
  int _epoch = 0;

  /// The token refresh in flight, shared by concurrent callers.
  Future<String>? _refreshing;

  /// The user chose "not now" on the sign-in screen (this run only).
  bool get skipped => _skipped;
  void skip() {
    _skipped = true;
    notifyListeners();
  }

  X6Line get line => x6LineById(_account?.lineId);

  /// Loads the stored account and the offline rules (once).
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    _account = await _store.read();
    try {
      await rules.loadOffline();
    } catch (_) {
      // No rules: models fall back to the vendor guess.
    }
    _loaded = true;
    notifyListeners();
  }

  /// Whether the X6 provider exists with a key.
  static bool hasProvider(SettingsProvider settings) {
    final cfg = settings.providerConfigs[x6ProviderKey];
    return cfg != null && cfg.apiKey.trim().isNotEmpty;
  }

  void _setBusy(bool busy, [String? status]) {
    _busy = busy;
    _status = status;
    notifyListeners();
  }

  Future<String> _deviceName() async {
    try {
      if (Platform.isAndroid) {
        final info = await DeviceInfoPlugin().androidInfo;
        final model = info.model.trim();
        if (model.isNotEmpty) return 'X6 Chat · $model';
      }
    } catch (_) {
      // Fall through to the plain name.
    }
    return 'X6 Chat · ${Platform.operatingSystem}';
  }

  /// Cancels a running sign-in: closes the browser wait, or, when the
  /// loopback listener is not open yet, makes the sign-in stop as soon as it
  /// is.
  Future<void> cancelLogin() async {
    final cb = _pendingCallback;
    _pendingCallback = null;
    if (cb == null) {
      if (_busy) _cancelRequested = true;
      return;
    }
    await cb.close();
  }

  /// Signs in on [selected], issues the device key, stores it on the X6
  /// provider, then syncs the models. Returns whether the model sync worked:
  /// a failed sync does not fail the sign-in (the key is already in place and
  /// the account page can refresh the models). Throws [X6AuthException]
  /// (`x6.busy` while another sign-in or sync runs) /
  /// [OAuthCallbackException] / [TimeoutException] when the sign-in fails.
  Future<bool> login(
    SettingsProvider settings, {
    X6Line selected = x6LineCn,
    String? locale,
    OAuthUrlLauncher? launcher,
    Duration timeout = const Duration(minutes: 10),
  }) async {
    // Checked and taken before any await, so two taps cannot both start.
    if (_busy) {
      throw const X6AuthException(X6Strings.busyLogin, code: 'x6.busy');
    }
    _setBusy(true, X6Strings.statusOpening);
    _cancelRequested = false;
    OAuthCallback? callback;
    try {
      await load();
      final verifier = oauthRandomString(32);
      final state = oauthRandomString(24);
      final loopbackUri = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: x6OAuthPreferredPort,
        path: x6OAuthCallbackPath,
      );
      callback = _openCallback != null
          ? await _openCallback(loopbackUri, state)
          : await x6OpenLoopbackCallback(loopbackUri, state, line: selected);
      await _startAndroidKeepAlive();
      if (_cancelRequested) {
        throw const OAuthCallbackException(
          'authorization cancelled',
          cancelled: true,
        );
      }
      _pendingCallback = callback;
      final redirect = callback.redirectUri.toString();
      var account =
          _account ??
          X6Account(
            lineId: selected.id,
            deviceId: const Uuid().v4(),
            deviceName: await _deviceName(),
          );
      account = account.copyWith(lineId: selected.id);
      final url = x6BuildAuthorizeUrl(
        selected,
        redirectUri: redirect,
        codeChallenge: oauthPkceChallenge(verifier),
        state: state,
        deviceName: account.deviceName,
        locale: locale,
      );
      _setBusy(true, X6Strings.statusBrowser(selected.label));
      final received = await callback.authorize(
        url,
        timeout,
        launcher ?? _fallbackLauncher,
      );
      if (received.queryParameters['state'] != state) {
        throw const X6AuthException(X6Strings.stateMismatch);
      }
      final error = received.queryParameters['error'];
      if (error != null && error.isNotEmpty) {
        throw X6AuthException(
          received.queryParameters['error_description'] ??
              X6Strings.authDenied(error),
          code: error,
        );
      }
      final code = received.queryParameters['code'];
      if (code == null || code.isEmpty) {
        throw const X6AuthException(X6Strings.noCode);
      }
      _setBusy(true, X6Strings.statusToken);
      final tokens = await _client.exchangeToken(
        selected,
        code: code,
        codeVerifier: verifier,
        redirectUri: redirect,
        locale: locale,
      );
      _setBusy(true, X6Strings.statusDeviceKey);
      final (credential, deviceId) = await _client.acquireDeviceSecret(
        selected,
        tokens.accessToken,
        deviceId: account.deviceId,
        deviceName: account.deviceName,
        rotateDeviceId: () => const Uuid().v4(),
        locale: locale,
      );
      final now = DateTime.now();
      account = account.copyWith(
        deviceId: deviceId,
        accessToken: tokens.accessToken,
        refreshToken: tokens.refreshToken,
        accessExpiresAt: tokens.expiresIn > 0
            ? now.add(Duration(seconds: tokens.expiresIn))
            : null,
        keyPrefix: credential.keyPrefix,
        apiKeyId: credential.apiKeyId,
        connectedAt: now,
      );
      // A new session: anything still running for the old one is dropped.
      _epoch++;
      _account = account;
      await _store.write(account);
      // The key goes onto the X6 provider first, so the sign-in holds even
      // when the model sync below fails.
      await settings.setProviderConfig(
        x6ProviderKey,
        x6ProviderWithKey(
          line: selected,
          apiKey: credential.secret,
          existing: settings.providerConfigs[x6ProviderKey],
        ),
      );
      _skipped = false;
      _setBusy(true, X6Strings.statusSyncing);
      try {
        await _syncModels(settings);
        return true;
      } catch (_) {
        return false;
      }
    } finally {
      _pendingCallback = null;
      _cancelRequested = false;
      await callback?.close();
      await _stopAndroidKeepAlive();
      _setBusy(false);
    }
  }

  /// Fetches `/v1/models` with the stored key and rewrites the X6 provider
  /// with the rules in use. Returns the model count. While a sign-in or
  /// another sync runs it does nothing and returns the current count.
  Future<int> syncModels(SettingsProvider settings) async {
    if (_busy) {
      return settings.providerConfigs[x6ProviderKey]?.models.length ?? 0;
    }
    _setBusy(true, X6Strings.statusSyncing);
    try {
      return await _syncModels(settings);
    } finally {
      _setBusy(false);
    }
  }

  Future<int> _syncModels(SettingsProvider settings) async {
    final epoch = _epoch;
    final key = (settings.providerConfigs[x6ProviderKey]?.apiKey ?? '').trim();
    if (key.isEmpty) {
      throw const X6AuthException(X6Strings.notSignedIn);
    }
    final catalog = await _client.listModels(line, key);
    // Signed out (or in again) while the catalog was loading: the result
    // belongs to a session that no longer exists.
    if (epoch != _epoch) {
      throw const X6AuthException(X6Strings.syncAbandoned, code: 'x6.stale');
    }
    if (catalog.isEmpty) {
      throw const X6AuthException(X6Strings.emptyCatalog);
    }
    final cfg = x6BuildProviderConfig(
      line: line,
      apiKey: key,
      catalog: catalog,
      rules: rules.current,
      existing: settings.providerConfigs[x6ProviderKey],
    );
    await settings.setProviderConfig(x6ProviderKey, cfg);
    final current = settings.currentModelProvider;
    final currentId = settings.currentModelId;
    final stillValid =
        current == x6ProviderKey &&
        currentId != null &&
        cfg.isModelEnabled(currentId);
    if (!stillValid) {
      final pick = x6PickDefaultModel(cfg.enabledModels.toList());
      if (pick != null) await settings.setCurrentModel(x6ProviderKey, pick);
    }
    final acct = _account;
    if (acct != null && epoch == _epoch) {
      _account = acct.copyWith(modelsSyncedAt: DateTime.now());
      await _store.write(_account!);
    }
    notifyListeners();
    return cfg.models.length;
  }

  /// Checks for a newer signed rule set; when one is taken and the user is
  /// signed in, re-applies it to the models (through [syncModels], so it
  /// waits its turn behind a running sign-in or sync: the new rules then
  /// apply on the next sync). Returns the new revision or null.
  Future<String?> refreshRules(SettingsProvider settings) async {
    final doc = await rules.refresh();
    notifyListeners();
    if (doc == null) return null;
    if (hasProvider(settings)) {
      try {
        await syncModels(settings);
      } catch (_) {
        // The new rules apply on the next sync.
      }
    }
    return doc.revision;
  }

  /// Startup work after sign-in: newer rules, and a daily model sync.
  Future<void> backgroundRefresh(SettingsProvider settings) async {
    await load();
    if (!hasProvider(settings)) return;
    String? revision;
    try {
      revision = await refreshRules(settings);
    } catch (_) {}
    final synced = _account?.modelsSyncedAt;
    if (revision == null &&
        (synced == null ||
            DateTime.now().difference(synced) > const Duration(hours: 24))) {
      try {
        await syncModels(settings);
      } catch (_) {
        // Keep the models from the last sync.
      }
    }
  }

  /// A usable harness access token. Refreshes (and rotates) it when it is
  /// known to be expiring, or when [force] (the server said it is no longer
  /// valid). A token without an expiry is used until the server rejects it.
  /// Concurrent callers share one refresh.
  Future<String> _accessToken({bool force = false, String? locale}) async {
    final acct = _account;
    if (acct == null || !acct.connected) {
      throw const X6AuthException(X6Strings.notSignedIn);
    }
    if (!force && acct.accessUsable(DateTime.now())) return acct.accessToken;
    final running = _refreshing;
    if (running != null) return running;
    final refresh = _refresh(acct, locale);
    _refreshing = refresh;
    try {
      return await refresh;
    } finally {
      if (identical(_refreshing, refresh)) _refreshing = null;
    }
  }

  Future<String> _refresh(X6Account acct, String? locale) async {
    if (acct.refreshToken.isEmpty) {
      await _dropSession();
      throw const X6AuthException(
        X6Strings.sessionExpired,
        code: 'harness.session_revoked',
      );
    }
    final epoch = _epoch;
    final X6Tokens tokens;
    try {
      tokens = await _client.refresh(line, acct.refreshToken, locale: locale);
    } on X6AuthException catch (e) {
      if (e.sessionRevoked && epoch == _epoch) await _dropSession();
      rethrow;
    }
    final current = _account;
    if (epoch != _epoch || current == null || !current.connected) {
      throw const X6AuthException(X6Strings.notSignedIn);
    }
    final next = current.copyWith(
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken.isEmpty
          ? current.refreshToken
          : tokens.refreshToken,
      accessExpiresAt: tokens.expiresIn > 0
          ? DateTime.now().add(Duration(seconds: tokens.expiresIn))
          : null,
    );
    _account = next;
    await _store.write(next);
    return next.accessToken;
  }

  /// The harness session is gone: forget its tokens (the device key on the
  /// X6 provider keeps working for chat until it is revoked server-side).
  Future<void> _dropSession() async {
    final acct = _account;
    if (acct == null) return;
    _account = acct.copyWith(
      accessToken: '',
      refreshToken: '',
      accessExpiresAt: null,
    );
    await _store.write(_account!);
    notifyListeners();
  }

  /// Account balance / plan (needs the harness session). When the server says
  /// the access token is no longer valid, refreshes it once and retries.
  Future<X6Wallet> wallet({String? locale}) async {
    final deviceId = _account?.deviceId;
    if (deviceId == null || deviceId.isEmpty) {
      throw const X6AuthException(X6Strings.notSignedIn);
    }
    Future<X6Wallet> call(String token) => _client.wallet(
      line,
      token,
      deviceId: deviceId,
      locale: locale,
    );
    final token = await _accessToken(locale: locale);
    try {
      return await call(token);
    } on X6AuthException catch (e) {
      if (e.code != 'common.unauthenticated' && e.status != 401) rethrow;
      return call(await _accessToken(force: true, locale: locale));
    }
  }

  /// Signs out: drops the session and the key; the X6 provider stays (with
  /// its models) but is disabled until the next sign-in. A model sync or a
  /// token refresh still running for this session is discarded.
  ///
  /// The harness API has no endpoint to revoke a device credential (the X6
  /// core plugin's harness-client only has authorize / token / refresh /
  /// devices/credential / wallet), so the key is only forgotten locally.
  Future<void> logout(SettingsProvider settings) async {
    _epoch++;
    _refreshing = null;
    await cancelLogin();
    final acct = _account;
    if (acct != null) {
      _account = acct.signedOut();
      await _store.write(_account!);
    }
    final cfg = settings.providerConfigs[x6ProviderKey];
    if (cfg != null) {
      await settings.setProviderConfig(
        x6ProviderKey,
        cfg.copyWith(
          apiKey: '',
          apiKeys: const [],
          multiKeyEnabled: false,
          enabled: false,
        ),
      );
    }
    if (settings.currentModelProvider == x6ProviderKey) {
      await settings.resetCurrentModel();
    }
    _skipped = false;
    notifyListeners();
  }
}
