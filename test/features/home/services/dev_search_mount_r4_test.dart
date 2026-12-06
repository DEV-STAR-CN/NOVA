// R4 回归验证 — DEVsearch 开启时 search_web 挂载与执行路由
//
// 覆盖场景：
// 1. devSearch != null（开网 / 关网）且 supportsTools == true 时，即使
//    assistant.searchEnabled == false 且 hasBuiltInSearch == true：
//    - 声明层（buildToolDefinitions）仍挂载 search_web；
//    - 策略层（ToolPolicies.chat + ToolRequestPolicy.apply）pin 住 search_web，
//      同时禁止 fetch_url、browser、内置 fetch 与托管搜索；
//    - 执行层（buildToolCallHandler）将 search_web 路由至 _runDevSearch，
//      而不是被 assistant.searchEnabled == false 拦截为 tool_disabled。
// 2. devSearch == null 时行为与原先一致：
//    - assistant.searchEnabled == false 时不挂载且不执行 search_web；
//    - assistant.searchEnabled == true && hasBuiltInSearch == true 时不挂载 search_web；
//    - assistant.searchEnabled == true && hasBuiltInSearch == false 时正常挂载 search_web 与 fetch_url。
// 3. supportsTools == false 时，即使 devSearch != null 也不挂载 search_web。

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/mcp_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/tool_request_policy.dart';
import 'package:Kelivo/core/services/browser/browser_tools_service.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/mcp/mcp_tool_service.dart';
import 'package:Kelivo/core/services/media/media_generation_runner.dart';
import 'package:Kelivo/core/services/search/search_tool_service.dart';
import 'package:Kelivo/core/services/search/web_fetch_service.dart';
import 'package:Kelivo/core/services/search/web_fetch_tool_service.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/dev_search_config.dart';
import 'package:Kelivo/features/home/services/local_tools_service.dart';
import 'package:Kelivo/features/home/services/tool_handler_service.dart';

import '../../../support/business_test_harness.dart';

DevSearchConfig devConfig({
  bool networkSearchEnabled = false,
  String? modelProviderKey = 'openai',
  String? modelId = 'test-model',
}) => DevSearchConfig(
  enabled: true,
  networkSearchEnabled: networkSearchEnabled,
  modelProviderKey: modelProviderKey,
  modelId: modelId,
);

String nameOfDef(Map<String, dynamic> definition) =>
    ((definition['function'] as Map?)?['name'] ?? '') as String;

String nameOfWireTool(Object? tool) {
  if (tool is! Map) return '';
  final function = tool['function'];
  if (function is Map) {
    final name = function['name'];
    if (name is String) return name;
  }
  final name = tool['name'];
  return name is String ? name : '';
}

List<String> wireToolNames(Map<String, dynamic> body) {
  final tools = body['tools'];
  if (tools is! List) return const <String>[];
  return [for (final tool in tools) nameOfWireTool(tool)];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
          ChangeNotifierProvider<McpToolService>.value(value: McpToolService()),
          Provider<MediaGenerationRunner?>.value(value: null),
        ],
        child: const SizedBox.shrink(),
      ),
    );
    return ToolHandlerService(
      contextProvider: tester.element(find.byType(SizedBox)),
    );
  }

  group('DEVsearch 开启：declaration / pin / execution 完整链路', () {
    for (final networkEnabled in <bool>[false, true]) {
      testWidgets(
        'mounts search_web and blocks fetch/browser when networkSearchEnabled=$networkEnabled, '
        'even with assistant.searchEnabled=false and hasBuiltInSearch=true',
        (tester) async {
          final settings = SettingsProvider(createBusinessTestPreferences());
          addTearDown(settings.dispose);
          await settings.loaded;
          await settings.setWebFetchMode(WebFetchMode.local);

          final service = await pumpHandler(tester);
          const assistant = Assistant(
            id: 'a-dev',
            name: 'Dev',
            searchEnabled: false,
            localToolIds: <String>[LocalToolNames.browser],
          );
          final dev = devConfig(networkSearchEnabled: networkEnabled);
          final policy = ToolPolicies.chat(
            devSearch: dev,
            // Mirrors message_generation_service.dart:
            // isToolModel && (devSearch != null || assistant?.searchEnabled == true)
            searchDeclared: true,
            builtInFetchToolNames: const <String>{'kelivo_fetch'},
          );

          final defs = service.buildToolDefinitions(
            settings,
            assistant,
            'openai',
            'gpt-4.1',
            true, // raw hasBuiltInSearch=true must NOT suppress search_web when DEVsearch is active
            isToolModel: (_, __) => true,
            conversationId: 'conv-1',
            toolPolicy: policy,
          );
          final names = defs.map(nameOfDef).toList();

          expect(names, contains(SearchToolService.toolName));
          expect(names, isNot(contains(WebFetchToolService.toolName)));
          expect(names, isNot(contains(BrowserToolsService.toolName)));

          // Wire policy pins canonical search_web and strips fetch/browser/hosted search
          final filtered = ToolRequestPolicy.apply(
            <String, dynamic>{
              'tools': <dynamic>[
                ...defs,
                <String, dynamic>{
                  'type': 'function',
                  'function': <String, dynamic>{
                    'name': 'kelivo_fetch',
                    'parameters': <String, dynamic>{'type': 'object'},
                  },
                },
                <String, dynamic>{'type': 'web_search'},
                <String, dynamic>{'type': 'openrouter:web_search'},
                <String, dynamic>{'type': 'web_fetch'},
                <String, dynamic>{'googleSearch': <String, dynamic>{}},
              ],
            },
            policy,
          );
          expect(
            wireToolNames(filtered).where((n) => n == SearchToolService.toolName),
            hasLength(1),
          );
          expect(
            wireToolNames(filtered),
            isNot(contains(WebFetchToolService.toolName)),
          );
          expect(
            wireToolNames(filtered),
            isNot(contains(BrowserToolsService.toolName)),
          );
          expect(wireToolNames(filtered), isNot(contains('kelivo_fetch')));
          expect(
            (filtered['tools'] as List).where(
              (t) =>
                  t is Map &&
                  (t['type'] == 'web_search' ||
                      t['type'] == 'openrouter:web_search' ||
                      t['type'] == 'web_fetch' ||
                      t.containsKey('googleSearch')),
            ),
            isEmpty,
          );
        },
      );

      testWidgets(
        'routes search_web call to _runDevSearch when networkSearchEnabled=$networkEnabled '
        'and assistant.searchEnabled=false',
        (tester) async {
          final settings = SettingsProvider(createBusinessTestPreferences());
          addTearDown(settings.dispose);
          await settings.loaded;

          final service = await pumpHandler(tester);
          const assistant = Assistant(
            id: 'a-dev-exec',
            name: 'DevExec',
            searchEnabled: false,
          );
          // Empty provider/model triggers deterministic offline validation inside
          // VirtualToolExecutor.runDevSearch without touching the network.
          final dev = devConfig(
            networkSearchEnabled: networkEnabled,
            modelProviderKey: '',
            modelId: '',
          );
          final policy = ToolPolicies.chat(
            devSearch: dev,
            searchDeclared: true,
          );

          final handler = service.buildToolCallHandler(
            settings,
            assistant,
            conversationId: 'conv-dev',
            toolPolicy: policy,
            devSearch: dev,
          );
          expect(handler, isNotNull);

          final rawResult = await handler!(
            SearchToolService.toolName,
            <String, dynamic>{'query': 'nova dev search test'},
            toolCallId: 'call-1',
          );
          final decoded = jsonDecode(rawResult as String) as Map<String, dynamic>;
          // Must come from _runDevSearch (VirtualToolExecutor returns devSearchErrorBody: {'error': 'Error500'})
          expect(decoded['error'], 'Error500');
        },
      );
    }

    testWidgets('non-tool model (supportsTools=false) never mounts search_web even with DEVsearch', (
      tester,
    ) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;

      final service = await pumpHandler(tester);
      const assistant = Assistant(
        id: 'a-notool',
        name: 'NoTool',
        searchEnabled: false,
      );
      final dev = devConfig();
      final policy = ToolPolicies.chat(
        devSearch: dev,
        // Mirrors message_generation_service.dart: isToolModel == false => searchDeclared == false
        searchDeclared: false,
      );

      final defs = service.buildToolDefinitions(
        settings,
        assistant,
        'openai',
        'no-tools-model',
        false,
        isToolModel: (_, __) => false,
        conversationId: 'conv-nt',
        toolPolicy: policy,
      );
      expect(
        defs.map(nameOfDef),
        isNot(contains(SearchToolService.toolName)),
      );
      expect(policy.pinnedDeclarations, isNull);
    });
  });

  group('devSearch == null：保持原有行为不变', () {
    testWidgets('assistant.searchEnabled=false does not mount or execute search_web', (
      tester,
    ) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;

      final service = await pumpHandler(tester);
      const assistant = Assistant(
        id: 'a-off',
        name: 'Off',
        searchEnabled: false,
      );
      final policy = ToolPolicies.chat(
        devSearch: null,
        searchDeclared: false,
      );

      final defs = service.buildToolDefinitions(
        settings,
        assistant,
        'openai',
        'gpt-4.1',
        false,
        isToolModel: (_, __) => true,
        conversationId: 'conv-off',
        toolPolicy: policy,
      );
      expect(defs.map(nameOfDef), isNot(contains(SearchToolService.toolName)));

      final handler = service.buildToolCallHandler(
        settings,
        assistant,
        conversationId: 'conv-off',
        toolPolicy: policy,
        devSearch: null,
      );
      final rawResult = await handler!(
        SearchToolService.toolName,
        <String, dynamic>{'query': 'should be blocked'},
        toolCallId: 'call-off',
      );
      final decoded = jsonDecode(rawResult as String) as Map<String, dynamic>;
      expect(decoded['error'], isNot('Error500'));
      expect(
        decoded['error'],
        anyOf('tool_disabled', 'tool_not_found', 'execution_error'),
      );
    });

    testWidgets(
      'assistant.searchEnabled=true with hasBuiltInSearch=true skips search_web',
      (tester) async {
        final settings = SettingsProvider(createBusinessTestPreferences());
        addTearDown(settings.dispose);
        await settings.loaded;

        final service = await pumpHandler(tester);
        const assistant = Assistant(
          id: 'a-builtin',
          name: 'BuiltIn',
          searchEnabled: true,
        );

        final defs = service.buildToolDefinitions(
          settings,
          assistant,
          'openai',
          'gpt-4.1',
          true,
          isToolModel: (_, __) => true,
          conversationId: 'conv-builtin',
          toolPolicy: ToolPolicies.chat(devSearch: null, searchDeclared: true),
        );
        expect(defs.map(nameOfDef), isNot(contains(SearchToolService.toolName)));
      },
    );

    testWidgets(
      'assistant.searchEnabled=true with hasBuiltInSearch=false mounts search_web and fetch_url',
      (tester) async {
        final settings = SettingsProvider(createBusinessTestPreferences());
        addTearDown(settings.dispose);
        await settings.loaded;
        await settings.setWebFetchMode(WebFetchMode.local);

        final service = await pumpHandler(tester);
        const assistant = Assistant(
          id: 'a-on',
          name: 'On',
          searchEnabled: true,
        );

        final defs = service.buildToolDefinitions(
          settings,
          assistant,
          'openai',
          'gpt-4.1',
          false,
          isToolModel: (_, __) => true,
          conversationId: 'conv-on',
          toolPolicy: ToolPolicies.chat(devSearch: null, searchDeclared: true),
        );
        final names = defs.map(nameOfDef).toList();
        expect(names, contains(SearchToolService.toolName));
        expect(names, contains(WebFetchToolService.toolName));
      },
    );
  });
}
