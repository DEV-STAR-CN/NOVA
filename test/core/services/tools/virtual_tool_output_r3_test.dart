// R3 独立验证 — 测试工具输出校验：文本与 JSON 各自独立
//
// 依据 `virtual_tool_native.dart` 的对外契约：
//   - `decodePreparedAnswer(text, wantsJson:)`：文本模式只要非空即可；JSON
//     模式必须是任意合法 JSON 值（对象/数组/标量/null），两者互不借用结论
//   - 搜索形态固定 `{"items":[{index,title,content}]}`
//   - 准备结果形态固定 `{"result": <值>, "status": "success"}`
//   - 错误信封 `{"type":"tool_error","error",message,"tool","status"}`
//   - `stripFictionalSources` 只保留本轮真实结果支撑的 url / id
//
// 纯函数，零 IO。

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/services/tools/virtual_tools/virtual_search_adapter.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_executor.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_native.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_prompt.dart';

VirtualSearchItem item({
  int index = 1,
  String id = 'abc123',
  String title = 'Title',
  String url = 'https://real.example/1',
  String text = 'Content',
}) => VirtualSearchItem(
  index: index,
  id: id,
  title: title,
  url: url,
  text: text,
);

void main() {
  group('decodePreparedAnswer — 文本模式', () {
    test('non-empty text is acceptable as-is', () {
      final out = decodePreparedAnswer('answer', wantsJson: false);
      expect(out.ok, isTrue);
      expect(out.value, 'answer');
    });

    test('the text is trimmed', () {
      final out = decodePreparedAnswer('  answer  ', wantsJson: false);
      expect(out.value, 'answer');
    });

    test('empty or blank text is never acceptable', () {
      for (final text in <String>['', '   ', '\n\t']) {
        final out = decodePreparedAnswer(text, wantsJson: false);
        expect(out.ok, isFalse, reason: 'should reject: "$text"');
        expect(out.value, isNull);
      }
    });

    test('text mode never decodes JSON, it passes the text through', () {
      final out = decodePreparedAnswer('{"a": 1}', wantsJson: false);
      expect(out.ok, isTrue);
      expect(out.value, '{"a": 1}');
    });

    test('a brace that is not JSON stays text', () {
      final out = decodePreparedAnswer('use { carefully', wantsJson: false);
      expect(out.ok, isTrue);
      expect(out.value, 'use { carefully');
    });
  });

  group('decodePreparedAnswer — JSON 模式', () {
    test('a JSON object is accepted and decoded', () {
      final out = decodePreparedAnswer('{"answer": "x"}', wantsJson: true);
      expect(out.ok, isTrue);
      expect(out.value, <String, dynamic>{'answer': 'x'});
    });

    test('any JSON value is accepted, not only objects', () {
      expect(decodePreparedAnswer('[1,2]', wantsJson: true).value, <dynamic>[1, 2]);
      expect(decodePreparedAnswer('42', wantsJson: true).value, 42);
      expect(decodePreparedAnswer('"text"', wantsJson: true).value, 'text');
      expect(decodePreparedAnswer('true', wantsJson: true).value, isTrue);
    });

    test('a JSON null counts as a value, not as missing', () {
      final out = decodePreparedAnswer('null', wantsJson: true);
      expect(out.ok, isTrue);
      expect(out.value, isNull);
    });

    test('plain text is rejected in JSON mode', () {
      final out = decodePreparedAnswer('plain answer', wantsJson: true);
      expect(out.ok, isFalse);
      expect(out.value, isNull);
    });

    test('broken JSON is rejected in JSON mode', () {
      for (final text in <String>['{"a":', '{broken', '[1,']) {
        final out = decodePreparedAnswer(text, wantsJson: true);
        expect(out.ok, isFalse, reason: 'should reject: "$text"');
      }
    });

    test('empty text is rejected before any JSON check', () {
      final out = decodePreparedAnswer('   ', wantsJson: true);
      expect(out.ok, isFalse);
      expect(out.value, isNull);
    });
  });

  group('文本与 JSON 独立', () {
    test('the same input yields different verdicts per mode', () {
      const text = 'just words';
      expect(decodePreparedAnswer(text, wantsJson: false).ok, isTrue);
      expect(decodePreparedAnswer(text, wantsJson: true).ok, isFalse);
    });

    test('a JSON value is acceptable in both modes but shaped differently', () {
      const text = '{"result": 1}';
      final asText = decodePreparedAnswer(text, wantsJson: false);
      final asJson = decodePreparedAnswer(text, wantsJson: true);
      expect(asText.ok, isTrue);
      expect(asJson.ok, isTrue);
      // 文本模式原样返回字符串；JSON 模式解码成值
      expect(asText.value, text);
      expect(asJson.value, <String, dynamic>{'result': 1});
    });

    test('a failed JSON verdict never falls back to text acceptance', () {
      final out = decodePreparedAnswer('not json', wantsJson: true);
      expect(out.value, isNull, reason: 'no silent text fallback');
    });
  });

  group('原生形态', () {
    test('the search shape keeps index, title and content only', () {
      final body = devSearchBody(<VirtualSearchItem>[item()]);
      expect(body.keys, <String>['items']);
      final first = (body['items'] as List).single as Map<String, dynamic>;
      expect(first, <String, dynamic>{
        'index': 1,
        'title': 'Title',
        'content': 'Content',
      });
      expect(first.containsKey('url'), isFalse);
      expect(first.containsKey('id'), isFalse);
    });

    test('an empty search body still has the items key', () {
      expect(devSearchBody(const <VirtualSearchItem>[]), <String, dynamic>{
        'items': <dynamic>[],
      });
    });

    test('the prepared shape carries the value and a success status', () {
      expect(preparedResultBody('answer'), <String, dynamic>{
        'result': 'answer',
        'status': 'success',
      });
      expect(preparedResultBody(<String, dynamic>{'a': 1})['status'], 'success');
    });

    test('the error envelope keeps its fields and defaults to 500', () {
      final error = virtualToolError(tool: 'search_web', code: 'searchFailed');
      expect(error['type'], 'tool_error');
      expect(error['error'], 'searchFailed');
      expect(error['tool'], 'search_web');
      expect(error['status'], 500);
      expect(error['message'], 'searchFailed');
    });

    test('each failure class has its own status', () {
      expect(
        virtualToolError(tool: 't', code: 'cancelled', status: virtualToolCancelledStatus)['status'],
        499,
      );
      expect(
        virtualToolError(tool: 't', code: 'disabled', status: virtualToolRejectedStatus)['status'],
        403,
      );
      expect(
        virtualToolError(tool: 't', code: 'batch', status: virtualToolBatchStatus)['status'],
        429,
      );
      expect(virtualToolSearchFailedStatus, 500);
    });

    test('content is JSON encoded for the handler', () {
      final content = virtualToolContent(<String, dynamic>{'a': 1});
      expect(jsonDecode(content), <String, dynamic>{'a': 1});
    });
  });

  group('stripFictionalSources', () {
    final real = <String, dynamic>{
      'items': <dynamic>[
        <String, dynamic>{
          'index': 1,
          'title': 'Title',
          'content': 'Content',
          'url': 'https://real.example/1',
          'id': 'abc123',
        },
      ],
    };

    test('a link to a real result is kept', () {
      const text = 'See [docs](https://real.example/1).';
      final out = stripFictionalSources(text, results: <Map<String, dynamic>>[real]);
      expect(out, contains('https://real.example/1'));
      expect(out, contains('[docs]'));
    });

    test('a link to an unknown target keeps only its label', () {
      const text = 'See [docs](https://fake.example/9).';
      final out = stripFictionalSources(text, results: <Map<String, dynamic>>[real]);
      expect(out, contains('docs'));
      expect(out, isNot(contains('fake.example')));
    });

    test('a bare unknown url is dropped', () {
      const text = 'Link https://fake.example/9 here.';
      final out = stripFictionalSources(text, results: <Map<String, dynamic>>[real]);
      expect(out, isNot(contains('fake.example')));
      expect(out, contains('Link'));
    });

    test('a bare real url survives with its trailing punctuation', () {
      const text = 'Link https://real.example/1.';
      final out = stripFictionalSources(text, results: <Map<String, dynamic>>[real]);
      expect(out, contains('https://real.example/1'));
    });

    test('a trailing slash does not make a real url unknown', () {
      const text = 'See https://real.example/1/ now.';
      final out = stripFictionalSources(text, results: <Map<String, dynamic>>[real]);
      expect(out, contains('real.example'));
    });

    test('a cite marker for a real id is kept', () {
      const text = 'Fact. [cite:abc123]';
      final out = stripFictionalSources(text, results: <Map<String, dynamic>>[real]);
      expect(out, contains('[cite:abc123]'));
    });

    test('a cite marker for an unknown id disappears', () {
      const text = 'Fact. [cite:zzz999]';
      final out = stripFictionalSources(text, results: <Map<String, dynamic>>[real]);
      expect(out, isNot(contains('zzz999')));
      expect(out, contains('Fact.'));
    });

    test('with no results every source is removed', () {
      const text = 'See [docs](https://real.example/1) and [cite:abc123] '
          'and https://real.example/1';
      final out = stripFictionalSources(text);
      expect(out, isNot(contains('real.example')));
      expect(out, isNot(contains('cite:')));
      expect(out, contains('docs'));
    });

    test('plain prose without sources is unchanged apart from spacing', () {
      const text = 'Just  an  answer.';
      expect(
        stripFictionalSources(text, results: <Map<String, dynamic>>[real]),
        'Just  an  answer.',
      );
    });

    test('an inline code span is quoted material and stays untouched', () {
      const text = 'Inline `https://fake.example/9` stays.';
      final out = stripFictionalSources(
        text,
        results: <Map<String, dynamic>>[real],
      );
      expect(out, contains('https://fake.example/9'));
    });

    test('a fenced block is quoted material and stays untouched', () {
      const text = '```\nhttps://fake.example/9\n```';
      final out = stripFictionalSources(
        text,
        results: <Map<String, dynamic>>[real],
      );
      expect(out, contains('https://fake.example/9'));
    });
  });

  group('DEV 失败体与子请求 ID', () {
    test('a DEV failure is exactly the Error500 body', () {
      final body = devSearchErrorBody();
      expect(body, <String, dynamic>{'error': 'Error500'});
      expect(body.keys, hasLength(1));
      expect(virtualToolContent(body), '{"error":"Error500"}');
    });

    test('the busy body uses the ordinary search wording', () {
      expect(
        devSearchBusyBody()['error'],
        'Search failed: the search already ran for this message',
      );
    });

    test('child request ids identify one model attempt', () {
      expect(virtualToolChildRequestId('p1', 1), 'p1::virtual1');
      expect(virtualToolChildRequestId('p1', 3), 'p1::virtual3');
      expect(virtualToolChildRequestId(null, 2), 'virtual2');
      expect(virtualToolChildRequestId('', 1), 'virtual1');
      expect(virtualToolChildRequestId('  p2  ', 2), 'p2::virtual2');
    });
  });

  group('默认示例必须能通过各自的校验器', () {
    test('the json example is a valid items answer', () {
      final example = devExample(wantsJson: true);
      expect(
        validateDevItemsAnswer(example),
        isNotNull,
        reason: 'the shipped default example must survive its own validator',
      );
    });

    test('the text example is a valid prepared answer', () {
      final example = devExample(wantsJson: false);
      expect(
        validateDevResultAnswer(example),
        isNotNull,
        reason: 'the shipped default example must survive its own validator',
      );
    });
  });
}

