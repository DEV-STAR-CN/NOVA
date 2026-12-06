// Nova: settings of the custom test tools (Settings → Debug → custom tools).
//
// Several tools can exist at once, each with a stable id and its own argument
// schema. A tool declares what the model may call and prepares the result:
// fixed text, fixed JSON, or text/JSON written by a selected model. Templates
// are editable per tool and shared by the runtime, which also owns retry and
// cancel.
//
// Independently of these settings, the DEV search tool keeps the immutable
// name `search_web`.

import 'dart:convert';

import '../../../../features/home/services/built_in_tool_names.dart';

/// JSON type of one argument.
enum CustomTestToolParamType { string, number, integer, boolean, object, array }

/// How a tool produces its result.
enum CustomTestToolResultMode {
  /// [CustomTestTool.fixedPayload] returned as text.
  fixedText,

  /// [CustomTestTool.fixedPayload] parsed as any JSON value.
  fixedJson,

  /// A selected model writes plain text.
  modelText,

  /// A selected model writes any valid JSON value.
  modelJson,
}

/// One argument of a tool's input schema.
class CustomTestToolParam {
  const CustomTestToolParam({
    required this.name,
    this.type = CustomTestToolParamType.string,
    this.description = '',
    this.required = false,
  });

  /// Property name.
  final String name;

  final CustomTestToolParamType type;
  final String description;
  final bool required;

  static final RegExp namePattern = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_-]{0,63}$');

  /// Schema fragment for this property.
  Map<String, dynamic> toSchema() => {
    'type': type.name,
    if (description.trim().isNotEmpty) 'description': description,
  };

  Map<String, dynamic> toJson() => {
    'name': name,
    'type': type.name,
    'description': description,
    'required': required,
  };

  factory CustomTestToolParam.fromJson(Object? json) {
    if (json is! Map) return const CustomTestToolParam(name: '');
    final name = json['name'];
    final description = json['description'];
    final required = json['required'];
    return CustomTestToolParam(
      name: name is String ? name : '',
      type: paramTypeFromName(json['type']),
      description: description is String ? description : '',
      required: required is bool ? required : false,
    );
  }

  /// Maps a stored name to [CustomTestToolParamType], defaulting to string.
  static CustomTestToolParamType paramTypeFromName(Object? value) {
    final name = value is String ? value : '';
    for (final type in CustomTestToolParamType.values) {
      if (type.name == name) return type;
    }
    return CustomTestToolParamType.string;
  }

  CustomTestToolParam copyWith({
    String? name,
    CustomTestToolParamType? type,
    String? description,
    bool? required,
  }) => CustomTestToolParam(
    name: name ?? this.name,
    type: type ?? this.type,
    description: description ?? this.description,
    required: required ?? this.required,
  );

  @override
  bool operator ==(Object other) =>
      other is CustomTestToolParam &&
      other.name == name &&
      other.type == type &&
      other.description == description &&
      other.required == required;

  @override
  int get hashCode => Object.hash(name, type, description, required);
}

/// Settings of one custom tool.
class CustomTestTool {
  const CustomTestTool({
    required this.id,
    required this.name,
    this.description = '',
    this.enabled = false,
    this.params = const <CustomTestToolParam>[],
    this.resultMode = CustomTestToolResultMode.fixedText,
    this.fixedPayload = '',
    this.modelProviderKey,
    this.modelId,
    this.systemTemplate = defaultSystemTemplate,
    this.userTemplate = defaultUserTemplate,
  });

  /// Preference key holding the tool list as one JSON array.
  static const String preferenceKey = 'custom_test_tools_v1';

  /// One first attempt plus one retry, shared by failure and format errors.
  static const int maxOutputAttempts = 2;

  /// Shared with the DEV search tool; editable per tool.
  static const String defaultSystemTemplate =
      'You are the response engine of a chat client. Today is {{date}}.\n'
      'Use only the request below. Never invent a url, a title or a citation.\n'
      'Follow the instruction exactly and answer with no preamble.';

  /// Shared with the DEV search tool; editable per tool.
  static const String defaultUserTemplate =
      'Search query:\n{{query}}\n\n'
      'Latest user tags:\n{{instruction}}\n\n'
      'Tool arguments (JSON):\n{{args}}\n\n'
      'Example output:\n{{example}}';

  /// Stable identifier used by the UI and by the selection snapshot.
  final String id;

  /// Function name the model calls.
  final String name;

  /// Description shown to the model.
  final String description;

  /// Whether the declaration is offered to the model.
  final bool enabled;

  /// Arguments of the declaration.
  final List<CustomTestToolParam> params;

  /// How the result is produced.
  final CustomTestToolResultMode resultMode;

  /// Result of the fixed modes: text, or any JSON value as text.
  final String fixedPayload;

  /// Provider key of the model that writes a generated result.
  final String? modelProviderKey;

  /// Model id that writes a generated result.
  final String? modelId;

  /// System prompt; `{{...}}` slots are interpolated once.
  final String systemTemplate;

  /// User prompt; `{{...}}` slots are interpolated once.
  final String userTemplate;

  bool get usesModel =>
      resultMode == CustomTestToolResultMode.modelText ||
      resultMode == CustomTestToolResultMode.modelJson;

  bool get wantsJson => resultMode == CustomTestToolResultMode.modelJson;

  bool get hasModel =>
      (modelProviderKey ?? '').trim().isNotEmpty &&
      (modelId ?? '').trim().isNotEmpty;

  /// `provider::model`, or null while either half is missing.
  String? get modelKey =>
      hasModel ? '${modelProviderKey!.trim()}::${modelId!.trim()}' : null;

  static final RegExp namePattern = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_-]{0,63}$');

  /// Null when the tool can be used, otherwise one of `invalidName`,
  /// `reservedName`, `invalidParam`, `duplicateParam`, `invalidJson` or
  /// `missingModel`.
  String? validate() {
    if (!namePattern.hasMatch(name)) return 'invalidName';
    if (BuiltInToolNames.all.contains(name)) return 'reservedName';
    final seen = <String>{};
    for (final param in params) {
      if (!CustomTestToolParam.namePattern.hasMatch(param.name)) {
        return 'invalidParam';
      }
      if (!seen.add(param.name)) return 'duplicateParam';
    }
    if (usesModel && !hasModel) return 'missingModel';
    if (resultMode == CustomTestToolResultMode.fixedJson &&
        !isValidJson(fixedPayload)) {
      return 'invalidJson';
    }
    return null;
  }

  CustomTestTool copyWith({
    String? id,
    String? name,
    String? description,
    bool? enabled,
    List<CustomTestToolParam>? params,
    CustomTestToolResultMode? resultMode,
    String? fixedPayload,
    String? modelProviderKey,
    String? modelId,
    bool clearModel = false,
    String? systemTemplate,
    String? userTemplate,
  }) => CustomTestTool(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    enabled: enabled ?? this.enabled,
    params: params ?? this.params,
    resultMode: resultMode ?? this.resultMode,
    fixedPayload: fixedPayload ?? this.fixedPayload,
    modelProviderKey: clearModel
        ? null
        : (modelProviderKey ?? this.modelProviderKey),
    modelId: clearModel ? null : (modelId ?? this.modelId),
    systemTemplate: systemTemplate ?? this.systemTemplate,
    userTemplate: userTemplate ?? this.userTemplate,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'enabled': enabled,
    'params': params.map((param) => param.toJson()).toList(),
    'resultMode': resultMode.name,
    'fixedPayload': fixedPayload,
    if (modelProviderKey != null) 'modelProviderKey': modelProviderKey,
    if (modelId != null) 'modelId': modelId,
    'systemTemplate': systemTemplate,
    'userTemplate': userTemplate,
  };

  factory CustomTestTool.fromJson(Object? json) {
    if (json is! Map) return const CustomTestTool(id: '', name: '');
    String text(String key, String fallback) {
      final value = json[key];
      return value is String ? value : fallback;
    }

    String? optionalText(String key) {
      final value = json[key];
      return value is String && value.trim().isNotEmpty ? value : null;
    }

    final rawParams = json['params'];
    return CustomTestTool(
      id: text('id', ''),
      name: text('name', ''),
      description: text('description', ''),
      enabled: json['enabled'] is bool ? json['enabled'] as bool : false,
      params: rawParams is List
          ? [for (final entry in rawParams) CustomTestToolParam.fromJson(entry)]
          : const <CustomTestToolParam>[],
      resultMode: resultModeFromName(json['resultMode']),
      fixedPayload: text('fixedPayload', ''),
      modelProviderKey: optionalText('modelProviderKey'),
      modelId: optionalText('modelId'),
      systemTemplate: text('systemTemplate', defaultSystemTemplate),
      userTemplate: text('userTemplate', defaultUserTemplate),
    );
  }

  /// Maps a stored name to [CustomTestToolResultMode], defaulting to fixed
  /// text.
  static CustomTestToolResultMode resultModeFromName(Object? value) {
    final name = value is String ? value : '';
    for (final mode in CustomTestToolResultMode.values) {
      if (mode.name == name) return mode;
    }
    return CustomTestToolResultMode.fixedText;
  }

  /// Reads the stored tool list; entries that are not objects are dropped.
  static List<CustomTestTool> listFromJson(Object? json) {
    if (json is! List) return const <CustomTestTool>[];
    return [
      for (final entry in json)
        if (entry is Map) CustomTestTool.fromJson(entry),
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is CustomTestTool &&
      other.id == id &&
      other.name == name &&
      other.description == description &&
      other.enabled == enabled &&
      other.resultMode == resultMode &&
      other.fixedPayload == fixedPayload &&
      other.modelProviderKey == modelProviderKey &&
      other.modelId == modelId &&
      other.systemTemplate == systemTemplate &&
      other.userTemplate == userTemplate &&
      _sameParams(other.params, params);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    description,
    enabled,
    resultMode,
    fixedPayload,
    modelProviderKey,
    modelId,
    systemTemplate,
    userTemplate,
    Object.hashAll(params),
  );
}

/// Alias kept for the data-API wording used in review: a custom tool is one
/// configurable local test tool.
typedef LocalTestToolConfig = CustomTestTool;
typedef LocalTestToolParam = CustomTestToolParam;
typedef LocalTestToolParamType = CustomTestToolParamType;
typedef LocalTestToolResultMode = CustomTestToolResultMode;

/// True when [payload] parses as any JSON value, including arrays, scalars and
/// null.
bool isValidJson(String payload) {
  final text = payload.trim();
  if (text.isEmpty) return false;
  try {
    jsonDecode(text);
    return true;
  } catch (_) {
    return false;
  }
}

/// Decodes any JSON value, or returns [fallback] when [payload] is not JSON.
Object? decodeJsonValue(String payload, {Object? fallback}) {
  final text = payload.trim();
  if (text.isEmpty) return fallback;
  try {
    return jsonDecode(text);
  } catch (_) {
    return fallback;
  }
}

/// Null when every tool of [tools] can be declared together, otherwise
/// `sameName` (two custom tools, or a custom tool and the search tool, share a
/// function name) or `sameId`. All configured tools count, enabled or not, so
/// toggling one never rewrites another's identity.
String? validateCustomToolList(
  List<CustomTestTool> tools, {
  String? searchToolName = 'search_web',
}) {
  final names = <String>{if (searchToolName != null) searchToolName};
  final ids = <String>{};
  for (final tool in tools) {
    if (!names.add(tool.name)) return 'sameName';
    if (tool.id.isNotEmpty && !ids.add(tool.id)) return 'sameId';
  }
  return null;
}

/// Tools whose declaration is offered to the model.
List<CustomTestTool> enabledCustomTools(List<CustomTestTool> tools) => [
  for (final tool in tools)
    if (tool.enabled && tool.validate() == null) tool,
];

bool _sameParams(List<CustomTestToolParam> a, List<CustomTestToolParam> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
