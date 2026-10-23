// Nova: model discovery for multi-key providers.
//
// Relay services often give each key a different set of models. Fetching the
// list once per key lets requests and key tests pick a key that can actually
// serve the model (see ApiKeyManager.candidateKeysForRequest).
import '../models/api_keys.dart';
import '../providers/model_provider.dart';
import '../providers/settings_provider.dart';
import 'api/multi_key_dispatch.dart';

typedef ModelLister = Future<List<ModelSpec>> Function(ProviderConfig cfg);

class PerKeyModels {
  const PerKeyModels(this.models, this.tags, this.failedKeyIds);

  /// Union of every key's models, in first-seen order.
  final List<ModelSpec> models;

  /// modelId -> ids of the keys whose fetch listed that model.
  final Map<String, List<String>> tags;

  /// Keys whose fetch failed; their previous tags should be kept.
  final Set<String> failedKeyIds;
}

/// Lists models once per enabled key. Throws the first error only when every
/// key failed, so one bad key does not hide the others' models.
Future<PerKeyModels> fetchModelsPerKey(
  ProviderConfig cfg, {
  ModelLister lister = ProviderManager.listModels,
}) async {
  final keys = [
    for (final k in cfg.apiKeys ?? const <ApiKeyConfig>[])
      if (k.isEnabled && k.key.trim().isNotEmpty) k,
  ];
  final results = await Future.wait([
    for (final k in keys)
      lister(configForKey(cfg, k)).then<Object>((v) => v, onError: (e) => e),
  ]);

  final models = <ModelSpec>[];
  final seen = <String>{};
  final tags = <String, List<String>>{};
  final failed = <String>{};
  Object? firstError;
  for (var i = 0; i < keys.length; i++) {
    final r = results[i];
    if (r is! List<ModelSpec>) {
      failed.add(keys[i].id);
      firstError ??= r;
      continue;
    }
    for (final m in r) {
      if (seen.add(m.id)) models.add(m);
      (tags[m.id] ??= <String>[]).add(keys[i].id);
    }
  }
  if (keys.isNotEmpty && failed.length == keys.length) throw firstError!;
  return PerKeyModels(models, tags, failed);
}

/// New tag map after a fetch: fresh results, plus the old tags of keys whose
/// fetch failed this time (a temporary error should not drop them).
Map<String, List<String>> mergeKeyTags(
  Map<String, List<String>>? previous,
  PerKeyModels fetched,
) {
  final out = {
    for (final e in fetched.tags.entries) e.key: List<String>.of(e.value),
  };
  previous?.forEach((model, keyIds) {
    for (final id in keyIds) {
      if (!fetched.failedKeyIds.contains(id)) continue;
      final list = out[model] ??= <String>[];
      if (!list.contains(id)) list.add(id);
    }
  });
  return out;
}

/// Drop-in replacement for [ProviderManager.listModels] used by the "fetch
/// models" screens: multi-key providers are queried per key and the result is
/// saved as the provider's model grouping.
Future<List<ModelSpec>> listModelsAndRecordKeyTags(
  SettingsProvider settings,
  String providerKey,
  ProviderConfig cfg,
) async {
  if (cfg.multiKeyEnabled != true ||
      cfg.oauthProvider != null ||
      (cfg.apiKeys ?? const []).isEmpty) {
    return ProviderManager.listModels(cfg);
  }
  final fetched = await fetchModelsPerKey(cfg);
  final latest = settings.getProviderConfig(providerKey);
  final km = latest.keyManagement ?? const KeyManagementConfig();
  await settings.setProviderConfig(
    providerKey,
    latest.copyWith(
      keyManagement: km.copyWith(
        modelKeyTags: mergeKeyTags(km.modelKeyTags, fetched),
      ),
    ),
  );
  return fetched.models;
}
