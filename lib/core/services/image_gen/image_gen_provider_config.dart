// Nova: how Settings → Image services stores image generation settings.
//
// A provider holds what all of its models share (name, address, API key,
// protocol); each model under it only adds its own id and display name. The
// image tool still reads flat ImageGenServiceConfig entries, so
// resolvedServices() expands a provider for it.
//
// Stored as a JSON list in the preference `image_gen_providers_v1`; the older
// flat `image_gen_services_v1` list is migrated on load.
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:uuid/uuid.dart';

import '../../models/image_param_definition.dart';
import '../../models/image_param_keys.dart';
import 'image_gen_service_config.dart';

/// Provider key a model's parameters were stored under before they moved into
/// [ImageGenModelConfig]. Only read now, never written; the providers list
/// hides keys with this prefix.
const String imageServiceProviderKeyPrefix = 'nova-image-service:';

String imageServiceProviderKey(String modelId) =>
    '$imageServiceProviderKeyPrefix$modelId';

bool isImageServiceProviderKey(String key) =>
    key.startsWith(imageServiceProviderKeyPrefix);

/// How requests to a provider are shaped.
enum ImageGenProtocol {
  /// Decided by the address, the way it always was.
  auto,

  /// An OpenAI-style `/images/generations` relay.
  openai,

  /// OpenRouter's `/images` API.
  openRouter;

  /// Reads a stored value; unknown or missing text reads as [auto].
  static ImageGenProtocol fromName(Object? value) {
    final name = '${value ?? ''}'.trim();
    for (final protocol in ImageGenProtocol.values) {
      if (protocol.name == name) return protocol;
    }
    return ImageGenProtocol.auto;
  }
}

/// One image model under a provider.
class ImageGenModelConfig {
  const ImageGenModelConfig({
    required this.id,
    required this.model,
    this.displayName,
    this.enabled = true,
    this.params = const {},
    this.customParams = const [],
    this.resolutionPresets = const [],
    this.body = const [],
    this.sizeFormat,
    this.paramsOwned = false,
  });

  final String id;

  /// The model id sent upstream, e.g. `openai/gpt-image-2`.
  final String model;

  /// What the user sees instead of [model]; empty reads as [model].
  final String? displayName;
  final bool enabled;

  /// Values picked in the image parameter panel (see [ImageParamKeys.params]).
  final Map<String, Object> params;

  /// User-defined parameters, sent when enabled.
  final List<ImageCustomParam> customParams;

  /// Resolution values this model offers, in the order added.
  final List<String> resolutionPresets;

  /// Raw request-body rows, applied after every generated field.
  final List<Map<String, String>> body;

  /// The OpenAI-style size format a relay accepted (`raw`), or null.
  final String? sizeFormat;

  /// True once this model's parameters were edited here, so they are the
  /// whole truth even when empty. A model that never owned them may still read
  /// the old provider storage; missing/null in JSON means "not owned yet".
  final bool paramsOwned;

  /// True when the model already carries parameters of its own, i.e. the old
  /// per-provider storage must not override them.
  bool get hasStoredParams =>
      params.isNotEmpty ||
      customParams.isNotEmpty ||
      resolutionPresets.isNotEmpty ||
      body.isNotEmpty ||
      sizeFormat != null;

  /// [this] with [legacy]'s parameters when this model has none of its own and
  /// was never edited here. Old data is only read, never written back.
  ImageGenModelConfig withLegacy(ImageGenModelConfig? legacy) {
    if (legacy == null || paramsOwned || hasStoredParams) return this;
    return ImageGenModelConfig(
      id: id,
      model: model,
      displayName: displayName,
      enabled: enabled,
      params: legacy.params,
      customParams: legacy.customParams,
      resolutionPresets: legacy.resolutionPresets,
      body: legacy.body,
      sizeFormat: legacy.sizeFormat,
      paramsOwned: paramsOwned,
    );
  }

  /// [displayName] when it is set, [model] otherwise.
  String get label {
    final name = displayName?.trim() ?? '';
    return name.isEmpty ? model.trim() : name;
  }

  ImageGenModelConfig copyWith({
    String? model,
    String? displayName,
    bool? enabled,
    Map<String, Object>? params,
    List<ImageCustomParam>? customParams,
    List<String>? resolutionPresets,
    List<Map<String, String>>? body,
    String? sizeFormat,
    bool clearSizeFormat = false,
    bool? paramsOwned,
  }) => ImageGenModelConfig(
    id: id,
    model: model ?? this.model,
    displayName: displayName ?? this.displayName,
    enabled: enabled ?? this.enabled,
    params: params ?? this.params,
    customParams: customParams ?? this.customParams,
    resolutionPresets: resolutionPresets ?? this.resolutionPresets,
    body: body ?? this.body,
    sizeFormat: clearSizeFormat ? null : (sizeFormat ?? this.sizeFormat),
    paramsOwned: paramsOwned ?? this.paramsOwned,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'model': model,
    if ((displayName ?? '').trim().isNotEmpty) 'displayName': displayName,
    'enabled': enabled,
    if (params.isNotEmpty)
      ImageParamKeys.params: Map<String, Object>.of(params),
    if (customParams.isNotEmpty)
      ImageParamKeys.customParams: ImageCustomParam.listToJson(customParams),
    if (resolutionPresets.isNotEmpty)
      ImageParamKeys.presets: List<String>.of(resolutionPresets),
    if (body.isNotEmpty)
      ImageParamKeys.body: [
        for (final row in body) Map<String, String>.of(row),
      ],
    if (sizeFormat != null) ImageParamKeys.sizeFormat: sizeFormat,
    // Written even when everything above is empty: it is what tells a later
    // load not to bring the old provider storage back.
    if (paramsOwned) ImageParamKeys.paramsOwned: true,
  };

  /// Null when [json] lacks an id or model (bad or hand-edited data).
  static ImageGenModelConfig? fromJson(Object? json) {
    if (json is! Map) return null;
    String text(String key) {
      final value = json[key];
      return value is String ? value : '';
    }

    final id = text('id');
    final model = text('model');
    if (id.isEmpty || model.trim().isEmpty) return null;
    final name = text('displayName').trim();
    return ImageGenModelConfig(
      id: id,
      model: model,
      displayName: name.isEmpty ? null : name,
      enabled: json['enabled'] != false,
      params: _paramsFromJson(json[ImageParamKeys.params]),
      customParams: ImageCustomParam.listFromJson(
        json[ImageParamKeys.customParams],
      ),
      resolutionPresets: cleanResolutionPresets([
        if (json[ImageParamKeys.presets] case final List list)
          for (final entry in list)
            if (entry is String) entry,
      ]),
      body: _rowsFromJson(json[ImageParamKeys.body]),
      sizeFormat: text(ImageParamKeys.sizeFormat).isEmpty
          ? null
          : text(ImageParamKeys.sizeFormat),
      paramsOwned: json[ImageParamKeys.paramsOwned] == true,
    );
  }

  static Map<String, Object> _paramsFromJson(Object? json) {
    if (json is! Map) return const {};
    final out = <String, Object>{};
    for (final entry in json.entries) {
      final value = entry.value;
      // Stored picked values are scalars; a null or malformed entry is
      // dropped instead of breaking the typed map.
      if (value is String || value is num || value is bool) {
        out[entry.key.toString()] = value;
      }
    }
    return out;
  }

  static List<Map<String, String>> _rowsFromJson(Object? json) {
    if (json is! List) return const [];
    return [
      for (final row in json)
        if (row is Map)
          {
            'key': '${row['key'] ?? row['name'] ?? ''}',
            'value': '${row['value'] ?? ''}',
          },
    ];
  }

  /// Reads the overrides a model's parameters used to be stored under
  /// (`ProviderConfig.modelOverrides[model]`). Used to read old data without
  /// rewriting it; the model's own fields win.
  static ImageGenModelConfig fromOverride(
    Map<String, dynamic> override, {
    required String id,
    required String model,
    String? displayName,
    bool enabled = true,
  }) => ImageGenModelConfig(
    id: id,
    model: model,
    displayName: displayName,
    enabled: enabled,
    params: _paramsFromJson(override[ImageParamKeys.params]),
    customParams: ImageCustomParam.listFromJson(
      override[ImageParamKeys.customParams],
    ),
    resolutionPresets: cleanResolutionPresets([
      if (override[ImageParamKeys.presets] case final List list)
        for (final entry in list)
          if (entry is String) entry,
    ]),
    body: _rowsFromJson(override[ImageParamKeys.body]),
    sizeFormat: override[ImageParamKeys.sizeFormat] is String
        ? override[ImageParamKeys.sizeFormat] as String
        : null,
  );

  /// Parses a stored list, skipping malformed entries and repeated ids.
  static List<ImageGenModelConfig> listFromJson(Object? json) {
    final out = <ImageGenModelConfig>[];
    final seen = <String>{};
    if (json is! List) return out;
    for (final entry in json) {
      final model = fromJson(entry);
      if (model != null && seen.add(model.id)) out.add(model);
    }
    return out;
  }

  static List<Map<String, dynamic>> listToJson(
    List<ImageGenModelConfig> models,
  ) => [for (final model in models) model.toJson()];

  @override
  bool operator ==(Object other) =>
      other is ImageGenModelConfig &&
      other.id == id &&
      other.model == model &&
      other.displayName == displayName &&
      other.enabled == enabled &&
      other.sizeFormat == sizeFormat &&
      other.paramsOwned == paramsOwned &&
      mapEquals(other.params, params) &&
      listEquals(other.customParams, customParams) &&
      listEquals(other.resolutionPresets, resolutionPresets) &&
      _sameRows(other.body, body);

  @override
  int get hashCode => Object.hash(
    id,
    model,
    displayName,
    enabled,
    sizeFormat,
    paramsOwned,
    Object.hashAll(params.entries),
    Object.hashAll(customParams),
    Object.hashAll(resolutionPresets),
    Object.hashAll([for (final row in body) Object.hashAll(row.entries)]),
  );

  static bool _sameRows(
    List<Map<String, String>> a,
    List<Map<String, String>> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(a[i], b[i])) return false;
    }
    return true;
  }
}

/// One image provider: the shared request settings and the models under them.
class ImageGenProviderConfig {
  const ImageGenProviderConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    this.apiKey = '',
    this.enabled = true,
    this.protocol = ImageGenProtocol.auto,
    this.models = const <ImageGenModelConfig>[],
  });

  final String id;

  /// What the models are listed under, e.g. "OpenRouter01".
  final String name;

  /// The image address as entered, e.g. `https://relay.example/v1`.
  final String baseUrl;
  final String apiKey;
  final bool enabled;
  final ImageGenProtocol protocol;
  final List<ImageGenModelConfig> models;

  /// The model [id], or null when it is not under this provider.
  ImageGenModelConfig? modelById(String id) {
    for (final model in models) {
      if (model.id == id) return model;
    }
    return null;
  }

  /// Every model as the flat entry the image tool reads, in model order.
  List<ImageGenServiceConfig> resolvedServices() => [
    for (final model in models) ImageGenServiceConfig.resolve(this, model),
  ];

  ImageGenProviderConfig copyWith({
    String? name,
    String? baseUrl,
    String? apiKey,
    bool? enabled,
    ImageGenProtocol? protocol,
    List<ImageGenModelConfig>? models,
  }) => ImageGenProviderConfig(
    id: id,
    name: name ?? this.name,
    baseUrl: baseUrl ?? this.baseUrl,
    apiKey: apiKey ?? this.apiKey,
    enabled: enabled ?? this.enabled,
    protocol: protocol ?? this.protocol,
    models: models ?? this.models,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'apiKey': apiKey,
    'enabled': enabled,
    'protocol': protocol.name,
    'models': ImageGenModelConfig.listToJson(models),
  };

  /// Null when [json] lacks an id, name or base URL (bad or hand-edited data).
  static ImageGenProviderConfig? fromJson(Object? json) {
    if (json is! Map) return null;
    String text(String key) {
      final value = json[key];
      return value is String ? value : '';
    }

    final id = text('id');
    final name = text('name');
    final baseUrl = text('baseUrl');
    if (id.isEmpty || name.trim().isEmpty || baseUrl.trim().isEmpty) {
      return null;
    }
    return ImageGenProviderConfig(
      id: id,
      name: name,
      baseUrl: baseUrl,
      apiKey: text('apiKey'),
      enabled: json['enabled'] != false,
      protocol: ImageGenProtocol.fromName(json['protocol']),
      models: ImageGenModelConfig.listFromJson(json['models']),
    );
  }

  /// Parses a stored list, skipping malformed entries and repeated ids.
  static List<ImageGenProviderConfig> listFromJson(Object? json) {
    final out = <ImageGenProviderConfig>[];
    final seen = <String>{};
    if (json is! List) return out;
    for (final entry in json) {
      final provider = fromJson(entry);
      if (provider != null && seen.add(provider.id)) out.add(provider);
    }
    return out;
  }

  static List<Map<String, dynamic>> listToJson(
    List<ImageGenProviderConfig> providers,
  ) => [for (final provider in providers) provider.toJson()];

  /// Groups the old flat entries into providers: one per distinct base URL and
  /// API key, keeping the address as entered and the models of that group.
  static List<ImageGenProviderConfig> migrateFromLegacyServices(
    List<ImageGenServiceConfig> legacy,
  ) {
    final groups = <String, List<ImageGenServiceConfig>>{};
    for (final service in legacy) {
      final key = '${service.splitUrl.base}\u0000${service.apiKey}';
      groups.putIfAbsent(key, () => <ImageGenServiceConfig>[]).add(service);
    }
    final out = <ImageGenProviderConfig>[];
    for (final group in groups.values) {
      final first = group.first;
      out.add(
        ImageGenProviderConfig(
          id: const Uuid().v4(),
          // The provider name is what every entry showed before its model.
          name: first.providerName.trim().isEmpty
              ? first.name
              : first.providerName,
          baseUrl: first.url,
          apiKey: first.apiKey,
          enabled: group.any((service) => service.enabled),
          models: [
            for (final service in group)
              ImageGenModelConfig(
                id: service.id,
                model: service.model,
                displayName: service.name,
                enabled: service.enabled,
              ),
          ],
        ),
      );
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is ImageGenProviderConfig &&
      other.id == id &&
      other.name == name &&
      other.baseUrl == baseUrl &&
      other.apiKey == apiKey &&
      other.enabled == enabled &&
      other.protocol == protocol &&
      _sameModels(other.models, models);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    baseUrl,
    apiKey,
    enabled,
    protocol,
    Object.hashAll(models),
  );

  static bool _sameModels(
    List<ImageGenModelConfig> a,
    List<ImageGenModelConfig> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
