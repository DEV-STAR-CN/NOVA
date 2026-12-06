// R3 独立验证 — 一条 assistant response 只认领一次搜索（Claude 流式同消息两次调用）
//
// 依据 `RequestToolDeclarations`：
//   - `searchBatchId` 在 **response 起点** 轮换（`roundStarted()`），HTTP attempt 不轮换
//   - `claimSearchBatch()` 对同一 response 只成功一次（成功或失败都不复原）
//   - 因此 Claude 流式里同一个 message 先后到达的两个 `search_web` call，
//     第二个拿不到认领 → 只会有第一次真的派发到执行器
//
// 纯逻辑 + 循环接线，零网络、零 Flutter 构建产物。

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/request_tool_declarations.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk_ids.dart';

void main() {
  group('一条 response 只认领一次搜索', () {
    test('the first claim wins and the second is refused', () {
      final declarations = RequestToolDeclarations();
      expect(declarations.claimSearchBatch(), isTrue);
      expect(
        declarations.claimSearchBatch(),
        isFalse,
        reason: 'the same response may not search twice',
      );
    });

    test('a failed search does not restore the claim', () {
      final declarations = RequestToolDeclarations();
      expect(declarations.claimSearchBatch(), isTrue);
      // 失败没有“返还”入口：同一 response 里仍然是 false
      expect(declarations.claimSearchBatch(), isFalse);
    });

    test('the next response gets a fresh claim and a new id', () {
      final declarations = RequestToolDeclarations();
      final firstId = declarations.searchBatchId;
      expect(declarations.claimSearchBatch(), isTrue);

      declarations.roundStarted();

      expect(declarations.searchBatchId, isNot(firstId));
      expect(declarations.claimSearchBatch(), isTrue);
    });

    test('the batch id is stable inside one response', () {
      final declarations = RequestToolDeclarations();
      declarations.roundStarted();
      final id = declarations.searchBatchId;
      expect(declarations.searchBatchId, id);
      expect(declarations.searchBatchId, id);
      expect(id, 'batch-1');
    });

    test('the id advances once per response, not per attempt', () {
      final declarations = RequestToolDeclarations();
      declarations.roundStarted();
      final first = declarations.searchBatchId;
      // 一个 response 内部的多次 HTTP attempt 不再轮换
      expect(declarations.searchBatchId, first);
      declarations.roundStarted();
      expect(declarations.searchBatchId, 'batch-2');
    });

    test('the declaration object is only current inside its zone', () {
      final declarations = RequestToolDeclarations();
      expect(RequestToolDeclarations.current, isNull);
      runZoned(
        () => expect(RequestToolDeclarations.current, same(declarations)),
        zoneValues: {RequestToolDeclarations: declarations},
      );
      expect(RequestToolDeclarations.current, isNull);
    });
  });

  group('循环接线：同一 response 的多次调用共享 batch id', () {
    test('calls of one response share an id and the next response rotates', () async {
      final declarations = RequestToolDeclarations();
      final seen = <String>[];
      var round = 0;

      List<EmitToolCall> callsOf(String prefix, int count) => [
        for (var i = 0; i < count; i++)
          emitToolCall(
            id: '$prefix-$i',
            name: 'search_web',
            arguments: const <String, dynamic>{'query': 'q'},
          ),
      ];

      await runZoned(
        () async {
          await runClientToolFollowUps(
            initialCalls: callsOf('first', 3),
            onToolCall: (name, args, {toolCallId}) async {
              seen.add(RequestToolDeclarations.current!.searchBatchId);
              return '{"ok":true}';
            },
            append: (_) {},
            sendFollowUp: () async* {
              yield const TextDelta(id: 't', text: 'next');
            },
            takeCallsAfterRound: () {
              round++;
              return round == 1 ? callsOf('second', 2) : const <EmitToolCall>[];
            },
            finish: () => emitFinish(ids: StreamChunkIds('finish')),
          ).toList();
        },
        zoneValues: {RequestToolDeclarations: declarations},
      );

      expect(seen, hasLength(5));
      final firstBatch = seen.take(3).toSet();
      final secondBatch = seen.skip(3).toSet();
      expect(firstBatch, hasLength(1), reason: 'one response = one batch id');
      expect(secondBatch, hasLength(1));
      expect(
        firstBatch.single,
        isNot(secondBatch.single),
        reason: 'the next response rotates the id',
      );
    });
  });
}

