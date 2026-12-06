import '../../../core/services/tools/virtual_tools/custom_test_tool.dart';

/// Function names of the custom test tools that already belong to another
/// declaration in the same request.
///
/// [builtInNames] covers the app's own tools, [probeNames] the tool
/// availability probe's read/write pair and [mcpNames] the routed names of the
/// MCP servers available to the current assistant. Two declarations with the
/// same function name would be ambiguous for the model, so the caller warns
/// instead of silently sending both.
///
/// The check is advisory: a name that only collides here still saves, because
/// the collision depends on the assistant and its MCP selection.
List<String> devToolNameConflicts({
  required List<CustomTestTool> tools,
  required Set<String> builtInNames,
  required Set<String> probeNames,
  required Set<String> mcpNames,
  String? searchToolName,
}) {
  final reserved = <String>{...builtInNames, ...probeNames, ...mcpNames};
  if (searchToolName != null) reserved.add(searchToolName);
  return [
    for (final tool in tools)
      if (reserved.contains(tool.name)) tool.name,
  ];
}

/// Names of the probe's two declared tools, or an empty set while it is off.
Set<String> probeToolNames({
  required bool enabled,
  required String readToolName,
  required String writeToolName,
}) {
  if (!enabled) return const <String>{};
  return <String>{readToolName, writeToolName};
}
