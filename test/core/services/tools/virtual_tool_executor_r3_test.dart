// R3 独立验证 — 执行器接线（engine 冻结契约）
//
// 契约要点：
//   - DEV json 格式：模型回 `{"items":[{index,title,content}]}`，校验后原样返回
//   - DEV text 格式：模型回 `{"result":"<非空>","status":"success"}`
//   - 任何 DEV 失败 → `{"error":"Error500"}`
//   - busy 只在**网络关**的入口门出现；网络开时每次回调都真跑搜索
//   - 网络开：`tools` 只有 canonical `search_web`，回调真的能打搜索
//   - 取消：不写 results、不多调模型
//
// 全程离线：搜索与模型两条 transport 都由用例注入。

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/providers/settings_provider.dart' show ProviderConfig;
import 'package:Kelivo/core/services/search/search_service.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/dev_search_config.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_executor.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_state.dart';

/// The answer a DEV model must produce for the JSON format.
const String jsonAnswer =
    '{"items":[{"index":1,"title":"T","content":"C"}]}';

/// The answer a DEV model must produce for the text format.
const String textAnswer = '{"result":"hi","status":"success"}';

ProviderConfig modelConfig() => ProviderConfig(
  id: 'openai',
  enabled: true,
  name: 'Test',
  apiKey: 'k',
  baseUrl: 'http://127.0.0.1:1/v1',
);

DevSearchConfig config({
  bool network = true,
  bool enabled = true,
  DevSearchFormat format = DevSearchFormat.json,
  String model = 'test-model',
}) => DevSearchConfig(
  enabled: enabled,
  networkSearchEnabled: network,
  modelProviderKey: 'openai',
  modelId: model,
  format: format,
);

List<SearchServiceOptions> engines() => <SearchServiceOptions>[
  TavilyOptions(id: 'tavily-1', apiKey: 'k1'),
];

SearchResult oneResult() => SearchResult(
  items: <SearchResultItem>[
    SearchResultItem(
      title: 'Title',
      url: 'https://real.example/1',
      text: 'Content',
      id: 'abc123',
      index: 1,
    ),
  ],
);

final class _Harness {
  _Harness({
    this.network = true,
    this.format = DevSearchFormat.json,
    this.searchFails = false,
    this.modelAnswer = jsonAnswer,
  });

  final bool network;
  final DevSearchFormat format;
  final bool searchFails;
  final String modelAnswer;

  final List<String> searches = <String>[];
  final List<VirtualModelPrompt> prompts = <VirtualModelPrompt>[];
  final List<String> toolResults = <String>[];
  final List<String> childIds = <String>[];

  late final VirtualToolExecutor executor = VirtualToolExecutor(
    searchTransport:
        ({
          required SearchServiceOptions engine,
          required String query,
          required SearchCommonOptions commonOptions,
          required Locale? locale,
        }) async {
          searches.add(engine.id);
          if (searchFails) throw StateError('transport down');
          return oneResult();
        },
    modelTransport: (prompt) async {
      prompts.add(prompt);
      final call = prompt.onToolCall;
      if (call != null) {
        final result = await call(
          DevSearchConfig.toolName,
          <String, dynamic>{'query': 'q'},
          toolCallId: 'call-1',
        );
        toolResults.add(result.toString());
      }
      return modelAnswer;
    },
    newId: () => 'id1',
  );

  VirtualDevSearchRequest request({
    VirtualToolRoundState? state,
    String? batchId,
    String? requestId,
    DevSearchConfig? override,
  }) => VirtualDevSearchRequest(
    config: override ?? config(network: network, format: format),
    arguments: const <String, dynamic>{'query': 'q'},
    services: engines(),
    modelConfig: modelConfig(),
    state: state,
    batchId: batchId,
    requestId: requestId,
    // Stop 依赖这个回调拿到子请求 id
    onChildRequestId: childIds.add,
  );
}

void main() {
  group('网络关：不带工具，按批次只进一次', () {
    test('the model is called without tools and without a search', () async {
      final harness = _Harness(network: false);
      final state = VirtualToolRoundState();
      final outcome = await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-1'),
      );

      expect(outcome.ok, isTrue);
      expect(harness.prompts.single.tools, isNull);
      expect(harness.prompts.single.onToolCall, isNull);
      expect(harness.searches, isEmpty);
    });

    test('a second call in the same message is busy', () async {
      final harness = _Harness(network: false);
      final state = VirtualToolRoundState();
      await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-1'),
      );
      final second = await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-1'),
      );

      expect(second.ok, isFalse);
      expect(second.reason, 'batch_exhausted');
      expect(
        second.content,
        contains('the search already ran for this message'),
      );
    });

    test('a new message may prepare again', () async {
      final harness = _Harness(network: false);
      final state = VirtualToolRoundState();
      await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-1'),
      );
      final second = await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-2'),
      );
      expect(second.ok, isTrue);
    });
  });

  group('网络开：受控搜索真的接上', () {
    test('exactly one search_web declaration and a live callback', () async {
      final harness = _Harness();
      final outcome = await harness.executor.runDevSearch(
        harness.request(state: VirtualToolRoundState(), batchId: 'msg-1'),
      );

      expect(outcome.ok, isTrue);
      final tools = harness.prompts.single.tools!;
      expect(tools, hasLength(1));
      expect((tools.single['function'] as Map)['name'], 'search_web');
      expect(harness.prompts.single.onToolCall, isNotNull);
      expect(harness.searches, <String>['tavily-1']);
      // 原生 body 只带 index/title/content
      expect(harness.toolResults.single, contains('"content":"Content"'));
      expect(harness.toolResults.single, isNot(contains('real.example')));
    });

    test('every callback runs its own search (no same-generation busy)', () async {
      final harness = _Harness();
      final state = VirtualToolRoundState();
      await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-1'),
      );
      await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-1'),
      );
      expect(harness.searches, hasLength(2));
    });

    test('the validated answer is recorded in the round history', () async {
      final harness = _Harness();
      final state = VirtualToolRoundState();
      await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-1'),
      );
      expect(state.results, isNotEmpty);
      // 搜索 body 与校验后的答案 body 都在历史里
      expect(
        state.results.any((body) => body.containsKey('items')),
        isTrue,
      );
      expect(
        state.results.any((body) => body.containsKey('index')),
        isFalse,
      );
    });

    test('a failed search reports Error500 to the model and records nothing new', () async {
      final harness = _Harness(searchFails: true);
      final state = VirtualToolRoundState();
      final outcome = await harness.executor.runDevSearch(
        harness.request(state: state, batchId: 'msg-1'),
      );

      expect(harness.toolResults.single, contains('Error500'));
      // 搜索没有结果入库；只有模���校验后的答案进入历史
      expect(state.results, hasLength(1));
      expect(outcome.ok, isTrue, reason: 'the model still answers');
    });
  });

  group('格式校验', () {
    test('the JSON format requires the items object', () async {
      final harness = _Harness(modelAnswer: '{"answer":"ok"}');
      final outcome = await harness.executor.runDevSearch(
        harness.request(state: VirtualToolRoundState(), batchId: 'msg-1'),
      );
      // 形状不对 → 重试一次后仍是 Error500
      expect(outcome.ok, isFalse);
      expect(outcome.content, contains('Error500'));
      expect(harness.prompts, hasLength(DevSearchConfig.maxOutputAttempts));
    });

    test('malformed JSON in the JSON format is rejected', () async {
      final harness = _Harness(modelAnswer: '{"items": [');
      final outcome = await harness.executor.runDevSearch(
        harness.request(state: VirtualToolRoundState(), batchId: 'msg-1'),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.content, contains('Error500'));
    });

    test('the text format accepts the prepared body', () async {
      final harness = _Harness(
        network: false,
        format: DevSearchFormat.text,
        modelAnswer: textAnswer,
      );
      final outcome = await harness.executor.runDevSearch(
        harness.request(state: VirtualToolRoundState(), batchId: 'msg-1'),
      );
      expect(outcome.ok, isTrue);
      expect(outcome.content, contains('"result":"hi"'));
    });

    test('plain text fails the text format', () async {
      final harness = _Harness(
        network: false,
        format: DevSearchFormat.text,
        modelAnswer: 'just words',
      );
      final outcome = await harness.executor.runDevSearch(
        harness.request(state: VirtualToolRoundState(), batchId: 'msg-1'),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.content, contains('Error500'));
    });
  });

  group('失败与取消的对外形状', () {
    test('a disabled tool never calls the model', () async {
      final harness = _Harness();
      final outcome = await harness.executor.runDevSearch(
        VirtualDevSearchRequest(
          config: config(enabled: false),
          services: engines(),
          modelConfig: modelConfig(),
        ),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.content, contains('Error500'));
      expect(harness.prompts, isEmpty);
    });

    test('an unusable config never calls the model', () async {
      final harness = _Harness();
      final outcome = await harness.executor.runDevSearch(
        VirtualDevSearchRequest(
          config: config(model: ''),
          services: engines(),
          modelConfig: modelConfig(),
        ),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.content, contains('Error500'));
      expect(harness.prompts, isEmpty);
    });

    test('cancellation keeps the Error500 shape and calls no model', () async {
      final harness = _Harness(network: false);
      final state = VirtualToolRoundState();
      final outcome = await harness.executor.runDevSearch(
        VirtualDevSearchRequest(
          config: config(network: false),
          services: engines(),
          modelConfig: modelConfig(),
          state: state,
          batchId: 'msg-1',
          isCancelled: () => true,
        ),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.content, contains('Error500'));
      expect(harness.prompts, isEmpty);
      expect(state.results, isEmpty);
    });

    test('child request ids are reported before each model call', () async {
      final harness = _Harness(network: false);
      await harness.executor.runDevSearch(
        harness.request(
          state: VirtualToolRoundState(),
          batchId: 'msg-1',
          requestId: 'parent-1',
        ),
      );
      expect(harness.childIds.first, 'parent-1::virtual1');
    });

    test('a null parent still yields a cancellable child id', () async {
      final harness = _Harness(network: false);
      await harness.executor.runDevSearch(
        harness.request(state: VirtualToolRoundState(), batchId: 'msg-1'),
      );
      expect(harness.childIds.first, 'virtual1');
    });
  });
}




