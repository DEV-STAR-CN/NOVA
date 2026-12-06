import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:Kelivo/core/database/app_database.dart';
import 'package:Kelivo/core/database/chat_database_repository.dart';
import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/models/conversation.dart';
import 'package:Kelivo/core/models/conversation_context_window.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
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

/// Rolling-window advance through the real service: exact threshold, anchor
/// commit, and compare-and-set. Each turn is user + assistant + tool result so
/// the boundary rules are observable.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final services = <ChatService>[];
  final repositories = <ChatDatabaseRepository>[];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nova_window_advance_');
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
  });

  tearDown(() async {
    for (final service in services) {
      await service.close();
    }
    services.clear();
    for (final repository in repositories) {
      await repository.close();
    }
    repositories.clear();
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<ChatService> openService() async {
    final appDataDir = await AppDirectories.getAppDataDirectory();
    final file = File('${appDataDir.path}/${AppDatabase.databaseFileName}');
    final repository = ChatDatabaseRepository(
      AppDatabase.open(file: file),
      databaseFile: file,
    );
    await repository.ensureReady();
    repositories.add(repository);
    final service = ChatService(existingRepository: repository);
    services.add(service);
    return service;
  }

  Future<void> seedTurns(
    ChatService service, {
    required int turns,
    String conversationId = 'window-advance',
  }) async {
    final repository = service.chatRepositoryOrNull!;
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
    await repository.putMigrationBatch(
      conversations: [
        Conversation(
          id: conversationId,
          title: 'Window advance',
          messageIds: ids,
          createdAt: now,
          updatedAt: now.add(Duration(seconds: turns * 3)),
        ),
      ],
      messages: batch,
      toolEventsByMessageId: const {},
      geminiSignaturesByMessageId: const {},
    );
  }

  Assistant assistant({required int target, required int limit}) => Assistant(
    id: 'assistant-window',
    name: 'Window',
    limitContextMessages: true,
    contextWindowTarget: target,
    contextWindowLimit: limit,
  );

  test('advances at exactly M and stays put at M-1', () async {
    final service = await openService();
    await seedTurns(service, turns: 3); // 9 messages
    await service.init();
    const conversationId = 'window-advance';

    // M-1 is only meaningful with a live anchor: a fresh window establishes one
    // by design, so seed an existing anchor covering the whole conversation.
    await service.persistContextWindow(
      conversationId,
      const ConversationContextWindow(startGroupId: 'u0', target: 4, limit: 10),
      expectedStart: null,
    );
    final below = await service.resolveContextWindow(
      conversationId,
      assistant: assistant(target: 4, limit: 10), // 9 < 10
    );
    expect(below?.startGroupId, 'u0');
    expect(below?.pendingStartGroupId, isNull);

    final atLimit = await service.resolveContextWindow(
      conversationId,
      assistant: assistant(target: 4, limit: 9), // 9 == 9
    );
    expect(atLimit?.pendingStartGroupId, isNotNull);
    // The new anchor is a user turn, never the first message when N < count.
    expect(atLimit!.pendingStartGroupId, startsWith('u'));
    expect(atLimit.pendingStartGroupId, isNot('u0'));
  });

  test('equal bounds keep the legacy fixed count', () async {
    final service = await openService();
    await seedTurns(service, turns: 3);
    await service.init();
    final resolution = await service.resolveContextWindow(
      'window-advance',
      assistant: assistant(target: 9, limit: 9),
    );
    expect(resolution, isNull);
  });

  test('commit writes once, then compare-and-set refuses the stale baseline', () async {
    final service = await openService();
    await seedTurns(service, turns: 4); // 12 messages
    await service.init();
    const conversationId = 'window-advance';
    final a = assistant(target: 4, limit: 10);

    final resolution = await service.resolveContextWindow(
      conversationId,
      assistant: a,
    );
    final pending = resolution!.pendingStartGroupId;
    expect(pending, isNotNull);

    final first = await service.commitContextWindow(
      conversationId,
      pendingStartGroupId: pending!,
      expectedStartGroupId: resolution.baselineStartGroupId,
      assistant: a,
    );
    expect(first, isTrue);
    expect(
      ConversationContextWindow.fromExtras(
        service.getConversation(conversationId)!.extras,
      )?.startGroupId,
      pending,
    );

    // The same baseline is stale now: the anchor moved, so nothing is written.
    final second = await service.commitContextWindow(
      conversationId,
      pendingStartGroupId: pending,
      expectedStartGroupId: resolution.baselineStartGroupId,
      assistant: a,
    );
    expect(second, isFalse);

    // A resolved window now starts from the stored anchor and needs no advance.
    final settled = await service.resolveContextWindow(
      conversationId,
      assistant: a,
    );
    expect(settled?.startGroupId, pending);
    expect(settled?.pendingStartGroupId, isNull);
  });

  test('missing anchor rebuilds at the tail without throwing', () async {
    final service = await openService();
    await seedTurns(service, turns: 4);
    await service.init();
    const conversationId = 'window-advance';
    final a = assistant(target: 4, limit: 10);
    await service.persistContextWindow(
      conversationId,
      const ConversationContextWindow(
        startGroupId: 'deleted-group',
        target: 4,
        limit: 10,
      ),
      expectedStart: null,
    );
    final resolution = await service.resolveContextWindow(
      conversationId,
      assistant: a,
    );
    expect(resolution, isNotNull);
    expect(resolution!.pendingStartGroupId, isNotNull);
    expect(resolution.pendingStartGroupId, startsWith('u'));
  });
}
