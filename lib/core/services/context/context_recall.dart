/// Context saving: which historical images and tool results become
/// placeholders, and which of them stay recallable through `context_recall`.
///
/// Pure Dart: no Flutter, database, or provider dependency.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../models/chat_message.dart';
import '../../models/image_context.dart';
import '../../models/message_part.dart';
import '../../utils/multimodal_input_utils.dart';
import '../../utils/tool_result_images.dart';

enum ContextRecallKind { image, toolResult }

/// One recallable occurrence: an image or one tool result of a message.
class ContextRecallItem {
  const ContextRecallItem({
    required this.id,
    required this.kind,
    required this.messageId,
    this.toolCallId,
    this.label = '',
    this.summary,
    this.createdAtMillis,
    this.generated = false,
    this.sourceText,
    this.sourceUri,
  });

  final String id;
  final ContextRecallKind kind;
  final String messageId;
  final String? toolCallId;
  final String label;
  final String? summary;
  final int? createdAtMillis;

  /// Tool result text a summary may be generated from; images have none.
  final String? sourceText;

  /// Original image source, used to read pixels for an image summary.
  final String? sourceUri;

  /// Produced by the image generator: indexed, never inlined on its own.
  final bool generated;
}

/// The active context-saving configuration for one request.
class ContextSavingPolicy {
  const ContextSavingPolicy({
    this.enabled = false,
    this.keepTurns = 1,
    this.maxItems = 20,
    this.recallEnabled = false,
    this.summaryEnabled = false,
  });

  final bool enabled;
  final int keepTurns;
  final int maxItems;
  final bool recallEnabled;
  final bool summaryEnabled;
}

/// Stable item id for one image, hashed from its identity key.
String imageItemId(String identityKey) =>
    'img_${sha256.convert(utf8.encode(identityKey)).toString().substring(0, 20)}';

/// Stable item id for one tool result, hashed like [ContextImageIdentity].
String toolResultItemId(String messageId, String toolCallId) =>
    'tr_${sha256.convert(utf8.encode('$messageId|tool:$toolCallId')).toString().substring(0, 20)}';

/// Turn number of every message: the latest user message and everything after
/// it is turn 1, the previous user message starts turn 2, and so on.
///
/// A message belongs to the turn of the latest user message at or before it, so
/// an assistant reply keeps its own turn. Messages before the first user
/// message are the oldest turn.
List<int> turnIndexesOf(List<ChatMessage> messages) {
  final totalUser = messages.where((message) => message.role == 'user').length;
  var seen = 0;
  return [
    for (final message in messages)
      () {
        if (message.role == 'user') seen++;
        return totalUser - seen + 1;
      }(),
  ];
}

/// Message ids the user explicitly quoted; their content is never omitted.
Set<String> quotedMessageIds(List<ChatMessage> messages) => {
  for (final message in messages)
    if (message.role == 'user')
      for (final quote in message.quotes) quote.messageId,
};

bool shouldOmit({
  required int turnIndex,
  required ContextSavingPolicy policy,
  required bool exempt,
}) => policy.enabled && !exempt && turnIndex > policy.keepTurns;

String toolResultPlaceholder({
  required String id,
  required String toolName,
  required int chars,
  String? summary,
  required bool exposed,
}) {
  final details = StringBuffer()
    ..write('— $toolName, $chars chars.')
    ..write(summary == null || summary.isEmpty ? '' : ' $summary');
  if (!exposed) {
    return '[Tool result omitted to save context $details]';
  }
  return '[Tool result $id omitted to save context $details '
      'Call context_recall with item_id "$id" to view.]';
}

String imagePlaceholder(String handle) =>
    '[Image $handle omitted to save context. '
    'Call context_recall with item_id "$handle" to view.]';

String generatedImagePlaceholder(String handle) =>
    '[Generated image $handle saved (not shown to you by default). '
    'Call context_recall with item_id "$handle" to view.]';

/// Pinned items first, then the most recent items, up to [maxItems].
///
/// Ordering: pinned items keep their insertion order, then the remaining items
/// follow by [ContextRecallItem.createdAtMillis] descending, where a null
/// timestamp counts as the oldest, and equal timestamps keep insertion order.
/// Pinned items are never evicted: when more than [maxItems] are pinned they
/// all stay and no unpinned item is exposed.
List<ContextRecallItem> exposeItems(
  List<ContextRecallItem> items,
  Set<String> pinnedIds,
  int maxItems,
) {
  if (maxItems <= 0) return const <ContextRecallItem>[];
  final pinned = <ContextRecallItem>[];
  final rest = <ContextRecallItem>[];
  for (final item in items) {
    (pinnedIds.contains(item.id) ? pinned : rest).add(item);
  }
  final ranked =
      [
        for (var index = 0; index < rest.length; index++)
          (index: index, item: rest[index]),
      ]..sort((a, b) {
        final byTime = (b.item.createdAtMillis ?? -1).compareTo(
          a.item.createdAtMillis ?? -1,
        );
        return byTime != 0 ? byTime : a.index.compareTo(b.index);
      });
  final ordered = <ContextRecallItem>[...pinned];
  for (final entry in ranked) {
    if (ordered.length >= maxItems) break;
    ordered.add(entry.item);
  }
  return ordered;
}

/// One tool result that may be omitted from the model-visible context.
class ContextToolResult {
  const ContextToolResult({
    required this.id,
    required this.messageId,
    required this.toolCallId,
    required this.toolName,
    required this.content,
    required this.createdAtMillis,
  });

  final String id;
  final String messageId;
  final String toolCallId;
  final String toolName;
  final String content;
  final int createdAtMillis;

  int get chars => content.length;
}

/// Tool results of [message] in part order, excluding unfinished calls.
List<ContextToolResult> toolResultsOf(ChatMessage message) {
  final out = <ContextToolResult>[];
  for (final part in message.parts) {
    if (part is! ToolCallPart) continue;
    final event = _decodeEvent(part.payloadJson);
    if (event == null) continue;
    final result = contextToolResultFromEvent(
      message.id,
      event,
      createdAtMillis: message.timestamp.millisecondsSinceEpoch,
    );
    if (result != null) out.add(result);
  }
  return out;
}

/// One tool result from a chat-service tool event, or null while unfinished.
ContextToolResult? contextToolResultFromEvent(
  String messageId,
  Map<dynamic, dynamic> event, {
  required int createdAtMillis,
}) {
  final callId = (event['id'] ?? '').toString();
  final name = (event['name'] ?? '').toString();
  final content = event['content'];
  if (callId.isEmpty || name.isEmpty || content == null) return null;
  final text = content.toString();
  if (text.isEmpty) return null;
  return ContextToolResult(
    id: toolResultItemId(messageId, callId),
    messageId: messageId,
    toolCallId: callId,
    toolName: name,
    content: text,
    createdAtMillis: createdAtMillis,
  );
}

/// Tool results carried by the chat service events of one message. The builder
/// emits results from these events, so the omission plan reads them too.
List<ContextToolResult> contextToolResultsFromEvents(
  String messageId,
  List<Map<String, dynamic>> events, {
  required int createdAtMillis,
}) {
  final out = <ContextToolResult>[];
  for (final event in events) {
    final result = contextToolResultFromEvent(
      messageId,
      event,
      createdAtMillis: createdAtMillis,
    );
    if (result != null) out.add(result);
  }
  return out;
}

Map<dynamic, dynamic>? _decodeEvent(String payloadJson) {
  try {
    final event = jsonDecode(payloadJson);
    return event is Map ? event : null;
  } on FormatException {
    return null;
  }
}

List<ContextToolResult> toolResultsIn(List<ChatMessage> messages) => [
  for (final message in messages) ...toolResultsOf(message),
];

/// Images of one message from its attachment parts, ignoring generated output.
///
/// A [FilePart] counts only when it resolves to an image: documents travel to
/// the model as extracted text instead of becoming image placeholders.
List<ContextRecallItem> imageItemsOf(ChatMessage message) {
  final out = <ContextRecallItem>[];
  for (var ordinal = 0; ordinal < message.parts.length; ordinal++) {
    final part = message.parts[ordinal];
    final String uri;
    if (part is ImagePart) {
      uri = part.uri;
    } else if (part is FilePart) {
      uri = part.uri;
    } else {
      continue;
    }
    if (uri.trim().isEmpty) continue;
    if (part is FilePart &&
        !isImageMime(
          resolveMediaAttachmentMime(
            explicitMime: part.mime ?? '',
            fileName: part.name,
            path: uri,
          ),
        )) {
      continue;
    }
    final identity = ContextImageIdentity(message.id, 'part:$ordinal');
    out.add(
      ContextRecallItem(
        id: identity.handle,
        kind: ContextRecallKind.image,
        messageId: message.id,
        label: part is FilePart ? part.name : 'Image ${ordinal + 1}',
        createdAtMillis: message.timestamp.millisecondsSinceEpoch,
        sourceUri: uri,
      ),
    );
  }
  return out;
}

/// Generated images inside one message's tool results, in call order.
List<ContextRecallItem> generatedImageItemsOf(ChatMessage message) {
  final out = <ContextRecallItem>[];
  for (final part in message.parts) {
    if (part is! ToolCallPart) continue;
    final Object? event;
    try {
      event = jsonDecode(part.payloadJson);
    } on FormatException {
      continue;
    }
    if (event is! Map) continue;
    if (!isGeneratedImageTool((event['name'] ?? '').toString())) continue;
    final callId = (event['id'] ?? '').toString();
    if (callId.isEmpty) continue;
    final content = event['content'];
    if (content == null) continue;
    final images = splitStandaloneImages(content.toString()).images;
    for (var i = 0; i < images.length; i++) {
      out.add(
        ContextRecallItem(
          id: ContextImageIdentity(message.id, 'tool:$callId', i).handle,
          kind: ContextRecallKind.image,
          messageId: message.id,
          toolCallId: callId,
          label: 'Generated image ${i + 1}',
          createdAtMillis: message.timestamp.millisecondsSinceEpoch,
          generated: true,
          sourceUri: images[i],
        ),
      );
    }
  }
  return out;
}
