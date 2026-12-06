import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/custom_test_tool.dart';

void main() {
  test('a fixed JSON payload may be any JSON value', () {
    for (final payload in ['[1,2]', 'null', '3', '"text"', '{"a":1}']) {
      expect(isValidJson(payload), isTrue, reason: payload);
      final tool = CustomTestTool(
        id: 't',
        name: 'tool_t',
        enabled: true,
        resultMode: CustomTestToolResultMode.fixedJson,
        fixedPayload: payload,
      );
      expect(tool.validate(), isNull, reason: payload);
    }
  });

  test('an unparsable fixed JSON payload is rejected', () {
    const tool = CustomTestTool(
      id: 't',
      name: 'tool_t',
      resultMode: CustomTestToolResultMode.fixedJson,
      fixedPayload: '{oops}',
    );
    expect(tool.validate(), 'invalidJson');
  });

  test('name, reserved name and argument validation', () {
    expect(
      const CustomTestTool(id: 't', name: 'has space').validate(),
      'invalidName',
    );
    expect(
      const CustomTestTool(id: 't', name: 'search_web').validate(),
      'reservedName',
    );
    expect(
      const CustomTestTool(
        id: 't',
        name: 'tool_t',
        params: [CustomTestToolParam(name: '1bad')],
      ).validate(),
      'invalidParam',
    );
    expect(
      const CustomTestTool(
        id: 't',
        name: 'tool_t',
        params: [
          CustomTestToolParam(name: 'a'),
          CustomTestToolParam(name: 'a'),
        ],
      ).validate(),
      'duplicateParam',
    );
  });

  test('a generated result requires a selected model', () {
    expect(
      const CustomTestTool(
        id: 't',
        name: 'tool_t',
        resultMode: CustomTestToolResultMode.modelJson,
      ).validate(),
      'missingModel',
    );
  });

  test('several tools survive a json round trip in order', () {
    const tools = [
      CustomTestTool(
        id: 'a',
        name: 'tool_a',
        enabled: true,
        params: [
          CustomTestToolParam(
            name: 'city',
            type: CustomTestToolParamType.string,
            description: 'City name',
            required: true,
          ),
        ],
        resultMode: CustomTestToolResultMode.modelText,
        modelProviderKey: 'p',
        modelId: 'm',
      ),
      CustomTestTool(id: 'b', name: 'tool_b'),
    ];
    final decoded = CustomTestTool.listFromJson(
      tools.map((tool) => tool.toJson()).toList(),
    );
    expect(decoded, tools);
    expect(decoded.first.params.single.required, isTrue);
    expect(decoded.first.params.single.type, CustomTestToolParamType.string);
  });

  test('list validation counts every entry, enabled or not', () {
    const tools = [
      CustomTestTool(id: 'a', name: 'tool_a'),
      CustomTestTool(id: 'b', name: 'tool_a'),
    ];
    expect(validateCustomToolList(tools), 'sameName');
    const sameId = [
      CustomTestTool(id: 'a', name: 'tool_a'),
      CustomTestTool(id: 'a', name: 'tool_b'),
    ];
    expect(validateCustomToolList(sameId), 'sameId');
    const searchClash = [CustomTestTool(id: 'a', name: 'search_web')];
    expect(validateCustomToolList(searchClash), 'sameName');
    expect(validateCustomToolList(const []), isNull);
  });

  test('only enabled and valid tools are declared', () {
    const tools = [
      CustomTestTool(id: 'a', name: 'tool_a', enabled: true),
      CustomTestTool(id: 'b', name: 'tool_b'),
      CustomTestTool(id: 'c', name: 'bad name', enabled: true),
    ];
    expect(enabledCustomTools(tools).map((tool) => tool.id), ['a']);
  });

  test('the local-test alias names work', () {
    const tool = LocalTestToolConfig(
      id: 'a',
      name: 'tool_a',
      params: [LocalTestToolParam(name: 'q')],
      resultMode: LocalTestToolResultMode.fixedText,
      fixedPayload: 'hello',
    );
    expect(tool.validate(), isNull);
    expect(tool.params.single.name, 'q');
  });

  test('decodeJsonValue reports invalid JSON through the fallback', () {
    expect(decodeJsonValue('[1]'), [1]);
    expect(decodeJsonValue('nope', fallback: 'fallback'), 'fallback');
    expect(decodeJsonValue('   ', fallback: null), isNull);
  });
}
