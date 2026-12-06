import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/features/home/controllers/stream_controller.dart';
import 'package:Kelivo/features/chat/widgets/chat_message_widget.dart'
    show ToolUIPart;
import 'package:Kelivo/features/chat/widgets/timeline_projection.dart';
import '../../../support/business_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final startsInBackground in [false, true]) {
    test(
      'background tool result refreshes the timeline (background start=$startsInBackground)',
      () async {
        var currentConversationId = 'conversation-1';
        final settings = SettingsProvider(createBusinessTestPreferences());
        final controller = StreamController(
          onStateChanged: () {},
          getSettingsProvider: () => settings,
          getCurrentConversationId: () => currentConversationId,
        );
        addTearDown(controller.dispose);
        final message = ChatMessage(
          id: 'assistant-1',
          role: 'assistant',
          content: '',
          conversationId: currentConversationId,
          isStreaming: true,
        );
        final state = StreamingState(
          GenerationContext(
            assistantMessage: message,
            apiMessages: const [],
            userImagePaths: const [],
            providerKey: 'test',
            modelId: 'test',
            assistant: null,
            settings: settings,
            config: ProviderConfig(
              id: 'test',
              enabled: true,
              name: 'Test',
              apiKey: '',
              baseUrl: '',
            ),
            toolDefs: const [],
            supportsReasoning: true,
            enableReasoning: true,
            streamOutput: true,
          ),
        );
        var events = <Map<String, dynamic>>[];
        controller.markStreamingStarted(message.id);
        controller.restoreMessageUiState(
          message,
          getToolEventsFromDb: (_) => events,
        );
        if (startsInBackground) currentConversationId = 'new-draft';
        const start = ToolCallStart(id: 'tool-1', toolName: 'search_web');
        state.partsHandler.handle(start);
        controller.handleToolCallsChunk(start, state, recordCall: events.add);
        expect(controller.toolParts[message.id]!.single.loading, isTrue);

        currentConversationId = 'new-draft';
        controller.clearAllState(keepMessageIds: {message.id});
        const result = ToolCallResult(id: 'tool-1', output: 'search result');
        state.partsHandler.handle(result);
        await controller.handleToolResultsChunk(
          result,
          state,
          upsertToolEventInDb:
              (
                _, {
                required id,
                required name,
                required arguments,
                content,
                metadata,
              }) async {
                events = [
                  {
                    'id': id,
                    'name': name,
                    'arguments': arguments,
                    'content': content,
                  },
                ];
              },
        );
        final finished = message.copyWith(
          parts: state.partsHandler.parts,
          isStreaming: false,
        );
        controller.markStreamingEnded(message.id);
        currentConversationId = message.conversationId;
        controller.restoreMessageUiState(
          finished,
          getToolEventsFromDb: (_) => events,
        );
        final projection = projectAssistantTimeline(
          parts: finished.parts,
          liveTools: [
            for (final part in controller.toolParts[message.id] ?? [])
              TimelineToolRef(
                providerId: part.id,
                fallbackOrdinal: 0,
                toolName: part.toolName,
                arguments: part.arguments,
                content: part.content,
                loading: part.loading,
              ),
          ],
          reasoningSegments: const [],
          visualContent: '',
        );
        final projected = projection.blocks
            .expand((b) => b.steps)
            .where((s) => s.isTool)
            .single
            .tool!;
        expect(projected.loading, isFalse);
        expect(projected.content, 'search result');
      },
    );
  }

  test('a late background result retires the live tool card', () async {
    var currentConversationId = 'conversation-1';
    final settings = SettingsProvider(createBusinessTestPreferences());
    final controller = StreamController(
      onStateChanged: () {},
      getSettingsProvider: () => settings,
      getCurrentConversationId: () => currentConversationId,
    );
    addTearDown(controller.dispose);
    final message = ChatMessage(
      id: 'assistant-late',
      role: 'assistant',
      content: '',
      conversationId: currentConversationId,
      isStreaming: true,
    );
    final state = StreamingState(
      GenerationContext(
        assistantMessage: message,
        apiMessages: const [],
        userImagePaths: const [],
        providerKey: 'test',
        modelId: 'test',
        assistant: null,
        settings: settings,
        config: ProviderConfig(
          id: 'test',
          enabled: true,
          name: 'Test',
          apiKey: '',
          baseUrl: '',
        ),
        toolDefs: const [],
        supportsReasoning: true,
        enableReasoning: true,
        streamOutput: true,
      ),
    );
    final events = <Map<String, dynamic>>[];
    controller.markStreamingStarted(message.id);
    controller.restoreMessageUiState(
      message,
      getToolEventsFromDb: (_) => events,
    );
    const start = ToolCallStart(id: 'tool-late', toolName: 'search_web');
    state.partsHandler.handle(start);
    controller.handleToolCallsChunk(start, state, recordCall: events.add);
    expect(controller.toolParts[message.id]!.single.loading, isTrue);
    // The turn ended on the receipt and the user moved to another chat.
    final pending = message.copyWith(
      parts: state.partsHandler.parts,
      isStreaming: false,
    );
    controller.markStreamingEnded(message.id);
    currentConversationId = 'new-draft';

    controller.applyToolResult(
      messageId: message.id,
      conversationId: message.conversationId,
      id: 'tool-late',
      arguments: const {'query': 'kelivo'},
      content: 'final result',
    );

    final card = controller.toolParts[message.id]!.single;
    expect(card.loading, isFalse);
    expect(card.content, 'final result');

    currentConversationId = message.conversationId;
    final projection = projectAssistantTimeline(
      parts: pending.parts,
      liveTools: [
        for (final part in controller.toolParts[message.id] ?? [])
          TimelineToolRef(
            providerId: part.id,
            fallbackOrdinal: 0,
            toolName: part.toolName,
            arguments: part.arguments,
            content: part.content,
            loading: part.loading,
          ),
      ],
      reasoningSegments: const [],
      visualContent: '',
    );
    final projected = projection.blocks
        .expand((b) => b.steps)
        .where((s) => s.isTool)
        .single
        .tool!;
    expect(projected.loading, isFalse);
    expect(projected.content, 'final result');
  });

  test('a late result without a live card adds none', () {
    final settings = SettingsProvider(createBusinessTestPreferences());
    final controller = StreamController(
      onStateChanged: () {},
      getSettingsProvider: () => settings,
      getCurrentConversationId: () => 'conversation-1',
    );
    addTearDown(controller.dispose);
    final message = ChatMessage(
      id: 'assistant-no-live-card',
      role: 'assistant',
      content: '',
      conversationId: 'conversation-1',
    );
    controller.restoreMessageUiState(
      message,
      getToolEventsFromDb: (_) => const [],
    );

    controller.applyToolResult(
      messageId: message.id,
      conversationId: message.conversationId,
      id: 'tool-unknown',
      arguments: const {},
      content: 'final result',
    );

    expect(controller.toolParts[message.id], isNull);
  });

  test('a late result leaves an unrelated live card untouched', () {
    final settings = SettingsProvider(createBusinessTestPreferences());
    final controller = StreamController(
      onStateChanged: () {},
      getSettingsProvider: () => settings,
      getCurrentConversationId: () => 'conversation-1',
    );
    addTearDown(controller.dispose);
    final message = ChatMessage(
      id: 'assistant-other-card',
      role: 'assistant',
      content: '',
      conversationId: 'conversation-1',
    );
    controller.setToolParts(message.id, const [
      ToolUIPart(
        id: 'other-tool',
        toolName: 'search_web',
        arguments: {'query': 'other'},
        loading: true,
      ),
    ]);
    final before = controller.toolParts[message.id]!;

    controller.applyToolResult(
      messageId: message.id,
      conversationId: message.conversationId,
      id: 'call-missing',
      arguments: const {'query': 'kelivo'},
      content: 'final result',
    );

    final after = controller.toolParts[message.id]!;
    expect(identical(after, before), isTrue);
    expect(after, hasLength(1));
    expect(after.single.id, 'other-tool');
    expect(after.single.loading, isTrue);
    expect(after.single.content, isNull);
  });

  test('a late result notifies the listeners of the presented message', () {
    final settings = SettingsProvider(createBusinessTestPreferences());
    final controller = StreamController(
      onStateChanged: () {},
      getSettingsProvider: () => settings,
      getCurrentConversationId: () => 'conversation-1',
    );
    addTearDown(controller.dispose);
    final message = ChatMessage(
      id: 'assistant-notified',
      role: 'assistant',
      content: '',
      conversationId: 'conversation-1',
    );
    controller.setToolParts(message.id, const [
      ToolUIPart(
        id: 'tool-late',
        toolName: 'search_web',
        arguments: {},
        loading: true,
      ),
    ]);
    final notifier = controller.streamingContentNotifier.getNotifier(
      message.id,
    );
    var updates = 0;
    void listener() => updates++;
    notifier.addListener(listener);
    addTearDown(() => notifier.removeListener(listener));
    final versionBefore = notifier.value.toolPartsVersion;

    controller.applyToolResult(
      messageId: message.id,
      conversationId: message.conversationId,
      id: 'tool-late',
      arguments: const {'query': 'kelivo'},
      content: 'final result',
    );

    expect(updates, 1);
    expect(notifier.value.toolPartsVersion, versionBefore + 1);
    expect(controller.toolParts[message.id]!.single.loading, isFalse);
  });
}
