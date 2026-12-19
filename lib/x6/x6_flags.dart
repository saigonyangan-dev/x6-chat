/// X6 Chat build switches.
///
/// X6 Chat is Kelivo (AGPL-3.0, github.com/Chevey339/kelivo) with a single
/// X6 provider. Every change to an upstream file is guarded by one of these
/// compile-time constants so that `--dart-define=X6_BUILD=false` gives back
/// upstream behaviour (and upstream tests), and merging upstream stays cheap.
library;

/// Master switch. Defaults to on: this tree builds X6 Chat.
const bool x6Build = bool.fromEnvironment('X6_BUILD', defaultValue: true);

/// Product name shown in the app (launcher label is set in AndroidManifest).
const String x6AppName = 'X6 Chat';

/// Provider key of the single X6 provider. Kelivo already lists `x6.ai` as a
/// built-in preset (with its icon), so the X6 provider takes that slot.
const String x6ProviderKey = 'x6.ai';

/// Display name of the X6 provider.
const String x6ProviderName = 'X6';

/// Provider list shows only the X6 provider (other built-in presets hidden).
const bool x6HideOtherProviders = x6Build;

/// Hide "add provider" (which also holds ChatGPT/Grok/Kimi/Claude OAuth).
const bool x6HideAddProvider = x6Build;

/// Hide "import provider".
const bool x6HideImportProvider = x6Build;

/// Do not seed upstream default providers (KelivoIN, SiliconFlow, AIhubmix,
/// Sean AI) on first launch.
const bool x6SkipUpstreamSeedProviders = x6Build;

/// Show the "Sign in to X6" screen while there is no X6 provider with a key.
const bool x6LoginGate = x6Build;

/// Do not check Kelivo's GitHub releases for app updates (they would offer
/// to replace X6 Chat with Kelivo).
const bool x6DisableUpstreamUpdates = x6Build;

/// App name / about page branding.
const bool x6Branding = x6Build;

/// Hide upstream Kelivo's sponsor / donation entries (settings row, settings
/// search, desktop about pane, provider sponsor cards).
const bool x6HideSponsor = x6Build;

/// Drop upstream's phone control (an Android accessibility service). Google
/// Play Protect blocks sideloaded APKs that declare BIND_ACCESSIBILITY_SERVICE
/// in several regions, so the X6 build removes the service from its manifest
/// (android/app/src/x6/AndroidManifest.xml) and hides the tool and settings.
const bool x6DisablePhoneControl = x6Build;

/// Settings page shows the X6 account entry.
const bool x6AccountSettings = x6Build;

/// Custom URI scheme the native OAuth completion callback uses. X6 Chat must
/// not claim Kelivo's `psyche.kelivo://` (both can be installed); matches the
/// Android manifest placeholder / BuildConfig field in app/build.gradle.kts.
const String x6OAuthCallbackScheme = x6Build ? 'ai.x6.chat' : 'psyche.kelivo';
