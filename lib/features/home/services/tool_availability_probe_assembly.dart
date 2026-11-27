// Nova: request assembly of the tool availability probe (Settings → Debug).
//
// One prepared conversation becomes a read/write tool exchange: the history
// moves into the read tool's result, the system message keeps only what the
// request still has to say, and one activation turn explains how to answer.

import '../../../core/models/tool_availability_probe_config.dart';
import '../../../core/utils/multimodal_input_utils.dart';
import 'tool_availability_probe.dart';
import 'tool_availability_probe_tools.dart';

/// One request built for the probe.
class ProbeAssembly {
  const ProbeAssembly({required this.apiMessages, required this.payload});

  /// The system message (only while it still has text) followed by the
  /// activation turn.
  final List<Map<String, dynamic>> apiMessages;

  /// The packed conversation handed back by the read tool.
  final String payload;
}

/// Replaces [apiMessages] and extends [toolDefs] with the probe request.
///
/// Returns null while the probe is off or its config is invalid, leaving both
/// lists untouched so such a request sends exactly what it sent before.
ProbeAssembly? applyToolAvailabilityProbe({
  required List<Map<String, dynamic>> apiMessages,
  required List<Map<String, dynamic>> toolDefs,
  required ToolAvailabilityProbeConfig config,
}) {
  if (!config.enabled || config.validate() != null) return null;
  final assembly = buildProbeAssembly(apiMessages: apiMessages, config: config);
  apiMessages
    ..clear()
    ..addAll(assembly.apiMessages);
  toolDefs.addAll(buildProbeToolDefinitions(config));
  return assembly;
}

/// Builds the probe request from the conversation prepared for the wire.
ProbeAssembly buildProbeAssembly({
  required List<Map<String, dynamic>> apiMessages,
  required ToolAvailabilityProbeConfig config,
}) {
  final packed = <PackedMessage>[];
  final systemIndex = apiMessages.indexWhere(
    (message) => message['role'] == 'system',
  );
  final lastUserId = apiMessages.lastIndexWhere(
    (message) => message['role'] == 'user',
  );
  String? topLevelSystem;
  var index = 0;
  for (var i = 0; i < apiMessages.length; i++) {
    final message = apiMessages[i];
    final role = (message['role'] ?? '').toString();
    if (i == systemIndex) {
      final split = splitSystemMessage(message, config);
      // A kept segment carries its own separator, so the text is tested for
      // blankness but stored as it is.
      if (split.topLevelText.trim().isNotEmpty) {
        topLevelSystem = split.topLevelText;
      }
      for (final segment in split.packedSegments) {
        packed.add(
          PackedMessage(
            index: index++,
            role: ProbeSystemSegment.role,
            content: segment.text,
          ),
        );
      }
      continue;
    }
    if (role != 'user' && role != 'assistant' && role != 'system') continue;
    final text = probeMessageText(message['content']);
    // The current turn keeps its attachments on the activation message; older
    // turns only leave a readable note of what was attached.
    final notes = i == lastUserId
        ? const <String>[]
        : _attachmentNotes(message);
    final content = [if (text.isNotEmpty) text, ...notes].join('\n');
    if (content.isEmpty) continue;
    packed.add(PackedMessage(index: index++, role: role, content: content));
  }
  return ProbeAssembly(
    apiMessages: <Map<String, dynamic>>[
      if (topLevelSystem != null)
        <String, dynamic>{'role': 'system', 'content': topLevelSystem},
      <String, dynamic>{
        'role': 'user',
        'content': buildActivationContent(config),
        ..._currentAttachments(apiMessages, lastUserId),
      },
    ],
    payload: packConversation(packed, config.packFormat),
  );
}

/// Text parts of an api message content in order. Tool calls, reasoning and
/// media parts carry no text and are dropped.
String probeMessageText(Object? content) {
  if (content is String) return content;
  if (content is! List) return content?.toString() ?? '';
  final buffer = StringBuffer();
  for (final part in content) {
    if (part is String) {
      buffer.write(part);
      continue;
    }
    if (part is! Map) continue;
    final type = (part['type'] ?? '').toString();
    if (type.isNotEmpty && type != 'text') continue;
    final text = part['text'];
    if (text is String) buffer.write(text);
  }
  return buffer.toString();
}

/// Attachment keys of the current user turn, kept so the providers can still
/// send those files with the activation message.
Map<String, dynamic> _currentAttachments(
  List<Map<String, dynamic>> apiMessages,
  int lastUserId,
) {
  if (lastUserId < 0) return const <String, dynamic>{};
  final message = apiMessages[lastUserId];
  final media = message[multimodalInternalMediaPathsKey];
  final documents = message[multimodalInternalDocumentPathsKey];
  return <String, dynamic>{
    if (media is List && media.isNotEmpty)
      multimodalInternalMediaPathsKey: media,
    if (documents is List && documents.isNotEmpty)
      multimodalInternalDocumentPathsKey: documents,
  };
}

/// One note per attachment of a packed history turn.
List<String> _attachmentNotes(Map<String, dynamic> message) {
  final names = <String?>[
    for (final ref in parseInternalMediaRefs(
      message[multimodalInternalMediaPathsKey],
    ))
      _fileNameOf(ref.uri),
    for (final ref in parseInternalDocumentRefs(
      message[multimodalInternalDocumentPathsKey],
    ))
      _fileNameOf(ref.uri) ?? (ref.name.isEmpty ? null : ref.name),
  ];
  return [
    for (final name in names)
      name == null ? '[Attachment]' : '[Attachment: $name]',
  ];
}

/// Last path segment of [uri], or null when it has no file name.
String? _fileNameOf(String uri) {
  final trimmed = uri.trim();
  if (trimmed.isEmpty || trimmed.startsWith('data:')) return null;
  final path = trimmed.startsWith('http://') || trimmed.startsWith('https://')
      ? Uri.tryParse(trimmed)?.path ?? ''
      : trimmed;
  final name = path.split(RegExp(r'[\\/]')).last.trim();
  return name.isEmpty ? null : name;
}
