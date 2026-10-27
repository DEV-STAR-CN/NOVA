// Nova: one entry of Settings → Image services, the image models the agent's
// image_generate tool may use.
//
// Stored as a JSON list in the preference `image_gen_services_v1` (like the
// voice input services), so entries, API keys included, travel with backups.

import '../../models/provider_endpoint.dart' show joinUrl;

class ImageGenServiceConfig {
  const ImageGenServiceConfig({
    required this.id,
    required this.name,
    required this.providerName,
    required this.url,
    required this.model,
    this.apiKey = '',
    this.enabled = true,
  });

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
  }) => ImageGenServiceConfig(
    id: id,
    name: name ?? this.name,
    providerName: providerName ?? this.providerName,
    url: url ?? this.url,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    enabled: enabled ?? this.enabled,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'providerName': providerName,
    'url': url,
    'model': model,
    'apiKey': apiKey,
    'enabled': enabled,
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
    return ImageGenServiceConfig(
      id: id,
      name: text('name'),
      providerName: text('providerName'),
      url: url,
      model: model,
      apiKey: text('apiKey'),
      enabled: json['enabled'] != false,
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
      other.enabled == enabled;

  @override
  int get hashCode =>
      Object.hash(id, name, providerName, url, model, apiKey, enabled);
}
