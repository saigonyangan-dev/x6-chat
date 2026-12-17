/// Settings → X6 account: status, sign out, refresh models / rules.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/providers/settings_provider.dart';
import '../shared/widgets/snackbar.dart';
import 'x6_auth.dart';
import 'x6_flags.dart';
import 'x6_lines.dart';
import 'x6_login_page.dart';
import 'x6_service.dart';
import 'x6_strings.dart';

class X6AccountPage extends StatefulWidget {
  const X6AccountPage({super.key});

  @override
  State<X6AccountPage> createState() => _X6AccountPageState();
}

class _X6AccountPageState extends State<X6AccountPage> {
  X6Wallet? _wallet;
  String? _walletError;
  bool _walletLoading = false;
  bool _rulesChecking = false;

  X6Service get _service => X6Service.instance;

  @override
  void initState() {
    super.initState();
    _service.load().then((_) {
      if (mounted) _loadWallet();
    });
  }

  Future<void> _loadWallet() async {
    if (!(_service.account?.connected ?? false)) return;
    setState(() {
      _walletLoading = true;
      _walletError = null;
    });
    try {
      final w = await _service.wallet(
        locale: Localizations.maybeLocaleOf(context)?.toLanguageTag(),
      );
      if (mounted) setState(() => _wallet = w);
    } catch (e) {
      if (mounted) {
        setState(
          () => _walletError = e is X6AuthException
              ? e.message
              : X6Strings.balanceUnavailable,
        );
      }
    } finally {
      if (mounted) setState(() => _walletLoading = false);
    }
  }

  Future<void> _syncModels() async {
    final settings = context.read<SettingsProvider>();
    try {
      final n = await _service.syncModels(settings);
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: X6Strings.modelsSynced(n),
        type: NotificationType.success,
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: x6LoginErrorText(e),
        type: NotificationType.error,
      );
    }
  }

  Future<void> _checkRules() async {
    final settings = context.read<SettingsProvider>();
    setState(() => _rulesChecking = true);
    try {
      final revision = await _service.refreshRules(settings);
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: revision == null
            ? X6Strings.rulesUpToDate
            : X6Strings.rulesUpdated(revision),
        type: NotificationType.success,
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: e is X6ConfigException
            ? e.message
            : X6Strings.rulesCheckFailed,
        type: NotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _rulesChecking = false);
    }
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(X6Strings.logoutConfirmTitle),
        content: const Text(X6Strings.logoutConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text(X6Strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(X6Strings.logout),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _service.logout(context.read<SettingsProvider>());
    if (!mounted) return;
    setState(() => _wallet = null);
    showAppSnackBar(
      context,
      message: X6Strings.loggedOut,
      type: NotificationType.info,
    );
  }

  Future<void> _login() async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const X6LoginPage()));
    if (mounted) _loadWallet();
  }

  String _date(DateTime? t) {
    if (t == null) return '—';
    final l = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final acct = _service.account;
        final connected = acct?.connected ?? false;
        // The X6 provider holding a key is what makes the app usable, so it
        // counts as signed in (and can sign out) even when the account record
        // is missing; a connected account without a key can sign out too.
        final hasKey = X6Service.hasProvider(settings);
        final signedIn = hasKey;
        final canLogout = hasKey || connected;
        final cfg = settings.providerConfigs[x6ProviderKey];
        final rules = _service.rules.current;
        Widget row(String label, String value) => ListTile(
          dense: true,
          title: Text(label),
          trailing: Text(
            value,
            style: TextStyle(color: cs.onSurface.withValues(alpha: 0.7)),
          ),
        );
        String balance() {
          if (_walletLoading) return X6Strings.loading;
          if (_walletError != null) return _walletError!;
          final w = _wallet;
          if (w == null) return '—';
          final parts = [
            if (w.availableBalance != null)
              '${w.availableBalance}${w.currency == null ? '' : ' ${w.currency}'}',
            if (w.subscriptionActive && w.pointsRemaining != null)
              X6Strings.points(w.pointsRemaining!),
          ];
          return parts.isEmpty ? '—' : parts.join(' · ');
        }

        return Scaffold(
          appBar: AppBar(title: const Text(X6Strings.accountTitle)),
          body: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              row(
                X6Strings.status,
                signedIn ? X6Strings.signedIn : X6Strings.signedOut,
              ),
              if (signedIn) ...[
                row(X6Strings.line, _service.line.label),
                if (_wallet?.name != null)
                  row(X6Strings.account, _wallet!.name!),
                if (_wallet?.planName != null)
                  row(X6Strings.plan, _wallet!.planName!),
                row(X6Strings.balance, balance()),
                row(
                  X6Strings.deviceKey,
                  acct?.keyPrefix == null
                      ? X6Strings.deviceKeyIssued
                      : '${acct!.keyPrefix}…',
                ),
                row(X6Strings.signedInAt, _date(acct?.connectedAt)),
                row(X6Strings.modelCount, '${cfg?.models.length ?? 0}'),
                row(X6Strings.modelsSyncedAt, _date(acct?.modelsSyncedAt)),
              ],
              row(
                X6Strings.rulesRevision,
                rules == null
                    ? X6Strings.rulesNotLoaded
                    : '${rules.revision}（${rules.source == 'bundled'
                          ? X6Strings.rulesBundled
                          : rules.source == 'cache'
                          ? X6Strings.rulesCached
                          : X6Strings.rulesOnline}）',
              ),
              const Divider(),
              if (_service.busy && _service.status != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Text(_service.status!),
                ),
              if (signedIn) ...[
                ListTile(
                  leading: const Icon(Icons.sync),
                  title: const Text(X6Strings.refreshModels),
                  subtitle: const Text(X6Strings.refreshModelsHint),
                  enabled: !_service.busy,
                  onTap: _syncModels,
                ),
                ListTile(
                  leading: const Icon(Icons.rule),
                  title: const Text(X6Strings.checkRules),
                  trailing: _rulesChecking
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  enabled: !_rulesChecking && !_service.busy,
                  onTap: _checkRules,
                ),
              ] else
                ListTile(
                  leading: const Icon(Icons.login),
                  title: const Text(X6Strings.loginButton),
                  enabled: !_service.busy,
                  onTap: _login,
                ),
              if (canLogout)
                ListTile(
                  leading: Icon(Icons.logout, color: cs.error),
                  title: Text(
                    X6Strings.logout,
                    style: TextStyle(color: cs.error),
                  ),
                  enabled: !_service.busy,
                  onTap: _logout,
                ),
            ],
          ),
        );
      },
    );
  }
}
