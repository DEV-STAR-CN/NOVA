// Nova: extra base URLs of a provider ("multiple request addresses").
//
// Chat endpoints compete on latency with the provider's main base URL (see
// endpoint_latency_service.dart). Image endpoints are not part of that
// choice; image requests use the first one.

/// One extra address of a provider.
class ProviderEndpoint {
  const ProviderEndpoint({
    required this.id,
    required this.url,
    this.name,
    this.isImage = false,
    this.imagePath,
  });

  /// At most this many extra addresses per provider.
  static const int maxPerProvider = 10;

  /// Image path used when an image endpoint does not set its own.
  static const String defaultImagePath = '/images/generations';

  final String id;

  /// Display name; null or blank shows the default ("Backup").
  final String? name;

  /// Base URL, e.g. `https://relay.example/v1`.
  final String url;

  /// Used for image generation instead of chat.
  final bool isImage;

  /// Path appended to [url] for image requests; null means
  /// [defaultImagePath].
  final String? imagePath;

  /// Full image generation URL of an image endpoint.
  String get imageUrl {
    final path = (imagePath ?? '').trim().isEmpty
        ? defaultImagePath
        : imagePath!.trim();
    return joinUrl(url, path);
  }

  ProviderEndpoint copyWith({
    String? name,
    String? url,
    bool? isImage,
    String? imagePath,
  }) => ProviderEndpoint(
    id: id,
    name: name ?? this.name,
    url: url ?? this.url,
    isImage: isImage ?? this.isImage,
    imagePath: imagePath ?? this.imagePath,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    if (name != null) 'name': name,
    'url': url,
    'isImage': isImage,
    if (imagePath != null) 'imagePath': imagePath,
  };

  /// Null when [json] has no usable id or url (bad or hand-edited data).
  static ProviderEndpoint? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final url = json['url'];
    if (id is! String || id.isEmpty || url is! String) return null;
    final name = json['name'];
    final imagePath = json['imagePath'];
    return ProviderEndpoint(
      id: id,
      url: url,
      name: name is String ? name : null,
      isImage: json['isImage'] == true,
      imagePath: imagePath is String ? imagePath : null,
    );
  }

  /// Parses a stored list, skipping malformed entries.
  static List<ProviderEndpoint> listFromJson(Object? json) => [
    if (json is List)
      for (final e in json)
        if (ProviderEndpoint.fromJson(e) case final endpoint?) endpoint,
  ];
}

/// Joins a base URL and a path with exactly one slash between them.
String joinUrl(String base, String path) {
  final b = base.trim().replaceAll(RegExp(r'/+$'), '');
  final p = path.trim().replaceAll(RegExp(r'^/+'), '');
  return p.isEmpty ? b : '$b/$p';
}
