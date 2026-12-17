/// Per-model wire protocol for the single X6 provider.
///
/// Kelivo's `ProviderConfig` has one `providerType` + `useResponseApi` per
/// provider; `ProviderConfig.forModelProtocol(modelId)` (called before every
/// request is assembled) asks [x6ForModelProtocol] for the X6 provider, which
/// returns the config for the protocol the rules placed that model on. The
/// base URL is the same `{origin}/v1` for all three protocols: Kelivo's Claude
/// client appends `/messages` itself (unlike the Anthropic SDK, which appends
/// `/v1/messages`).
library;

import '../core/providers/settings_provider.dart';
import 'x6_flags.dart';
import 'x6_rules_apply.dart';

/// True for the X6 provider's config (X6 builds only: with X6_BUILD=false an
/// `x6.ai` provider is Kelivo's ordinary preset).
bool x6IsProvider(ProviderConfig c) => x6Build && c.id == x6ProviderKey;

/// [c] as X6 Chat allows it to be stored under [key]: every provider other
/// than X6 is disabled when [x6HideOtherProviders]; [c] itself otherwise.
ProviderConfig x6RestrictProviderConfig(String key, ProviderConfig c) =>
    x6HideOtherProviders && key != x6ProviderKey && c.enabled
    ? c.copyWith(enabled: false)
    : c;

/// Whether the provider [key] is visible in X6 Chat (lists, model pickers).
bool x6ProviderVisible(String key) =>
    !x6HideOtherProviders || key == x6ProviderKey;

/// The protocol [modelId] is sent on by the X6 provider: the one the rules
/// recorded, else (a model added by hand or picked from "fetch models", which
/// has no recorded protocol) the vendor guess on its upstream id
/// (`apiModelId` override) or its own id — Claude → Messages, GPT/o-series →
/// Responses, Gemini → Responses (Gemini native only when a rule lists
/// `gemini` first), others → Chat Completions. Null for any other provider.
X6Protocol? x6ModelProtocol(ProviderConfig c, String modelId) {
  if (!x6IsProvider(c)) return null;
  final raw = c.modelOverrides[modelId];
  if (raw is Map) {
    final recorded = x6ProtocolByName(raw[x6ProtocolOverrideKey]);
    if (recorded != null) return recorded;
    final upstream = raw['apiModelId'] ?? raw['api_model_id'];
    if (upstream is String && upstream.trim().isNotEmpty) {
      return x6ProtocolForModelId(upstream);
    }
  }
  return x6ProtocolForModelId(modelId);
}

/// Gemini native base for the X6 data plane: `{origin}/v1` → `{origin}/v1beta`
/// (Kelivo's Gemini client appends `/models/{id}:…`).
String x6GeminiBaseUrl(String baseUrl) {
  var b = baseUrl.trim();
  while (b.endsWith('/')) {
    b = b.substring(0, b.length - 1);
  }
  if (b.endsWith('/v1beta')) return b;
  if (b.endsWith('/v1')) return '${b}beta';
  return '$b/v1beta';
}

/// [c] switched to [protocol] (unchanged when it already speaks it).
ProviderConfig x6ConfigForProtocol(ProviderConfig c, X6Protocol protocol) {
  switch (protocol) {
    case X6Protocol.messages:
      return c.providerType == ProviderKind.claude
          ? c
          : c.copyWith(providerType: ProviderKind.claude);
    case X6Protocol.responses:
      return c.providerType == ProviderKind.openai && c.useResponseApi == true
          ? c
          : c.copyWith(providerType: ProviderKind.openai, useResponseApi: true);
    case X6Protocol.gemini:
      final base = x6GeminiBaseUrl(c.baseUrl);
      return c.providerType == ProviderKind.google &&
              c.vertexAI != true &&
              c.baseUrl == base
          ? c
          : c.copyWith(
              providerType: ProviderKind.google,
              vertexAI: false,
              baseUrl: base,
            );
    case X6Protocol.chat:
      return c.providerType == ProviderKind.openai &&
              c.useResponseApi != true &&
              (c.chatPath ?? '/chat/completions') == '/chat/completions'
          ? c
          : c.copyWith(
              providerType: ProviderKind.openai,
              useResponseApi: false,
              chatPath: '/chat/completions',
            );
  }
}

/// Hook for `ProviderConfig.forModelProtocol`: null when [c] is not the X6
/// provider (upstream logic applies).
ProviderConfig? x6ForModelProtocol(ProviderConfig c, String modelId) {
  final protocol = x6ModelProtocol(c, modelId);
  return protocol == null ? null : x6ConfigForProtocol(c, protocol);
}
