// R3 独立验证 — 批次准入与历史累积（网络关 / 每批只搜首个）
//
// 依据 `virtual_tool_state.dart` 的 canonical 契约（r3-engine 2026-12-05 修订）：
//   - 默认 `maxSearchesPerRound == 0` = **不设轮上限**：成功的第一批之后，
//     新的批次仍可搜索；显式 `maxSearchesPerRound: 1` 才封顶
//   - 同一个 batchId **永远只搜一次**（失败也不复原）
//   - 失败释放名额（供其它批次），成功保留名额
//   - 只有成功结果进入 `results`，形态是**原生搜索 body**（`{'items':[...]}`）
//   - 阻塞中的工具不推进批次边界
//
// 全程离线：搜索走注入的假 transport。

import 'dart:math';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/services/search/search_service.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_search_adapter.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_native.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_state.dart';

List<SearchServiceOptions> engines() => <SearchServiceOptions>[
  TavilyOptions(id: 'tavily-1', apiKey: 'k1'),
  ExaOptions(id: 'exa-1', apiKey: 'k2'),
];

SearchResult resultOf(List<String> urls, {String? answer}) => SearchResult(
  answer: answer,
  items: [
    for (var i = 0; i < urls.length; i++)
      SearchResultItem(
        title: 'title-$i',
        url: urls[i],
        text: 'text-$i',
        id: 'src$i',
        index: i + 1,
      ),
  ],
);

VirtualSearchTransport fakeTransport(Map<String, Object> answers) =>
    ({
      required SearchServiceOptions engine,
      required String query,
      required SearchCommonOptions commonOptions,
      required Locale? locale,
    }) async {
      final answer = answers[engine.id];
      if (answer == null) return resultOf(const <String>[]);
      if (answer is String) throw StateError(answer);
      return answer as SearchResult;
    };

/// Mirrors the executor flow: admit → run → close → keep the native body.
Future<VirtualSearchRun?> searchInBatch(
  VirtualToolRoundState state,
  String batchId, {
  required Map<String, Object> answers,
}) async {
  if (!state.beginSearch(batchId)) return null;
  final run = await runVirtualSearch(
    services: engines(),
    query: 'q',
    preferredEngineId: 'tavily-1',
    random: Random(0),
    transport: fakeTransport(answers),
    newId: () => 'id',
  );
  state.endSearch(batchId, succeeded: run.ok);
  if (run.ok) state.addResults(<Map<String, dynamic>>[devSearchBody(run.items)]);
  return run;
}

Map<String, Object> okAnswers(String url) => <String, Object>{
  'tavily-1': resultOf(<String>[url]),
};

List<String> itemTitles(Map<String, dynamic> body) => [
  for (final item in body['items'] as List)
    ((item as Map)['title'] ?? '').toString(),
];

void main() {
  group('批次准入', () {
    test('a fresh round admits the first search of a batch', () {
      final state = VirtualToolRoundState();
      expect(state.maxSearchesPerRound, 0, reason: 'no round cap by default');
      expect(state.canSearch, isTrue);
      expect(state.beginSearch('b1'), isTrue);
      expect(state.searchedInBatch('b1'), isTrue);
      expect(state.searches, 1);
      // 无轮上限：名额不封顶，下一批仍可进来
      expect(state.canSearch, isTrue);
    });

    test('the same batch cannot search twice', () {
      final state = VirtualToolRoundState();
      expect(state.beginSearch('b1'), isTrue);
      expect(state.beginSearch('b1'), isFalse);
      expect(state.searches, 1);
    });

    test('another batch is admitted by default', () {
      final state = VirtualToolRoundState();
      expect(state.beginSearch('b1'), isTrue);
      expect(state.beginSearch('b2'), isTrue);
      expect(state.searchedInBatch('b1'), isTrue);
      expect(state.searchedInBatch('b2'), isTrue);
    });

    test('an empty batch id is refused and costs nothing', () {
      final state = VirtualToolRoundState();
      expect(state.beginSearch(''), isFalse);
      expect(state.beginSearch('   '), isFalse);
      expect(state.searches, 0);
      expect(state.beginSearch('b1'), isTrue);
    });

    test('batch ids are trimmed', () {
      final state = VirtualToolRoundState();
      expect(state.beginSearch('  b1  '), isTrue);
      expect(state.searchedInBatch('b1'), isTrue);
      expect(state.beginSearch('b1'), isFalse);
    });

    test('a non-positive cap means unlimited', () {
      for (final value in <int>[0, -3]) {
        final state = VirtualToolRoundState(maxSearchesPerRound: value);
        expect(state.maxSearchesPerRound, 0);
        expect(state.canSearch, isTrue);
      }
    });

    test('an explicit cap of one admits a single batch', () {
      final state = VirtualToolRoundState(maxSearchesPerRound: 1);
      expect(state.maxSearchesPerRound, 1);
      expect(state.beginSearch('b1'), isTrue);
      expect(state.canSearch, isFalse);
      expect(state.beginSearch('b2'), isFalse);
    });

    test('an explicit cap of two admits two batches', () {
      final state = VirtualToolRoundState(maxSearchesPerRound: 2);
      expect(state.beginSearch('b1'), isTrue);
      expect(state.beginSearch('b2'), isTrue);
      expect(state.beginSearch('b3'), isFalse);
      expect(state.searches, 2);
    });
  });

  group('失败释放、成功保留', () {
    test('a failed search frees the slot for a later batch', () {
      final state = VirtualToolRoundState(maxSearchesPerRound: 1);
      expect(state.beginSearch('b1'), isTrue);
      state.endSearch('b1', succeeded: false);
      expect(state.searchedInBatch('b1'), isFalse);
      expect(state.searches, 0);
      expect(state.canSearch, isTrue);
      expect(state.beginSearch('b2'), isTrue);
    });

    test('a successful search keeps its slot under a cap of one', () {
      final state = VirtualToolRoundState(maxSearchesPerRound: 1);
      expect(state.beginSearch('b1'), isTrue);
      state.endSearch('b1', succeeded: true);
      expect(state.searchedInBatch('b1'), isFalse);
      expect(state.searches, 1);
      expect(state.canSearch, isFalse);
      expect(state.beginSearch('b2'), isFalse);
    });

    test('a successful first batch allows a later batch by default', () {
      final state = VirtualToolRoundState();
      expect(state.beginSearch('b1'), isTrue);
      state.endSearch('b1', succeeded: true);
      expect(state.searches, 1);
      expect(state.beginSearch('b2'), isTrue);
    });

    test('closing an unknown batch changes nothing', () {
      final state = VirtualToolRoundState(maxSearchesPerRound: 1);
      expect(state.beginSearch('b1'), isTrue);
      state.endSearch('nope', succeeded: false);
      expect(state.searches, 1);
      expect(state.canSearch, isFalse);
    });

    test('closing twice never frees a second slot', () {
      final state = VirtualToolRoundState();
      expect(state.beginSearch('b1'), isTrue);
      state.endSearch('b1', succeeded: false);
      state.endSearch('b1', succeeded: false);
      expect(state.searches, 0);
    });
  });

  group('历史仅累积成功', () {
    test('a successful search writes its native body', () async {
      final state = VirtualToolRoundState();
      final run = await searchInBatch(
        state,
        'b1',
        answers: okAnswers('https://a.example/1'),
      );
      expect(run?.ok, isTrue);
      expect(state.results, hasLength(1));
      expect(itemTitles(state.results.single), <String>['title-0']);
      // 原生 body 不带 url/id：真正发给模型的是 items 文本
      final first = (state.results.single['items'] as List).single as Map;
      expect(first.keys, <String>['index', 'title', 'content']);
    });

    test('a failed search writes nothing', () async {
      final state = VirtualToolRoundState();
      final run = await searchInBatch(
        state,
        'b1',
        answers: <String, Object>{'tavily-1': 'boom', 'exa-1': 'boom'},
      );
      expect(run?.ok, isFalse);
      expect(run?.reason, 'searchFailed');
      expect(state.results, isEmpty);
    });

    test('a later batch may search after a failure and again after a success', () async {
      final state = VirtualToolRoundState();
      await searchInBatch(
        state,
        'b1',
        answers: <String, Object>{'tavily-1': 'boom', 'exa-1': 'boom'},
      );
      final second = await searchInBatch(
        state,
        'b2',
        answers: okAnswers('https://b.example/1'),
      );
      expect(second?.ok, isTrue);
      expect(state.results, hasLength(1));
      // 默认无轮上限：成功之后的**新批次**仍可搜索
      final third = await searchInBatch(
        state,
        'b3',
        answers: okAnswers('https://c.example/1'),
      );
      expect(third?.ok, isTrue);
      expect(state.results, hasLength(2));
    });

    test('a second search in the same batch runs nothing', () async {
      final state = VirtualToolRoundState();
      await searchInBatch(state, 'b1', answers: okAnswers('https://d.example/1'));
      final again = await searchInBatch(
        state,
        'b1',
        answers: okAnswers('https://e.example/1'),
      );
      expect(again, isNull);
      expect(state.results, hasLength(1));
    });

    test('a second search in the same batch never runs after a failure', () async {
      final state = VirtualToolRoundState();
      final first = await searchInBatch(
        state,
        'b1',
        answers: <String, Object>{'tavily-1': 'boom', 'exa-1': 'boom'},
      );
      expect(first?.ok, isFalse);
      final again = await searchInBatch(
        state,
        'b1',
        answers: okAnswers('https://retry.example/1'),
      );
      expect(again, isNull, reason: 'one batch runs at most one search');
      expect(state.results, isEmpty);
    });

    test('reset lets the same batch id search again', () {
      final state = VirtualToolRoundState();
      expect(state.beginSearch('b1'), isTrue);
      state.endSearch('b1', succeeded: false);
      expect(state.beginSearch('b1'), isFalse);
      state.reset();
      expect(state.beginSearch('b1'), isTrue);
    });

    test('results accumulate in arrival order', () async {
      final state = VirtualToolRoundState();
      await searchInBatch(state, 'b1', answers: okAnswers('https://f.example/1'));
      await searchInBatch(state, 'b2', answers: okAnswers('https://g.example/1'));
      expect(state.results, hasLength(2));
      for (final body in state.results) {
        expect(body.containsKey('items'), isTrue);
      }
    });

    test('results cannot be mutated from outside', () {
      final state = VirtualToolRoundState();
      expect(
        () => state.results.add(<String, dynamic>{
          'items': <dynamic>[],
        }),
        throwsUnsupportedError,
      );
    });

    test('reset clears results, slots and the searched record', () async {
      final state = VirtualToolRoundState();
      await searchInBatch(state, 'b1', answers: okAnswers('https://i.example/1'));
      expect(state.results, isNotEmpty);
      state.reset();
      expect(state.results, isEmpty);
      expect(state.searches, 0);
      expect(state.canSearch, isTrue);
      expect(state.searchedInBatch('b1'), isFalse);
    });
  });

  group('阻塞的工具不推进批次边界', () {
    test('a blocking call in the batch keeps the capped slot held', () {
      final state = VirtualToolRoundState(maxSearchesPerRound: 1);
      expect(state.beginSearch('b1'), isTrue);
      state.endSearch('b1', succeeded: true);
      // 阻塞期间，同批第二次搜索
      expect(state.beginSearch('b1'), isFalse);
      // 阻塞期间，另一个批次也不被放行（名额被占用）
      expect(state.beginSearch('b2'), isFalse);
      expect(state.searches, 1);
    });

    test('a blocking call that ends still belongs to the same batch', () {
      final state = VirtualToolRoundState();
      expect(state.beginSearch('b1'), isTrue);
      state.endSearch('b1', succeeded: false);
      // 阻塞结束后仍在同一批：名额释放了，但该批次不得重复搜索
      expect(state.beginSearch('b1'), isFalse);
      // 其它批次可以拿到释放出来的名额
      expect(state.beginSearch('b2'), isTrue);
    });
  });
}
