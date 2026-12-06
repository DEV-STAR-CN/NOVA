import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:Kelivo/core/models/context_recall_store.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/context/context_recall.dart';

import '../../../support/claude_test_api.dart' show FakePathProviderPlatform;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform previousPaths;
  late ChatService chat;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('kelivo_recall_store_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir.path);
    SharedPreferences.setMockInitialValues({});
    chat = ChatService();
  });

  tearDown(() async {
    await chat.close();
    chat.dispose();
    PathProviderPlatform.instance = previousPaths;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test(
    'discarded temporary conversations ignore queued recall writes',
    () async {
      final conversation = await chat.createDraftConversation(temporary: true);
      final id = conversation.id;
      final item = toolResultItemId('reply', 'call');
      await chat.updateContextRecallStore(
        id,
        (store) => store.pinToolResult(item, true),
      );
      expect(
        (await chat.contextRecallStore(id)).pinnedToolResults,
        contains(item),
      );

      var invoked = false;
      final pending = chat.updateContextRecallStore(id, (store) {
        invoked = true;
        return store.pinToolResult(item, true);
      });
      chat.setCurrentConversation(null);
      await pending;

      expect(invoked, isFalse);
      expect((await chat.contextRecallStore(id)).pinnedToolResults, isEmpty);
      expect(await chat.imageContextHistory(id), isEmpty);
    },
  );

  test(
    'concurrent recall store updates are serialized per conversation',
    () async {
      final conversation = await chat.createConversation(title: 'recall');
      final id = conversation.id;
      final summaryId = toolResultItemId('a1', 'call_1');
      const pinnedId = 'tr_0123456789abcdefabcd';

      // A pin and a summary are both read-modify-write updates: without chaining
      // one of them overwrites the other's payload.
      await Future.wait([
        chat.updateContextRecallStore(
          id,
          (store) => store.pinToolResult(pinnedId, true),
        ),
        chat.updateContextRecallStore(
          id,
          (store) => store.withSummary(
            summaryId,
            const ContextRecallSummaryEntry(
              summary: 'Listed files.',
              kind: ContextRecallKind.toolResult,
              label: 'shell',
              createdAtMillis: 1,
            ),
          ),
        ),
      ]);

      final stored = await chat.contextRecallStore(id);
      expect(stored.pinnedToolResults, contains(pinnedId));
      expect(stored.summaryOf(summaryId), 'Listed files.');
    },
  );
}
