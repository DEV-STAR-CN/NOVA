// R3 独立验证 — 多条自定义测试工具（lead 追加要求）
//
// 要求：独立单条 DevSearchConfig、多条 LocalTestToolConfig（稳定 ID、各自
// schema/配置，生成文本或 JSON）。断言两条以上可并存、启停互不影响、与 DEV
// 搜索选择无绑定。
//
// 口径以 r3-engine 的 canonical 版为准：
//   - 校验层对**全部**条目去重（enabled 与否都算，并与固定名 'search_web' 去重）
//   - 声明层 `enabledCustomTools` 只输出 enabled && validate()==null
//   - fixedJson 接受**任意合法 JSON**（对象/数组/标量/null）
//   - DEV 工具名固定 'search_web'，自定义工具不得占用
//
// 只依赖纯模型，不启动 Flutter、不读偏好、不发请求。

import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/services/tools/virtual_tools/custom_test_tool.dart';
import 'package:Kelivo/features/home/services/built_in_tool_names.dart';

const String searchToolName = 'search_web';

CustomTestTool tool({
  required String id,
  required String name,
  bool enabled = true,
  CustomTestToolResultMode mode = CustomTestToolResultMode.fixedText,
  String payload = 'ok',
  List<CustomTestToolParam> params = const <CustomTestToolParam>[],
  String? providerKey,
  String? modelId,
}) => CustomTestTool(
  id: id,
  name: name,
  enabled: enabled,
  params: params,
  resultMode: mode,
  fixedPayload: payload,
  modelProviderKey: providerKey,
  modelId: modelId,
);

void main() {
  group('多条工具可并存', () {
    test('two independent tools validate together', () {
      final tools = <CustomTestTool>[
        tool(id: 't1', name: 'lookup_docs'),
        tool(id: 't2', name: 'lookup_prices'),
      ];
      expect(tools.map((t) => t.validate()), everyElement(isNull));
      expect(validateCustomToolList(tools), isNull);
    });

    test('three tools keep their own argument schemas', () {
      final tools = <CustomTestTool>[
        tool(
          id: 't1',
          name: 'a_tool',
          params: const <CustomTestToolParam>[
            CustomTestToolParam(name: 'q', required: true),
          ],
        ),
        tool(
          id: 't2',
          name: 'b_tool',
          mode: CustomTestToolResultMode.fixedJson,
          payload: '{"result": 1}',
          params: const <CustomTestToolParam>[
            CustomTestToolParam(
              name: 'count',
              type: CustomTestToolParamType.integer,
            ),
          ],
        ),
        tool(
          id: 't3',
          name: 'c_tool',
          params: const <CustomTestToolParam>[
            CustomTestToolParam(
              name: 'flag',
              type: CustomTestToolParamType.boolean,
            ),
            CustomTestToolParam(
              name: 'tags',
              type: CustomTestToolParamType.array,
            ),
          ],
        ),
      ];
      expect(validateCustomToolList(tools), isNull);
      expect(tools[0].params.map((p) => p.name), <String>['q']);
      expect(tools[1].params.map((p) => p.name), <String>['count']);
      expect(tools[2].params.map((p) => p.name), <String>['flag', 'tags']);
      // schema 片段各自成型
      expect(tools[0].params.single.toSchema()['type'], 'string');
      expect(tools[1].params.single.toSchema()['type'], 'integer');
    });

    test('several tools survive a list round trip in order', () {
      final tools = <CustomTestTool>[
        tool(id: 'alpha-1', name: 'x_tool'),
        tool(id: 'beta-2', name: 'y_tool', enabled: false),
      ];
      final restored = CustomTestTool.listFromJson(
        tools.map((t) => t.toJson()).toList(),
      );
      expect(restored.map((t) => t.id), <String>['alpha-1', 'beta-2']);
      expect(restored.map((t) => t.name), <String>['x_tool', 'y_tool']);
      expect(restored.map((t) => t.enabled), <bool>[true, false]);
      expect(restored, tools);
    });
  });

  group('启停互不影响', () {
    test('disabling one tool leaves the other enabled', () {
      final a = tool(id: 't1', name: 'a_tool');
      final b = tool(id: 't2', name: 'b_tool');
      final disabledB = b.copyWith(enabled: false);
      expect(a.enabled, isTrue);
      expect(disabledB.enabled, isFalse);
      expect(validateCustomToolList(<CustomTestTool>[a, disabledB]), isNull);
    });

    test('toggling enabled rewrites no other field', () {
      final original = tool(
        id: 't1',
        name: 'a_tool',
        mode: CustomTestToolResultMode.fixedJson,
        payload: '{"result": "x"}',
        params: const <CustomTestToolParam>[
          CustomTestToolParam(name: 'q', required: true),
        ],
      );
      final toggled = original.copyWith(enabled: false);
      expect(toggled.id, original.id);
      expect(toggled.name, original.name);
      expect(toggled.resultMode, original.resultMode);
      expect(toggled.fixedPayload, original.fixedPayload);
      expect(toggled.params, original.params);
      expect(toggled.systemTemplate, original.systemTemplate);
      expect(toggled.userTemplate, original.userTemplate);
    });

    test('toggling one never makes another collide or stop colliding', () {
      // 校验层对全部条目去重：停用不会消除同名校验结论。
      final tools = <CustomTestTool>[
        tool(id: 't1', name: 'same_tool'),
        tool(id: 't2', name: 'same_tool', enabled: false),
      ];
      expect(validateCustomToolList(tools), 'sameName');
      expect(
        validateCustomToolList(<CustomTestTool>[tools[0], tools[1].copyWith(enabled: true)]),
        'sameName',
      );
    });

    test('a disabled tool keeps validating like an enabled one', () {
      final bad = tool(id: 't1', name: 'bad name!');
      expect(bad.validate(), 'invalidName');
      expect(bad.copyWith(enabled: false).validate(), 'invalidName');
    });

    test('only enabled and valid tools are declared', () {
      final tools = <CustomTestTool>[
        tool(id: 't1', name: 'on_tool'),
        tool(id: 't2', name: 'off_tool', enabled: false),
        tool(id: 't3', name: 'broken name'),
        tool(id: 't4', name: 'json_tool', mode: CustomTestToolResultMode.fixedJson, payload: '{"ok":1}'),
      ];
      final declared = enabledCustomTools(tools);
      expect(declared.map((t) => t.name), <String>['on_tool', 'json_tool']);
    });
  });

  group('与 DEV 搜索选择无绑定', () {
    test('a custom tool payload carries no engine or selection fields', () {
      final json = tool(id: 't1', name: 'a_tool').toJson();
      for (final key in <String>[
        'preferredEngineId',
        'networkSearchEnabled',
        'engine',
        'searchServiceSelected',
        'searchServices',
      ]) {
        expect(json.containsKey(key), isFalse, reason: 'unexpected $key');
      }
    });

    test('the preference key is its own store', () {
      expect(CustomTestTool.preferenceKey, 'custom_test_tools_v1');
    });

    test('the DEV search name is reserved by default', () {
      // 默认 searchToolName 就是固定的 search_web：自定义工具不得占用。
      final tools = <CustomTestTool>[tool(id: 't1', name: searchToolName)];
      expect(validateCustomToolList(tools), 'sameName');
      // 显式解除绑定后才允许（说明绑定只是名字，不是引擎选择）。
      expect(validateCustomToolList(tools, searchToolName: null), isNull);
    });

    test('an unrelated search name does not collide', () {
      final tools = <CustomTestTool>[tool(id: 't1', name: 'dev_search')];
      expect(validateCustomToolList(tools), isNull);
      expect(
        validateCustomToolList(tools, searchToolName: 'dev_search'),
        'sameName',
      );
    });

    test('a stored tool is unaffected by any engine choice', () {
      final before = tool(id: 't1', name: 'a_tool');
      expect(CustomTestTool.fromJson(before.toJson()), before);
    });
  });

  group('结果模式：文本与 JSON 各自校验', () {
    test('fixed text accepts braces without JSON validation', () {
      final t = tool(
        id: 't1',
        name: 'a_tool',
        mode: CustomTestToolResultMode.fixedText,
        payload: 'not json { at all',
      );
      expect(t.validate(), isNull);
      expect(t.wantsJson, isFalse);
    });

    test('fixed JSON accepts any valid JSON value', () {
      for (final payload in <String>[
        '{"result": "ok"}',
        '[1, 2, 3]',
        '"plain string"',
        '42',
        'null',
        'true',
      ]) {
        final t = tool(
          id: 't1',
          name: 'a_tool',
          mode: CustomTestToolResultMode.fixedJson,
          payload: payload,
        );
        expect(t.validate(), isNull, reason: 'should accept: $payload');
      }
    });

    test('fixed JSON rejects a non-JSON payload', () {
      for (final payload in <String>['', '   ', '{broken', 'plain text']) {
        final t = tool(
          id: 't1',
          name: 'a_tool',
          mode: CustomTestToolResultMode.fixedJson,
          payload: payload,
        );
        expect(t.validate(), 'invalidJson', reason: 'should reject: "$payload"');
      }
    });

    test('generated modes need a model and report their format', () {
      final text = tool(
        id: 't1',
        name: 'a_tool',
        mode: CustomTestToolResultMode.modelText,
      );
      expect(text.usesModel, isTrue);
      expect(text.validate(), 'missingModel');
      expect(text.wantsJson, isFalse);

      final json = tool(
        id: 't2',
        name: 'b_tool',
        mode: CustomTestToolResultMode.modelJson,
        providerKey: 'openai',
        modelId: 'gpt-4.1',
      );
      expect(json.validate(), isNull);
      expect(json.wantsJson, isTrue);
      expect(json.modelKey, 'openai::gpt-4.1');
    });

    test('one failed attempt budget is shared by every mode', () {
      expect(CustomTestTool.maxOutputAttempts, 2);
    });
  });

  group('JSON 辅助函数', () {
    test('isValidJson accepts any JSON value and rejects the rest', () {
      expect(isValidJson('{"a": 1}'), isTrue);
      expect(isValidJson('  {"a": 1}  '), isTrue);
      expect(isValidJson('[1]'), isTrue);
      expect(isValidJson('"text"'), isTrue);
      expect(isValidJson('42'), isTrue);
      expect(isValidJson('null'), isTrue);
      expect(isValidJson('true'), isTrue);
      expect(isValidJson('plain'), isFalse);
      expect(isValidJson('{broken'), isFalse);
      expect(isValidJson(''), isFalse);
      expect(isValidJson('   '), isFalse);
    });

    test('decodeJsonValue falls back only when the text is not JSON', () {
      expect(decodeJsonValue('{"a": 1}'), <String, dynamic>{'a': 1});
      expect(decodeJsonValue('[1,2]'), <dynamic>[1, 2]);
      expect(decodeJsonValue('42'), 42);
      expect(decodeJsonValue('null', fallback: 'fb'), isNull);
      expect(decodeJsonValue('not json', fallback: 'fb'), 'fb');
      expect(decodeJsonValue('', fallback: 'fb'), 'fb');
    });
  });

  group('声明层约束', () {
    test('a built-in name is reserved', () {
      expect(
        tool(id: 't1', name: BuiltInToolNames.all.first).validate(),
        'reservedName',
      );
    });

    test('duplicate argument names are rejected', () {
      final t = tool(
        id: 't1',
        name: 'a_tool',
        params: const <CustomTestToolParam>[
          CustomTestToolParam(name: 'q'),
          CustomTestToolParam(name: 'q'),
        ],
      );
      expect(t.validate(), 'duplicateParam');
    });

    test('an invalid argument name is rejected', () {
      final t = tool(
        id: 't1',
        name: 'a_tool',
        params: const <CustomTestToolParam>[
          CustomTestToolParam(name: '1bad'),
        ],
      );
      expect(t.validate(), 'invalidParam');
    });

    test('duplicate ids and duplicate names are reported separately', () {
      expect(
        validateCustomToolList(<CustomTestTool>[
          tool(id: 'same', name: 'a_tool'),
          tool(id: 'same', name: 'b_tool'),
        ]),
        'sameId',
      );
      expect(
        validateCustomToolList(<CustomTestTool>[
          tool(id: 'one', name: 'a_tool'),
          tool(id: 'two', name: 'a_tool'),
        ]),
        'sameName',
      );
    });

    test('empty ids do not collide', () {
      expect(
        validateCustomToolList(<CustomTestTool>[
          tool(id: '', name: 'a_tool'),
          tool(id: '', name: 'b_tool'),
        ]),
        isNull,
      );
    });
  });
}
