import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:Kelivo/core/database/app_database.dart';
import 'package:Kelivo/core/database/chat_database_repository.dart';
import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/models/conversation.dart';
import 'package:Kelivo/core/models/context_operation.dart';
import 'package:Kelivo/utils/app_directories.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getApplicationCachePath() async => '$path/cache';

  @override
  Future<String?> getTemporaryPath() async => '$path/tmp';
}

/// Rolling-window reads are anchored and bounded on real SQLite: the decision
/// must see the newest messages of the range, never the oldest prefix, and the
/// fetch must stop at the requested cap.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final repositories = <ChatDatabaseRepository>[];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nova_context_window_');
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
  });

  tearDown(() async {
    for (final repository in repositories) {
      await repository.close();
    }
    repositories.clear();
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<ChatDatabaseRepository> openRepository() async {
    final appDataDir = await AppDirectories.getAppDataDirectory();
    final file = File('${appDataDir.path}/${AppDatabase.databaseFileName}');
    final repository = ChatDatabaseRepository(
      AppDatabase.open(file: file),
      databaseFile: file,
    );
    await repository.ensureReady();
    repositories.add(repository);
    return repository;
  }

  /// Each turn is a user message followed by an assistant reply, and every
  /// assistant reply carries one tool result so boundaries can be observed.
  Future<(ChatDatabaseRepository, String, List<String>)> seedTurns({
    required int turns,
    String conversationId = 'window-conversation',
    bool trailingUser = false,
  }) async {
    final repository = await openRepository();
    final now = DateTime.utc(2026, 8, 10);
    final ids = <String>[];
    final batch = <({ChatMessage message, int messageOrder})>[];
    for (var turn = 0; turn < turns; turn++) {
      final userId = 'u$turn';
      final replyId = 'a$turn';
      final toolId = 't$turn';
      ids.addAll([userId, replyId, toolId]);
      batch.addAll([
        (
          message: ChatMessage(
            id: userId,
            role: 'user',
            content: 'question $turn',
            conversationId: conversationId,
            groupId: userId,
            timestamp: now.add(Duration(seconds: turn * 3)),
          ),
          messageOrder: batch.length,
        ),
        (
          message: ChatMessage(
            id: replyId,
            role: 'assistant',
            content: 'answer $turn',
            conversationId: conversationId,
            groupId: replyId,
            timestamp: now.add(Duration(seconds: turn * 3 + 1)),
          ),
          messageOrder: batch.length + 1,
        ),
        (
          message: ChatMessage(
            id: toolId,
            role: 'tool',
            content: 'tool result $turn',
            conversationId: conversationId,
            groupId: toolId,
            timestamp: now.add(Duration(seconds: turn * 3 + 2)),
          ),
          messageOrder: batch.length + 2,
        ),
      ]);
    }
    if (trailingUser) {
      final id = 'u$turns';
      ids.add(id);
      batch.add((
        message: ChatMessage(
          id: id,
          role: 'user',
          content: 'pending question',
          conversationId: conversationId,
          groupId: id,
          timestamp: now.add(Duration(seconds: turns * 3)),
        ),
        messageOrder: batch.length,
      ));
    }
    await repository.putMigrationBatch(
      conversations: [
        Conversation(
          id: conversationId,
          title: 'Window chat',
          messageIds: ids,
          createdAt: now,
          updatedAt: now.add(Duration(seconds: turns * 3)),
        ),
      ],
      messages: batch,
      toolEventsByMessageId: const {},
      geminiSignaturesByMessageId: const {},
    );
    return (repository, conversationId, ids);
  }

  test(
    'decision reads the newest part of the anchor range, not the oldest',
    () async {
      final (repository, conversationId, ids) = await seedTurns(turns: 30);
      final decision = await repository.decideContextWindow(
        conversationId,
        startGroupId: ids.first,
        target: 10,
        limit: 12,
      );
      // The cap is limit + 2, so the decision must describe the newest window and
      // stay bounded instead of counting the whole 90-message conversation.
      expect(decision.count, lessThanOrEqualTo(14));
      expect(decision.count, greaterThan(0));
      // A crossing start must be a user turn from the newest turns, never the
      // first message of the conversation.
      expect(decision.nextStartGroupId, isNotNull);
      expect(decision.nextStartGroupId, isNot(ids.first));
      expect(decision.nextStartGroupId, startsWith('u'));
    },
  );

  test(
    'no anchor below the limit anchors at the oldest message in range',
    () async {
      final (repository, conversationId, ids) = await seedTurns(turns: 3);
      final decision = await repository.decideContextWindow(
        conversationId,
        startGroupId: null,
        target: 10,
        limit: 12,
      );
      // Fewer than M messages: never pre-truncate to the target.
      expect(decision.count, 9);
      expect(decision.nextStartGroupId, ids.first);
      expect(decision.anchorMissing, isFalse);
    },
  );

  test('lost anchor falls back to the tail and never throws', () async {
    final (repository, conversationId, _) = await seedTurns(turns: 6);
    final decision = await repository.decideContextWindow(
      conversationId,
      startGroupId: 'deleted-group',
      target: 4,
      limit: 8,
    );
    expect(decision.anchorMissing, isTrue);
    expect(decision.count, greaterThan(0));
    // 18 messages > target, so the rebuilt anchor is a user turn.
    expect(decision.nextStartGroupId, startsWith('u'));
  });

  test(
    'windowed read keeps tool turns attached and is bounded by cap',
    () async {
      final (repository, conversationId, ids) = await seedTurns(turns: 20);
      final messages = await repository.getWindowedContextMessages(
        conversationId,
        startGroupId: 'u12',
        limit: 6,
      );
      expect(messages.length, lessThanOrEqualTo(8));
      expect(messages, isNotEmpty);
      // The newest message must be present: an ASC prefix would have cut it.
      expect(messages.last.id, ids.last);
      // A tool row is never the first retained message of its turn.
      final firstTool = messages.indexWhere((m) => m.role == 'tool');
      if (firstTool >= 0) {
        expect(
          messages.take(firstTool).any((m) => m.role == 'assistant'),
          isTrue,
          reason: 'tool result must stay with its assistant reply',
        );
      }
    },
  );

  test('target 1 anchors on the latest user, not the previous turn', () async {
    final (repository, conversationId, _) = await seedTurns(
      turns: 2,
      trailingUser: true,
    );
    final decision = await repository.decideContextWindow(
      conversationId,
      startGroupId: null,
      target: 1,
      limit: 7, // the conversation already has exactly 7 eligible messages
    );
    expect(decision.count, 7);
    // The newest eligible message is the pending user prompt, so target 1 must
    // end there instead of widening to the turn before it.
    expect(decision.nextStartGroupId, 'u2');
  });

  Future<String> appendOperation(
    ChatDatabaseRepository repository,
    String conversationId,
    ContextOperation operation,
  ) async {
    final snapshot = await repository.readContextSnapshot(conversationId);
    await repository.appendContextOperation(
      conversationId,
      operation,
      expectedFingerprint: snapshot.fingerprint,
    );
    return operation.id;
  }

  test(
    'a clear removes an old summary by position, not by sourceGroups',
    () async {
      final (repository, conversationId, _) = await seedTurns(turns: 6);
      final base = DateTime.utc(2026, 8, 10, 1);
      final summaryId = await appendOperation(
        repository,
        conversationId,
        ContextOperation(
          id: 'compress-old',
          kind: ContextOperationKind.compress,
          anchorGroupId: 'u1',
          appliedAfterGroupId: 'u1',
          sourceGroups: const ['u0', 'a0', 't0'],
          dependencies: const [],
          createdAt: base,
          summary: 'old summary',
          originalSummary: 'old summary',
        ),
      );
      // The clear deliberately does not list u1, so operationStatuses cannot see
      // it; normal projection still drops it because its position precedes the
      // clear anchor. The windowed read must match.
      await appendOperation(
        repository,
        conversationId,
        ContextOperation(
          id: 'clear-late',
          kind: ContextOperationKind.clear,
          anchorGroupId: 'u2',
          appliedAfterGroupId: 'u2',
          sourceGroups: const ['unlisted-group'],
          dependencies: const [],
          createdAt: base.add(const Duration(minutes: 1)),
        ),
      );

      final messages = await repository.getWindowedContextMessages(
        conversationId,
        startGroupId: 'u4',
        limit: 12,
      );
      expect(messages, isNotEmpty);
      expect(
        messages.any((m) => m.id == 'context-summary:$summaryId'),
        isFalse,
        reason: 'a summary before the clear anchor must not come back',
      );
    },
  );

  test('an earlier clear does not retire a summary created after it', () async {
    final (repository, conversationId, _) = await seedTurns(turns: 6);
    final base = DateTime.utc(2026, 8, 10, 1);
    // Clear first, compression second: creation order decides. The earlier clear
    // must not suppress the later summary even though its anchor is later.
    await appendOperation(
      repository,
      conversationId,
      ContextOperation(
        id: 'clear-first',
        kind: ContextOperationKind.clear,
        anchorGroupId: 'u1',
        appliedAfterGroupId: 'u1',
        sourceGroups: const ['u0', 'a0', 't0'],
        dependencies: const [],
        createdAt: base,
      ),
    );
    final summaryId = await appendOperation(
      repository,
      conversationId,
      ContextOperation(
        id: 'compress-after-clear',
        kind: ContextOperationKind.compress,
        anchorGroupId: 'u3',
        appliedAfterGroupId: 'u3',
        sourceGroups: const ['u2', 'a2', 't2'],
        dependencies: const [],
        createdAt: base.add(const Duration(minutes: 1)),
        summary: 'summary after clear',
        originalSummary: 'summary after clear',
      ),
    );

    // Window starts after the summary anchor, so it is re-added from the
    // operation log rather than projected in place.
    final messages = await repository.getWindowedContextMessages(
      conversationId,
      startGroupId: 'u5',
      limit: 12,
    );
    expect(
      messages.any((m) => m.id == 'context-summary:$summaryId'),
      isTrue,
      reason: 'a clear created before the summary cannot retire it',
    );
  });

  test(
    'a compression spanning the window floor still replaces in-window sources',
    () async {
      final (repository, conversationId, _) = await seedTurns(turns: 6);
      final summaryId = await appendOperation(
        repository,
        conversationId,
        ContextOperation(
          id: 'compress-span',
          kind: ContextOperationKind.compress,
          anchorGroupId: 'u3',
          appliedAfterGroupId: 'u3',
          // a1 is before the floor (window starts at u2); a2 and u2 are inside it.
          sourceGroups: const ['a1', 'u2', 'a2'],
          dependencies: const [],
          createdAt: DateTime.utc(2026, 8, 10, 1),
          summary: 'spanning summary',
          originalSummary: 'spanning summary',
        ),
      );

      final messages = await repository.getWindowedContextMessages(
        conversationId,
        startGroupId: 'u2',
        limit: 12,
      );
      final ids = messages.map((m) => m.id).toSet();
      expect(ids, contains('context-summary:$summaryId'));
      expect(ids, isNot(contains('u2')));
      expect(ids, isNot(contains('a2')));
      // The newest turn is unaffected.
      expect(ids, contains('u5'));
    },
  );
}
