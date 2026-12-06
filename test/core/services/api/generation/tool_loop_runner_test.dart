import 'dart:async';

import 'package:Kelivo/core/models/token_usage.dart';
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk_handler.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk_ids.dart';
import 'package:Kelivo/utils/mcp_structured_image.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a completed tool is emitted while the following tool is pending',
    () async {
      final secondStarted = Completer<void>();
      final finishSecond = Completer<String>();
      final first = Completer<Object?>();
      final done =
          executeClientTools(
            calls: [
              emitToolCall(
                id: 'image',
                name: 'generate_image',
                arguments: const {},
              ),
              emitToolCall(id: 'later', name: 'lookup', arguments: const {}),
            ],
            onToolCall: (_, _, {toolCallId}) async {
              if (toolCallId == 'image') return 'image ready';
              secondStarted.complete();
              return finishSecond.future;
            },
            emitCalls: true,
          ).forEach((chunk) {
            if (chunk case ToolCallResult(id: 'image', :final output)) {
              first.complete(output);
            }
          });
      try {
        await secondStarted.future;
        expect(first.isCompleted, isTrue);
        expect(await first.future, 'image ready');
      } finally {
        finishSecond.complete('later result');
        await done;
      }
    },
  );

  test('executeClientTools emits ToolCall* then ToolCallResult', () async {
    final chunks = await executeClientTools(
      calls: [
        emitToolCall(
          id: 'call_1',
          name: 'lookup',
          arguments: const <String, dynamic>{'q': 'kelivo'},
        ),
      ],
      onToolCall: (name, args, {toolCallId}) async => '{"ok":true}',
      emitCalls: true,
    ).toList();

    expect(chunks.whereType<ToolCallStart>().single.id, 'call_1');
    expect(chunks.whereType<ToolCallEnd>().single.id, 'call_1');
    expect(chunks.whereType<ToolCallResult>().single.output, '{"ok":true}');
    expect(chunks.whereType<ServerToolEnd>(), isEmpty);
  });

  test(
    'runClientToolFollowUps executes, appends, and stops when no more calls',
    () async {
      final appended = <String>[];
      var rounds = 0;
      final chunks = await runClientToolFollowUps(
        initialCalls: [
          emitToolCall(
            id: 'call_1',
            name: 'lookup',
            arguments: const <String, dynamic>{'q': '1'},
          ),
        ],
        onToolCall: (name, args, {toolCallId}) async => 'res-$toolCallId',
        append: (executed) {
          appended.addAll(executed.map((item) => item.content));
        },
        sendFollowUp: () async* {
          rounds += 1;
          yield const TextDelta(id: 't', text: 'done');
        },
        takeCallsAfterRound: () => const <EmitToolCall>[],
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
      ).toList();

      expect(appended, ['res-call_1']);
      expect(rounds, 1);
      expect(chunks.whereType<ToolCallResult>().single.output, 'res-call_1');
      expect(chunks.whereType<TextDelta>().single.text, 'done');
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );

  test(
    'runProviderToolRounds sends, executes after the round, then finishes',
    () async {
      var sends = 0;
      final appended = <int>[];
      final chunks = await runProviderToolRounds(
        sendRound: () async* {
          sends += 1;
          yield TextDelta(id: 't', text: 'round-$sends');
        },
        takeCalls: () => sends == 1
            ? [
                emitToolCall(
                  id: 'call_1',
                  name: 'lookup',
                  arguments: const <String, dynamic>{'q': '1'},
                ),
              ]
            : const <EmitToolCall>[],
        continueWithoutCalls: () => false,
        executeAfterRound: true,
        emitCalls: true,
        onToolCall: (name, args, {toolCallId}) async => 'res-$toolCallId',
        append: (executed) => appended.add(executed.length),
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
      ).toList();

      expect(sends, 2);
      expect(appended, [1]);
      expect(chunks.whereType<ToolCallStart>(), hasLength(1));
      expect(chunks.whereType<ToolCallResult>().single.output, 'res-call_1');
      // The boundary separates the calls from the results and later rounds.
      expect(
        chunks
            .where(
              (c) =>
                  c is TextDelta ||
                  c is ToolCallEnd ||
                  c is AssistantRoundEnd ||
                  c is ToolCallResult,
            )
            .map((c) => c.runtimeType),
        [TextDelta, ToolCallEnd, AssistantRoundEnd, ToolCallResult, TextDelta],
      );
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );

  test(
    'runClientToolFollowUps still emits ToolCall* on later rounds',
    () async {
      var rounds = 0;
      final chunks = await runClientToolFollowUps(
        initialCalls: [
          emitToolCall(
            id: 'call_1',
            name: 'lookup',
            arguments: const <String, dynamic>{'q': '1'},
          ),
        ],
        onToolCall: (name, args, {toolCallId}) async => 'res-$toolCallId',
        append: (_) {},
        sendFollowUp: () async* {
          rounds += 1;
          yield TextDelta(id: 't-$rounds', text: 'round-$rounds');
        },
        takeCallsAfterRound: () => rounds == 1
            ? [
                emitToolCall(
                  id: 'call_2',
                  name: 'lookup',
                  arguments: const <String, dynamic>{'q': '2'},
                ),
              ]
            : const <EmitToolCall>[],
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        emitCalls: true,
      ).toList();

      expect(chunks.whereType<ToolCallStart>().map((chunk) => chunk.id), [
        'call_1',
        'call_2',
      ]);
      expect(chunks.whereType<ToolCallStart>().map((chunk) => chunk.toolName), [
        'lookup',
        'lookup',
      ]);
      expect(chunks.whereType<ToolCallResult>().map((chunk) => chunk.id), [
        'call_1',
        'call_2',
      ]);
    },
  );

  test('runProviderToolRounds continues without calls when asked', () async {
    var sends = 0;
    final chunks = await runProviderToolRounds(
      sendRound: () async* {
        sends += 1;
        yield TextDelta(id: 't', text: 'pause-$sends');
      },
      takeCalls: () => const <EmitToolCall>[],
      continueWithoutCalls: () => sends < 2,
      executeAfterRound: false,
      append: (_) {},
      finish: () => emitFinish(ids: StreamChunkIds('finish')),
    ).toList();

    expect(sends, 2);
    expect(chunks.whereType<TextDelta>(), hasLength(2));
    expect(chunks.whereType<AssistantRoundEnd>(), isEmpty);
    expect(chunks.whereType<Finish>(), hasLength(1));
  });

  test(
    'three tool-call rounds keep the latest usage and do not double-count repeats',
    () async {
      const snapshots = [
        TokenUsage(promptTokens: 100, completionTokens: 20, totalTokens: 120),
        TokenUsage(promptTokens: 400, completionTokens: 60, totalTokens: 460),
        TokenUsage(promptTokens: 900, completionTokens: 70, totalTokens: 970),
      ];
      var sends = 0;
      TokenUsage? usage;
      final chunks = await runProviderToolRounds(
        sendRound: () async* {
          usage = snapshots[sends];
          sends += 1;
          yield Usage(usage!);
          yield TextDelta(id: 't-$sends', text: 'round-$sends');
        },
        takeCalls: () => sends < 3
            ? [
                emitToolCall(
                  id: 'call_$sends',
                  name: 'lookup',
                  arguments: <String, dynamic>{'q': '$sends'},
                ),
              ]
            : const <EmitToolCall>[],
        continueWithoutCalls: () => false,
        executeAfterRound: true,
        emitCalls: true,
        onToolCall: (name, args, {toolCallId}) async => 'res',
        append: (_) {},
        finish: () => emitFinish(ids: StreamChunkIds('finish'), usage: usage),
        usageOf: () => usage,
      ).toList();

      final result = StreamChunkHandler.collect(chunks);
      expect(result.usage!.promptTokens, 900);
      expect(result.usage!.completionTokens, 70);
      expect(result.usage!.totalTokens, 970);
      expect(
        result.totalUsage!.totalTokens,
        snapshots.fold<int>(0, (sum, usage) => sum + usage.totalTokens),
      );
      expect(chunks.whereType<Usage>().length, greaterThan(3));
    },
  );

  test('a silent round does not double-count prior usage', () async {
    const first = TokenUsage(
      promptTokens: 100,
      completionTokens: 20,
      totalTokens: 120,
    );
    const afterThird = TokenUsage(
      promptTokens: 600,
      completionTokens: 30,
      totalTokens: 630,
    );
    var sends = 0;
    TokenUsage? usage;
    final chunks = await runProviderToolRounds(
      sendRound: () async* {
        usage = null;
        sends += 1;
        if (sends == 1) {
          usage = first;
          yield const Usage(first);
        } else if (sends == 3) {
          usage = afterThird;
          yield const Usage(afterThird);
        }
        yield TextDelta(id: 't-$sends', text: 'round-$sends');
      },
      takeCalls: () => sends < 3
          ? [
              emitToolCall(
                id: 'call_$sends',
                name: 'lookup',
                arguments: <String, dynamic>{'q': '$sends'},
              ),
            ]
          : const <EmitToolCall>[],
      continueWithoutCalls: () => false,
      executeAfterRound: true,
      emitCalls: true,
      onToolCall: (name, args, {toolCallId}) async => 'res',
      append: (_) {},
      finish: () => emitFinish(ids: StreamChunkIds('finish'), usage: usage),
      usageOf: () => usage,
    ).toList();

    final result = StreamChunkHandler.collect(chunks);
    expect(result.usage!.promptTokens, 600);
    expect(result.usage!.completionTokens, 30);
    expect(result.usage!.totalTokens, 630);
    expect(result.totalUsage!.totalTokens, 750);
  });

  test(
    'streaming and non-streaming send Markdown to the model with mcpResult',
    () async {
      const markdown =
          'caption A\n![](https://cdn.example.com/a.png)\n'
          'caption B\n![](https://cdn.example.com/b.png)';
      final typed = const McpToolResult(
        markdown: markdown,
        imageUris: [
          'https://cdn.example.com/a.png',
          'https://cdn.example.com/b.png',
        ],
      );

      Future<Object?> onToolCall(
        String name,
        Map<String, dynamic> args, {
        String? toolCallId,
      }) async => typed;

      final streamed = await executeClientTools(
        calls: [
          emitToolCall(
            id: 'call_s',
            name: 'shot',
            arguments: const <String, dynamic>{},
            metadata: const {'anthropic': 'keep'},
          ),
        ],
        onToolCall: onToolCall,
      ).toList();

      ExecutedClientTool? appended;
      await runProviderToolRounds(
        sendRound: () async* {
          yield const TextDelta(id: 't', text: 'round');
        },
        takeCalls: () => appended == null
            ? [
                emitToolCall(
                  id: 'call_n',
                  name: 'shot',
                  arguments: const <String, dynamic>{},
                ),
              ]
            : const <EmitToolCall>[],
        continueWithoutCalls: () => false,
        executeAfterRound: true,
        onToolCall: onToolCall,
        append: (executed) {
          if (executed.isNotEmpty) appended = executed.single;
        },
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
      ).toList();

      final streamResult = streamed.whereType<ToolCallResult>().single;
      expect(streamResult.output, markdown);
      expect(streamResult.output, isNot(contains('"kelivo"')));
      expect(mcpResultImageUris(readMcpResultMetadata(streamResult.metadata)), [
        'https://cdn.example.com/a.png',
        'https://cdn.example.com/b.png',
      ]);
      expect(streamResult.metadata!['anthropic'], 'keep');

      expect(appended, isNotNull);
      expect(appended!.content, markdown);
      expect(mcpResultImageUris(readMcpResultMetadata(appended!.metadata)), [
        'https://cdn.example.com/a.png',
        'https://cdn.example.com/b.png',
      ]);
    },
  );

  test(
    'runClientToolFollowUps stops after tools without sending a follow-up',
    () async {
      var followUps = 0;
      final appended = <String>[];
      final chunks = await runClientToolFollowUps(
        initialCalls: [
          emitToolCall(
            id: 'call_1',
            name: 'probe',
            arguments: const <String, dynamic>{'q': '1'},
          ),
        ],
        onToolCall: (name, args, {toolCallId}) async => 'res-$toolCallId',
        append: (executed) {
          appended.addAll(executed.map((item) => item.content));
        },
        sendFollowUp: () async* {
          followUps += 1;
          yield const TextDelta(id: 't', text: 'should-not-run');
        },
        takeCallsAfterRound: () => const <EmitToolCall>[],
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        shouldStopAfterTools: () => true,
      ).toList();

      expect(followUps, 0);
      expect(appended, ['res-call_1']);
      expect(chunks.whereType<ToolCallResult>().single.output, 'res-call_1');
      expect(chunks.whereType<Finish>(), hasLength(1));
      expect(chunks.whereType<TextDelta>(), isEmpty);
    },
  );

  test(
    'runClientToolFollowUps sends the follow-up when shouldStopAfterTools is false',
    () async {
      var followUps = 0;
      var asked = 0;
      final chunks = await runClientToolFollowUps(
        initialCalls: [
          emitToolCall(
            id: 'call_1',
            name: 'probe',
            arguments: const <String, dynamic>{'q': '1'},
          ),
        ],
        onToolCall: (name, args, {toolCallId}) async => 'res-$toolCallId',
        append: (_) {},
        sendFollowUp: () async* {
          followUps += 1;
          yield TextDelta(id: 't', text: 'round-$followUps');
        },
        takeCallsAfterRound: () => const <EmitToolCall>[],
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        shouldStopAfterTools: () {
          asked += 1;
          return false;
        },
      ).toList();

      expect(asked, 1);
      expect(followUps, 1);
      expect(chunks.whereType<TextDelta>().single.text, 'round-1');
      expect(chunks.whereType<ToolCallResult>().single.output, 'res-call_1');
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );

  test(
    'runClientToolFollowUps nudges once when the round has no tool calls',
    () async {
      final nudges = <String>[];
      final seenAssistantText = <String>[];
      var followUps = 0;
      var nudgeRounds = 0;
      final chunks = await runClientToolFollowUps(
        initialCalls: const <EmitToolCall>[],
        onToolCall: (name, args, {toolCallId}) async => 'unused',
        append: (_) {},
        sendFollowUp: () async* {
          followUps += 1;
          yield TextDelta(id: 't', text: 'round-$followUps');
        },
        takeCallsAfterRound: () => const <EmitToolCall>[],
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        assistantTextOf: () => 'draft answer',
        onNoToolCallsNudge: (assistantText) {
          seenAssistantText.add(assistantText);
          nudgeRounds += 1;
          return nudgeRounds == 1 ? 'call the tool first' : null;
        },
        appendUserNudge: (text) => nudges.add(text),
      ).toList();

      expect(nudges, ['call the tool first']);
      expect(seenAssistantText, ['draft answer', 'draft answer']);
      expect(followUps, 1);
      expect(chunks.whereType<TextDelta>().single.text, 'round-1');
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );

  test(
    'runClientToolFollowUps finishes directly when the nudge returns null',
    () async {
      var followUps = 0;
      var asked = 0;
      var nudges = 0;
      final chunks = await runClientToolFollowUps(
        initialCalls: const <EmitToolCall>[],
        onToolCall: (name, args, {toolCallId}) async => 'unused',
        append: (_) {},
        sendFollowUp: () async* {
          followUps += 1;
          yield const TextDelta(id: 't', text: 'should-not-run');
        },
        takeCallsAfterRound: () => const <EmitToolCall>[],
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        assistantTextOf: () => 'draft answer',
        onNoToolCallsNudge: (_) {
          asked += 1;
          return null;
        },
        appendUserNudge: (_) => nudges += 1,
      ).toList();

      expect(asked, 1);
      expect(nudges, 0);
      expect(followUps, 0);
      expect(chunks.whereType<TextDelta>(), isEmpty);
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );

  test(
    'runClientToolFollowUps finishes when a nudge has no append target',
    () async {
      var followUps = 0;
      var asked = 0;
      final chunks = await runClientToolFollowUps(
        initialCalls: const <EmitToolCall>[],
        onToolCall: (name, args, {toolCallId}) async => 'unused',
        append: (_) {},
        sendFollowUp: () async* {
          followUps += 1;
          yield const TextDelta(id: 't', text: 'should-not-run');
        },
        takeCallsAfterRound: () => const <EmitToolCall>[],
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        assistantTextOf: () => 'draft answer',
        onNoToolCallsNudge: (_) {
          asked += 1;
          return 'call the tool first';
        },
      ).toList();

      expect(asked, 1);
      expect(followUps, 0);
      expect(chunks.whereType<TextDelta>(), isEmpty);
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );

  test('null nudge hook never reads the assistant text', () async {
    var textReads = 0;
    var sends = 0;
    await runProviderToolRounds(
      sendRound: () async* {
        sends += 1;
        yield const TextDelta(id: 't', text: 'only');
      },
      takeCalls: () => const <EmitToolCall>[],
      continueWithoutCalls: () => false,
      append: (_) {},
      finish: () => emitFinish(ids: StreamChunkIds('finish')),
      assistantTextOf: () {
        textReads += 1;
        return 'only';
      },
    ).toList();

    expect(sends, 1);
    expect(textReads, 0);
  });

  test(
    'runProviderToolRounds stops after tools without another round',
    () async {
      var sends = 0;
      var stops = 0;
      final appended = <int>[];
      final chunks = await runProviderToolRounds(
        sendRound: () async* {
          sends += 1;
          yield TextDelta(id: 't', text: 'round-$sends');
        },
        takeCalls: () => sends == 1
            ? [
                emitToolCall(
                  id: 'call_1',
                  name: 'probe',
                  arguments: const <String, dynamic>{'q': '1'},
                ),
              ]
            : const <EmitToolCall>[],
        continueWithoutCalls: () => false,
        executeAfterRound: true,
        onToolCall: (name, args, {toolCallId}) async => 'res-$toolCallId',
        append: (executed) => appended.add(executed.length),
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        shouldStopAfterTools: () {
          stops += 1;
          return true;
        },
      ).toList();

      expect(stops, 1);
      expect(sends, 1);
      expect(appended, [1]);
      expect(chunks.whereType<ToolCallResult>().single.output, 'res-call_1');
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );

  test('runProviderToolRounds nudges a round that called no tools', () async {
    final nudges = <String>[];
    final seenAssistantText = <String>[];
    var sends = 0;
    var nudgeRounds = 0;
    final chunks = await runProviderToolRounds(
      sendRound: () async* {
        sends += 1;
        yield TextDelta(id: 't', text: 'round-$sends');
      },
      takeCalls: () => const <EmitToolCall>[],
      continueWithoutCalls: () => false,
      append: (_) {},
      finish: () => emitFinish(ids: StreamChunkIds('finish')),
      assistantTextOf: () => 'round-$sends',
      onNoToolCallsNudge: (assistantText) {
        seenAssistantText.add(assistantText);
        nudgeRounds += 1;
        return nudgeRounds == 1 ? 'call the tool first' : null;
      },
      appendUserNudge: (text) => nudges.add(text),
    ).toList();

    expect(nudges, ['call the tool first']);
    expect(seenAssistantText, ['round-1', 'round-2']);
    expect(sends, 2);
    expect(chunks.whereType<TextDelta>(), hasLength(2));
    expect(chunks.whereType<Finish>(), hasLength(1));
  });

  test(
    'runProviderToolRounds finishes directly when the nudge returns null',
    () async {
      var sends = 0;
      var nudges = 0;
      final chunks = await runProviderToolRounds(
        sendRound: () async* {
          sends += 1;
          yield TextDelta(id: 't', text: 'round-$sends');
        },
        takeCalls: () => const <EmitToolCall>[],
        continueWithoutCalls: () => false,
        append: (_) {},
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        assistantTextOf: () => 'round-$sends',
        onNoToolCallsNudge: (_) => null,
        appendUserNudge: (_) => nudges += 1,
      ).toList();

      expect(sends, 1);
      expect(nudges, 0);
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );

  test(
    'runProviderToolRounds finishes when a nudge has no append target',
    () async {
      var sends = 0;
      var asked = 0;
      final chunks = await runProviderToolRounds(
        sendRound: () async* {
          sends += 1;
          yield TextDelta(id: 't', text: 'round-$sends');
        },
        takeCalls: () => const <EmitToolCall>[],
        continueWithoutCalls: () => false,
        append: (_) {},
        finish: () => emitFinish(ids: StreamChunkIds('finish')),
        assistantTextOf: () => 'round-$sends',
        onNoToolCallsNudge: (_) {
          asked += 1;
          return 'call the tool first';
        },
      ).toList();

      expect(asked, 1);
      expect(sends, 1);
      expect(chunks.whereType<TextDelta>(), hasLength(1));
      expect(chunks.whereType<Finish>(), hasLength(1));
    },
  );
}
