import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/database/chat_database_repository.dart';
import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/models/context_operation.dart';
import 'package:Kelivo/core/models/conversation.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/features/chat/widgets/context_message_count.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import '../../support/business_test_harness.dart';

class _FakePaths extends PathProviderPlatform {
  _FakePaths(this.path);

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late PathProviderPlatform previousPaths;
  late ChatDatabaseRepository repository;
  late ChatService chat;
  late AssistantProvider assistants;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('context_count_r4_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePaths(directory.path);
    repository = ChatDatabaseRepository.open(
      file: File('${directory.path}/chat.sqlite'),
    );
    await repository.ensureReady();
    chat = ChatService(existingRepository: repository);
    assistants = AssistantProvider(
      preferences: createBusinessTestPreferences(),
    );
    await assistants.loaded;
    final id = await assistants.addAssistant(name: 'Rolling');
    await assistants.setCurrentAssistant(id);
  });

  tearDown(() async {
    assistants.dispose();
    await chat.close();
    await repository.close();
    PathProviderPlatform.instance = previousPaths;
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  Future<String> seedMessages({
    required int count,
    String conversationId = 'conv-r4',
  }) async {
    final now = DateTime.utc(2026, 8, 10);
    final ids = <String>[];
    final batch = <({ChatMessage message, int messageOrder})>[];
    for (var i = 0; i < count; i++) {
      final msgId = 'm$i';
      ids.add(msgId);
      batch.add((
        message: ChatMessage(
          id: msgId,
          role: i.isEven ? 'user' : 'assistant',
          content: 'message $i',
          conversationId: conversationId,
          groupId: msgId,
          timestamp: now.add(Duration(seconds: i)),
        ),
        messageOrder: i,
      ));
    }
    await repository.putMigrationBatch(
      conversations: [
        Conversation(
          id: conversationId,
          title: 'Rolling Count',
          assistantId: assistants.currentAssistantId,
          messageIds: ids,
          createdAt: now,
          updatedAt: now.add(Duration(seconds: count)),
        ),
      ],
      messages: batch,
      toolEventsByMessageId: const {},
      geminiSignaturesByMessageId: const {},
    );
    await chat.init();
    return conversationId;
  }

  Future<void> pumpCount(WidgetTester tester, String? id) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: chat),
          ChangeNotifierProvider.value(value: assistants),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ContextMessageCount(conversationId: id)),
        ),
      ),
    );
  }

  Future<void> expectLabel(WidgetTester tester, String expected) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump();
      if (find.text(expected).evaluate().isNotEmpty) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(find.text(expected), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'rolling window ignores stale contextMessageSize 1282 and displays actual/N–M',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      final expectedText = (await tester.runAsync(() async {
        await assistants.updateAssistant(
          assistants.currentAssistant!.copyWith(
            limitContextMessages: true,
            contextMessageSize: 1282,
            contextWindowTarget: 50,
            contextWindowLimit: 100,
          ),
        );
        final id = await seedMessages(count: 1300, conversationId: 'over-1282');
        final resolved = await chat.resolveContextWindow(
          id,
          assistant: assistants.currentAssistant,
        );
        expect(resolved, isNotNull);
        return (id: id, label: '${resolved!.effectiveCount}/50–100 messages');
      }))!;

      await pumpCount(tester, expectedText.id);
      await expectLabel(tester, expectedText.label);
      expect(find.textContaining('1282'), findsNothing);
    },
  );

  testWidgets(
    'rolling window displays actual/N–M when message count is under limit',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      final id = (await tester.runAsync(() async {
        await assistants.updateAssistant(
          assistants.currentAssistant!.copyWith(
            limitContextMessages: true,
            contextMessageSize: 1282,
            contextWindowTarget: 50,
            contextWindowLimit: 100,
          ),
        );
        return seedMessages(count: 40, conversationId: 'under-limit');
      }))!;

      await pumpCount(tester, id);
      await expectLabel(tester, '40/50–100 messages');
    },
  );

  testWidgets(
    'fixed-count mode keeps N/M display when bounds are equal',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      final id = (await tester.runAsync(() async {
        await assistants.updateAssistant(
          assistants.currentAssistant!.copyWith(
            limitContextMessages: true,
            contextMessageSize: 80,
            contextWindowTarget: 80,
            contextWindowLimit: 80,
          ),
        );
        return seedMessages(count: 120, conversationId: 'fixed-80');
      }))!;

      await pumpCount(tester, id);
      await expectLabel(tester, '80/80 messages');
    },
  );

  testWidgets(
    'pinned fixed start overrides rolling window display to unlimited count',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      final id = (await tester.runAsync(() async {
        await assistants.updateAssistant(
          assistants.currentAssistant!.copyWith(
            limitContextMessages: true,
            contextMessageSize: 1282,
            contextWindowTarget: 50,
            contextWindowLimit: 100,
          ),
        );
        final convId = await seedMessages(
          count: 20,
          conversationId: 'fixed-start',
        );
        final snapshot = await chat.loadContextSnapshot(convId);
        await chat.appendContextOperation(
          convId,
          ContextOperation(
            id: 'fixed-op',
            kind: ContextOperationKind.start,
            anchorGroupId: ContextHistory.group(snapshot.messages[10]),
            appliedAfterGroupId: ContextHistory.group(snapshot.messages.last),
            sourceGroups: const [],
            dependencies: const [],
            createdAt: DateTime.now(),
          ),
          expectedFingerprint: snapshot.fingerprint,
        );
        return convId;
      }))!;

      await pumpCount(tester, id);
      await expectLabel(tester, '10 messages');
    },
  );
}
