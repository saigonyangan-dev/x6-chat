/// Builds the single X6 provider from the catalog and the rules (pure, so it
/// can be tested without a device).
library;

import '../core/providers/settings_provider.dart';
import 'x6_flags.dart';
import 'x6_lines.dart';
import 'x6_rules.dart';
import 'x6_rules_apply.dart';

/// Model ids that are not chat models: their type is left to Kelivo's guess.
final _nonChat = RegExp(
  r'image|embed|tts|whisper|dall-e|imagen|veo|sora|rerank|moderation|audio|speech',
  caseSensitive: false,
);

/// Override keys the rules own: on every sync they come from the new plan
/// only (an old value is dropped when the plan no longer sets the key).
const x6ManagedOverrideKeys = {
  'type',
  'name',
  'input',
  'output',
  'abilities',
  'contextWindow',
  'maxOutput',
  'reasoning',
  x6ProtocolOverrideKey,
};

/// Keys a non-chat model (image, embedding, audio…) never gets from the
/// rules: Kelivo's own guess decides them.
const _chatOnlyKeys = {'type', 'input', 'output', 'abilities', 'reasoning'};

/// Whether [modelId] looks like a chat model (not image/embedding/audio…).
bool x6IsChatModelId(String modelId) => !_nonChat.hasMatch(modelId);

/// The X6 provider as X6 Chat stores it, with [apiKey] on [line]: the
/// connection fields only ([existing]'s models and overrides are kept). Used
/// right after sign-in, before (or without) a model sync.
ProviderConfig x6ProviderWithKey({
  required X6Line line,
  required String apiKey,
  ProviderConfig? existing,
}) =>
    (existing ??
            ProviderConfig.defaultsFor(
              x6ProviderKey,
              displayName: x6ProviderName,
            ))
        .copyWith(
          enabled: true,
          name: x6ProviderName,
          apiKey: apiKey,
          baseUrl: line.dataPlaneBase,
          providerType: ProviderKind.openai,
          useResponseApi: false,
          chatPath: '/chat/completions',
          multiKeyEnabled: false,
        );

/// The `modelOverrides` entry for one model on re-sync: [plan] for every
/// managed key, [old] only for the keys the rules do not own (the user's
/// own settings such as sampling or headers).
Map<String, dynamic> x6MergeOverride(
  String modelId,
  Map<String, dynamic> plan,
  Object? old,
) {
  final chat = x6IsChatModelId(modelId);
  return <String, dynamic>{
    if (old is Map)
      for (final e in old.entries)
        if (!x6ManagedOverrideKeys.contains('${e.key}')) '${e.key}': e.value,
    for (final e in plan.entries)
      if (chat || !_chatOnlyKeys.contains(e.key)) e.key: e.value,
  };
}

/// The X6 provider config for [catalog] (raw `/v1/models` entries) on [line]
/// with [apiKey]. [existing] keeps the user's own choices (disabled models,
/// proxy, custom headers, and override keys the rules do not set).
ProviderConfig x6BuildProviderConfig({
  required X6Line line,
  required String apiKey,
  required List<Map<String, Object?>> catalog,
  required X6RulesDoc? rules,
  ProviderConfig? existing,
}) {
  final base = x6ProviderWithKey(
    line: line,
    apiKey: apiKey,
    existing: existing,
  );
  final ids = <String>[];
  final overrides = <String, dynamic>{};
  for (final raw in catalog) {
    final model = X6CatalogModel.fromJson(raw);
    if (model == null || ids.contains(model.id)) continue;
    final plan = x6PlanModel(model, rules);
    ids.add(model.id);
    overrides[model.id] = x6MergeOverride(
      model.id,
      plan.override,
      existing?.modelOverrides[model.id],
    );
  }
  return base.copyWith(
    models: ids,
    disabledModels: {
      for (final id in base.disabledModels)
        if (ids.contains(id)) id,
    },
    modelOverrides: overrides,
  );
}

/// Which model new chats start on: a Claude Sonnet, else any Claude, else a
/// GPT, else the first chat model (first match in catalog order).
String? x6PickDefaultModel(List<String> ids) {
  final chat = [
    for (final id in ids)
      if (x6IsChatModelId(id)) id,
  ];
  if (chat.isEmpty) return ids.isEmpty ? null : ids.first;
  for (final re in [
    RegExp(r'claude.*sonnet', caseSensitive: false),
    RegExp(r'claude', caseSensitive: false),
    RegExp(r'(^|/)gpt-', caseSensitive: false),
  ]) {
    for (final id in chat) {
      if (re.hasMatch(id)) return id;
    }
  }
  return chat.first;
}
