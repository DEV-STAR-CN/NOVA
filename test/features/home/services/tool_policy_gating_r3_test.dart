// R3 独立验证 — 策略作用域：只禁抓取，不动无关工具
//
// 依据 r3-dispatch 的 P1 终态：
//   - 抓取剥离按 **provenance**：`blockedFetchToolNames` = {fetch_url, browser,
//     内置 inmemory MCP 的 exposed names}；用户 MCP 的 `kelivo_fetch` 保留
//   - DEV 选中时 `hostedSearchAllowed=false` → 托管 search 也移除
//   - `pinnedDeclarations` 保证 canonical `search_web` 恰好出现一次
//   - DEV 执行 allow-list 用 **schema 指纹**：同名不同 schema 一律丢弃
//   - 普通聊天（未选 DEV）：`ToolPolicySnapshot.chat`，`apply` 原样返回
//
// 纯函数 + 现有 widget harness，全程离线。

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/models/tool_policy.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/mcp_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/tool_request_policy.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/mcp/mcp_tool_service.dart';
import 'package:Kelivo/core/services/search/search_tool_service.dart';
import 'package:Kelivo/core/services/search/web_fetch_service.dart';
import 'package:Kelivo/core/services/search/web_fetch_tool_service.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/dev_search_config.dart';
import 'package:Kelivo/features/home/services/tool_handler_service.dart';

import '../../../support/business_test_harness.dart';

DevSearchConfig devConfig() => const DevSearchConfig(
  enabled: true,
  modelProviderKey: 'openai',
  modelId: 'test-model',
);

Map<String, dynamic> fn(
  String name, {
  Map<String, dynamic>? parameters,
}) => <String, dynamic>{
  'type': 'function',
  'function': <String, dynamic>{
    'name': name,
    'parameters':
        parameters ??
        <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{},
        },
  },
};

String nameOfTool(Object? tool) {
  if (tool is! Map) return '';
  final function = tool['function'];
  if (function is Map) {
    final name = function['name'];
    if (name is String) return name;
  }
  final name = tool['name'];
  return name is String ? name : '';
}

List<String> namesOf(Map<String, dynamic> body) {
  final tools = body['tools'];
  if (tools is! List) return const <String>[];
  return [for (final tool in tools) nameOfTool(tool)];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ToolPolicySnapshot — 纯模型', () {
    test('a normal chat turn restricts nothing', () {
      const policy = ToolPolicySnapshot.chat;
      expect(policy.isUnrestricted, isTrue);
      expect(policy.isDevExecution, isFalse);
      expect(policy.webFetchAllowed, isTrue);
      expect(policy.hostedSearchAllowed, isTrue);
      expect(policy.blockedFetchToolNames, isEmpty);
      expect(policy.allowsName(WebFetchToolService.toolName), isTrue);
      expect(policy.allowsName('mcp__anything'), isTrue);
    });

    test('a DEV execution with web access allows exactly the search tool', () {
      final policy = ToolPolicies.devExecution(webAccess: true);
      expect(policy.isDevExecution, isTrue);
      expect(policy.isUnrestricted, isFalse);
      expect(policy.webFetchAllowed, isFalse);
      expect(policy.allowsName(SearchToolService.toolName), isTrue);
      expect(policy.allowsName(WebFetchToolService.toolName), isFalse);
      expect(policy.allowsName('mcp__anything'), isFalse);
      expect(policy.allowsName('create_memory'), isFalse);
      // 携带 schema 指纹与 canonical pinned 声明
      expect(
        policy.allowedDeclarationFingerprints?.keys,
        <String>[SearchToolService.toolName],
      );
      expect(
        policy.pinnedDeclarations?.keys,
        <String>[SearchToolService.toolName],
      );
    });

    test('a DEV execution without web access allows no tool at all', () {
      final policy = ToolPolicies.devExecution(webAccess: false);
      expect(policy.allowsName(SearchToolService.toolName), isFalse);
      expect(policy.allowsName('anything'), isFalse);
      expect(policy.allowedDeclarationFingerprints, isNull);
      expect(policy.pinnedDeclarations, isNull);
    });

    test('the DEV allow-list is an exact name match', () {
      final policy = ToolPolicies.devExecution(webAccess: true);
      expect(policy.allowsName('search_web'), isTrue);
      expect(policy.allowsName('Search_Web'), isFalse);
      expect(policy.allowsName('search_web2'), isFalse);
      expect(policy.allowsName(''), isFalse);
    });

    test('two snapshots with the same allow-list carry the same fields', () {
      final a = ToolPolicies.devExecution(webAccess: true);
      final b = ToolPolicies.devExecution(webAccess: true);
      expect(a.allowedToolNames, b.allowedToolNames);
      expect(a.allowedDeclarationFingerprints, b.allowedDeclarationFingerprints);
      expect(a.pinnedDeclarations?.keys, b.pinnedDeclarations?.keys);
      expect(a.isDevExecution, b.isDevExecution);
      // 关掉网络访问的快照在语义上不同
      expect(ToolPolicies.devExecution(webAccess: false).allowedToolNames, isEmpty);
    });
  });

  group('普通聊天：不剥离任何东西', () {
    test('no DEV selection is the plain chat policy', () {
      final policy = ToolPolicies.chat();
      expect(policy, ToolPolicySnapshot.chat);
      expect(policy.isUnrestricted, isTrue);
    });

    test('apply returns the very same body object', () {
      final body = <String, dynamic>{
        'tools': <dynamic>[fn(WebFetchToolService.toolName)],
      };
      expect(
        identical(ToolRequestPolicy.apply(body, ToolPolicySnapshot.chat), body),
        isTrue,
      );
    });
  });

  group('DEV 选中：抓取与托管搜索一起让位', () {
    test('the snapshot blocks only proven fetch capabilities', () {
      final policy = ToolPolicies.chat(
        devSearch: devConfig(),
        builtInFetchToolNames: <String>{'kelivo_fetch'},
      );
      expect(policy.webFetchAllowed, isFalse);
      expect(policy.hostedSearchAllowed, isFalse);
      expect(policy.blockedFetchToolNames, <String>{
        WebFetchToolService.toolName,
        ToolFetchClassifier.browserToolName,
        'kelivo_fetch',
      });
      expect(
        policy.pinnedDeclarations!.keys,
        <String>[SearchToolService.toolName],
      );
    });

    test('a user MCP kelivo_fetch survives when no built-in route owns it', () {
      final policy = ToolPolicies.chat(devSearch: devConfig());
      // 只按 provenance 填充：没有内置 exposed name 时 kelivo_fetch 不在阻断集
      expect(policy.blockedFetchToolNames, isNot(contains('kelivo_fetch')));
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[fn('kelivo_fetch')],
        },
        policy,
      );
      // 抓取剥离生效，但 canonical search_web 会被 pin 上
      expect(namesOf(out), <String>['kelivo_fetch', SearchToolService.toolName]);
    });

    test('a built-in kelivo_fetch is removed', () {
      final policy = ToolPolicies.chat(
        devSearch: devConfig(),
        builtInFetchToolNames: <String>{'kelivo_fetch'},
      );
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[fn('kelivo_fetch')],
        },
        policy,
      );
      // 内置抓取被移除；canonical search 被 pin 回来
      expect(namesOf(out), <String>[SearchToolService.toolName]);
    });

    test('fetch, browser and hosted readers are removed; others stay', () {
      final policy = ToolPolicies.chat(
        devSearch: devConfig(),
        builtInFetchToolNames: <String>{'kelivo_fetch'},
      );
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[
            fn(WebFetchToolService.toolName),
            fn(ToolFetchClassifier.browserToolName),
            fn('kelivo_fetch'),
            <String, dynamic>{'type': 'web_fetch'},
            <String, dynamic>{'type': 'openrouter:web_fetch'},
            <String, dynamic>{'urlContext': <String, dynamic>{}},
            fn('mcp__database__query'),
            fn('my_custom_test_tool'),
            fn('read_file'),
          ],
        },
        policy,
      );
      expect(namesOf(out), <String>[
        'mcp__database__query',
        'my_custom_test_tool',
        'read_file',
        SearchToolService.toolName,
      ]);
    });

    test('hosted search is replaced by the pinned client search', () {
      final policy = ToolPolicies.chat(devSearch: devConfig());
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[
            <String, dynamic>{'type': 'web_search'},
            <String, dynamic>{'type': 'openrouter:web_search'},
          ],
        },
        policy,
      );
      // 托管 search 被移除，canonical search_web 被补上且只有一条
      expect(namesOf(out), <String>[SearchToolService.toolName]);
    });

    test('a dropped tools list still gets the pinned declaration', () {
      final policy = ToolPolicies.chat(devSearch: devConfig());
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[<String, dynamic>{'type': 'web_search'}],
        },
        policy,
      );
      expect(namesOf(out), <String>[SearchToolService.toolName]);
    });

    test('a turn that never declared search does not gain one', () {
      final policy = ToolPolicies.chat(
        devSearch: devConfig(),
        searchDeclared: false,
      );
      expect(policy.pinnedDeclarations, isNull);
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[fn(WebFetchToolService.toolName)],
        },
        policy,
      );
      expect(namesOf(out), isEmpty);
    });

    test('duplicate pinned declarations collapse to one', () {
      final policy = ToolPolicies.chat(devSearch: devConfig());
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[
            fn(SearchToolService.toolName),
            fn(
              SearchToolService.toolName,
              parameters: <String, dynamic>{
                'type': 'object',
                'properties': <String, dynamic>{
                  'q': <String, dynamic>{'type': 'string'},
                },
              },
            ),
          ],
        },
        policy,
      );
      expect(
        namesOf(out).where((n) => n == SearchToolService.toolName),
        hasLength(1),
      );
    });

    test('a pinned declaration replaces a foreign same-name declaration', () {
      final policy = ToolPolicies.chat(devSearch: devConfig());
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[
            fn(
              SearchToolService.toolName,
              parameters: <String, dynamic>{
                'type': 'object',
                'properties': <String, dynamic>{
                  'q': <String, dynamic>{'type': 'string'},
                },
              },
            ),
          ],
        },
        policy,
      );
      final tools = out['tools'] as List;
      expect(tools, hasLength(1));
      final declaration = tools.single as Map;
      expect(
        declaration,
        SearchToolService.getToolDefinition(),
        reason: 'the canonical declaration wins',
      );
    });
  });

  group('DEV 执行模型：wire 只留受控搜索', () {
    test('the exact declaration survives its own allow-list', () {
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[SearchToolService.getToolDefinition()],
        },
        ToolPolicies.devExecution(webAccess: true),
      );
      expect(out['tools'] as List, hasLength(1));
    });

    test('a foreign function reusing the name with another schema is dropped', () {
      final explicit = SearchToolService.getToolDefinition();
      final foreign = fn(
        SearchToolService.toolName,
        parameters: <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'q': <String, dynamic>{'type': 'string'},
          },
          'required': <String>['q'],
        },
      );
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[explicit, foreign],
        },
        ToolPolicies.devExecution(webAccess: true),
      );
      final tools = out['tools'] as List;
      expect(tools, hasLength(1), reason: 'only the explicit declaration');
      expect(tools.single, explicit);
    });

    test('the canonical declaration is re-pinned when missing', () {
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[fn('mcp__database__query')],
        },
        ToolPolicies.devExecution(webAccess: true),
      );
      expect(namesOf(out), <String>[SearchToolService.toolName]);
    });

    test('no web access removes every tool and capability knob', () {
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[SearchToolService.getToolDefinition()],
          'tool_choice': <String, dynamic>{
            'type': 'function',
            'name': SearchToolService.toolName,
          },
          'plugins': <dynamic>[<String, dynamic>{'id': 'x'}],
          'web_search_options': <String, dynamic>{},
          'include': <dynamic>['web_search_call.action.sources', 'other'],
        },
        ToolPolicies.devExecution(webAccess: false),
      );
      expect(out.containsKey('tools'), isFalse);
      expect(out.containsKey('tool_choice'), isFalse);
      expect(out.containsKey('plugins'), isFalse);
      expect(out.containsKey('web_search_options'), isFalse);
      expect(out['include'], <String>['other']);
    });

    test('a tool_choice naming a dropped function is removed', () {
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[SearchToolService.getToolDefinition()],
          'tool_choice': <String, dynamic>{
            'type': 'function',
            'name': 'mcp__database__query',
          },
        },
        ToolPolicies.devExecution(webAccess: true),
      );
      // 不变量：保留下来的 tool_choice 绝不能指向已被移除的函数
      final choice = out['tool_choice'];
      expect(choice?.toString() ?? '', isNot(contains('mcp__database__query')));
    });

    test('a Gemini wrapper keeps only allowed inner declarations', () {
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[
            <String, dynamic>{
              'functionDeclarations': <dynamic>[
                <String, dynamic>{
                  'name': SearchToolService.toolName,
                  'parameters': <String, dynamic>{
                    'type': 'object',
                    'properties': <String, dynamic>{
                      'query': <String, dynamic>{'type': 'string'},
                    },
                  },
                },
                <String, dynamic>{'name': 'my_custom_tool'},
              ],
            },
          ],
        },
        ToolPolicies.devExecution(webAccess: true),
      );
      // 不变量：非白名单的内层声明不得存活，wire 上恰好一条 canonical search
      expect(namesOf(out), <String>[SearchToolService.toolName]);
      for (final tool in out['tools'] as List) {
        final inner = (tool as Map)['functionDeclarations'];
        if (inner is List) {
          for (final declaration in inner) {
            expect(
              (declaration as Map)['name'],
              SearchToolService.toolName,
              reason: 'a foreign inner declaration must not survive',
            );
          }
        }
      }
    });

    test('an empty Gemini wrapper is dropped entirely', () {
      final out = ToolRequestPolicy.apply(
        <String, dynamic>{
          'tools': <dynamic>[
            <String, dynamic>{
              'functionDeclarations': <dynamic>[
                <String, dynamic>{'name': 'my_custom_tool'},
              ],
            },
          ],
        },
        ToolPolicies.devExecution(webAccess: true),
      );
      // 内层全被移除后该条目消失，canonical search 被重新钉上
      expect(namesOf(out), <String>[SearchToolService.toolName]);
      for (final tool in out['tools'] as List) {
        expect(
          (tool as Map).containsKey('functionDeclarations'),
          isFalse,
          reason: 'the empty Gemini wrapper must not survive',
        );
      }
    });
  });

  group('抓取分类器只认已知标识', () {
    test('the client, built-in MCP and browser fetch tools are known', () {
      expect(
        ToolFetchClassifier.isClientFetchName(WebFetchToolService.toolName),
        isTrue,
      );
      expect(
        ToolFetchClassifier.isClientFetchName(
          ToolFetchClassifier.builtInFetchServerToolName,
        ),
        isTrue,
      );
      expect(
        ToolFetchClassifier.isClientFetchName(
          ToolFetchClassifier.browserToolName,
        ),
        isTrue,
      );
    });

    test('a user MCP server is never classified by its name', () {
      for (final name in <String>[
        'my_fetch',
        'fetch_page',
        'web_reader',
        'search_web',
        'kelivo_fetch_extra',
        '',
      ]) {
        expect(
          ToolFetchClassifier.isClientFetchName(name),
          isFalse,
          reason: 'must not classify $name',
        );
      }
    });

    test('hosted fetch types are recognised, hosted search is not', () {
      for (final type in <String>[
        'web_fetch',
        'web_fetch_preview',
        'web_fetch_20250124',
        'web_fetch:beta',
        'openrouter:web_fetch',
        'url_context',
        'urlContext',
      ]) {
        expect(
          ToolFetchClassifier.isHostedFetchType(type),
          isTrue,
          reason: 'should classify $type',
        );
      }
      for (final type in <String>[
        'web_search',
        'web_search_preview',
        'code_execution',
        '',
      ]) {
        expect(
          ToolFetchClassifier.isHostedFetchType(type),
          isFalse,
          reason: 'must not classify $type',
        );
      }
    });

    test('Gemini hosted fetch keys and entries are recognised', () {
      expect(ToolFetchClassifier.isHostedFetchKey('urlContext'), isTrue);
      expect(ToolFetchClassifier.isHostedFetchKey('url_context'), isTrue);
      expect(ToolFetchClassifier.isHostedFetchKey('googleSearch'), isFalse);
      expect(
        ToolFetchClassifier.isHostedFetchEntry(<dynamic, dynamic>{
          'urlContext': <String, dynamic>{},
        }),
        isTrue,
      );
      expect(
        ToolFetchClassifier.isHostedFetchEntry(<dynamic, dynamic>{
          'type': 'web_fetch',
        }),
        isTrue,
      );
      expect(
        ToolFetchClassifier.isHostedFetchEntry(<dynamic, dynamic>{
          'type': 'web_search',
        }),
        isFalse,
      );
    });
  });

  group('声明层基线：fetch_url 只在允许时出现', () {
    Future<ToolHandlerService> pumpHandler(WidgetTester tester) async {
      final assistants = AssistantProvider(
        preferences: createBusinessTestPreferences(),
      );
      final mcpProvider = McpProvider(
        preferences: createBusinessTestPreferences(),
      );
      final chat = ChatService();
      addTearDown(chat.dispose);
      addTearDown(assistants.dispose);
      addTearDown(mcpProvider.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ChatService>.value(value: chat),
            ChangeNotifierProvider<AssistantProvider>.value(value: assistants),
            ChangeNotifierProvider<McpProvider>.value(value: mcpProvider),
            ChangeNotifierProvider<McpToolService>.value(
              value: McpToolService(),
            ),
          ],
          child: const SizedBox.shrink(),
        ),
      );
      return ToolHandlerService(
        contextProvider: tester.element(find.byType(SizedBox)),
      );
    }

    String nameOf(Map<String, dynamic> definition) =>
        (definition['function'] as Map)['name'] as String;

    testWidgets('page reading off removes only the fetch tool', (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;
      await settings.setWebFetchMode(WebFetchMode.off);

      final service = await pumpHandler(tester);
      const assistant = Assistant(id: 'a1', name: 'A', searchEnabled: true);
      final names = service
          .buildToolDefinitions(
            settings,
            assistant,
            'openai',
            'gpt-4.1',
            false,
            isToolModel: (_, __) => true,
          )
          .map(nameOf);

      expect(names, contains(SearchToolService.toolName));
      expect(names, isNot(contains(WebFetchToolService.toolName)));
    });

    testWidgets('page reading on keeps both search and fetch', (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;
      await settings.setWebFetchMode(WebFetchMode.local);

      final service = await pumpHandler(tester);
      const assistant = Assistant(id: 'a1', name: 'A', searchEnabled: true);
      final names = service
          .buildToolDefinitions(
            settings,
            assistant,
            'openai',
            'gpt-4.1',
            false,
            isToolModel: (_, __) => true,
          )
          .map(nameOf);

      expect(names, contains(SearchToolService.toolName));
      expect(names, contains(WebFetchToolService.toolName));
    });

    testWidgets('a model without tools declares neither', (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;

      final service = await pumpHandler(tester);
      const assistant = Assistant(id: 'a1', name: 'A', searchEnabled: true);
      final names = service
          .buildToolDefinitions(
            settings,
            assistant,
            'openai',
            'gpt-4.1',
            false,
            isToolModel: (_, __) => false,
          )
          .map(nameOf);

      expect(names, isNot(contains(SearchToolService.toolName)));
      expect(names, isNot(contains(WebFetchToolService.toolName)));
    });

    testWidgets('an assistant without search declares neither', (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;
      await settings.setWebFetchMode(WebFetchMode.local);

      final service = await pumpHandler(tester);
      const assistant = Assistant(id: 'a1', name: 'A');
      final names = service
          .buildToolDefinitions(
            settings,
            assistant,
            'openai',
            'gpt-4.1',
            false,
            isToolModel: (_, __) => true,
          )
          .map(nameOf);

      expect(names, isNot(contains(SearchToolService.toolName)));
      expect(names, isNot(contains(WebFetchToolService.toolName)));
    });
  });
}



