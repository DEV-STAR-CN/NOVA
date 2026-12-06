import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_search_adapter.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_native.dart';

const _resultBody = <String, dynamic>{
  'items': [
    {
      'index': 1,
      'title': 'Result one',
      'content': 'Body one',
      'url': 'https://example.com/one',
      'id': 'a1b2c3',
    },
  ],
};

void main() {
  test('the search shape carries index, title and content only', () {
    const item = VirtualSearchItem(
      index: 1,
      id: 'a1b2c3',
      title: 'Result one',
      url: 'https://example.com/one',
      text: 'Body one',
    );
    final body = devSearchBody(const [item]);
    final first = (body['items'] as List).single as Map;
    expect(first.keys.toSet(), {'index', 'title', 'content'});
  });

  test('the prepared shape reports an explicit success status', () {
    expect(preparedResultBody('answer'), {
      'result': 'answer',
      'status': 'success',
    });
    expect(preparedResultBody(<String, dynamic>{'a': 1})['result'], {'a': 1});
  });

  test('the DEV failure shape is exactly Error500', () {
    expect(devSearchErrorBody(), {'error': 'Error500'});
    expect(devSearchErrorBody().length, 1);
  });

  test('the busy shape keeps the ordinary search wording', () {
    final body = devSearchBusyBody();
    expect(body.keys, ['error']);
    expect(body['error'], startsWith('Search failed:'));
  });

  test('an error keeps the tool_error envelope and its status', () {
    final body = virtualToolError(tool: 'tool_a', code: 'searchFailed');
    expect(body['type'], 'tool_error');
    expect(body['error'], 'searchFailed');
    expect(body['tool'], 'tool_a');
    expect(body['status'], 500);
    expect(virtualToolContent(body), contains('"searchFailed"'));
  });

  group('stripFictionalSources', () {
    test('keeps a link and a cite that a real result grounds', () {
      const text =
          'See [one](https://example.com/one) [cite:a1b2c3] for details.';
      expect(
        stripFictionalSources(text, results: const [_resultBody]),
        'See [one](https://example.com/one) [cite:a1b2c3] for details.',
      );
    });

    test('unwraps an unknown markdown link and drops its cite', () {
      const text = 'See [fake](https://evil.example/fake) [cite:zzz999] now.';
      expect(
        stripFictionalSources(text, results: const [_resultBody]),
        'See fake  now.',
      );
    });

    test('drops a bare unknown url and keeps a grounded one', () {
      const text =
          'grounded https://example.com/one and https://evil.example/x';
      expect(
        stripFictionalSources(text, results: const [_resultBody]),
        'grounded https://example.com/one and',
      );
    });

    test('code spans and fences are never rewritten', () {
      const text =
          'Example: `curl https://evil.example/x`\n'
          '```\nhttps://evil.example/y\n```';
      expect(stripFictionalSources(text, results: const [_resultBody]), text);
    });

    test('without results nothing is clickable', () {
      const text =
          'see https://example.com/one and [x](https://example.com/one)';
      // The prose keeps its spacing; only the link targets disappear.
      expect(stripFictionalSources(text, results: const []), 'see  and x');
    });
  });

  group('DEV answer validators', () {
    test('the items shape is exact and filtered in place', () {
      const text =
          '{"items":[{"index":1,"title":"T","content":"see [x](https://evil.example/x) and https://example.com/one"}]}';
      final body = validateDevItemsAnswer(text, results: const [_resultBody]);
      expect(body, isNotNull);
      final item = (body!['items'] as List).single as Map;
      expect(item.keys.toSet(), {'index', 'title', 'content'});
      expect(item['content'], 'see x and https://example.com/one');
    });

    test('invalid items are rejected and retried upstream', () {
      const invalid = [
        '',
        '[]',
        '{"items":[]}',
        '{"items":{}}',
        '{"items":[{"index":0,"title":"t","content":"c"}]}',
        '{"items":[{"index":1,"title":1,"content":"c"}]}',
        '{"items":[{"index":1,"title":"t","content":"c"},{"index":1,"title":"u","content":"d"}]}',
      ];
      for (final text in invalid) {
        expect(validateDevItemsAnswer(text), isNull, reason: text);
      }
    });

    test('the natural-language answer is a result/status object', () {
      const text = '{"result":"answer","status":"success"}';
      expect(validateDevResultAnswer(text), {
        'result': 'answer',
        'status': 'success',
      });
      const invalid = [
        'answer',
        '{"result":"","status":"success"}',
        '{"result":"a","status":"error"}',
        '{"result":1,"status":"success"}',
      ];
      for (final bad in invalid) {
        expect(validateDevResultAnswer(bad), isNull, reason: bad);
      }
    });
  });

  group('decodePreparedAnswer', () {
    test('text mode always returns text', () {
      expect(decodePreparedAnswer('hello', wantsJson: false).value, 'hello');
      expect(
        decodePreparedAnswer('{"a":1}', wantsJson: false).value,
        '{"a":1}',
      );
      expect(decodePreparedAnswer('   ', wantsJson: false).ok, isFalse);
    });

    test('json mode accepts any JSON value', () {
      expect(decodePreparedAnswer('{"a":1}', wantsJson: true).value, {'a': 1});
      expect(decodePreparedAnswer('[1,2]', wantsJson: true).value, [1, 2]);
      expect(decodePreparedAnswer('null', wantsJson: true).ok, isTrue);
      expect(decodePreparedAnswer('not json', wantsJson: true).ok, isFalse);
    });
  });
}
