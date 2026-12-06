// Nova: settings of the DEV search tool (Settings → Debug → DEV search).
//
// This is the only feature with network access, so it owns exactly one
// switch: [networkSearchEnabled], off by default. The definition itself is the
// native `search_web` declaration — name, description and arguments are not
// editable here.
//
// What stays editable is the pair of templates used by the execution model,
// the model that runs it, and the format its answer must satisfy. `query`,
// `instruction`, `args`, `date` and `example` are template variables the
// runtime derives.

import '../../../../features/home/services/built_in_tool_names.dart';
import '../../search/search_tool_service.dart';

/// Format the DEV search answer is validated against.
enum DevSearchFormat {
  /// A JSON object; an unparsable answer is a format failure.
  json,

  /// Non-empty plain text.
  text,
}

/// Settings of the DEV search tool.
class DevSearchConfig {
  const DevSearchConfig({
    this.enabled = false,
    this.networkSearchEnabled = false,
    this.preferredEngineId = '',
    this.modelProviderKey,
    this.modelId,
    this.systemTemplate = defaultSystemTemplate,
    this.userTemplate = defaultUserTemplate,
    this.format = DevSearchFormat.json,
  });

  /// Preference key holding the whole config as a JSON object.
  static const String preferenceKey = 'dev_search_v1';

  /// Immutable declaration name: the native search tool's own name.
  static const String toolName = SearchToolService.toolName;

  /// Immutable declaration, reused from the native search tool.
  static Map<String, dynamic> get definition =>
      SearchToolService.getToolDefinition();

  /// One first attempt plus one retry, shared by failure and format errors.
  static const int maxOutputAttempts = 2;

  /// `{{instruction}}` value when the latest user message yields no tag.
  static const String noQueryTag = '无';

  static const String defaultSystemTemplate =
      'You are the response engine of a chat client. Today is {{date}}.\n'
      'Use only the request below and the search results it carries. Never '
      'invent a url, a title, a result id or a citation.\n'
      'Follow the instruction exactly and answer with no preamble.';

  static const String defaultUserTemplate =
      'Search query:\n{{query}}\n\n'
      'Latest user tags:\n{{instruction}}\n\n'
      'Tool arguments (JSON):\n{{args}}\n\n'
      'Example output:\n{{example}}';

  static const DevSearchConfig defaults = DevSearchConfig();

  /// Whether the declaration and the execution are active.
  final bool enabled;

  /// Opt-in network access. Off means the execution model runs without tools.
  final bool networkSearchEnabled;

  /// Engine id tried first; empty means the random order alone.
  final String preferredEngineId;

  /// Provider key of the model that writes the answer.
  final String? modelProviderKey;

  /// Model id that writes the answer.
  final String? modelId;

  /// System prompt; `{{...}}` slots are interpolated once.
  final String systemTemplate;

  /// User prompt; `{{...}}` slots are interpolated once.
  final String userTemplate;

  /// Format the generated answer must satisfy.
  final DevSearchFormat format;

  bool get hasModel =>
      (modelProviderKey ?? '').trim().isNotEmpty &&
      (modelId ?? '').trim().isNotEmpty;

  /// `provider::model`, or null while either half is missing.
  String? get modelKey =>
      hasModel ? '${modelProviderKey!.trim()}::${modelId!.trim()}' : null;

  /// True when the answer must be a JSON object.
  bool get wantsJson => format == DevSearchFormat.json;

  /// Null when the config can be used, otherwise `missingModel`.
  ///
  /// The name is the native one and is always valid; the engine id is a plain
  /// preference whose stale value falls back to the random order, so neither
  /// can make the config unusable.
  String? validate() => hasModel ? null : 'missingModel';

  DevSearchConfig copyWith({
    bool? enabled,
    bool? networkSearchEnabled,
    String? preferredEngineId,
    String? modelProviderKey,
    String? modelId,
    bool clearModel = false,
    String? systemTemplate,
    String? userTemplate,
    DevSearchFormat? format,
  }) => DevSearchConfig(
    enabled: enabled ?? this.enabled,
    networkSearchEnabled: networkSearchEnabled ?? this.networkSearchEnabled,
    preferredEngineId: preferredEngineId ?? this.preferredEngineId,
    modelProviderKey: clearModel
        ? null
        : (modelProviderKey ?? this.modelProviderKey),
    modelId: clearModel ? null : (modelId ?? this.modelId),
    systemTemplate: systemTemplate ?? this.systemTemplate,
    userTemplate: userTemplate ?? this.userTemplate,
    format: format ?? this.format,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'networkSearchEnabled': networkSearchEnabled,
    'preferredEngineId': preferredEngineId,
    if (modelProviderKey != null) 'modelProviderKey': modelProviderKey,
    if (modelId != null) 'modelId': modelId,
    'systemTemplate': systemTemplate,
    'userTemplate': userTemplate,
    'format': format.name,
  };

  /// Reads stored data; a missing field or a wrong type falls back to its
  /// default instead of failing.
  factory DevSearchConfig.fromJson(Object? json) {
    if (json is! Map) return defaults;
    String text(String key, String fallback) {
      final value = json[key];
      return value is String ? value : fallback;
    }

    bool flag(String key, bool fallback) {
      final value = json[key];
      return value is bool ? value : fallback;
    }

    String? optionalText(String key) {
      final value = json[key];
      return value is String && value.trim().isNotEmpty ? value : null;
    }

    return DevSearchConfig(
      enabled: flag('enabled', false),
      networkSearchEnabled: flag('networkSearchEnabled', false),
      preferredEngineId: text('preferredEngineId', ''),
      modelProviderKey: optionalText('modelProviderKey'),
      modelId: optionalText('modelId'),
      systemTemplate: text('systemTemplate', defaultSystemTemplate),
      userTemplate: text('userTemplate', defaultUserTemplate),
      format: formatFromName(json['format']),
    );
  }

  /// Maps a stored name to [DevSearchFormat], defaulting to JSON.
  static DevSearchFormat formatFromName(Object? value) {
    final name = value is String ? value : '';
    for (final format in DevSearchFormat.values) {
      if (format.name == name) return format;
    }
    return DevSearchFormat.json;
  }

  @override
  bool operator ==(Object other) =>
      other is DevSearchConfig &&
      other.enabled == enabled &&
      other.networkSearchEnabled == networkSearchEnabled &&
      other.preferredEngineId == preferredEngineId &&
      other.modelProviderKey == modelProviderKey &&
      other.modelId == modelId &&
      other.systemTemplate == systemTemplate &&
      other.userTemplate == userTemplate &&
      other.format == format;

  @override
  int get hashCode => Object.hash(
    enabled,
    networkSearchEnabled,
    preferredEngineId,
    modelProviderKey,
    modelId,
    systemTemplate,
    userTemplate,
    format,
  );
}

/// Names the DEV search tool must not take: none, because it *is* the native
/// search tool. Kept so a future declaration cannot silently shadow it.
bool isReservedDevSearchName(String name) =>
    BuiltInToolNames.all.contains(name);
