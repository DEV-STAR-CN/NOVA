/// One recall tool with independently gated conversation and workspace inputs.
///
/// It replaces the former `view_image` tool: `item_id` recalls an image or a
/// tool result that context saving replaced with a placeholder, and `path`
/// inspects a workspace image file.
abstract final class ViewImageTool {
  static const name = 'context_recall';

  /// An old generated-image path is only a spelling for its handle. Callers
  /// must still resolve it as a generated image in the current conversation.
  static final _generatedPath = RegExp(
    r'^(?:(?:kelivo://chat/outputs/|/chat/outputs/))?(img_[0-9a-f]{20})(?:\.(?:png|jpe?g|webp|gif))?$',
  );
  static String? imageIdFromPath(Object? path) =>
      path is String ? _generatedPath.firstMatch(path.trim())?.group(1) : null;

  /// Workspace path-mode definition this tool absorbs; `disabledTools` keeps
  /// using this key for the workspace file viewer.
  static const workspaceName = 'view_image';

  /// Names that identify this tool, including results saved under the old name.
  static bool matches(String? toolName) =>
      toolName == name || toolName == workspaceName;

  /// The dispatcher runs path mode under the workspace tool's original name.
  static bool isWorkspaceSnapshot(String toolName, Object? metadata) =>
      matches(toolName) &&
      metadata is Map &&
      metadata['status'] == 'ok' &&
      (metadata['tool'] == toolName ||
          (toolName == name && metadata['tool'] == workspaceName));

  static const recallDescription =
      'Lists the images and tool results of this conversation that were omitted '
      'to save context. Pass item_id to read one of them: an img_ id returns the '
      'image, a tr_ id returns that tool result. Call with no item_id to list '
      'available items; if the response contains next_offset, pass it back as '
      'offset to read the next page. Omit path when using item_id.';

  /// Adds conversation recall to the existing file viewer, when available.
  static Map<String, dynamic> withRecall([
    Map<String, dynamic>? fileDefinition,
  ]) {
    final function =
        (fileDefinition?['function'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final parameters =
        (function['parameters'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    return {
      'type': 'function',
      'function': <String, dynamic>{
        ...function,
        'name': name,
        'strict': false,
        'description': [
          if (function['description'] case final String description)
            description,
          recallDescription,
        ].join(' '),
        'parameters': <String, dynamic>{
          ...parameters,
          'type': 'object',
          'properties': <String, dynamic>{
            ...?(parameters['properties'] as Map?)?.cast<String, dynamic>(),
            'item_id': {
              'type': 'string',
              'pattern': r'^(img|tr)_[0-9a-f]{20}$',
              'description':
                  'Copy the exact img_ or tr_ identifier from an omitted-content placeholder or item listing. Never invent an ID such as img_1. If the ID is unknown, call with no item_id to list available items first.',
            },
            'offset': {
              'type': 'integer',
              'minimum': 0,
              'description':
                  'Listing offset; copy the next_offset value from a previous '
                  'response to read its next page. Default 0.',
            },
          },
          'required': <String>[],
          'additionalProperties': false,
        },
      },
    };
  }

  static bool supportsFiles(Map tool) => _hasParameter(tool, 'path');

  static bool supportsRecall(Map tool) => _hasParameter(tool, 'item_id');

  static bool _hasParameter(Map tool, String parameter) {
    final function = tool['function'] is Map ? tool['function'] as Map : tool;
    final parameters = function['parameters'] ?? function['input_schema'];
    return matches(function['name']?.toString()) &&
        parameters is Map &&
        parameters['properties'] is Map &&
        (parameters['properties'] as Map).containsKey(parameter);
  }

  /// Description of the file-only variant: recall stripped, workspace paths
  /// still described by the surrounding text.
  static const pathOnlyDescription =
      'Inspect a local image or a direct public HTTP(S) image URL. '
      'Supports PNG, JPEG, GIF, WebP, and BMP; animated images use the first '
      'frame. Returns image content to inspect.';

  /// Remove conversation recall from any provider's function declaration by
  /// dropping its parameters. A file viewer remains usable when recall is
  /// disabled or empty.
  static Map<String, dynamic>? stripRecallParams(Map<String, dynamic> tool) {
    final wrapped = tool['function'] is Map;
    final function = wrapped ? tool['function'] as Map : tool;
    if (!matches(function['name']?.toString())) return tool;
    if (!supportsFiles(tool)) return null;
    final schemaKey = function.containsKey('input_schema')
        ? 'input_schema'
        : 'parameters';
    final parameters = function[schemaKey] as Map;
    final properties = parameters['properties'] as Map;
    if (!properties.containsKey('item_id')) return tool;
    final description = function['description'];
    final fileFunction = <String, dynamic>{
      ...function.cast<String, dynamic>(),
      // Our own composed text becomes a fixed path-only description; a user's
      // schema override never contains the recall text and stays untouched.
      'description':
          description is String && !description.contains(recallDescription)
          ? description
          : pathOnlyDescription,
      schemaKey: <String, dynamic>{
        ...parameters.cast<String, dynamic>(),
        'properties': <String, dynamic>{
          for (final entry in properties.entries)
            if (entry.key != 'item_id' && entry.key != 'offset')
              entry.key as String: entry.value,
        },
        'required': ['path'],
      },
    };
    return wrapped ? {...tool, 'function': fileFunction} : fileFunction;
  }
}
