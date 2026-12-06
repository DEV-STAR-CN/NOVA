// Nova: declarations and descriptors of the virtual tools.
//
// The DEV search tool is the native `search_web` declaration, reused as is:
// its name, description and arguments are immutable. A custom test tool is
// declared from its own argument schema.

import 'custom_test_tool.dart';
import 'dev_search_config.dart';

/// Stable id of the DEV search entry in a tool list or a selection snapshot.
const String devSearchToolId = 'dev_search';

/// Stable id of one custom tool entry.
String customToolId(CustomTestTool tool) => 'dev_tool_${tool.id}';

/// One row the UI lists; runtime state is not part of it.
class VirtualToolDescriptor {
  const VirtualToolDescriptor({
    required this.id,
    required this.toolName,
    required this.description,
    required this.enabled,
    this.simulated = true,
  });

  /// Stable id, also used by the selection snapshot.
  final String id;

  /// Function name the model calls.
  final String toolName;

  final String description;

  final bool enabled;

  /// These tools prepare or fetch their result locally; the UI marks them.
  final bool simulated;

  Map<String, dynamic> toJson() => {
    'id': id,
    'toolName': toolName,
    'description': description,
    'enabled': enabled,
    'simulated': simulated,
  };
}

/// Description of the native search declaration.
String get devSearchDescription {
  final function = DevSearchConfig.definition['function'];
  if (function is Map) {
    final description = function['description'];
    if (description is String) return description;
  }
  return '';
}

/// Every configured entry, enabled or not, in a stable order: the DEV search
/// first, then custom tools in their stored order.
List<VirtualToolDescriptor> describeVirtualTools({
  DevSearchConfig? search,
  List<CustomTestTool> custom = const <CustomTestTool>[],
}) => [
  if (search != null)
    VirtualToolDescriptor(
      id: devSearchToolId,
      toolName: DevSearchConfig.toolName,
      description: devSearchDescription,
      enabled: search.enabled,
    ),
  for (final tool in custom)
    VirtualToolDescriptor(
      id: customToolId(tool),
      toolName: tool.name,
      description: tool.description,
      enabled: tool.enabled,
    ),
];

/// The DEV search declaration: reused unchanged from the native tool.
Map<String, dynamic> buildDevSearchDefinition(DevSearchConfig config) =>
    DevSearchConfig.definition;

/// Declaration of one custom tool from its own argument schema.
Map<String, dynamic> buildCustomToolDefinition(CustomTestTool tool) {
  final required = <String>[
    for (final param in tool.params)
      if (param.required) param.name,
  ];
  return {
    'type': 'function',
    'function': {
      'name': tool.name,
      'description': tool.description,
      'parameters': {
        'type': 'object',
        'properties': {
          for (final param in tool.params) param.name: param.toSchema(),
        },
        'required': required,
        'additionalProperties': false,
      },
    },
  };
}

/// Declarations offered to the model for the next generation: the DEV search
/// when it is on and usable, then every enabled custom tool that validates.
List<Map<String, dynamic>> enabledVirtualToolDefinitions({
  required DevSearchConfig search,
  List<CustomTestTool> custom = const <CustomTestTool>[],
}) => [
  if (search.enabled && search.validate() == null)
    buildDevSearchDefinition(search),
  for (final tool in enabledCustomTools(custom))
    buildCustomToolDefinition(tool),
];
