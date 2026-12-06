// R3 独立验证 — 候选池契约：全部已配置普通搜索都可候选
//
// 依据（r3-engine 回执 + `virtual_search_adapter.dart`）：
//   - 不排除任何已配置引擎（含 Exa / ExaMcp / You / Kelivo），仅按 id 去重
//   - preferredEngineId 按 options.id 精确匹配优先，其余洗牌不重复
//   - 输入列表不被原地修改
//   - 一次受控搜索：失败的引擎让位给下一个候选，只有拿到有效条目才算成功
//
// 全程离线：transport 是注入的假函数，不会发出任何请求。

import 'dart:math';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/services/search/search_service.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_search_adapter.dart';

List<SearchServiceOptions> engines() => <SearchServiceOptions>[
  TavilyOptions(id: 'tavily-1', apiKey: 'k1'),
  ExaOptions(id: 'exa-1', apiKey: 'k2'),
  ExaMcpOptions(id: 'exa-mcp-1'),
  KelivoOptions(id: KelivoOptions.builtInId),
  YouSearchOptions(id: 'you-1', apiKey: 'k3'),
  KagiOptions(id: 'kagi-1', apiKey: 'k4'),
];

List<String> ids(List<SearchServiceOptions> list) =>
    list.map((o) => o.id).toList();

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

/// A transport that answers per engine id and records the call order.
VirtualSearchTransport fakeTransport(
  Map<String, Object> answers, {
  List<String>? calls,
}) => ({
  required SearchServiceOptions engine,
  required String query,
  required SearchCommonOptions commonOptions,
  required Locale? locale,
}) async {
  calls?.add(engine.id);
  final answer = answers[engine.id];
  if (answer == null) return resultOf(const <String>[]);
  if (answer is String) throw StateError(answer);
  return answer as SearchResult;
};

void main() {
  group('orderVirtualSearchCandidates — 完整性', () {
    test('an empty list yields no candidates', () {
      expect(
        orderVirtualSearchCandidates(services: const <SearchServiceOptions>[]),
        isEmpty,
      );
    });

    test('a single service is returned as the same instance', () {
      final one = TavilyOptions(id: 'only', apiKey: 'k');
      final out = orderVirtualSearchCandidates(
        services: <SearchServiceOptions>[one],
      );
      expect(out, hasLength(1));
      expect(identical(out.single, one), isTrue);
    });

    test('every configured engine survives ordering', () {
      final input = engines();
      final out = orderVirtualSearchCandidates(services: input);
      expect(out, hasLength(input.length));
      expect(ids(out).toSet(), ids(input).toSet());
    });

    test('no engine kind is filtered out', () {
      final out = orderVirtualSearchCandidates(services: engines());
      final kinds = out.map((o) => o.runtimeType.toString()).toSet();
      expect(kinds, contains('ExaOptions'));
      expect(kinds, contains('ExaMcpOptions'));
      expect(kinds, contains('YouSearchOptions'));
      expect(kinds, contains('KelivoOptions'));
      expect(ids(out), contains(KelivoOptions.builtInId));
    });
  });

  group('orderVirtualSearchCandidates — 去重与优先', () {
    test('a duplicated id keeps the first occurrence only', () {
      final first = TavilyOptions(id: 'dup', apiKey: 'first');
      final second = KagiOptions(id: 'dup', apiKey: 'second');
      final out = orderVirtualSearchCandidates(
        services: <SearchServiceOptions>[first, second],
      );
      expect(out, hasLength(1));
      expect(identical(out.single, first), isTrue);
    });

    test('the preferred engine leads the list', () {
      final out = orderVirtualSearchCandidates(
        services: engines(),
        preferredEngineId: 'kagi-1',
      );
      expect(out.first.id, 'kagi-1');
      expect(out, hasLength(engines().length));
      expect(ids(out).toSet(), ids(engines()).toSet());
    });

    test('a preferred id that matches nothing keeps every engine', () {
      final out = orderVirtualSearchCandidates(
        services: engines(),
        preferredEngineId: 'not-configured',
        random: Random(3),
      );
      expect(out, hasLength(engines().length));
      expect(ids(out).toSet(), ids(engines()).toSet());
    });

    test('a prefix of a configured id is not treated as a match', () {
      final firsts = <String>{};
      for (var seed = 0; seed < 8; seed++) {
        final out = orderVirtualSearchCandidates(
          services: engines(),
          preferredEngineId: 'kagi',
          random: Random(seed),
        );
        expect(out, hasLength(engines().length));
        firsts.add(out.first.id);
      }
      expect(
        firsts.length,
        greaterThan(1),
        reason: 'a non-matching preferred id must not pin the first slot',
      );
    });

    test('the preferred engine is never repeated in the rest', () {
      final out = orderVirtualSearchCandidates(
        services: engines(),
        preferredEngineId: 'exa-mcp-1',
        random: Random(11),
      );
      expect(out.first.id, 'exa-mcp-1');
      expect(out.where((o) => o.id == 'exa-mcp-1'), hasLength(1));
    });
  });

  group('orderVirtualSearchCandidates — 纯函数性质', () {
    test('the input list is not mutated', () {
      final input = engines();
      final before = ids(input);
      orderVirtualSearchCandidates(
        services: input,
        preferredEngineId: 'exa-1',
        random: Random(1),
      );
      expect(ids(input), before);
    });

    test('a seeded random makes the order reproducible', () {
      final a = orderVirtualSearchCandidates(
        services: engines(),
        random: Random(2026),
      );
      final b = orderVirtualSearchCandidates(
        services: engines(),
        random: Random(2026),
      );
      expect(ids(a), ids(b));
    });

    test('shuffling never drops or duplicates an engine', () {
      for (var seed = 0; seed < 8; seed++) {
        final out = orderVirtualSearchCandidates(
          services: engines(),
          random: Random(seed),
        );
        expect(out, hasLength(engines().length));
        expect(ids(out).toSet(), ids(engines()).toSet());
        expect(ids(out), hasLength(out.map((o) => o.id).toSet().length));
      }
    });
  });

  group('validSearchItems — 只放行可用条目', () {
    test('keeps absolute URLs and numbers them from one', () {
      final items = validSearchItems(
        resultOf(<String>['https://a.example/x', 'http://b.example/y']),
        newId: () => 'id',
      );
      expect(items.map((i) => i.index), <int>[1, 2]);
      expect(items.map((i) => i.url), <String>[
        'https://a.example/x',
        'http://b.example/y',
      ]);
    });

    test('normalizes a scheme-less or protocol-relative url', () {
      final items = validSearchItems(
        resultOf(<String>['//c.example/z']),
        newId: () => 'id',
      );
      expect(items.single.url, 'https://c.example/z');
    });

    test('drops items without a usable url', () {
      final items = validSearchItems(
        resultOf(<String>['', 'ftp://d.example/f', 'mailto:a@b.example']),
        newId: () => 'id',
      );
      expect(items, isEmpty);
    });

    test('a scheme-less token that parses as an absolute url is normalized', () {
      // 归一化是宽松的：没有 scheme 就补 https。这里锁定“确实不可用”的形态，
      // 免得把宽松归一化误当成缺陷。
      final items = validSearchItems(
        resultOf(<String>['example.com/page']),
        newId: () => 'id',
      );
      expect(items.single.url, 'https://example.com/page');
    });

    test('drops items with neither title nor text', () {
      final result = SearchResult(
        items: <SearchResultItem>[
          SearchResultItem(
            title: '  ',
            url: 'https://e.example/1',
            text: '  ',
            id: 'a',
            index: 1,
          ),
        ],
      );
      expect(validSearchItems(result, newId: () => 'id'), isEmpty);
    });

    test('falls back to the url when the title is empty', () {
      final result = SearchResult(
        items: <SearchResultItem>[
          SearchResultItem(
            title: '',
            url: 'https://f.example/1',
            text: 'body',
            id: 'a',
            index: 1,
          ),
        ],
      );
      final items = validSearchItems(result, newId: () => 'id');
      expect(items.single.title, 'https://f.example/1');
    });

    test('the id factory is used for every item', () {
      var n = 0;
      final items = validSearchItems(
        resultOf(<String>['https://g.example/1', 'https://g.example/2']),
        newId: () => 'gen${n++}',
      );
      expect(items.map((i) => i.id), <String>['gen0', 'gen1']);
    });

    test('limit caps the list', () {
      final items = validSearchItems(
        resultOf(<String>[
          'https://h.example/1',
          'https://h.example/2',
          'https://h.example/3',
        ]),
        limit: 2,
        newId: () => 'id',
      );
      expect(items, hasLength(2));
    });

    test('limit zero means no cap', () {
      final items = validSearchItems(
        resultOf(<String>[
          'https://i.example/1',
          'https://i.example/2',
          'https://i.example/3',
        ]),
        newId: () => 'id',
      );
      expect(items, hasLength(3));
    });
  });

  group('runVirtualSearch — 一次受控搜索', () {
    test('no configured engine never touches the transport', () async {
      final calls = <String>[];
      final run = await runVirtualSearch(
        services: const <SearchServiceOptions>[],
        query: 'q',
        transport: fakeTransport(const <String, Object>{}, calls: calls),
      );
      expect(run.ok, isFalse);
      expect(run.reason, 'noEngines');
      expect(run.attempts, isEmpty);
      expect(calls, isEmpty);
    });

    test('the first engine that yields items wins', () async {
      final calls = <String>[];
      final run = await runVirtualSearch(
        services: engines(),
        query: 'q',
        preferredEngineId: 'kagi-1',
        random: Random(0),
        transport: fakeTransport(
          <String, Object>{
            'kagi-1': resultOf(<String>['https://k.example/1']),
          },
          calls: calls,
        ),
      );
      expect(run.ok, isTrue);
      expect(run.engineId, 'kagi-1');
      expect(run.items, hasLength(1));
      expect(calls.first, 'kagi-1');
    });

    test('a throwing engine releases the run to the next candidate', () async {
      final calls = <String>[];
      final run = await runVirtualSearch(
        // 只配两个引擎：失败必须交给下一个候选，而不是被空结果继续吞掉
        services: <SearchServiceOptions>[
          TavilyOptions(id: 'tavily-1', apiKey: 'k1'),
          ExaOptions(id: 'exa-1', apiKey: 'k2'),
        ],
        query: 'q',
        preferredEngineId: 'tavily-1',
        random: Random(0),
        transport: fakeTransport(
          <String, Object>{
            'tavily-1': 'boom',
            'exa-1': resultOf(<String>['https://j.example/1']),
          },
          calls: calls,
        ),
      );
      expect(run.ok, isTrue);
      expect(run.engineId, 'exa-1');
      expect(run.attempts, hasLength(2));
      expect(run.attempts.first.ok, isFalse);
      expect(run.attempts.first.error, contains('boom'));
      expect(calls, <String>['tavily-1', 'exa-1']);
    });

    test('an empty result is a failure and moves on', () async {
      final run = await runVirtualSearch(
        services: <SearchServiceOptions>[
          TavilyOptions(id: 'tavily-1', apiKey: 'k1'),
          ExaOptions(id: 'exa-1', apiKey: 'k2'),
          ExaMcpOptions(id: 'exa-mcp-1'),
        ],
        query: 'q',
        preferredEngineId: 'tavily-1',
        random: Random(0),
        transport: fakeTransport(
          <String, Object>{
            'tavily-1': resultOf(<String>[]),
            'exa-1': resultOf(<String>[]),
            'exa-mcp-1': resultOf(<String>['https://m.example/1']),
          },
        ),
      );
      expect(run.ok, isTrue);
      expect(run.engineId, 'exa-mcp-1');
      expect(run.attempts.take(2).map((a) => a.error), <String>[
        'empty',
        'empty',
      ]);
    });

    test('every engine failing reports searchFailed with one attempt each', () async {
      final run = await runVirtualSearch(
        services: <SearchServiceOptions>[
          TavilyOptions(id: 'a', apiKey: 'k'),
          ExaOptions(id: 'b', apiKey: 'k'),
        ],
        query: 'q',
        transport: fakeTransport(<String, Object>{'a': 'x', 'b': 'y'}),
      );
      expect(run.ok, isFalse);
      expect(run.reason, 'searchFailed');
      expect(run.attempts, hasLength(2));
      expect(run.items, isEmpty);
    });

    test('an answer without items still counts as success', () async {
      final run = await runVirtualSearch(
        services: engines(),
        query: 'q',
        preferredEngineId: 'tavily-1',
        transport: fakeTransport(<String, Object>{
          'tavily-1': resultOf(const <String>[], answer: 'ready'),
        }),
      );
      expect(run.ok, isTrue);
      expect(run.answer, 'ready');
      expect(run.items, isEmpty);
    });

    test('a limit caps the items a run keeps', () async {
      final run = await runVirtualSearch(
        services: engines(),
        query: 'q',
        preferredEngineId: 'tavily-1',
        limit: 2,
        transport: fakeTransport(<String, Object>{
          'tavily-1': resultOf(<String>[
            'https://o.example/1',
            'https://o.example/2',
            'https://o.example/3',
          ]),
        }),
        newId: () => 'id',
      );
      expect(run.ok, isTrue);
      expect(run.items, hasLength(2));
    });

    test('cancellation before the first engine touches nothing', () async {
      final calls = <String>[];
      final run = await runVirtualSearch(
        services: engines(),
        query: 'q',
        isCancelled: () => true,
        transport: fakeTransport(
          <String, Object>{'tavily-1': resultOf(<String>['https://x.example/'])},
          calls: calls,
        ),
      );
      expect(run.ok, isFalse);
      expect(run.reason, 'cancelled');
      expect(calls, isEmpty);
    });

    test('cancellation between engines stops the run', () async {
      var calls = 0;
      final run = await runVirtualSearch(
        services: engines(),
        query: 'q',
        preferredEngineId: 'tavily-1',
        random: Random(0),
        isCancelled: () => calls >= 1,
        transport: ({
          required SearchServiceOptions engine,
          required String query,
          required SearchCommonOptions commonOptions,
          required Locale? locale,
        }) async {
          calls++;
          return resultOf(const <String>[]);
        },
      );
      expect(run.ok, isFalse);
      expect(run.reason, 'cancelled');
      expect(calls, 1);
    });

    test('attempts are reported to the caller as they happen', () async {
      final seen = <String>[];
      await runVirtualSearch(
        services: <SearchServiceOptions>[
          TavilyOptions(id: 'tavily-1', apiKey: 'k1'),
          ExaOptions(id: 'exa-1', apiKey: 'k2'),
        ],
        query: 'q',
        preferredEngineId: 'tavily-1',
        random: Random(0),
        transport: fakeTransport(<String, Object>{
          'tavily-1': 'bad',
          'exa-1': resultOf(<String>['https://n.example/1']),
        }),
        onAttempt: (attempt) => seen.add('${attempt.engineId}:${attempt.ok}'),
      );
      expect(seen, <String>['tavily-1:false', 'exa-1:true']);
    });

    test('engine type is recorded without any key material', () async {
      final run = await runVirtualSearch(
        services: <SearchServiceOptions>[
          TavilyOptions(id: 'secret-id', apiKey: 'sk-should-not-leak'),
        ],
        query: 'q',
        transport: fakeTransport(<String, Object>{'secret-id': 'x'}),
      );
      expect(run.attempts.single.engineType, 'tavily');
      expect(run.attempts.single.toJson().toString(), isNot(contains('sk-')));
    });
  });
}
