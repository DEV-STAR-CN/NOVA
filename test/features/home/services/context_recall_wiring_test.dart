import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/models/conversation.dart';
import 'package:Kelivo/core/models/image_context.dart';
import 'package:Kelivo/core/models/message_part.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/instruction_injection_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/world_book_provider.dart';
import 'package:Kelivo/core/services/api/request_image_context.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/context/context_recall.dart';
import 'package:Kelivo/features/home/services/context_usage_service.dart';
import 'package:Kelivo/features/home/services/message_builder_service.dart';

import '../../../support/business_test_harness.dart';

class _FakeBuildContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Persistent conversation: the tool events live in the chat service, not in
/// the message parts the history carries.
class _FakeChatService extends ChatService {
  _FakeChatService(
    this.events, {
    this.messages = const [],
    this.selectedMessages,
  });

  final Map<String, List<Map<String, dynamic>>> events;

  /// Everything the conversation cache holds.
  final List<ChatMessage> messages;

  /// The selected context; defaults to the whole cache.
  final List<ChatMessage>? selectedMessages;

  @override
  List<Map<String, dynamic>> getToolEvents(String assistantMessageId) =>
      List<Map<String, dynamic>>.of(events[assistantMessageId] ?? const []);

  @override
  List<ChatMessage> getMessages(String conversationId) => messages;

  @override
  Future<List<ChatMessage>> loadSelectedContextMessages(
    String conversationId, {
    required int limit,
    String? throughRevisionId,
    bool includeFollowingAssistant = false,
    String? windowStartGroupId,
  }) async => selectedMessages ?? messages;
}

ChatMessage _message({
  required String id,
  required String role,
  String content = '',
  List<MessagePart> parts = const [],
}) => ChatMessage(
  id: id,
  role: role,
  content: content,
  conversationId: 'chat',
  parts: parts,
);

/// The request the assembly would send, with saving on: older turns keep only
/// a placeholder that names the recallable item id.
List<Map<String, dynamic>> _buildRequest(
  MessageBuilderService builder,
  List<ChatMessage> messages,
) => builder.buildApiMessages(
  messages: messages,
  versionSelections: const {},
  currentConversation: Conversation(title: 't'),
  includeToolMessages: true,
  contextSaving: const ContextSavingPolicy(
    enabled: true,
    keepTurns: 1,
    recallEnabled: true,
  ),
);

RequestImageContext _recallContext(
  ChatService chat,
  List<ChatMessage> messages,
) => RequestImageContext(
  settings: const ImageContextSettings(),
  images: const [],
  assistantRecallEnabled: true,
  toolResults: MessageBuilderService.requestToolResultsIn(chat, messages),
);

/// The panel's service over a harnessed settings stack; the fake chat service is
/// disposed with it, and saving is on because that is when the panel lists.
Future<({ContextUsageService usage, SettingsProvider settings})> _panelUsage(
  _FakeChatService chat,
) async {
  final harness = await createBusinessTestHarness();
  final settings = SettingsProvider(harness.preferences);
  final assistants = AssistantProvider(preferences: harness.preferences);
  final instructions = InstructionInjectionProvider(
    preferences: harness.preferences,
  );
  final worlds = WorldBookProvider(preferences: harness.preferences);
  await settings.loaded;
  await assistants.loaded;
  await settings.setContextSavingEnabled(true);
  final usage = ContextUsageService(
    chatService: chat,
    settings: settings,
    assistants: assistants,
    instructions: instructions,
    worldBooks: worlds,
  );
  addTearDown(() {
    usage.dispose();
    settings.dispose();
    assistants.dispose();
    instructions.dispose();
    worlds.dispose();
    chat.dispose();
  });
  return (usage: usage, settings: settings);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a persisted tool event is recallable through its placeholder id', () {
    final chat = _FakeChatService({
      'a1': [
        {
          'id': 'call_1',
          'name': 'get_weather',
          'arguments': {'location': 'Hangzhou'},
          'content': 'Cloudy 7~13C',
        },
      ],
    });
    final builder = MessageBuilderService(
      chatService: chat,
      contextProvider: _FakeBuildContext(),
    );
    final history = [
      _message(
        id: 'u1',
        role: 'user',
        content: 'look',
        parts: const [ImagePart(uri: '/tmp/a.png', mime: 'image/png')],
      ),
      // No tool part: only the chat service knows this result.
      _message(id: 'a1', role: 'assistant', content: 'Done.'),
      _message(id: 'u2', role: 'user', content: 'again'),
    ];

    final id = toolResultItemId('a1', 'call_1');
    final placeholder = _buildRequest(builder, history).lastWhere(
      (message) => message['role'] == 'tool',
    )['content'] as String;
    expect(placeholder, contains(id));

    final context = _recallContext(chat, history);
    expect(context.canRecall, isTrue);
    final listed = jsonDecode(context.readImage('').content) as Map;
    expect(listed['items'], [
      {
        'item_id': id,
        'kind': 'tool_result',
        'source': 'tool',
        'label': 'get_weather',
      },
    ]);
    final read = context.readImage(id);
    expect(read.content, 'Cloudy 7~13C');
    expect(read.content, isNot(contains('unavailable')));
  });

  test('a result only the persisted parts carry is recallable too', () {
    final chat = _FakeChatService(const {});
    final builder = MessageBuilderService(
      chatService: chat,
      contextProvider: _FakeBuildContext(),
    );
    final history = [
      _message(id: 'u1', role: 'user', content: 'list files'),
      _message(
        id: 'a1',
        role: 'assistant',
        parts: const [
          ToolCallPart('{"id":"call_9","name":"shell","content":"ls output"}'),
        ],
      ),
      _message(id: 'u2', role: 'user', content: 'thanks'),
    ];

    final id = toolResultItemId('a1', 'call_9');
    final placeholder = _buildRequest(builder, history).lastWhere(
      (message) => message['role'] == 'tool',
    )['content'] as String;
    expect(placeholder, contains(id));

    final context = _recallContext(chat, history);
    expect(context.readImage(id).content, 'ls output');
  });

  test('a kept turn stays out of the omitted list', () {
    final chat = _FakeChatService({
      'a1': [
        {'id': 'call_1', 'name': 'shell', 'content': 'ls output'},
      ],
    });
    final history = [
      _message(id: 'u1', role: 'user', content: 'list files'),
      _message(id: 'a1', role: 'assistant'),
      _message(id: 'u2', role: 'user', content: 'thanks'),
    ];
    final turns = turnIndexesOf(history);

    // The panel lists only what saving replaces; a kept turn stays out.
    expect(
      MessageBuilderService.requestToolResultsIn(
        chat,
        history,
        includeIndex: (index) => turns[index] > 2,
      ),
      isEmpty,
    );
    expect(
      MessageBuilderService.requestToolResultsIn(chat, history),
      hasLength(1),
    );
  });

  test('the panel lists exactly what the request makes recallable', () async {
    final chat = _FakeChatService(
      {
        'a1': [
          {
            'id': 'call_1',
            'name': 'get_weather',
            'arguments': {'location': 'Hangzhou'},
            'content': 'Cloudy 7~13C',
          },
        ],
      },
      messages: [
        _message(
          id: 'u1',
          role: 'user',
          content: 'look',
          parts: const [ImagePart(uri: '/tmp/a.png', mime: 'image/png')],
        ),
        _message(id: 'a1', role: 'assistant', content: 'Done.'),
        _message(id: 'u2', role: 'user', content: 'again'),
      ],
    );
    final panel = await _panelUsage(chat);
    final settings = panel.settings;
    final usage = panel.usage;
    final id = toolResultItemId('a1', 'call_1');

    final omitted = await usage.recallToolResults('chat');
    expect(omitted.savingEnabled, isTrue);
    expect(omitted.toolResults.map((result) => result.id), [id]);
    expect(omitted.toolResults.single.content, 'Cloudy 7~13C');

    // The kept turn is not omitted, so it does not show up either.
    await settings.setContextSavingKeepTurns(2);
    expect((await usage.recallToolResults('chat')).toolResults, isEmpty);

    await settings.setContextSavingEnabled(false);
    final off = await usage.recallToolResults('chat');
    expect(off.savingEnabled, isFalse);
    expect(off.toolResults, isEmpty);
  });

  test('a partially cached conversation reads the selected context', () async {
    final chat = _FakeChatService(
      {
        'a2': [
          {'id': 'call_new', 'name': 'shell', 'content': 'ls output'},
        ],
      },
      // The cache holds only the newest group, as a windowed load leaves it.
      messages: [_message(id: 'a2', role: 'assistant')],
      selectedMessages: [
        _message(
          id: 'a0',
          role: 'assistant',
          parts: const [
            ToolCallPart(
              '{"id":"call_old","name":"shell","content":"old output"}',
            ),
          ],
        ),
        _message(id: 'u1', role: 'user', content: 'list files'),
        _message(id: 'a2', role: 'assistant'),
        _message(id: 'u2', role: 'user', content: 'thanks'),
      ],
    );
    final panel = await _panelUsage(chat);

    // The list must not depend on the cache: both results are older than the
    // kept turn, and the cache holds only the newest message.
    expect(chat.getMessages('chat'), hasLength(1));
    final omitted = await panel.usage.recallToolResults('chat');
    expect(omitted.savingEnabled, isTrue);
    expect(omitted.toolResults.map((result) => result.id).toSet(), {
      toolResultItemId('a0', 'call_old'),
      toolResultItemId('a2', 'call_new'),
    });
  });
}
