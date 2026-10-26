// Nova: OpenRouter's image model list (GET /api/v1/images/models).
//
// models.dev does not list most of OpenRouter's image-only models, so without
// this the app treats e.g. openai/gpt-image-2 as a chat model and never sends
// it to the image API. The list is public, is fetched together with the
// provider's models, and is cached next to the models.dev catalog so it works
// offline after the first fetch. Each entry also carries the parameters the
// model supports, for the image settings panel.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../providers/settings_provider.dart';
import '../endpoint_latency_service.dart'
    show isOpenRouterConfig, openRouterImageModelsUrl;
import '../model_spec/model_spec_resolver.dart';
import '../network/provider_http_client.dart';

/// One parameter from `supported_parameters`.
class ImageParamSpec {
  const ImageParamSpec({
    required this.type,
    this.values = const [],
    this.min,
    this.max,
  });

  /// `enum`, `range` or `boolean` (others are kept as given).
  final String type;
  final List<String> values;
  final num? min;
  final num? max;

  static ImageParamSpec? fromJson(Object? json) {
    if (json is! Map || json['type'] is! String) return null;
    final values = json['values'];
    final min = json['min'];
    final max = json['max'];
    return ImageParamSpec(
      type: json['type'] as String,
      values: [
        if (values is List)
          for (final v in values)
            if (v != null) v.toString(),
      ],
      min: min is num ? min : null,
      max: max is num ? max : null,
    );
  }
}

class OpenRouterImageModel {
  const OpenRouterImageModel({
    required this.id,
    required this.name,
    this.inputModalities = const ['text'],
    this.parameters = const {},
  });

  final String id;
  final String name;
  final List<String> inputModalities;
  final Map<String, ImageParamSpec> parameters;

  bool get acceptsImages => inputModalities.contains('image');
}

class OpenRouterImageCatalog {
  OpenRouterImageCatalog({Future<Directory> Function()? cacheDirectory})
    : _cacheDirectory = cacheDirectory ?? _defaultCacheDirectory;

  static final OpenRouterImageCatalog instance = OpenRouterImageCatalog();

  static const String cacheFileName = 'openrouter_image_models.json';

  final Future<Directory> Function() _cacheDirectory;
  Map<String, OpenRouterImageModel> _models = const {};

  List<OpenRouterImageModel> get models => _models.values.toList();

  /// The OpenRouter image model [modelId], when [cfg] is OpenRouter.
  OpenRouterImageModel? find(ProviderConfig cfg, String modelId) =>
      isOpenRouterConfig(cfg) ? _models[modelId] : null;

  /// Parses the API response; malformed entries are skipped.
  static List<OpenRouterImageModel> parse(Object? json) {
    final data = json is Map ? json['data'] : null;
    if (data is! List) return const [];
    return [
      for (final e in data)
        if (e is Map && e['id'] is String && (e['id'] as String).isNotEmpty)
          OpenRouterImageModel(
            id: e['id'] as String,
            name: e['name'] is String ? e['name'] as String : e['id'] as String,
            inputModalities: _strings(
              (e['architecture'] as Map?)?['input_modalities'],
              fallback: const ['text'],
            ),
            parameters: {
              if (e['supported_parameters'] case final Map params)
                for (final p in params.entries)
                  if (p.key is String)
                    if (ImageParamSpec.fromJson(p.value) case final spec?)
                      p.key as String: spec,
            },
          ),
    ];
  }

  @visibleForTesting
  void setModels(List<OpenRouterImageModel> models) {
    _models = {for (final m in models) m.id: m};
    ModelSpecResolver.instance.invalidate();
  }

  /// Reads the cached list from disk (startup); a missing or broken cache
  /// leaves the catalog empty.
  Future<void> load() async {
    try {
      final file = await _cacheFile();
      if (!await file.exists()) return;
      setModels(parse(jsonDecode(await file.readAsString())));
    } catch (e) {
      debugPrint('OpenRouter image catalog cache unreadable: $e');
    }
  }

  /// Fetches the list for [cfg] (an OpenRouter provider), caches it and
  /// returns it.
  Future<List<OpenRouterImageModel>> fetch(ProviderConfig cfg) async {
    final client = providerHttpClient(cfg);
    try {
      final res = await client
          .get(Uri.parse(openRouterImageModelsUrl))
          .timeout(const Duration(seconds: 30));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw http.ClientException(
          'HTTP ${res.statusCode}',
          Uri.parse(openRouterImageModelsUrl),
        );
      }
      final models = parse(jsonDecode(res.body));
      setModels(models);
      unawaited(_save(res.body));
      return models;
    } finally {
      client.close();
    }
  }

  Future<void> _save(String body) async {
    try {
      final file = await _cacheFile();
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(body);
      if (await file.exists()) await file.delete();
      await tmp.rename(file.path);
    } catch (e) {
      debugPrint('OpenRouter image catalog not cached: $e');
    }
  }

  Future<File> _cacheFile() async =>
      File('${(await _cacheDirectory()).path}/$cacheFileName');

  static List<String> _strings(Object? v, {required List<String> fallback}) {
    if (v is! List) return fallback;
    final out = [
      for (final x in v)
        if (x is String) x,
    ];
    return out.isEmpty ? fallback : out;
  }
}

Future<Directory> _defaultCacheDirectory() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}/model_catalog');
}
