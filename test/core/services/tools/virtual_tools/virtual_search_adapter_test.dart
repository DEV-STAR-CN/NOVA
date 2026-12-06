import 'dart:math';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/services/search/search_service.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_search_adapter.dart';

SearchResult _result(List<Map<String, String>> rows, {String? answer}) =>
    SearchResult(
      answer: answer,
      items: [
        for (final row in rows)
          SearchResultItem(
            title: row['title'] ?? '',
            url: row['url'] ?? '',
            text: row['text'] ?? '',
          ),
      ],
    );

void main() {
  final bing = BingLocalOptions(id: 'bing-1');
  final exa = ExaOptions(id: 'exa-1', apiKey: 'k');
  final you = YouSearchOptions(id: 'you-1', apiKey: 'k');
  final exaMcp = ExaMcpOptions(id: 'exa-mcp-1');

  group('orderVirtualSearchCandidates', () {
    test('keeps every configured engine and deduplicates by id', () {
      final services = <SearchServiceOptions>[
        bing,
        exa,
        // A second entry with the same id never reaches the run.
        ExaOptions(id: 'exa-1', apiKey: 'other'),
        you,
        exaMcp,
      ];
      final before = List<SearchServiceOptions>.of(services);
      final ordered = orderVirtualSearchCandidates(
        services: services,
        random: Random(7),
      );
      expect(ordered.length, 4);
      expect(ordered.map((engine) => engine.id).toSet(), {
        'bing-1',
        'exa-1',
        'you-1',
        'exa-mcp-1',
      });
      // The input list is never modified.
      expect(services, before);
      expect(identical(services, ordered), isFalse);
    });

    test('the preferred engine leads and the rest follow without repeats', () {
      final ordered = orderVirtualSearchCandidates(
        services: [bing, exa, you, exaMcp],
        preferredEngineId: 'you-1',
        random: Random(3),
      );
      expect(ordered.first.id, 'you-1');
      expect(ordered.map((engine) => engine.id).toSet().length, 4);
    });

    test('a stale preferred id falls back to the random order', () {
      final ordered = orderVirtualSearchCandidates(
        services: [bing, exa],
        preferredEngineId: 'gone',
        random: Random(1),
      );
      expect(ordered.length, 2);
      expect(ordered.map((engine) => engine.id).toSet(), {'bing-1', 'exa-1'});
    });

    test('the same seed reproduces the order', () {
      final first = orderVirtualSearchCandidates(
        services: [bing, exa, you, exaMcp],
        random: Random(11),
      );
      final second = orderVirtualSearchCandidates(
        services: [bing, exa, you, exaMcp],
        random: Random(11),
      );
      expect(
        first.map((engine) => engine.id),
        second.map((engine) => engine.id),
      );
    });
  });

  group('validSearchItems', () {
    test('keeps http(s) results and normalizes schemeless urls', () {
      final items = validSearchItems(
        _result([
          {'title': 'A', 'url': 'example.com/a', 'text': 'x'},
          {'title': 'B', 'url': '//example.org/b', 'text': 'y'},
          {'title': 'C', 'url': 'http://example.net/c', 'text': 'z'},
        ]),
        newId: () => 'id',
      );
      expect(items.map((item) => item.url), [
        'https://example.com/a',
        'https://example.org/b',
        'http://example.net/c',
      ]);
      expect(items.map((item) => item.index), [1, 2, 3]);
    });

    test('drops non-http schemes and empty rows', () {
      final items = validSearchItems(
        _result([
          {'title': 'A', 'url': 'javascript:alert(1)', 'text': 'x'},
          {'title': 'B', 'url': 'data:text/plain,x', 'text': 'y'},
          {'title': '', 'url': 'https://example.com/empty', 'text': ' '},
        ]),
      );
      expect(items, isEmpty);
    });

    test('honours the limit', () {
      final items = validSearchItems(
        _result([
          for (var i = 0; i < 5; i++)
            {'title': 'T$i', 'url': 'https://example.com/$i', 'text': 'x'},
        ]),
        limit: 2,
      );
      expect(items.length, 2);
    });
  });

  group('runVirtualSearch', () {
    test('a failed engine releases the run and the next one answers', () async {
      final calls = <String>[];
      Future<SearchResult> fake({
        required SearchServiceOptions engine,
        required String query,
        required SearchCommonOptions commonOptions,
        required Locale? locale,
      }) async {
        calls.add(engine.id);
        if (engine.id == 'bing-1') throw StateError('boom');
        return _result([
          {'title': 'T', 'url': 'https://example.com', 'text': 'body'},
        ]);
      }

      final run = await runVirtualSearch(
        services: [bing, exa],
        query: 'q',
        preferredEngineId: 'bing-1',
        transport: fake,
        newId: () => 'abc123',
      );
      expect(run.ok, isTrue);
      expect(run.engineId, 'exa-1');
      expect(calls, ['bing-1', 'exa-1']);
      expect(run.attempts.length, 2);
      expect(run.attempts.first.ok, isFalse);
      expect(run.attempts.first.error, contains('boom'));
      expect(run.attempts.last.ok, isTrue);
      expect(run.items.single.id, 'abc123');
    });

    test('an empty engine result moves to the next engine', () async {
      Future<SearchResult> fake({
        required SearchServiceOptions engine,
        required String query,
        required SearchCommonOptions commonOptions,
        required Locale? locale,
      }) async => engine.id == 'bing-1'
          ? _result([])
          : _result([
              {'title': 'T', 'url': 'https://example.com', 'text': 'body'},
            ]);

      final run = await runVirtualSearch(
        services: [bing, exa],
        query: 'q',
        preferredEngineId: 'bing-1',
        transport: fake,
      );
      expect(run.engineId, 'exa-1');
      expect(run.attempts.first.error, 'empty');
    });

    test('an engine that only answers counts as a success', () async {
      Future<SearchResult> fake({
        required SearchServiceOptions engine,
        required String query,
        required SearchCommonOptions commonOptions,
        required Locale? locale,
      }) async => _result(const [], answer: 'the answer');

      final run = await runVirtualSearch(
        services: [bing],
        query: 'q',
        transport: fake,
      );
      expect(run.ok, isTrue);
      expect(run.answer, 'the answer');
      expect(run.items, isEmpty);
    });

    test('every engine failing reports searchFailed', () async {
      Future<SearchResult> fake({
        required SearchServiceOptions engine,
        required String query,
        required SearchCommonOptions commonOptions,
        required Locale? locale,
      }) async => throw StateError('down');

      final run = await runVirtualSearch(
        services: [bing, exa, you],
        query: 'q',
        transport: fake,
      );
      expect(run.ok, isFalse);
      expect(run.reason, 'searchFailed');
      expect(run.attempts.length, 3);
      expect(run.items, isEmpty);
    });

    test('an empty pool and a cancelled call never reach an engine', () async {
      var called = 0;
      Future<SearchResult> fake({
        required SearchServiceOptions engine,
        required String query,
        required SearchCommonOptions commonOptions,
        required Locale? locale,
      }) async {
        called++;
        return _result(const []);
      }

      final empty = await runVirtualSearch(services: const [], query: 'q');
      expect(empty.reason, 'noEngines');
      final cancelled = await runVirtualSearch(
        services: [bing],
        query: 'q',
        transport: fake,
        isCancelled: () => true,
      );
      expect(cancelled.reason, 'cancelled');
      expect(called, 0);
    });

    test('attempts are reported in order to the DEV status sink', () async {
      final reported = <String>[];
      Future<SearchResult> fake({
        required SearchServiceOptions engine,
        required String query,
        required SearchCommonOptions commonOptions,
        required Locale? locale,
      }) async {
        if (engine.id == 'bing-1') throw StateError('boom');
        return _result([
          {'title': 'T', 'url': 'https://example.com', 'text': 'body'},
        ]);
      }

      await runVirtualSearch(
        services: [bing, exa],
        query: 'q',
        preferredEngineId: 'bing-1',
        transport: fake,
        onAttempt: (attempt) =>
            reported.add('${attempt.engineId}:${attempt.ok}'),
      );
      expect(reported, ['bing-1:false', 'exa-1:true']);
    });
  });
}
