// Nova: one image model the agent's image_generate tool may use, flattened out
// of the provider it belongs to (see image_gen_provider_config.dart, which
// owns the stored form).
//
// The image tool and its "Available list" still work with these entries; the
// old flat JSON list `image_gen_services_v1` is only read for migration.

import 'package:flutter/foundation.dart' show listEquals, mapEquals;

import '../../models/image_param_definition.dart';
import '../../models/image_param_keys.dart';
import '../../models/provider_endpoint.dart' show joinUrl;
import 'image_gen_provider_config.dart';

class ImageGenServiceConfig {
  const ImageGenServiceConfig({
    required this.id,
    required this.name,
    required this.providerName,
    required this.url,
    required this.model,
    this.apiKey = '',
    this.enabled = true,
    this.protocol = ImageGenProtocol.auto,
    this.params = const {},
    this.customParams = const [],
    this.resolutionPresets = const [],
    this.body = const [],
    this.sizeFormat,
  });

  /// [model] of [provider] as one entry: it reuses the provider's address,
  /// key and protocol, and carries the model's own parameters so the image
  /// tool needs no second lookup.
  factory ImageGenServiceConfig.resolve(
    ImageGenProviderConfig provider,
    ImageGenModelConfig model,
  ) => ImageGenServiceConfig(
    id: model.id,
    name: model.label,
    providerName: provider.name,
    url: provider.baseUrl,
    model: model.model,
    apiKey: provider.apiKey,
    enabled: provider.enabled && model.enabled,
    protocol: provider.protocol,
    params: model.params,
    customParams: model.customParams,
    resolutionPresets: model.resolutionPresets,
    body: model.body,
    sizeFormat: model.sizeFormat,
  );

  /// Paths an image address may end with; anything else counts as a base URL
  /// and gets [defaultImagePath].
  static const List<String> imagePaths = ['/images/generations', '/images'];
  static const String defaultImagePath = '/images/generations';

  final String id;

  /// What the agent calls this entry, e.g. "OR group".
  final String name;

  /// Free text shown before the model, e.g. "OpenRouter01".
  final String providerName;

  /// The image address as entered, e.g. `https://openrouter.ai/api/v1/images`
  /// or `https://relay.example/v1`.
  final String url;

  final String model;
  final String apiKey;
  final bool enabled;

  /// The request shape its provider asked for; [ImageGenProtocol.auto] keeps
  /// the address-based guess.
  final ImageGenProtocol protocol;

  /// The model's own parameters (see [ImageGenModelConfig]).
  final Map<String, Object> params;
  final List<ImageCustomParam> customParams;
  final List<String> resolutionPresets;
  final List<Map<String, String>> body;
  final String? sizeFormat;

  /// `providerName/model`, the second name the agent may use.
  String get fullModelName => '${providerName.trim()}/${model.trim()}';

  /// `name:providerName/model`, one item of the tool's "Available list".
  String get listLabel => '${name.trim()}:$fullModelName';

  /// The address split into a base URL and an image path, so requests can go
  /// through the provider code (which joins them again, and puts reference
  /// image edits under `<base>/images/edits`).
  ({String base, String imagePath}) get splitUrl {
    final trimmed = url.trim().replaceAll(RegExp(r'/+$'), '');
    final lower = trimmed.toLowerCase();
    for (final path in imagePaths) {
      if (lower.endsWith(path)) {
        return (
          base: trimmed.substring(0, trimmed.length - path.length),
          imagePath: path,
        );
      }
    }
    return (base: trimmed, imagePath: defaultImagePath);
  }

  /// The full image generation URL requests are sent to.
  String get requestUrl {
    final split = splitUrl;
    return joinUrl(split.base, split.imagePath);
  }

  /// True when the agent's [query] names this entry, by [name] or by
  /// [fullModelName], ignoring case and surrounding spaces.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return false;
    return q == name.trim().toLowerCase() ||
        q == fullModelName.toLowerCase() ||
        q == listLabel.toLowerCase();
  }

  ImageGenServiceConfig copyWith({
    String? name,
    String? providerName,
    String? url,
    String? model,
    String? apiKey,
    bool? enabled,
    ImageGenProtocol? protocol,
    Map<String, Object>? params,
    List<ImageCustomParam>? customParams,
    List<String>? resolutionPresets,
    List<Map<String, String>>? body,
    String? sizeFormat,
  }) => ImageGenServiceConfig(
    id: id,
    name: name ?? this.name,
    providerName: providerName ?? this.providerName,
    url: url ?? this.url,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    enabled: enabled ?? this.enabled,
    protocol: protocol ?? this.protocol,
    params: params ?? this.params,
    customParams: customParams ?? this.customParams,
    resolutionPresets: resolutionPresets ?? this.resolutionPresets,
    body: body ?? this.body,
    sizeFormat: sizeFormat ?? this.sizeFormat,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'providerName': providerName,
    'url': url,
    'model': model,
    'apiKey': apiKey,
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
  };

  /// Null when [json] lacks an id, url or model (bad or hand-edited data).
  static ImageGenServiceConfig? fromJson(Object? json) {
    if (json is! Map) return null;
    String text(String key) {
      final v = json[key];
      return v is String ? v : '';
    }

    final id = text('id');
    final url = text('url');
    final model = text('model');
    if (id.isEmpty || url.trim().isEmpty || model.trim().isEmpty) return null;
    final rawParams = json[ImageParamKeys.params];
    final rawBody = json[ImageParamKeys.body];
    return ImageGenServiceConfig(
      id: id,
      name: text('name'),
      providerName: text('providerName'),
      url: url,
      model: model,
      apiKey: text('apiKey'),
      enabled: json['enabled'] != false,
      params: rawParams is Map
          ? {
              for (final entry in rawParams.entries)
                if (entry.value is String ||
                    entry.value is num ||
                    entry.value is bool)
                  entry.key.toString(): entry.value as Object,
            }
          : const {},
      customParams: ImageCustomParam.listFromJson(
        json[ImageParamKeys.customParams],
      ),
      resolutionPresets: cleanResolutionPresets([
        if (json[ImageParamKeys.presets] case final List list)
          for (final entry in list)
            if (entry is String) entry,
      ]),
      body: rawBody is List
          ? [
              for (final row in rawBody)
                if (row is Map)
                  {
                    'key': '${row['key'] ?? row['name'] ?? ''}',
                    'value': '${row['value'] ?? ''}',
                  },
            ]
          : const [],
      sizeFormat: text(ImageParamKeys.sizeFormat).isEmpty
          ? null
          : text(ImageParamKeys.sizeFormat),
    );
  }

  /// Parses a stored list, skipping malformed entries and repeated ids.
  static List<ImageGenServiceConfig> listFromJson(Object? json) {
    final out = <ImageGenServiceConfig>[];
    final seen = <String>{};
    if (json is! List) return out;
    for (final e in json) {
      final service = fromJson(e);
      if (service != null && seen.add(service.id)) out.add(service);
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is ImageGenServiceConfig &&
      other.id == id &&
      other.name == name &&
      other.providerName == providerName &&
      other.url == url &&
      other.model == model &&
      other.apiKey == apiKey &&
      other.enabled == enabled &&
      other.protocol == protocol &&
      other.sizeFormat == sizeFormat &&
      mapEquals(other.params, params) &&
      listEquals(other.customParams, customParams) &&
      listEquals(other.resolutionPresets, resolutionPresets) &&
      listEquals(
        [for (final row in other.body) Object.hashAll(row.entries)],
        [for (final row in body) Object.hashAll(row.entries)],
      );

  @override
  int get hashCode => Object.hash(
    id,
    name,
    providerName,
    url,
    model,
    apiKey,
    enabled,
    protocol,
    sizeFormat,
    Object.hashAll(params.entries),
    Object.hashAll(customParams),
    Object.hashAll(resolutionPresets),
    Object.hashAll([for (final row in body) Object.hashAll(row.entries)]),
  );
}
