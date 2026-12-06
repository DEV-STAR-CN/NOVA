import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/custom_test_tool.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/dev_search_config.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_definitions.dart';

void main() {
  test('the DEV descriptor reuses the native search name', () {
    const search = DevSearchConfig(
      enabled: true,
      modelProviderKey: 'p',
      modelId: 'm',
    );
    final rows = describeVirtualTools(search: search);
    final row = rows.single;
    expect(row.id, devSearchToolId);
    expect(row.id, 'dev_search');
    expect(row.toolName, 'search_web');
    expect(row.enabled, isTrue);
    expect(row.simulated, isTrue);
    expect(row.description, isNotEmpty);
  });

  test('custom tools get stable ids and keep their stored order', () {
    const tools = [
      CustomTestTool(id: 'a', name: 'tool_a', enabled: true),
      CustomTestTool(id: 'b', name: 'tool_b'),
    ];
    final rows = describeVirtualTools(
      search: const DevSearchConfig(),
      custom: tools,
    );
    expect(rows.map((row) => row.id), [
      'dev_search',
      'dev_tool_a',
      'dev_tool_b',
    ]);
    expect(rows.last.enabled, isFalse);
  });

  test('a custom declaration follows the argument schema', () {
    const tool = CustomTestTool(
      id: 'a',
      name: 'tool_a',
      description: 'Does a thing',
      params: [
        CustomTestToolParam(
          name: 'city',
          type: CustomTestToolParamType.string,
          description: 'City name',
          required: true,
        ),
        CustomTestToolParam(
          name: 'limit',
          type: CustomTestToolParamType.integer,
        ),
      ],
    );
    final definition = buildCustomToolDefinition(tool);
    final function = definition['function'] as Map;
    expect(function['name'], 'tool_a');
    expect(function['description'], 'Does a thing');
    final parameters = function['parameters'] as Map;
    expect(parameters['required'], ['city']);
    final properties = parameters['properties'] as Map;
    expect((properties['city'] as Map)['description'], 'City name');
    expect((properties['limit'] as Map)['type'], 'integer');
  });

  test('the DEV declaration is the untouched native one', () {
    const config = DevSearchConfig();
    expect(buildDevSearchDefinition(config), DevSearchConfig.definition);
  });

  test('only usable enabled tools are declared', () {
    const search = DevSearchConfig(
      enabled: true,
      modelProviderKey: 'p',
      modelId: 'm',
    );
    const tools = [
      CustomTestTool(id: 'a', name: 'tool_a', enabled: true),
      CustomTestTool(id: 'b', name: 'tool_b'),
      CustomTestTool(id: 'c', name: 'bad name', enabled: true),
    ];
    final definitions = enabledVirtualToolDefinitions(
      search: search,
      custom: tools,
    );
    expect(definitions.map((def) => (def['function'] as Map)['name']), [
      'search_web',
      'tool_a',
    ]);
    final none = enabledVirtualToolDefinitions(
      search: const DevSearchConfig(modelProviderKey: 'p', modelId: 'm'),
      custom: tools,
    );
    expect(none.map((def) => (def['function'] as Map)['name']), ['tool_a']);
    final noModel = enabledVirtualToolDefinitions(
      search: const DevSearchConfig(enabled: true),
      custom: const [],
    );
    expect(noModel, isEmpty);
  });
}
