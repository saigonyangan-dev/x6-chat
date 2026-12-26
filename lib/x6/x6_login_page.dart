/// "Sign in to X6" screen: first launch, or while there is no X6 provider.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../core/providers/settings_provider.dart';
import '../core/services/auth/oauth_callback.dart';
import '../shared/widgets/snackbar.dart';
import 'x6_auth.dart';
import 'x6_lines.dart';
import 'x6_service.dart';
import 'x6_strings.dart';

/// User-facing text for a sign-in failure (never contains a token).
/// Includes a short secret-free diagnostic tag for network/platform failures so
/// support can pinpoint which stage failed from a screenshot.
String x6LoginErrorText(Object error) => switch (error) {
  X6AuthException e => e.message,
  X6ConfigException e => e.message,
  OAuthCallbackException e when e.cancelled => X6Strings.loginCancelled,
  OAuthCallbackException _ => X6Strings.browserIncomplete,
  TimeoutException _ => X6Strings.loginTimeout,
  HandshakeException _ => '${X6Strings.loginFailed} [TLS]',
  SocketException _ => '${X6Strings.loginFailed} [NET]',
  HttpException _ => '${X6Strings.loginFailed} [HTTP]',
  http.ClientException _ => '${X6Strings.loginFailed} [CLIENT]',
  PlatformException e =>
    '${X6Strings.loginFailed} [OS:${e.code.isEmpty ? 'unknown' : e.code}]',
  _ => '${X6Strings.loginFailed} [ERR]',
};

class X6LoginPage extends StatefulWidget {
  const X6LoginPage({super.key, this.onDone, this.onSkip, this.service});

  /// Called after a successful sign-in (the gate swaps to the app; a pushed
  /// page pops itself when null).
  final VoidCallback? onDone;

  /// Shown as "not now" when set.
  final VoidCallback? onSkip;
  final X6Service? service;

  @override
  State<X6LoginPage> createState() => _X6LoginPageState();
}

class _X6LoginPageState extends State<X6LoginPage> {
  X6Line _line = x6LineCn;
  String? _error;
  bool _inAppBrowser = true;

  X6Service get _service => widget.service ?? X6Service.instance;

  @override
  void initState() {
    super.initState();
    final acct = _service.account;
    if (acct != null) _line = x6LineById(acct.lineId);
    X6Service.hasInAppBrowser().then((ok) {
      if (mounted && !ok) setState(() => _inAppBrowser = false);
    });
  }

  Future<void> _login() async {
    setState(() => _error = null);
    final settings = context.read<SettingsProvider>();
    final locale = Localizations.maybeLocaleOf(context)?.toLanguageTag();
    try {
      final modelsSynced = await _service.login(
        settings,
        selected: _line,
        locale: locale,
      );
      if (!mounted) return;
      if (!modelsSynced) {
        showAppSnackBar(
          context,
          message: X6Strings.syncFailedAfterLogin,
          type: NotificationType.warning,
        );
      }
      if (widget.onDone != null) {
        widget.onDone!();
      } else {
        Navigator.of(context).maybePop(true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = x6LoginErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final busy = _service.busy;
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.asset(
                          'assets/icons/x6-ai.png',
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        X6Strings.welcome,
                        style: Theme.of(context).textTheme.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        X6Strings.loginIntro,
                        style: TextStyle(
                          color: cs.onSurface.withValues(alpha: 0.7),
                          height: 1.4,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      SegmentedButton<String>(
                        segments: [
                          for (final l in x6Lines)
                            ButtonSegment(
                              value: l.id,
                              label: Text(X6Strings.lineLabel(l.label)),
                            ),
                        ],
                        selected: {_line.id},
                        onSelectionChanged: busy
                            ? null
                            : (s) =>
                                  setState(() => _line = x6LineById(s.first)),
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const ValueKey('x6-login-button'),
                          onPressed: busy ? null : _login,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: busy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text(X6Strings.loginButton),
                          ),
                        ),
                      ),
                      if (!_inAppBrowser && !busy) ...[
                        const SizedBox(height: 12),
                        Text(
                          X6Strings.noInAppBrowserTip,
                          key: const ValueKey('x6-no-inapp-browser-tip'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: cs.onSurface.withValues(alpha: 0.7),
                            height: 1.4,
                          ),
                        ),
                      ],
                      if (busy && _service.status != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          _service.status!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: cs.onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                        TextButton(
                          onPressed: _service.cancelLogin,
                          child: const Text(X6Strings.cancel),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.error),
                        ),
                      ],
                      if (widget.onSkip != null && !busy) ...[
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: widget.onSkip,
                          child: const Text(X6Strings.notNow),
                        ),
                      ],
                      const SizedBox(height: 24),
                      Text(
                        X6Strings.basedOnKelivo,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Shows the app once there is an X6 provider (or the user skipped), the
/// sign-in screen otherwise.
class X6LoginGate extends StatefulWidget {
  const X6LoginGate({super.key, required this.child});

  final Widget child;

  @override
  State<X6LoginGate> createState() => _X6LoginGateState();
}

class _X6LoginGateState extends State<X6LoginGate> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final settings = context.read<SettingsProvider>();
    unawaited(() async {
      await settings.loaded;
      await X6Service.instance.load();
      unawaited(X6Service.instance.backgroundRefresh(settings));
    }());
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    return ListenableBuilder(
      listenable: X6Service.instance,
      builder: (context, _) {
        final service = X6Service.instance;
        if (service.skipped || X6Service.hasProvider(settings)) {
          return widget.child;
        }
        if (!service.loaded) {
          return const Scaffold(body: SizedBox.shrink());
        }
        return X6LoginPage(onDone: () => setState(() {}), onSkip: service.skip);
      },
    );
  }
}
