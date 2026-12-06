import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/models/image_context.dart';
import 'package:Kelivo/core/models/message_part.dart';
import 'package:Kelivo/core/models/quote_ref.dart';
import 'package:Kelivo/core/services/context/context_recall.dart';

ChatMessage _message(String id, String role, {List<MessagePart>? parts}) =>
    ChatMessage(
      id: id,
      role: role,
      conversationId: 'c1',
      parts: parts ?? [const TextPart('text')],
    );

void main() {
  test('turnIndexesOf gives every message its own turn', () {
    final messages = [
      _message('u1', 'user'),
      _message('a1', 'assistant'),
      _message('u2', 'user'),
      _message('a2', 'assistant'),
      _message('a3', 'assistant'),
    ];
    expect(turnIndexesOf(messages), [2, 2, 1, 1, 1]);
  });

  test('turnIndexesOf keeps a trailing assistant message in the last turn', () {
    final messages = [
      _message('u1', 'user'),
      _message('a1', 'assistant'),
      _message('u2', 'user'),
      _message('a2', 'assistant'),
    ];
    expect(turnIndexesOf(messages), [2, 2, 1, 1]);
  });

  test('turnIndexesOf puts messages before the first user message first', () {
    final messages = [
      _message('s1', 'assistant'),
      _message('u1', 'user'),
      _message('a1', 'assistant'),
    ];
    expect(turnIndexesOf(messages), [2, 1, 1]);
  });

  test('quotedMessageIds collects quotes from user messages only', () {
    final messages = [
      ChatMessage(
        id: 'u1',
        role: 'user',
        conversationId: 'c1',
        content: 'a',
        quotes: [quote('m1')],
      ),
      ChatMessage(
        id: 'a1',
        role: 'assistant',
        conversationId: 'c1',
        content: 'b',
        quotes: [quote('m2')],
      ),
      ChatMessage(
        id: 'u2',
        role: 'user',
        conversationId: 'c1',
        content: 'c',
        quotes: [quote('m3')],
      ),
    ];
    expect(quotedMessageIds(messages), {'m1', 'm3'});
  });

  test(
    'shouldOmit requires an active policy, an old turn and no exemption',
    () {
      const on = ContextSavingPolicy(enabled: true, keepTurns: 2);
      expect(shouldOmit(turnIndex: 3, policy: on, exempt: false), isTrue);
      expect(shouldOmit(turnIndex: 2, policy: on, exempt: false), isFalse);
      expect(shouldOmit(turnIndex: 3, policy: on, exempt: true), isFalse);
      expect(
        shouldOmit(
          turnIndex: 9,
          policy: const ContextSavingPolicy(enabled: false),
          exempt: false,
        ),
        isFalse,
      );
    },
  );

  test('exposeItems prefers pinned items and then the newest', () {
    ContextRecallItem item(String id, [int? createdAt]) => ContextRecallItem(
      id: id,
      kind: ContextRecallKind.toolResult,
      messageId: 'm',
      createdAtMillis: createdAt,
    );
    final items = [item('a', 1), item('b', 2), item('c', 3), item('d', 4)];
    expect(exposeItems(items, const {'a'}, 2).map((item) => item.id), [
      'a',
      'd',
    ]);
    expect(exposeItems(items, const {'b'}, 3).map((item) => item.id), [
      'b',
      'd',
      'c',
    ]);
    expect(exposeItems(items, const {}, 10), hasLength(4));
    expect(exposeItems(items, const {}, 0), isEmpty);
    // Equal timestamps keep the insertion order.
    final tied = [item('x', 7), item('y', 7), item('z', 7)];
    expect(exposeItems(tied, const {}, 3).map((item) => item.id), [
      'x',
      'y',
      'z',
    ]);
    // A missing timestamp ranks as the oldest.
    final mixed = [item('none'), item('old', 1), item('new', 9)];
    expect(exposeItems(mixed, const {}, 3).map((item) => item.id), [
      'new',
      'old',
      'none',
    ]);
    expect(exposeItems(mixed, const {}, 2).map((item) => item.id), [
      'new',
      'old',
    ], reason: 'an item without a timestamp is dropped before a timed one');
    // Pinned items are never evicted, even past the limit.
    expect(
      exposeItems(items, const {'a', 'b', 'c'}, 2).map((item) => item.id),
      ['a', 'b', 'c'],
      reason: 'every pinned item stays and no unpinned item is exposed',
    );
  });

  test('imageItemsOf counts image files only, never documents', () {
    final document = _message(
      'u1',
      'user',
      parts: const [
        TextPart('read this'),
        FilePart(uri: '/tmp/doc.pdf', name: 'doc.pdf', mime: 'application/pdf'),
      ],
    );
    expect(imageItemsOf(document), isEmpty);

    final picture = _message(
      'u1',
      'user',
      parts: const [
        TextPart('look'),
        FilePart(uri: '/tmp/pic.png', name: 'pic.png', mime: 'image/png'),
      ],
    );
    final items = imageItemsOf(picture);
    expect(items, hasLength(1));
    expect(items.single.id, ContextImageIdentity('u1', 'part:1').handle);
    expect(items.single.sourceUri, '/tmp/pic.png');
  });

  test('placeholders name the item only when it can be recalled', () {
    final exposed = toolResultPlaceholder(
      id: 'tr_0123456789abcdefabcd',
      toolName: 'shell',
      chars: 12,
      summary: 'Listed files.',
      exposed: true,
    );
    expect(exposed, contains('tr_0123456789abcdefabcd'));
    expect(exposed, contains('shell, 12 chars.'));
    expect(exposed, contains('Listed files.'));
    expect(exposed, contains('Call context_recall with item_id'));

    final hidden = toolResultPlaceholder(
      id: 'tr_0123456789abcdefabcd',
      toolName: 'shell',
      chars: 12,
      exposed: false,
    );
    expect(hidden, isNot(contains('tr_0123456789abcdefabcd')));
    expect(hidden, isNot(contains('context_recall')));
    expect(hidden, '[Tool result omitted to save context — shell, 12 chars.]');
  });

  test('image placeholders mention the context_recall tool', () {
    expect(
      imagePlaceholder('img_0123456789abcdefabcd'),
      '[Image img_0123456789abcdefabcd omitted to save context. '
      'Call context_recall with item_id "img_0123456789abcdefabcd" to view.]',
    );
    expect(
      generatedImagePlaceholder('img_0123456789abcdefabcd'),
      '[Generated image img_0123456789abcdefabcd saved (not shown to you by '
      'default). Call context_recall with item_id "img_0123456789abcdefabcd" '
      'to view.]',
    );
  });

  test('toolResultItemId is stable and independent of the tool name', () {
    final first = toolResultItemId('m1', 'call_1');
    expect(first, startsWith('tr_'));
    expect(first, hasLength(23));
    expect(toolResultItemId('m1', 'call_1'), first);
    expect(toolResultItemId('m2', 'call_1'), isNot(first));
  });

  test('toolResultsOf reads completed tool results only', () {
    final message = _message(
      'a1',
      'assistant',
      parts: [
        ToolCallPart(
          jsonEncode({
            'id': 'call_1',
            'name': 'shell',
            'arguments': const <String, dynamic>{},
            'content': 'done',
          }),
        ),
        ToolCallPart(
          jsonEncode({
            'id': 'call_2',
            'name': 'shell',
            'arguments': const <String, dynamic>{},
            'content': null,
          }),
        ),
        const TextPart('final'),
      ],
    );
    final results = toolResultsOf(message);
    expect(results, hasLength(1));
    expect(results.single.toolCallId, 'call_1');
    expect(results.single.toolName, 'shell');
    expect(results.single.id, toolResultItemId('a1', 'call_1'));
  });

  test('generatedImageItemsOf indexes standalone image lines', () {
    final message = _message(
      'a1',
      'assistant',
      parts: [
        ToolCallPart(
          jsonEncode({
            'id': 'call_img',
            'name': 'image_generate',
            'arguments': const <String, dynamic>{},
            'content': '{"status":"ok"}\n\n![](/tmp/one.png)',
          }),
        ),
      ],
    );
    final items = generatedImageItemsOf(message);
    expect(items, hasLength(1));
    expect(items.single.generated, isTrue);
    expect(items.single.sourceUri, '/tmp/one.png');
    expect(items.single.label, 'Generated image 1');
  });
}

QuoteRef quote(String messageId) => QuoteRef(
  id: 'q-$messageId',
  messageId: messageId,
  start: 0,
  end: 1,
  text: 'x',
  model: null,
  createdAt: DateTime.utc(2026, 1, 1),
);
