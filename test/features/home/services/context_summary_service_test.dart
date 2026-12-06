import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/context/context_recall.dart';
import 'package:Kelivo/features/home/services/context_summary_service.dart';

import '../../../support/business_test_harness.dart';

class _RecordingGenerate {
  final calls = <({String prompt, List<String>? imagePaths})>[];

  Future<String> call({
    required ProviderConfig config,
    required String modelId,
    required String prompt,
    List<String>? imagePaths,
  }) async {
    calls.add((prompt: prompt, imagePaths: imagePaths));
    return 'A short summary';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsProvider settings;
  late ChatService chat;

  /// Waits for the fire-and-forget summary work to reach the store.
  Future<void> settle() async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() async {
    settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    chat = ChatService();
  });

  tearDown(() {
    chat.dispose();
    settings.dispose();
  });

  ContextRecallItem toolItem() => ContextRecallItem(
    id: toolResultItemId('m1', 'call_1'),
    kind: ContextRecallKind.toolResult,
    messageId: 'm1',
    toolCallId: 'call_1',
    label: 'shell',
    sourceText: 'file listing',
  );

  ContextRecallItem imageItem() => const ContextRecallItem(
    id: 'img_0123456789abcdefabcd',
    kind: ContextRecallKind.image,
    messageId: 'm1',
    label: 'Image 1',
    sourceUri: '/tmp/does-not-exist.png',
  );

  test('does nothing without a summary model', () async {
    final generate = _RecordingGenerate();
    final service = ContextSummaryService(generate: generate.call);
    await service.ensureSummaries(
      conversationId: 'c1',
      items: [toolItem()],
      assistant: const Assistant(
        id: 'a1',
        name: 'a',
        contextSummaryEnabled: true,
      ),
      settings: settings,
      chatService: chat,
    );
    expect(generate.calls, isEmpty);
  });

  test('does nothing while the assistant summary switch is off', () async {
    await settings.setSummaryModel('provider', 'model');
    final generate = _RecordingGenerate();
    final service = ContextSummaryService(generate: generate.call);
    await service.ensureSummaries(
      conversationId: 'c1',
      items: [toolItem()],
      assistant: const Assistant(id: 'a1', name: 'a'),
      settings: settings,
      chatService: chat,
    );
    expect(generate.calls, isEmpty);
  });

  test('skips images when the summary model has no vision', () async {
    await settings.setSummaryModel('provider', 'model');
    final generate = _RecordingGenerate();
    final service = ContextSummaryService(
      generate: generate.call,
      supportsImageInput: (_, __, ___) => false,
    );
    await service.ensureSummaries(
      conversationId: 'c1',
      items: [imageItem()],
      assistant: const Assistant(
        id: 'a1',
        name: 'a',
        contextSummaryEnabled: true,
      ),
      settings: settings,
      chatService: chat,
    );
    expect(generate.calls, isEmpty);
    expect((await chat.contextRecallStore('c1')).summaries, isEmpty);
  });

  test('summarizes a tool result and stores the summary', () async {
    await settings.setSummaryModel('provider', 'model');
    final generate = _RecordingGenerate();
    final service = ContextSummaryService(generate: generate.call);
    final item = toolItem();
    await service.ensureSummaries(
      conversationId: 'c1',
      items: [item],
      assistant: const Assistant(
        id: 'a1',
        name: 'a',
        contextSummaryEnabled: true,
      ),
      settings: settings,
      chatService: chat,
    );
    expect(generate.calls, hasLength(1));
    expect(generate.calls.single.prompt, contains('tool result'));
    expect(generate.calls.single.prompt, contains('file listing'));
    await settle();
    final store = await chat.contextRecallStore('c1');
    expect(store.summaryOf(item.id), 'A short summary');
  });

  test('a failure is recorded once and never rethrown', () async {
    await settings.setSummaryModel('provider', 'model');
    var calls = 0;
    final service = ContextSummaryService(
      generate:
          ({
            required config,
            required modelId,
            required prompt,
            imagePaths,
          }) async {
            calls++;
            throw StateError('boom');
          },
    );
    final item = toolItem();
    await service.ensureSummaries(
      conversationId: 'c1',
      items: [item],
      assistant: const Assistant(
        id: 'a1',
        name: 'a',
        contextSummaryEnabled: true,
      ),
      settings: settings,
      chatService: chat,
    );
    await settle();
    final store = await chat.contextRecallStore('c1');
    expect(store.summaries[item.id]?.failed, isTrue);
    await service.ensureSummaries(
      conversationId: 'c1',
      items: [item],
      assistant: const Assistant(
        id: 'a1',
        name: 'a',
        contextSummaryEnabled: true,
      ),
      settings: settings,
      chatService: chat,
    );
    await settle();
    expect(calls, 1);
  });

  test('a stored summary is reused instead of calling the model again', () async {
    await settings.setSummaryModel('provider', 'model');
    final generate = _RecordingGenerate();
    final item = toolItem();
    const assistant = Assistant(
      id: 'a1',
      name: 'a',
      contextSummaryEnabled: true,
    );
    final service = ContextSummaryService(generate: generate.call);
    await service.ensureSummaries(
      conversationId: 'c1',
      items: [item],
      assistant: assistant,
      settings: settings,
      chatService: chat,
    );
    await settle();
    expect(generate.calls, hasLength(1));
    expect((await chat.contextRecallStore('c1')).summaryOf(item.id), isNotNull);

    // Same instance, same store: the persisted summary is read, not regenerated.
    await service.ensureSummaries(
      conversationId: 'c1',
      items: [item],
      assistant: assistant,
      settings: settings,
      chatService: chat,
    );
    await settle();
    expect(generate.calls, hasLength(1));

    // A fresh service has an empty in-flight set; only the store stops the call.
    final restarted = ContextSummaryService(generate: generate.call);
    await restarted.ensureSummaries(
      conversationId: 'c1',
      items: [item],
      assistant: assistant,
      settings: settings,
      chatService: chat,
    );
    await settle();
    expect(generate.calls, hasLength(1));
    expect(restarted.isPending(item.id), isFalse);
    expect(
      (await chat.contextRecallStore('c1')).summaryOf(item.id),
      'A short summary',
    );
  });
}
