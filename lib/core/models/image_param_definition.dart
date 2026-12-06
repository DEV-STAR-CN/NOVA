// Nova: user-defined image parameters, shared by the chat image panel and the
// image services panel.
//
// A parameter is a field name, a JSON scalar value and whether it is sent. The
// storage layer (ProviderConfig.modelOverrides or ImageGenModelConfig) is the
// caller's business; this file only defines the shape and its validation so
// both panels behave the same.

/// One user-defined image request parameter.
class ImageCustomParam {
  const ImageCustomParam({
    required this.key,
    required this.value,
    this.enabled = true,
  });

  /// Field name sent to the provider. Kept exactly as typed.
  final String key;

  /// The value sent: a String, num, bool or null (null is never sent).
  final Object? value;

  /// Whether the request carries this field. The row stays saved otherwise.
  final bool enabled;

  /// The value to send, or null when the row is off or has no value.
  Object? get sendValue => enabled ? value : null;

  ImageCustomParam copyWith({String? key, Object? value, bool? enabled}) =>
      ImageCustomParam(
        key: key ?? this.key,
        value: value ?? this.value,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
    'key': key,
    if (value != null) 'value': value,
    'enabled': enabled,
  };

  /// Null when [json] has no usable key (bad or hand-edited data).
  static ImageCustomParam? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    if (key is! String) return null;
    final value = json['value'];
    return ImageCustomParam(
      key: key,
      value: switch (value) {
        null => null,
        final String s => s,
        final num n => n,
        final bool b => b,
        _ => value.toString(),
      },
      enabled: json['enabled'] != false,
    );
  }

  /// Parses a stored list, skipping malformed rows and repeated keys.
  static List<ImageCustomParam> listFromJson(Object? json) {
    final out = <ImageCustomParam>[];
    final seen = <String>{};
    if (json is! List) return out;
    for (final entry in json) {
      final param = fromJson(entry);
      if (param == null) continue;
      final key = param.key.trim();
      if (key.isNotEmpty && !seen.add(key)) continue;
      out.add(param);
    }
    return out;
  }

  static List<Map<String, dynamic>> listToJson(List<ImageCustomParam> params) =>
      [for (final param in params) param.toJson()];

  @override
  bool operator ==(Object other) =>
      other is ImageCustomParam &&
      other.key == key &&
      other.value == value &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(key, value, enabled);
}

/// Why a parameter row cannot be saved; null on an index means it is fine.
enum ImageCustomParamIssue { emptyKey, duplicateKey, reservedKey }

/// One row's issue, aligned with the input list.
List<ImageCustomParamIssue?> validateImageCustomParams(
  List<ImageCustomParam> params, {
  required Set<String> reservedKeys,
}) {
  final out = <ImageCustomParamIssue?>[];
  final seen = <String>{};
  for (final param in params) {
    final key = param.key.trim();
    if (key.isEmpty) {
      out.add(ImageCustomParamIssue.emptyKey);
      continue;
    }
    if (reservedKeys.contains(key)) {
      out.add(ImageCustomParamIssue.reservedKey);
      continue;
    }
    out.add(seen.add(key) ? null : ImageCustomParamIssue.duplicateKey);
  }
  return out;
}

/// Keeps order, drops blank values, ignores exact repeats. The text itself is
/// stored as typed: no case folding, no numeric parsing, no rewriting.
List<String> cleanResolutionPresets(Iterable<String> presets) {
  final out = <String>[];
  final seen = <String>{};
  for (final preset in presets) {
    if (preset.trim().isEmpty) continue;
    if (!seen.add(preset)) continue;
    out.add(preset);
  }
  return out;
}

/// Everything one panel edit may change at once.
class ImageParamsDraft {
  const ImageParamsDraft({
    this.values = const {},
    this.customParams = const [],
    this.presets = const [],
  });

  /// Values picked with the model's own controls.
  final Map<String, Object> values;

  /// User-defined parameters, sent when enabled.
  final List<ImageCustomParam> customParams;

  /// Resolution values the user can pick for this model.
  final List<String> presets;

  bool get isEmpty => values.isEmpty && customParams.isEmpty && presets.isEmpty;

  ImageParamsDraft copyWith({
    Map<String, Object>? values,
    List<ImageCustomParam>? customParams,
    List<String>? presets,
  }) => ImageParamsDraft(
    values: values ?? this.values,
    customParams: customParams ?? this.customParams,
    presets: presets ?? this.presets,
  );
}
