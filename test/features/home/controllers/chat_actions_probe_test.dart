// Nova: wiring tests for the tool availability probe (Settings → Debug).
//
// They drive the real chunk handler and the real probe state machine, so the
// transcript rules (no probe card, no probe event, no duplicated answer) are
// asserted where they actually run.

import 'package:Kelivo/core/database/generation_run.dart';
import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/models/message_part.dart';
import 'package:Kelivo/core/models/tool_availability_probe_config.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/mobile_background.dart';
import 'package:Kelivo/features/home/controllers/chat_actions.dart';
import 'package:Kelivo/features/home/controllers/chat_controller.dart';
import 'package:Kelivo/features/home/controllers/generation_controller.dart';
import 'package:Kelivo/features/home/controllers/home_view_model.dart';
import 'package:Kelivo/features/home/controllers/stream_controller.dart';
import 'package:Kelivo/features/home/services/background_execution.dart';
import 'package:Kelivo/features/home/services/message_builder_service.dart';
import 'package:Kelivo/features/home/services/message_generation_service.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/business_test_harness.dart';

const ToolAvailabilityProbeConfig _probeConfig = ToolAvailabilityProbeConfig(
  enabled: true,
);

/// The payload the probe's read tool hands out in these tests.
const String _payload = '<conversation>packed</conversation>';

/// Keeps what the terminal write hands to storage.
class _RecordingChatService extends ChatService {
  ChatMessage? lastMessage;
  List<Map<String, dynamic>> lastToolEvents = const [];
  final terminalStates = <GenerationRunState>[];

  @override
  Future<GenerationRun?> finalizeGenerationRunSilent({
    required ChatMessage message,
    required List<Map<String, dynamic>> toolEvents,
    required String? generationRunId,
    required GenerationRunState? expectedState,
    required int? expectedStateRevision,
    required GenerationRunState terminalState,
    int? checkpointSeq,
    String? errorCode,
  }) async {
    lastMessage = message;
    lastToolEvents = toolEvents;
    terminalStates.add(terminalState);
    return null;
  }
}

ChatActions _actionsFor(
  BuildContext context,
  ChatService service,
  SettingsProvider settings,
  MobileBackgroundCoordinator background,
) {
  final chatController = ChatController(chatService: service);
  final streamController = StreamController(
    onStateChanged: () {},
    getSettingsProvider: () => settings,
    getCurrentConversationId: () => 'conversation-1',
  );
  final messageBuilder = MessageBuilderService(
    chatService: service,
    contextProvider: context,
  );
  final generationController = GenerationController(
    chatService: service,
    chatController: chatController,
    streamController: streamController,
    messageBuilderService: messageBuilder,
    contextProvider: context,
    onStateChanged: () {},
    getTitleForLocale: (_) => 'title',
  );
  final messageGeneration = MessageGenerationService(
    chatService: service,
    messageBuilderService: messageBuilder,
    generationController: generationController,
    streamController: streamController,
    contextProvider: context,
  );
  final viewModel = HomeViewModel(
    chatService: service,
    messageBuilderService: messageBuilder,
    messageGenerationService: messageGeneration,
    generationController: generationController,
    streamController: streamController,
    chatController: chatController,
    contextProvider: context,
    getTitleForLocale: (_) => 'title',
  );
  return ChatActions(
    chatService: service,
    chatController: chatController,
    streamController: streamController,
    generationController: generationController,
    messageGenerationService: messageGeneration,
    contextProvider: context,
    viewModel: viewModel,
    backgroundCoordinator: background,
  );
}

StreamingState _stateFor(
  SettingsProvider settings, {
  bool generateTitleOnFinish = true,
}) => StreamingState(
  GenerationContext(
    assistantMessage: ChatMessage(
      id: 'assistant',
      role: 'assistant',
      conversationId: 'conversation-1',
      isStreaming: true,
    ),
    apiMessages: const [],
    userImagePaths: const [],
    providerKey: 'test',
    modelId: 'test',
    assistant: null,
    settings: settings,
    config: ProviderConfig(
      id: 'test',
      enabled: true,
      name: 'test',
      apiKey: '',
      baseUrl: '',
    ),
    toolDefs: const [],
    supportsReasoning: false,
    enableReasoning: false,
    streamOutput: true,
    generateTitleOnFinish: generateTitleOnFinish,
  ),
);

/// Pumps a host that owns a real [ChatActions] and returns it with a fresh
/// [StreamingState] for 'assistant'.
Future<({ChatActions actions, StreamingState state})> _pumpHarness(
  WidgetTester tester, {
  ChatService? service,
  bool generateTitleOnFinish = true,
}) async {
  final chatService = service ?? ChatService();
  final settings = SettingsProvider(createBusinessTestPreferences());
  final background = MobileBackgroundCoordinator(
    platform: TargetPlatform.linux,
  );
  late ChatActions actions;
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            actions = _actionsFor(context, chatService, settings, background);
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  addTearDown(actions.streamController.dispose);
  addTearDown(background.dispose);
  addTearDown(settings.dispose);
  return (
    actions: actions,
    state: _stateFor(settings, generateTitleOnFinish: generateTitleOnFinish),
  );
}

/// Lets the presentation timers run out and cancels what is left.
Future<void> _settle(
  WidgetTester tester,
  ChatActions actions,
  StreamingState state,
) async {
  await tester.pump(const Duration(milliseconds: 50));
  actions.streamController.cleanupTimers(state.messageId);
}

/// Text the transcript would show, joined in part order.
String _visibleText(StreamingState state) => state.partsHandler.parts
    .whereType<TextPart>()
    .map((part) => part.text)
    .join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(const {});

  testWidgets('foreground no-wake stops even while the probe is pending', (
    tester,
  ) async {
    final h = await _pumpHarness(tester);
    final messageId = h.state.messageId;
    h.actions.debugStartProbeRun(messageId, _probeConfig, _payload);
    final backgroundTurnState = BackgroundExecutionTurnState();

    bool shouldStop() => h.actions.debugShouldStopAfterTools(
      messageId,
      probeEnabled: _probeConfig.enabled,
      backgroundTurnState: backgroundTurnState,
    );

    expect(h.actions.debugProbeState(messageId)!.done, isFalse);
    backgroundTurnState.noteForeground(wake: true);
    expect(shouldStop(), isFalse);

    backgroundTurnState.noteForeground(wake: false);
    expect(shouldStop(), isTrue);
    expect(h.actions.debugProbeState(messageId)!.done, isFalse);
    expect(shouldStop(), isFalse, reason: 'the previous tally was consumed');

    h.actions.debugProbeToolResult(messageId, 'read_input', {}, null);
    h.actions.debugProbeToolResult(messageId, 'write_output', {
      'content': 'answer',
    }, null);
    expect(h.actions.debugProbeState(messageId)!.done, isTrue);
    expect(shouldStop(), isTrue);
  });

  testWidgets('accepted probe text is not injected into the reply twice', (
    tester,
  ) async {
    final h = await _pumpHarness(tester);
    final actions = h.actions;
    final state = h.state;
    final messageId = state.messageId;
    actions.debugStartProbeRun(messageId, _probeConfig, _payload);

    // The model reads the payload, then answers without calling a tool.
    expect(
      actions.debugProbeToolResult(
        messageId,
        'read_input',
        const <String, dynamic>{},
        'read-1',
      ),
      _payload,
    );
    String? nudge;
    Stream<StreamChunk> modelStream() async* {
      yield const TextDelta(id: 'answer', text: 'hello');
      // Round end: the probe accepts the streamed text as the answer.
      nudge = actions.debugProbeNoToolCalls(messageId, 'hello');
    }

    await for (final chunk in actions.debugWithProbeAnswer(
      modelStream(),
      messageId,
    )) {
      await actions.debugHandleStreamChunk(chunk, state);
    }

    expect(nudge, isNull);
    final run = actions.debugProbeState(messageId)!;
    expect(run.done, isTrue);
    expect(run.finalText, isNull);
    expect(_visibleText(state), 'hello');
    await _settle(tester, actions, state);
  });

  group('empty tool name on the first frame', () {
    testWidgets('a probe call leaves no part and no tool event', (
      tester,
    ) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final state = h.state;
      actions.debugStartProbeRun(state.messageId, _probeConfig, _payload);

      for (final chunk in const <StreamChunk>[
        ToolCallStart(id: 'c1'),
        ToolCallDelta(id: 'c1', toolNameDelta: 'read_input'),
        ToolCallEnd('c1'),
        ToolCallResult(id: 'c1', output: _payload),
      ]) {
        await actions.debugHandleStreamChunk(chunk, state);
      }

      expect(
        actions.streamController.getToolParts(state.messageId) ?? const [],
        isEmpty,
      );
      expect(actions.debugToolEventsFor(state.messageId), isEmpty);
      expect(state.partsHandler.parts.whereType<ToolCallPart>(), isEmpty);
      await _settle(tester, actions, state);
    });

    testWidgets('an ordinary tool still builds its card', (tester) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final state = h.state;
      actions.debugStartProbeRun(state.messageId, _probeConfig, _payload);

      for (final chunk in const <StreamChunk>[
        ToolCallStart(id: 'c2'),
        ToolCallDelta(id: 'c2', toolNameDelta: 'search_web'),
        ToolCallEnd('c2'),
        ToolCallResult(id: 'c2', output: 'found'),
      ]) {
        await actions.debugHandleStreamChunk(chunk, state);
      }

      final parts = actions.streamController.getToolParts(state.messageId)!;
      expect(parts, hasLength(1));
      expect(parts.single.id, 'c2');
      expect(parts.single.toolName, 'search_web');
      expect(parts.single.content, 'found');
      expect(parts.single.loading, isFalse);
      expect(actions.debugToolEventsFor(state.messageId).map((e) => e['id']), [
        'c2',
      ]);
      await _settle(tester, actions, state);
    });
  });

  group('read tool', () {
    testWidgets('answers the payload once, then a reminder', (tester) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final messageId = h.state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);

      expect(
        actions.debugProbeToolResult(
          messageId,
          'read_input',
          const <String, dynamic>{},
          'r1',
        ),
        _payload,
      );
      final reminder =
          actions.debugProbeToolResult(
                messageId,
                'read_input',
                const <String, dynamic>{},
                'r2',
              )
              as String;
      expect(reminder, contains('Input already loaded'));
      expect(reminder, contains('write_output'));
      await _settle(tester, actions, h.state);
    });
  });

  group('write tool', () {
    testWidgets('a valid write ends the probe with ok', (tester) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final messageId = h.state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);
      actions.debugProbeToolResult(
        messageId,
        'read_input',
        const <String, dynamic>{},
        'r1',
      );

      expect(
        actions.debugProbeToolResult(
          messageId,
          'write_output',
          const <String, dynamic>{'content': 'final answer'},
          'w1',
        ),
        'ok',
      );
      final run = actions.debugProbeState(messageId)!;
      expect(run.done, isTrue);
      expect(run.finalText, 'final answer');
      await _settle(tester, actions, h.state);
    });

    testWidgets('a write before the read is rejected while retries remain', (
      tester,
    ) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final messageId = h.state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);

      expect(
        actions.debugProbeToolResult(
          messageId,
          'write_output',
          const <String, dynamic>{'content': 'too early'},
          'w1',
        ),
        'Error: must call `read_input` first before `write_output`.',
      );
      expect(actions.debugProbeState(messageId)!.done, isFalse);
      await _settle(tester, actions, h.state);
    });

    testWidgets('a write without content asks for valid arguments', (
      tester,
    ) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final messageId = h.state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);

      final reply =
          actions.debugProbeToolResult(
                messageId,
                'write_output',
                const <String, dynamic>{},
                'w1',
              )
              as String;
      expect(reply, startsWith('Invalid arguments'));
      expect(actions.debugProbeState(messageId)!.done, isFalse);
      await _settle(tester, actions, h.state);
    });
  });

  group('round without tool calls', () {
    testWidgets('nudges while the payload was never read', (tester) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final messageId = h.state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);

      final nudge = actions.debugProbeNoToolCalls(messageId, 'draft answer');
      expect(nudge, contains('read_input'));
      expect(actions.debugProbeState(messageId)!.done, isFalse);
      await _settle(tester, actions, h.state);
    });

    testWidgets('accepts the streamed text without keeping a copy', (
      tester,
    ) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final messageId = h.state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);
      actions.debugProbeToolResult(
        messageId,
        'read_input',
        const <String, dynamic>{},
        'r1',
      );

      expect(actions.debugProbeNoToolCalls(messageId, 'hello'), isNull);
      final run = actions.debugProbeState(messageId)!;
      expect(run.done, isTrue);
      expect(run.finalText, isNull);
      await _settle(tester, actions, h.state);
    });

    testWidgets('fails as empty text once retries are used and nothing came', (
      tester,
    ) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final messageId = h.state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);

      expect(actions.debugProbeNoToolCalls(messageId, '   '), isNotNull);
      expect(actions.debugProbeNoToolCalls(messageId, '   '), isNull);
      final run = actions.debugProbeState(messageId)!;
      expect(run.done, isTrue);
      expect(run.failedReason, 'emptyText');
      await _settle(tester, actions, h.state);
    });
  });

  group('a call whose name arrives after its arguments', () {
    // Chat Completions reports the start without a name, the parameter deltas
    // immediately, and only then the name. The card built by those deltas has
    // to disappear once the handler recognises the call.
    const List<StreamChunk> lateNameSequence = <StreamChunk>[
      ToolCallStart(id: 'c1'),
      ToolCallDelta(id: 'c1', inputDelta: '{"con'),
      ToolCallDelta(id: 'c1', toolNameDelta: 'write_output'),
      ToolCallDelta(id: 'c1', inputDelta: 'tent"}'),
      ToolCallEnd('c1'),
      ToolCallResult(id: 'c1', output: 'ok'),
    ];

    testWidgets('a probe call leaves no part, card or event behind', (
      tester,
    ) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final state = h.state;
      final messageId = state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);
      actions.debugProbeToolResult(
        messageId,
        'read_input',
        const <String, dynamic>{},
        'r1',
        state,
      );

      for (final chunk in lateNameSequence) {
        await actions.debugHandleStreamChunk(chunk, state);
      }
      // The stream alone cannot tell: the card is built before the name shows.
      expect(state.partsHandler.parts.whereType<ToolCallPart>(), hasLength(1));

      expect(
        actions.debugProbeToolResult(
          messageId,
          'write_output',
          const <String, dynamic>{'content': 'final answer'},
          'c1',
          state,
        ),
        'ok',
      );

      expect(state.partsHandler.parts.whereType<ToolCallPart>(), isEmpty);
      expect(
        actions.streamController.getToolParts(messageId) ?? const [],
        isEmpty,
      );
      expect(actions.debugToolEventsFor(messageId), isEmpty);
      await _settle(tester, actions, state);
    });

    testWidgets('the error write drops a registered probe call', (
      tester,
    ) async {
      final service = _RecordingChatService();
      final h = await _pumpHarness(tester, service: service);
      final actions = h.actions;
      final state = h.state;
      final messageId = state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);
      actions.debugProbeToolResult(
        messageId,
        'read_input',
        const <String, dynamic>{},
        'r1',
      );
      for (final chunk in lateNameSequence) {
        await actions.debugHandleStreamChunk(chunk, state);
      }
      // A registered id whose part is still folded in: the case the write-time
      // filter has to cover on its own.
      expect(
        actions.debugProbeToolResult(
          messageId,
          'write_output',
          const <String, dynamic>{'content': 'final answer'},
          'c1',
        ),
        'ok',
      );
      expect(state.partsHandler.parts.whereType<ToolCallPart>(), hasLength(1));

      await actions.debugHandleStreamError(StateError('stream failed'), state);

      expect(service.terminalStates, [GenerationRunState.failed]);
      expect(service.lastMessage, isNotNull);
      expect(service.lastMessage!.parts.whereType<ToolCallPart>(), isEmpty);
      expect(service.lastToolEvents, isEmpty);
      await _settle(tester, actions, state);
    });

    testWidgets('an ordinary tool keeps its card through the same sequence', (
      tester,
    ) async {
      final h = await _pumpHarness(tester);
      final actions = h.actions;
      final state = h.state;
      final messageId = state.messageId;
      actions.debugStartProbeRun(messageId, _probeConfig, _payload);

      for (final chunk in const <StreamChunk>[
        ToolCallStart(id: 'c9'),
        ToolCallDelta(id: 'c9', inputDelta: '{"qu'),
        ToolCallDelta(id: 'c9', toolNameDelta: 'search_web'),
        ToolCallDelta(id: 'c9', inputDelta: 'ery":"nova"}'),
        ToolCallEnd('c9'),
        ToolCallResult(id: 'c9', output: 'found'),
      ]) {
        await actions.debugHandleStreamChunk(chunk, state);
      }

      final parts = actions.streamController.getToolParts(messageId)!;
      expect(parts, hasLength(1));
      expect(parts.single.id, 'c9');
      expect(parts.single.toolName, 'search_web');
      expect(parts.single.content, 'found');
      expect(parts.single.loading, isFalse);
      expect(state.partsHandler.parts.whereType<ToolCallPart>(), hasLength(1));
      expect(actions.debugToolEventsFor(messageId).map((e) => e['id']), ['c9']);
      await _settle(tester, actions, state);
    });
  });

  // The card exists before the name identifies the call as the probe's, so the
  // terminal write is the only place that can still drop it.
  group('a registered probe call that is still folded into the parts', () {
    const List<StreamChunk> unrenamedProbeCall = <StreamChunk>[
      ToolCallStart(id: 'c1'),
      ToolCallDelta(id: 'c1', inputDelta: '{"con'),
      ToolCallDelta(id: 'c1', toolNameDelta: 'write_output'),
    ];

    /// Feeds the call above and returns with its id registered by the tool
    /// handler while its part is still folded into the parts.
    Future<({ChatActions actions, StreamingState state})> seedCall(
      WidgetTester tester,
      ChatService service,
    ) async {
      final h = await _pumpHarness(
        tester,
        service: service,
        generateTitleOnFinish: false,
      );
      final actions = h.actions;
      final state = h.state;
      actions.debugStartProbeRun(state.messageId, _probeConfig, _payload);
      actions.debugProbeToolResult(
        state.messageId,
        'read_input',
        const <String, dynamic>{},
        'r1',
      );
      for (final chunk in unrenamedProbeCall) {
        await actions.debugHandleStreamChunk(chunk, state);
      }
      // Like the real tool loop: the handler recognises the call, so its id is
      // recorded there while the part built from its arguments stays behind.
      expect(
        actions.debugProbeToolResult(
          state.messageId,
          'write_output',
          const <String, dynamic>{'content': 'final answer'},
          'c1',
        ),
        'ok',
      );
      expect(state.partsHandler.parts.whereType<ToolCallPart>(), hasLength(1));
      return h;
    }

    testWidgets('cancel keeps it out of the persisted reply', (tester) async {
      final service = _RecordingChatService();
      final h = await seedCall(tester, service);

      h.actions.debugTrackActiveMessage(
        h.state.ctx.assistantMessage.copyWith(
          parts: h.state.partsHandler.parts,
        ),
        state: h.state,
      );
      await h.actions.cancelStreamingById(h.state.conversationId);

      expect(service.terminalStates, [GenerationRunState.cancelled]);
      expect(service.lastMessage, isNotNull);
      expect(service.lastMessage!.isStreaming, isFalse);
      expect(service.lastMessage!.parts.whereType<ToolCallPart>(), isEmpty);
      expect(service.lastToolEvents, isEmpty);
      await _settle(tester, h.actions, h.state);
    });

    testWidgets('completion keeps it out of the persisted reply', (
      tester,
    ) async {
      final service = _RecordingChatService();
      final h = await seedCall(tester, service);

      await h.actions.debugFinishStreaming(h.state);

      expect(service.terminalStates, [GenerationRunState.completed]);
      expect(service.lastMessage, isNotNull);
      expect(service.lastMessage!.isStreaming, isFalse);
      expect(service.lastMessage!.parts.whereType<ToolCallPart>(), isEmpty);
      expect(service.lastToolEvents, isEmpty);
      await _settle(tester, h.actions, h.state);
    });
  });
}
