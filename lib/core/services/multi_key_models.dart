// Nova: model discovery for multi-key providers.
//
// Relay services often give each key a different set of models. Fetching the
// list once per key lets requests and key tests pick a key that can actually
// serve the model (see ApiKeyManager.candidateKeysForRequest).
import 'package:flutter/foundation.dart' show debugPrint;

import '../models/api_keys.dart';
import '../providers/model_provider.dart';
import '../providers/settings_provider.dart';
import 'api/multi_key_dispatch.dart';
import 'endpoint_latency_service.dart' show isOpenRouterConfig;
import 'model_catalog/openrouter_image_catalog.dart';
import 'model_spec/model_spec_resolver.dart';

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
///
/// For OpenRouter, the image-only models from its image API are added too. The
/// image request starts alongside the chat list so both overlap, and a failing
/// chat list returns without waiting for it.
Future<List<ModelSpec>> listModelsAndRecordKeyTags(
  SettingsProvider settings,
  String providerKey,
  ProviderConfig cfg, {
  Future<List<OpenRouterImageModel>> Function(ProviderConfig cfg)? imageModels,
}) async {
  final pendingImages = isOpenRouterConfig(cfg)
      ? _startImageFetch(
          cfg,
          imageModels ?? OpenRouterImageCatalog.instance.fetch,
        )
      : null;
  final models = await _listModelsAndRecordKeyTags(settings, providerKey, cfg);
  return pendingImages == null
      ? models
      : await _withPendingImageModels(cfg, models, pendingImages);
}

/// [models] plus OpenRouter's image models not already in it. A failing
/// image list only loses the image models, never the chat models.
Future<List<ModelSpec>> withOpenRouterImageModels(
  ProviderConfig cfg,
  List<ModelSpec> models,
  Future<List<OpenRouterImageModel>> Function(ProviderConfig cfg) imageModels,
) => _withPendingImageModels(cfg, models, _startImageFetch(cfg, imageModels));

/// Starts the image list right away. Its error must not surface as unhandled
/// when the chat list fails first and nobody awaits it.
Future<List<OpenRouterImageModel>> _startImageFetch(
  ProviderConfig cfg,
  Future<List<OpenRouterImageModel>> Function(ProviderConfig cfg) imageModels,
) {
  final pending = Future<List<OpenRouterImageModel>>.sync(
    () => imageModels(cfg),
  );
  pending.ignore();
  return pending;
}

Future<List<ModelSpec>> _withPendingImageModels(
  ProviderConfig cfg,
  List<ModelSpec> models,
  Future<List<OpenRouterImageModel>> pending,
) async {
  final List<OpenRouterImageModel> images;
  try {
    images = await pending;
  } catch (e) {
    debugPrint('OpenRouter image models not fetched: $e');
    return models;
  }
  final seen = {for (final m in models) m.id};
  return [
    ...models,
    for (final m in images)
      if (seen.add(m.id))
        ModelSpecResolver.instance.spec(cfg, m.id, displayName: m.name),
  ];
}

Future<List<ModelSpec>> _listModelsAndRecordKeyTags(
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
