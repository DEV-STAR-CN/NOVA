import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/search/search_service.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/custom_test_tool.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/dev_search_config.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_executor.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_state.dart';

final _provider = ProviderConfig(
  id: 'provider-a',
  enabled: true,
  name: 'Provider A',
  apiKey: 'not-a-real-key',
  baseUrl: 'https://example.invalid/v1',
);

SearchResult _oneResult() => SearchResult(
  items: [
    SearchResultItem(
      title: 'Result one',
      url: 'https://example.com/one',
      text: 'Body one',
    ),
  ],
);

class _SearchStub {
  _SearchStub(this.handler);

  final Future<SearchResult> Function(SearchServiceOptions engine) handler;
  final List<String> calls = <String>[];

  Future<SearchResult> call({
    required SearchServiceOptions engine,
    required String query,
    required SearchCommonOptions commonOptions,
    required Locale? locale,
  }) {
    calls.add(engine.id);
    return handler(engine);
  }
}

/// Plays the execution model: optionally calls the search tool first, then
/// answers with the next scripted response.
class _ModelStub {
  _ModelStub(this.responses, {this.toolQueries = const <String>[]});

  final List<String> responses;

  /// One entry per model call; when non-empty the fake calls the tool first.
  final List<String> toolQueries;
  final List<VirtualModelPrompt> prompts = <VirtualModelPrompt>[];
  final List<Object?> toolResults = <Object?>[];
  final List<String> childIds = <String>[];
  int _calls = 0;

  Future<String> call(VirtualModelPrompt prompt) async {
    prompts.add(prompt);
    if (prompt.requestId != null) childIds.add(prompt.requestId!);
    final index = _calls < responses.length ? _calls : responses.length - 1;
    if (_calls < toolQueries.length) {
      final handler = prompt.onToolCall;
      if (handler != null) {
        toolResults.add(
          await handler('search_web', {
            'query': toolQueries[_calls],
          }, toolCallId: 'call-$_calls'),
        );
      }
    }
    _calls++;
    return responses[index];
  }

  String get firstUserMessage =>
      prompts.first.messages.last['content'] as String;
}

const _searchOnly = DevSearchConfig(
  enabled: true,
  networkSearchEnabled: true,
  modelProviderKey: 'provider-a',
  modelId: 'model-a',
);

const _prepareOnly = DevSearchConfig(
  enabled: true,
  modelProviderKey: 'provider-a',
  modelId: 'model-a',
);

final _now = DateTime(2026, 12, 5, 9, 30);

VirtualDevSearchRequest _request({
  DevSearchConfig config = _prepareOnly,
  Map<String, dynamic> arguments = const <String, dynamic>{'query': 'cats'},
  String? latestUserText = 'hello\nworld',
  VirtualToolRoundState? state,
  String? batchId,
  List<Map<String, dynamic>> roundResults = const <Map<String, dynamic>>[],
  bool Function()? isCancelled,
  String? requestId,
  void Function(String requestId)? onChildRequestId,
}) => VirtualDevSearchRequest(
  config: config,
  arguments: arguments,
  services: [BingLocalOptions(id: 'bing-1')],
  latestUserText: latestUserText,
  modelConfig: _provider,
  state: state,
  batchId: batchId,
  roundResults: roundResults,
  now: _now,
  isCancelled: isCancelled,
  requestId: requestId,
  onChildRequestId: onChildRequestId,
);

/// Echoes the example the default template shows, as the model would.
class _EchoExampleStub {
  final List<VirtualModelPrompt> prompts = <VirtualModelPrompt>[];

  Future<String> call(VirtualModelPrompt prompt) async {
    prompts.add(prompt);
    const marker = 'Example output:\n';
    final user = prompt.messages.last['content'] as String;
    final start = user.indexOf(marker);
    return user.substring(start + marker.length).split('\n').first.trim();
  }
}

void main() {
  test(
    'the default DEV example passes its own validator in one attempt',
    () async {
      for (final format in DevSearchFormat.values) {
        final model = _EchoExampleStub();
        final executor = VirtualToolExecutor(modelTransport: model.call);
        final outcome = await executor.runDevSearch(
          _request(
            config: DevSearchConfig(
              enabled: true,
              modelProviderKey: 'provider-a',
              modelId: 'model-a',
              format: format,
            ),
          ),
        );
        expect(outcome.ok, isTrue, reason: format.name);
        expect(model.prompts.length, 1, reason: format.name);
        if (format == DevSearchFormat.json) {
          expect(outcome.body!['items'], isA<List>(), reason: format.name);
        } else {
          expect(outcome.body!['status'], 'success', reason: format.name);
          expect(outcome.body!['result'], isNotEmpty, reason: format.name);
        }
      }
    },
  );

  test('every DEV failure is exactly {"error":"Error500"}', () async {
    final executor = VirtualToolExecutor();
    final disabled = await executor.runDevSearch(
      const VirtualDevSearchRequest(config: DevSearchConfig()),
    );
    expect(disabled.ok, isFalse);
    expect(disabled.reason, 'tool_disabled');
    expect(disabled.body, {'error': 'Error500'});
    expect(disabled.content, '{"error":"Error500"}');

    final noModel = await executor.runDevSearch(
      VirtualDevSearchRequest(
        config: const DevSearchConfig(enabled: true),
        modelConfig: _provider,
        now: _now,
      ),
    );
    expect(noModel.body, {'error': 'Error500'});
    expect(noModel.reason, 'invalid_config');
  });

  test('network on: one canonical tool and a model answer', () async {
    final stub = _SearchStub((engine) async => _oneResult());
    final model = _ModelStub(
      ['{"items": [{"index": 1, "title": "T", "content": "C"}]}'],
      toolQueries: ['cats'],
    );
    final state = VirtualToolRoundState();
    final executor = VirtualToolExecutor(
      searchTransport: stub.call,
      modelTransport: model.call,
      newId: () => 'abc123',
    );
    final outcome = await executor.runDevSearch(
      _request(config: _searchOnly, state: state, batchId: 'b1'),
    );
    expect(outcome.ok, isTrue);
    expect(outcome.body, {
      'items': [
        {'index': 1, 'title': 'T', 'content': 'C'},
      ],
    });

    final prompt = model.prompts.single;
    expect(prompt.tools, isNotNull);
    final declaration = prompt.tools!.single['function'] as Map;
    expect(declaration['name'], 'search_web');
    expect(prompt.onToolCall, isNotNull);
    // The tool result carries the fixed items shape.
    final toolBody = model.toolResults.single as String;
    expect(toolBody, contains('"index":1'));
    expect(toolBody, contains('"content":"Body one"'));
    expect(toolBody, isNot(contains('"url"')));
    // The validated items body is the round history.
    expect(state.results.length, 2);
    expect((state.results.first['items'] as List).length, 1);
    expect(state.results.last, {
      'items': [
        {'index': 1, 'title': 'T', 'content': 'C'},
      ],
    });
  });

  test('network on: repeated controlled calls are not batch-gated', () async {
    final stub = _SearchStub((engine) async => _oneResult());
    // The model makes no tool call here; the test drives the callback twice to
    // prove there is no same-generation busy gate.
    final model = _ModelStub([
      '{"items": [{"index": 1, "title": "T", "content": "C"}]}',
    ]);
    final executor = VirtualToolExecutor(
      searchTransport: stub.call,
      modelTransport: model.call,
    );
    await executor.runDevSearch(_request(config: _searchOnly));
    final prompt = model.prompts.single;
    final first = await prompt.onToolCall!('search_web', {
      'query': 'cats',
    }, toolCallId: 'a');
    final second = await prompt.onToolCall!('search_web', {
      'query': 'cats',
    }, toolCallId: 'b');
    expect(first as String, contains('"items"'));
    expect(second as String, contains('"items"'));
    expect(stub.calls.length, 2);
  });

  test('network on: a failed search answers Error500 to the model', () async {
    final stub = _SearchStub((engine) async => throw StateError('down'));
    final model = _ModelStub(
      ['{"items": [{"index": 1, "title": "T", "content": "C"}]}'],
      toolQueries: ['cats'],
    );
    final executor = VirtualToolExecutor(
      searchTransport: stub.call,
      modelTransport: model.call,
    );
    await executor.runDevSearch(_request(config: _searchOnly));
    expect(model.toolResults.single, '{"error":"Error500"}');
  });

  test('network off: no tools, and the batch is admitted once', () async {
    final model = _ModelStub([
      '{"items": [{"index": 1, "title": "T", "content": "C"}]}',
    ]);
    final state = VirtualToolRoundState();
    final executor = VirtualToolExecutor(modelTransport: model.call);
    final first = await executor.runDevSearch(
      _request(state: state, batchId: 'b1'),
    );
    expect(first.ok, isTrue);
    expect(model.prompts.single.tools, isNull);
    expect(model.prompts.single.onToolCall, isNull);
    final second = await executor.runDevSearch(
      _request(state: state, batchId: 'b1'),
    );
    expect(second.reason, 'batch_exhausted');
    // A later batch of the same round is admitted again.
    final third = await executor.runDevSearch(
      _request(state: state, batchId: 'b2'),
    );
    expect(third.ok, isTrue);
    expect(model.prompts.length, 2);
  });

  test('the slots carry the call query and the user tags', () async {
    final model = _ModelStub([
      '{"items": [{"index": 1, "title": "T", "content": "C"}]}',
    ]);
    final executor = VirtualToolExecutor(modelTransport: model.call);
    await executor.runDevSearch(_request());
    final user = model.firstUserMessage;
    expect(user, contains('Search query:\ncats'));
    expect(user, contains('Latest user tags:\nhello\nworld'));
    expect(user, contains('{"query":"cats"}'));
  });

  test('round results are appended to the prompt', () async {
    final model = _ModelStub([
      '{"items": [{"index": 1, "title": "T", "content": "C"}]}',
    ]);
    final executor = VirtualToolExecutor(modelTransport: model.call);
    await executor.runDevSearch(
      _request(
        roundResults: const [
          {
            'items': [
              {'index': 1, 'title': 'T', 'content': 'Body one'},
            ],
          },
        ],
      ),
    );
    expect(model.firstUserMessage, contains('<results>'));
    expect(model.firstUserMessage, contains('Body one'));
  });

  test('child request ids follow the parent for Stop', () async {
    final model = _ModelStub([
      '   ',
      '{"items": [{"index": 1, "title": "T", "content": "C"}]}',
    ]);
    final childIds = <String>[];
    final executor = VirtualToolExecutor(modelTransport: model.call);
    await executor.runDevSearch(
      _request(requestId: 'conv-1', onChildRequestId: childIds.add),
    );
    expect(childIds, ['conv-1::virtual1', 'conv-1::virtual2']);
    expect(model.childIds, childIds);
  });

  test('one retry is shared by format and error failures', () async {
    final model = _ModelStub([
      '   ',
      '{"items": [{"index": 1, "title": "T", "content": "C"}]}',
    ]);
    final executor = VirtualToolExecutor(modelTransport: model.call);
    final outcome = await executor.runDevSearch(_request());
    expect(outcome.ok, isTrue);
    expect(model.prompts.length, 2);
    expect((outcome.body!['items'] as List).single['index'], 1);
  });

  test('two format failures end the call with Error500', () async {
    final model = _ModelStub(['not json', 'still not json']);
    final executor = VirtualToolExecutor(modelTransport: model.call);
    final outcome = await executor.runDevSearch(_request());
    expect(outcome.ok, isFalse);
    expect(outcome.reason, 'invalidFormat');
    expect(outcome.body, {'error': 'Error500'});
    expect(model.prompts.length, 2);
  });

  test('a text-format DEV accepts the canonical result object', () async {
    final model = _ModelStub([
      '{"result": "plain answer", "status": "success"}',
    ]);
    final executor = VirtualToolExecutor(modelTransport: model.call);
    final outcome = await executor.runDevSearch(
      _request(
        config: const DevSearchConfig(
          enabled: true,
          modelProviderKey: 'provider-a',
          modelId: 'model-a',
          format: DevSearchFormat.text,
        ),
      ),
    );
    expect(outcome.ok, isTrue);
    expect(outcome.body!['result'], 'plain answer');
  });

  test('a cancellation is never retried and adds no result', () async {
    final model = _ModelStub(['   ']);
    final state = VirtualToolRoundState();
    final executor = VirtualToolExecutor(modelTransport: model.call);
    final outcome = await executor.runDevSearch(
      _request(
        state: state,
        batchId: 'b1',
        isCancelled: () => model.prompts.isNotEmpty,
      ),
    );
    expect(outcome.reason, 'cancelled');
    expect(model.prompts.length, 1);
    expect(outcome.body, {'error': 'Error500'});
    expect(state.results, isEmpty);
  });

  test('a missing resolved provider is reported as Error500', () async {
    final model = _ModelStub([
      '{"items": [{"index": 1, "title": "T", "content": "C"}]}',
    ]);
    final executor = VirtualToolExecutor(modelTransport: model.call);
    final outcome = await executor.runDevSearch(
      VirtualDevSearchRequest(
        config: _prepareOnly,
        modelConfig: null,
        now: _now,
      ),
    );
    expect(outcome.reason, 'missing_model');
    expect(outcome.body, {'error': 'Error500'});
    expect(model.prompts, isEmpty);
  });

  group('custom tools', () {
    VirtualCustomToolRequest customRequest(
      CustomTestTool tool, {
      bool Function()? isCancelled,
      List<Map<String, dynamic>> roundResults = const <Map<String, dynamic>>[],
      void Function(String requestId)? onChildRequestId,
    }) => VirtualCustomToolRequest(
      tool: tool,
      arguments: const <String, dynamic>{'city': 'Oslo'},
      latestUserText: 'weather in Oslo',
      modelConfig: _provider,
      roundResults: roundResults,
      now: _now,
      isCancelled: isCancelled,
      onChildRequestId: onChildRequestId,
    );

    test('fixed text returns the user payload directly', () async {
      final executor = VirtualToolExecutor();
      const tool = CustomTestTool(
        id: 'a',
        name: 'tool_a',
        enabled: true,
        fixedPayload: 'hello',
      );
      final outcome = await executor.runCustomTool(customRequest(tool));
      expect(outcome.ok, isTrue);
      expect(outcome.content, 'hello');
      expect(outcome.body, isNull);
    });

    test('fixed JSON returns the payload directly', () async {
      final executor = VirtualToolExecutor();
      const tool = CustomTestTool(
        id: 'a',
        name: 'tool_a',
        enabled: true,
        resultMode: CustomTestToolResultMode.fixedJson,
        fixedPayload: '[1, 2]',
      );
      final outcome = await executor.runCustomTool(customRequest(tool));
      expect(outcome.content, '[1,2]');
    });

    test('an empty fixed payload is an empty output', () async {
      final executor = VirtualToolExecutor();
      const tool = CustomTestTool(id: 'a', name: 'tool_a', enabled: true);
      final outcome = await executor.runCustomTool(customRequest(tool));
      expect(outcome.reason, 'emptyOutput');
      expect(outcome.body!['type'], 'tool_error');
    });

    test('a disabled tool never runs', () async {
      final executor = VirtualToolExecutor();
      const tool = CustomTestTool(id: 'a', name: 'tool_a');
      final outcome = await executor.runCustomTool(customRequest(tool));
      expect(outcome.reason, 'tool_disabled');
    });

    test('model JSON accepts arrays, scalars and null', () async {
      for (final response in ['[1,2]', '7', 'null']) {
        final model = _ModelStub([response]);
        final executor = VirtualToolExecutor(modelTransport: model.call);
        const tool = CustomTestTool(
          id: 'a',
          name: 'tool_a',
          enabled: true,
          resultMode: CustomTestToolResultMode.modelJson,
          modelProviderKey: 'provider-a',
          modelId: 'model-a',
        );
        final outcome = await executor.runCustomTool(customRequest(tool));
        expect(outcome.ok, isTrue, reason: response);
        expect(model.prompts.single.tools, isNull);
      }
    });

    test('model text stays a string and keeps code untouched', () async {
      final model = _ModelStub(['{"a":1}']);
      final executor = VirtualToolExecutor(modelTransport: model.call);
      const tool = CustomTestTool(
        id: 'a',
        name: 'tool_a',
        enabled: true,
        resultMode: CustomTestToolResultMode.modelText,
        modelProviderKey: 'provider-a',
        modelId: 'model-a',
        systemTemplate: 'S {{date}}',
        userTemplate: 'Q {{query}} | T {{instruction}} | A {{args}}',
      );
      final outcome = await executor.runCustomTool(customRequest(tool));
      // Custom content is user/real content: never rewritten or coerced.
      expect(outcome.body!['result'], '{"a":1}');
      expect(model.prompts.single.messages.first['content'], 'S 2026-12-05');
      expect(
        model.prompts.single.messages.last['content'],
        contains('Q  | T weather in Oslo'),
      );
    });

    test('custom text keeps user urls and links intact', () async {
      const text = 'Docs: https://example.com/user [x](https://example.com/x)';
      final model = _ModelStub([text]);
      final executor = VirtualToolExecutor(modelTransport: model.call);
      const tool = CustomTestTool(
        id: 'a',
        name: 'tool_a',
        enabled: true,
        resultMode: CustomTestToolResultMode.modelText,
        modelProviderKey: 'provider-a',
        modelId: 'model-a',
      );
      final outcome = await executor.runCustomTool(customRequest(tool));
      expect(outcome.body!['result'], text);
    });

    test('custom JSON content keeps user urls intact', () async {
      const text =
          '{"url":"https://example.com/user","note":"[x](https://example.com/x)"}';
      final model = _ModelStub([text]);
      final executor = VirtualToolExecutor(modelTransport: model.call);
      const tool = CustomTestTool(
        id: 'a',
        name: 'tool_a',
        enabled: true,
        resultMode: CustomTestToolResultMode.modelJson,
        modelProviderKey: 'provider-a',
        modelId: 'model-a',
      );
      final outcome = await executor.runCustomTool(customRequest(tool));
      expect(outcome.body!['result'], {
        'url': 'https://example.com/user',
        'note': '[x](https://example.com/x)',
      });
    });

    test('custom child request ids keep their own prefix', () async {
      final model = _ModelStub(['   ', 'text']);
      final childIds = <String>[];
      final executor = VirtualToolExecutor(modelTransport: model.call);
      const tool = CustomTestTool(
        id: 'a',
        name: 'tool_a',
        enabled: true,
        resultMode: CustomTestToolResultMode.modelText,
        modelProviderKey: 'provider-a',
        modelId: 'model-a',
      );
      await executor.runCustomTool(
        customRequest(tool, onChildRequestId: childIds.add),
      );
      expect(childIds, ['virtual1', 'virtual2']);
    });

    test('two invalid JSON answers end the call', () async {
      final model = _ModelStub(['no', 'still no']);
      final executor = VirtualToolExecutor(modelTransport: model.call);
      const tool = CustomTestTool(
        id: 'a',
        name: 'tool_a',
        enabled: true,
        resultMode: CustomTestToolResultMode.modelJson,
        modelProviderKey: 'provider-a',
        modelId: 'model-a',
      );
      final outcome = await executor.runCustomTool(customRequest(tool));
      expect(outcome.reason, 'invalidFormat');
      expect(model.prompts.length, 2);
    });
  });
}
