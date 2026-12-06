import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/features/home/services/background_execution.dart';
import 'package:Kelivo/utils/mcp_structured_image.dart';

Map<String, dynamic> _definition(String name) => {
  'type': 'function',
  'function': {
    'name': name,
    'parameters': {
      'type': 'object',
      'properties': {
        'query': {'type': 'string'},
      },
      'required': ['query'],
    },
  },
};

void main() {
  group('BackgroundExecutionPolicy.decide', () {
    const enabled = BackgroundExecutionPolicy(enabled: true);
    const enabledDefaultsBackground = BackgroundExecutionPolicy(
      enabled: true,
      defaultBackground: true,
    );

    test('master switch off keeps the original foreground turn', () {
      const policy = BackgroundExecutionPolicy();
      for (final decision in [
        policy.decide(),
        policy.decide(wakeUp: false),
        policy.decide(foreground: false),
      ]) {
        expect(decision.background, isFalse);
        expect(decision.wake, isTrue);
      }
    });

    test('default background runs detached without waking', () {
      final decision = enabledDefaultsBackground.decide();
      expect(decision.background, isTrue);
      expect(decision.wake, isFalse);
    });

    test('default foreground still continues the turn', () {
      final decision = enabled.decide();
      expect(decision.background, isFalse);
      expect(decision.wake, isTrue);
    });

    test('an explicit wake-up forces background', () {
      expect(enabled.decide(wakeUp: true).background, isTrue);
      expect(enabled.decide(wakeUp: true).wake, isTrue);
      expect(enabled.decide(wakeUp: false).background, isTrue);
      expect(enabled.decide(wakeUp: false).wake, isFalse);
    });

    test('foreground false behaves like an absent parameter', () {
      final decision = enabledDefaultsBackground.decide(foreground: false);
      expect(decision.background, isTrue);
      expect(decision.wake, isFalse);
    });

    test('foreground true keeps the call inline', () {
      expect(enabled.decide(foreground: true).background, isFalse);
      expect(enabled.decide(foreground: true).wake, isTrue);
      expect(enabled.decide(foreground: true, wakeUp: false).wake, isFalse);
      expect(enabled.decide(foreground: true, wakeUp: true).wake, isTrue);
      expect(
        enabledDefaultsBackground.decide(foreground: true).background,
        isFalse,
      );
    });

    test('forced-foreground tools never detach', () {
      for (final name in BackgroundExecutionPolicy.forcedForegroundTools) {
        expect(enabled.appliesTo(name), isFalse, reason: name);
      }
      expect(enabled.appliesTo('memory_search'), isTrue);
    });
  });

  group('BackgroundExecutionPolicy.injectParams', () {
    test('adds the two optional booleans and keeps the definitions intact', () {
      final definitions = [
        _definition('memory_search'),
        _definition('ask_user'),
      ];
      final injected = const BackgroundExecutionPolicy(
        enabled: true,
      ).injectParams(definitions);

      final injectable = injected[0]['function'] as Map<String, dynamic>;
      final properties = injectable['parameters']['properties'] as Map;
      expect(
        properties.keys,
        containsAll(['query', 'wake-up', 'Foreground-Execution']),
      );
      expect((properties['wake-up'] as Map)['type'], 'boolean');
      expect((properties['Foreground-Execution'] as Map)['type'], 'boolean');
      expect(injectable['parameters']['required'], ['query']);

      final forced = injected[1]['function'] as Map<String, dynamic>;
      final forcedProperties = forced['parameters']['properties'] as Map;
      expect(forcedProperties, isNot(contains('wake-up')));
      expect(forcedProperties, isNot(contains('Foreground-Execution')));

      // The caller's list and its entries are never mutated.
      final original = definitions[0]['function'] as Map<String, dynamic>;
      expect(
        (original['parameters']['properties'] as Map).keys,
        isNot(contains('wake-up')),
      );
    });

    test('the master switch off leaves definitions untouched', () {
      final definitions = [_definition('memory_search')];
      expect(
        identical(
          const BackgroundExecutionPolicy().injectParams(definitions),
          definitions,
        ),
        isTrue,
      );
    });
  });

  group('BackgroundExecutionPolicy.stripParams', () {
    test('removes only the control parameters', () {
      const policy = BackgroundExecutionPolicy(enabled: true);
      final args = <String, dynamic>{
        'query': 'x',
        'wake-up': true,
        'Foreground-Execution': false,
      };

      expect(policy.stripParams(args), {'query': 'x'});
      expect(args.containsKey('wake-up'), isTrue);
      expect(args.containsKey('Foreground-Execution'), isTrue);
    });
  });

  group('BackgroundExecutionPolicy.forceWake', () {
    test('reads the deleted character count of a memory delete', () {
      expect(
        BackgroundExecutionPolicy.memoryDeletedChars(
          'memory_delete',
          jsonEncode({'deleted_chars': 2500}),
        ),
        2500,
      );
      expect(
        BackgroundExecutionPolicy.memoryDeletedChars(
          'memory_search',
          jsonEncode({'deleted_chars': 2500}),
        ),
        0,
      );
      expect(
        BackgroundExecutionPolicy.memoryDeletedChars(
          'memory_delete',
          'not json',
        ),
        0,
      );
      expect(
        BackgroundExecutionPolicy.memoryDeletedChars(
          'memory_delete',
          jsonEncode({'deleted_chars': '2500'}),
        ),
        0,
      );
    });

    test('a failure or a large deleted memory forces the wake', () {
      expect(
        BackgroundExecutionPolicy.forceWake(
          isError: true,
          toolName: 'memory_search',
          content: 'boom',
        ),
        isTrue,
      );
      expect(
        BackgroundExecutionPolicy.forceWake(
          isError: false,
          toolName: 'memory_delete',
          content: jsonEncode({'deleted_chars': 2500}),
        ),
        isTrue,
      );
      expect(
        BackgroundExecutionPolicy.forceWake(
          isError: false,
          toolName: 'memory_delete',
          content: jsonEncode({'deleted_chars': 2000}),
        ),
        isFalse,
      );
    });

    test('the background timeout is ten minutes', () {
      expect(
        BackgroundExecutionPolicy.backgroundTimeout,
        const Duration(minutes: 10),
      );
    });
  });

  group('BackgroundExecutionPolicy messages', () {
    test('the receipt reports the started task', () {
      final receipt =
          jsonDecode(
                BackgroundExecutionPolicy.receiptJson(
                  toolName: 'memory_search',
                  taskId: 'call_1',
                  wake: true,
                ),
              )
              as Map<String, dynamic>;

      expect(receipt['type'], 'background_task');
      expect(receipt['status'], 'started');
      expect(receipt['task_id'], 'call_1');
      expect(receipt['tool'], 'memory_search');
      expect(receipt['wake_up'], isTrue);
    });

    test('the notice previews the result instead of inlining it', () {
      expect(
        BackgroundExecutionPolicy.noticeMessage(
          toolName: 'web_fetch',
          isError: false,
          content: 'ok',
        ),
        '[Background task completed · web_fetch]\n'
        'Status: success · 2 chars\n'
        'Preview: ok',
      );
      expect(
        BackgroundExecutionPolicy.noticeMessage(
          toolName: 'web_fetch',
          isError: true,
          content: 'boom',
        ),
        '[Background task failed · web_fetch]\n'
        'Status: failed · 4 chars\n'
        'Error: boom',
      );
      // An empty result keeps its status line but has nothing to preview.
      expect(
        BackgroundExecutionPolicy.noticeMessage(
          toolName: 'web_fetch',
          isError: false,
          content: null,
        ),
        '[Background task completed · web_fetch]\nStatus: success · 0 chars',
      );
      expect(
        BackgroundExecutionPolicy.noticeMessage(
          toolName: 'web_fetch',
          isError: false,
          content: 'ok',
        ).contains('Recall:'),
        isFalse,
      );
    });

    test('a recall id adds the handle that reads the full result', () {
      final completed = BackgroundExecutionPolicy.noticeMessage(
        toolName: 'web_fetch',
        isError: false,
        content: 'ok',
        recallId: 'tr_abc',
      );
      expect(
        completed,
        '[Background task completed · web_fetch]\n'
        'Status: success · 2 chars\n'
        'Preview: ok\n'
        'Recall: call context_recall with item_id "tr_abc" to read the full '
        'result (also on the tool card).',
      );
      expect(BackgroundExecutionPolicy.noticeOf(completed), (
        toolName: 'web_fetch',
        isError: false,
      ));
      expect(
        BackgroundExecutionPolicy.noticeMessage(
          toolName: 'web_fetch',
          isError: true,
          content: 'boom',
          recallId: 'tr_abc',
        ),
        '[Background task failed · web_fetch]\n'
        'Status: failed · 4 chars\n'
        'Error: boom\n'
        'Recall: call context_recall with item_id "tr_abc" to read the full '
        'output.',
      );
    });

    test('the notice folds line breaks and clips the preview lines', () {
      final folded = List<String>.generate(60, (index) => 'line $index').join(
        ' ',
      );
      final long = List<String>.generate(60, (index) => 'line $index').join(
        '\n',
      );
      final preview = BackgroundExecutionPolicy.noticeMessage(
        toolName: 'web_fetch',
        isError: false,
        content: long,
      ).split('\n');
      expect(preview[1], contains('Status: success · ${long.length} chars'));
      expect(
        preview[2],
        'Preview: ${folded.substring(0, BackgroundExecutionPolicy.noticePreviewChars)}',
      );

      final failed = BackgroundExecutionPolicy.noticeMessage(
        toolName: 'web_fetch',
        isError: true,
        content: 'x' * 400,
      ).split('\n');
      expect(
        failed[2],
        'Error: ${'x' * BackgroundExecutionPolicy.noticeErrorChars}',
      );
    });

    test('the preview never splits a surrogate pair', () {
      // 199 ASCII units put the cut inside the emoji's surrogate pair.
      final preview = BackgroundExecutionPolicy.noticeMessage(
        toolName: 'web_fetch',
        isError: false,
        content: '${'a' * 199}\u{1F600}',
      ).split('\n').firstWhere((line) => line.startsWith('Preview: '));
      final text = preview.substring('Preview: '.length);
      expect(text, 'a' * 199);
      expect(
        text.codeUnits.any((unit) => unit >= 0xD800 && unit <= 0xDFFF),
        isFalse,
      );
      expect(text.runes.length, 199);

      // The same cut on the longer failure budget.
      final failed = BackgroundExecutionPolicy.noticeMessage(
        toolName: 'web_fetch',
        isError: true,
        content: '${'a' * 299}\u{1F600}',
      ).split('\n').firstWhere((line) => line.startsWith('Error: '));
      expect(failed.substring('Error: '.length), 'a' * 299);
    });

    test('noticeOf still reads notices without status or recall lines', () {
      expect(
        BackgroundExecutionPolicy.noticeOf(
          '[Background task completed · web_fetch]\nResult:\nok',
        ),
        (toolName: 'web_fetch', isError: false),
      );
      expect(
        BackgroundExecutionPolicy.noticeOf(
          '[Background task failed · memory_delete]\nError:\nboom',
        ),
        (toolName: 'memory_delete', isError: true),
      );
    });

    test('noticeOf reads back a completed notice', () {
      final notice = BackgroundExecutionPolicy.noticeMessage(
        toolName: 'web_fetch',
        isError: false,
        content: 'ok',
      );

      expect(BackgroundExecutionPolicy.noticeOf(notice), (
        toolName: 'web_fetch',
        isError: false,
      ));
    });

    test('noticeOf reads back a failed notice', () {
      final notice = BackgroundExecutionPolicy.noticeMessage(
        toolName: 'memory_delete',
        isError: true,
        content: 'boom',
      );

      expect(BackgroundExecutionPolicy.noticeOf(notice), (
        toolName: 'memory_delete',
        isError: true,
      ));
    });

    test('noticeOf ignores ordinary text', () {
      expect(BackgroundExecutionPolicy.noticeOf('Please fetch the page.'), isNull);
      expect(BackgroundExecutionPolicy.noticeOf(''), isNull);
      // A header without a tool name is not a notice either.
      expect(
        BackgroundExecutionPolicy.noticeOf(
          BackgroundExecutionPolicy.noticeCompletedPrefix,
        ),
        isNull,
      );
    });
  });

  group('BackgroundExecutionTurnState', () {
    test('stops only when every call ran inline without waking', () {
      final state = BackgroundExecutionTurnState();
      expect(state.consumeShouldStop(), isFalse);

      state.noteForeground(wake: false);
      expect(state.consumeShouldStop(), isTrue);
      // The tally resets on every call.
      expect(state.consumeShouldStop(), isFalse);
    });

    test('one waking call keeps the turn going', () {
      final state = BackgroundExecutionTurnState();
      state.noteForeground(wake: false);
      state.noteForeground(wake: true);
      expect(state.consumeShouldStop(), isFalse);
    });

    test('a started background task keeps the turn going', () {
      final state = BackgroundExecutionTurnState();
      state.noteForeground(wake: false);
      state.noteBackgroundStarted();
      expect(state.consumeShouldStop(), isFalse);
    });

    test('a forced-foreground call keeps the turn going', () {
      final state = BackgroundExecutionTurnState();
      // A forced-foreground tool such as ask_user is recorded as waking.
      state.noteForeground(wake: true);
      state.noteForeground(wake: false);
      expect(state.consumeShouldStop(), isFalse);
    });
  });

  group('runWithBackgroundExecution', () {
    test('returns the receipt before the task finishes', () async {
      final gate = Completer<ClientToolResult>();
      final completed = Completer<BackgroundToolOutcome>();
      final state = BackgroundExecutionTurnState();

      final receipt = await runWithBackgroundExecution(
        run: () => gate.future,
        decision: const BackgroundExecutionDecision(
          background: true,
          wake: false,
        ),
        toolName: 'memory_search',
        conversationId: 'conv_1',
        toolArgs: const {'query': 'x'},
        toolCallId: 'call_1',
        turnState: state,
        onCompleted: (outcome) async {
          completed.complete(outcome);
        },
      );

      expect(receipt.content, contains('"status":"started"'));
      expect(receipt.content, contains('"task_id":"call_1"'));
      expect(completed.isCompleted, isFalse);
      // A started background task must keep the turn alive.
      expect(state.consumeShouldStop(), isFalse);

      gate.complete(const ClientToolResult('result', metadata: {'k': 'v'}));
      final outcome = await completed.future;
      expect(outcome.conversationId, 'conv_1');
      expect(outcome.toolName, 'memory_search');
      expect(outcome.toolCallId, 'call_1');
      expect(outcome.args, {'query': 'x'});
      expect(outcome.content, 'result');
      expect(outcome.metadata, {'k': 'v'});
      expect(outcome.isError, isFalse);
      expect(outcome.wake, isFalse);
    });

    test('a failure forces the wake', () async {
      final completed = Completer<BackgroundToolOutcome>();
      await runWithBackgroundExecution(
        run: () async => throw StateError('boom'),
        decision: const BackgroundExecutionDecision(
          background: true,
          wake: false,
        ),
        toolName: 'memory_search',
        conversationId: 'conv_1',
        toolArgs: const {},
        onCompleted: (outcome) async {
          completed.complete(outcome);
        },
      );

      final outcome = await completed.future;
      expect(outcome.isError, isTrue);
      expect(outcome.content, contains('boom'));
      expect(outcome.wake, isTrue);
    });

    test('a large memory delete forces the wake', () async {
      final completed = Completer<BackgroundToolOutcome>();
      await runWithBackgroundExecution(
        run: () async => ClientToolResult(jsonEncode({'deleted_chars': 2500})),
        decision: const BackgroundExecutionDecision(
          background: true,
          wake: false,
        ),
        toolName: 'memory_delete',
        conversationId: 'conv_1',
        toolArgs: const {},
        onCompleted: (outcome) async {
          completed.complete(outcome);
        },
      );

      final outcome = await completed.future;
      expect(outcome.isError, isFalse);
      expect(outcome.wake, isTrue);
    });

    test('a timeout counts as a failure and forces the wake', () async {
      final neverCompletes = Completer<ClientToolResult>();
      final completed = Completer<BackgroundToolOutcome>();
      await runWithBackgroundExecution(
        run: () => neverCompletes.future,
        decision: const BackgroundExecutionDecision(
          background: true,
          wake: false,
        ),
        toolName: 'memory_search',
        conversationId: 'conv_1',
        toolArgs: const {},
        timeout: const Duration(milliseconds: 50),
        onCompleted: (outcome) async {
          completed.complete(outcome);
        },
      );

      final outcome = await completed.future;
      expect(outcome.isError, isTrue);
      expect(outcome.content, contains('TimeoutException'));
      expect(outcome.wake, isTrue);
    });
  });
}
