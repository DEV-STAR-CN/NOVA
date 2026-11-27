// Nova: pure pieces of the tool availability probe (Settings → Debug).
//
// Nothing here touches a request, a provider or storage: system message
// splitting, conversation packing, activation text and the probe state machine
// are plain functions and value objects so they can be unit-tested directly.

import 'dart:convert';

import '../../../core/models/tool_availability_probe_config.dart';
import '../../../core/services/logging/context_log_models.dart';

/// Value [ProbeStateMachine.onReadInput] returns when the caller must attach
/// the packed conversation to the read tool's result.
const String probePayloadPlaceholder = 'payload';

/// Failure reasons carried by probe outcomes.
const String probeReasonMaxSteps = 'maxSteps';
const String probeReasonInvalidArguments = 'invalidArguments';
const String probeReasonEmptyText = 'emptyText';

/// Ends a generation whose probe produced no usable answer, so the failure
/// reaches the normal stream-error path.
class ProbeFailedException implements Exception {
  const ProbeFailedException(this.reason);

  /// One of the `probeReason*` values.
  final String reason;

  @override
  String toString() => 'Tool availability probe failed ($reason)';
}

// ===== System message splitting =====

/// One system segment that moves into the packed payload.
class ProbeSystemSegment {
  const ProbeSystemSegment({required this.source, required this.text});

  /// Role the segment takes once it is packed into the payload.
  static const String role = 'system';

  final ContextSource source;

  /// The segment text exactly as it appeared in the system message.
  final String text;
}

/// Result of splitting a tagged system message into a kept part and a packed
/// part.
class SystemSplitResult {
  const SystemSplitResult({
    required this.topLevelText,
    required this.packedSegments,
    required this.fallbackUsed,
  });

  /// The kept segments in their original order. Each segment keeps its own
  /// separator, so the text is the original system content minus the packed
  /// segments.
  final String topLevelText;

  /// Segments to pack into the payload, in their original order.
  final List<ProbeSystemSegment> packedSegments;

  /// True when the message carried no readable segment tags and the whole
  /// content stayed in [topLevelText].
  final bool fallbackUsed;
}

/// Splits [message] (a tagged system message) into the text that stays in the
/// system message and the segments that go into the payload.
///
/// A message without `_kelivo_ctx_segments`, or one this code cannot read, is
/// kept whole and reported through [SystemSplitResult.fallbackUsed].
SystemSplitResult splitSystemMessage(
  Map<String, dynamic> message,
  ToolAvailabilityProbeConfig config,
) {
  final content = extractApiMessageText(message['content']);
  if (ContextSegmentTags.read(message).isEmpty) {
    return SystemSplitResult(
      topLevelText: content,
      packedSegments: const <ProbeSystemSegment>[],
      fallbackUsed: true,
    );
  }

  final List<ContextSegment> segments;
  try {
    // Exact text: no token estimates and no elision of encoded payloads.
    segments = segmentsFromTaggedMessage(
      message,
      estimateTokenCounts: false,
      elideDataUris: false,
    );
  } catch (_) {
    return SystemSplitResult(
      topLevelText: content,
      packedSegments: const <ProbeSystemSegment>[],
      fallbackUsed: true,
    );
  }

  final kept = StringBuffer();
  final packed = <ProbeSystemSegment>[];
  for (final segment in segments) {
    if (_packsSystemSegment(segment.source, config)) {
      packed.add(
        ProbeSystemSegment(source: segment.source, text: segment.text),
      );
    } else {
      kept.write(segment.text);
    }
  }
  return SystemSplitResult(
    topLevelText: kept.toString(),
    packedSegments: List<ProbeSystemSegment>.unmodifiable(packed),
    fallbackUsed: false,
  );
}

/// Whether a system segment of [source] belongs in the packed payload.
bool _packsSystemSegment(
  ContextSource source,
  ToolAvailabilityProbeConfig config,
) => switch (source) {
  ContextSource.systemPrompt => false,
  ContextSource.instructionInjection => config.packInstructionInjection,
  ContextSource.worldBook => config.packSystemWorldBook,
  _ => true,
};

// ===== Conversation packing =====

/// One message of the packed conversation.
class PackedMessage {
  const PackedMessage({
    required this.index,
    required this.role,
    required this.content,
  });

  /// API roles a packed message may use.
  static const List<String> roles = <String>['user', 'assistant', 'system'];

  final int index;
  final String role;
  final String content;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'index': index,
    'role': role,
    'content': content,
  };
}

/// Renders [messages] as the read tool's result. The output depends only on the
/// input: no timestamp, no id, so the same conversation packs byte for byte the
/// same way.
String packConversation(List<PackedMessage> messages, ProbePackFormat format) {
  for (final message in messages) {
    if (!PackedMessage.roles.contains(message.role)) {
      throw ArgumentError.value(message.role, 'role', 'Unsupported role');
    }
  }
  switch (format) {
    case ProbePackFormat.xml:
      final buffer = StringBuffer('<conversation>');
      for (final message in messages) {
        buffer
          ..write('\n  <message index="${message.index}" role="')
          ..write(message.role)
          ..write('">')
          ..write(_escapeXmlText(message.content))
          ..write('</message>');
      }
      if (messages.isNotEmpty) buffer.write('\n');
      buffer.write('</conversation>');
      return buffer.toString();
    case ProbePackFormat.json:
      return jsonEncode(<String, dynamic>{
        'messages': [for (final message in messages) message.toJson()],
      });
  }
}

String _escapeXmlText(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

// ===== Activation text =====

/// The system text that explains the probe, with the configured tool names
/// filled in.
String buildActivationContent(ToolAvailabilityProbeConfig config) => config
    .activationContent
    .replaceAll('{{read_tool}}', config.readToolName)
    .replaceAll('{{write_tool}}', config.writeToolName);

// ===== State machine =====

/// Result kind of [ProbeStateMachine.onWriteOutput].
enum WriteOutcomeKind { accepted, retry, failed }

/// What the caller does after a write tool call.
class WriteOutcome {
  const WriteOutcome._(this.kind, {this.toolError, this.reason});

  /// The response is final.
  const WriteOutcome.accepted() : this._(WriteOutcomeKind.accepted);

  /// Answer [toolError] to the model and let it call the tool again.
  const WriteOutcome.retryWithToolError(String error)
    : this._(WriteOutcomeKind.retry, toolError: error);

  /// The probe is over without a usable response.
  const WriteOutcome.failed([String? reason])
    : this._(WriteOutcomeKind.failed, reason: reason);

  final WriteOutcomeKind kind;

  /// Error text sent back as the tool result when [kind] is
  /// [WriteOutcomeKind.retry].
  final String? toolError;

  /// Why the probe failed, e.g. [probeReasonMaxSteps].
  final String? reason;

  bool get isAccepted => kind == WriteOutcomeKind.accepted;
  bool get isRetry => kind == WriteOutcomeKind.retry;
  bool get isFailed => kind == WriteOutcomeKind.failed;
}

/// Result kind of [ProbeStateMachine.onNoToolCalls].
enum NoToolOutcomeKind { nudge, acceptText, failed }

/// What the caller does when an assistant turn contains no tool call.
class NoToolOutcome {
  const NoToolOutcome._(this.kind, {this.message, this.text, this.reason});

  /// Ask the model once more to call the tools.
  const NoToolOutcome.nudge(String message)
    : this._(NoToolOutcomeKind.nudge, message: message);

  /// Use the assistant text as the final response.
  const NoToolOutcome.acceptText(String text)
    : this._(NoToolOutcomeKind.acceptText, text: text);

  /// The probe is over without a usable response.
  const NoToolOutcome.failed([String? reason])
    : this._(NoToolOutcomeKind.failed, reason: reason);

  final NoToolOutcomeKind kind;

  /// Nudge text sent to the model when [kind] is [NoToolOutcomeKind.nudge].
  final String? message;

  /// Response text when [kind] is [NoToolOutcomeKind.acceptText].
  final String? text;

  /// Why the probe failed, e.g. [probeReasonMaxSteps].
  final String? reason;

  bool get isNudge => kind == NoToolOutcomeKind.nudge;
  bool get isAccepted => kind == NoToolOutcomeKind.acceptText;
  bool get isFailed => kind == NoToolOutcomeKind.failed;
}

/// Tracks one probe run: whether the model read the payload, how many retries
/// it used and how many steps the probe may still take.
class ProbeStateMachine {
  ProbeStateMachine({
    required this.readToolName,
    required this.writeToolName,
    int maxProbeRetries = ToolAvailabilityProbeConfig.defaultMaxProbeRetries,
    this.maxSteps = 12,
  }) : _maxProbeRetries = maxProbeRetries < 0 ? 0 : maxProbeRetries;

  /// Tool that returns the packed conversation.
  final String readToolName;

  /// Tool that receives the final response.
  final String writeToolName;

  final int _maxProbeRetries;

  /// Upper bound of probe steps; beyond it the probe fails.
  final int maxSteps;

  bool _hasReadInput = false;
  int _probeRetries = 0;
  int _stepCount = 0;

  bool get hasReadInput => _hasReadInput;
  int get probeRetries => _probeRetries;
  int get stepCount => _stepCount;

  /// True once [maxSteps] steps are used; every call then fails.
  bool get exhausted => _stepCount >= maxSteps;

  /// Handles a read tool call.
  ///
  /// The first call returns [probePayloadPlaceholder] and the caller fills in
  /// the packed conversation; later calls return a reminder that the input is
  /// already loaded. An empty string means the probe is exhausted and nothing
  /// should be sent.
  String onReadInput() {
    if (exhausted) return '';
    _stepCount++;
    if (_hasReadInput) {
      return 'Input already loaded in the previous tool result above. '
          'Please process it and submit via `$writeToolName`.';
    }
    _hasReadInput = true;
    return probePayloadPlaceholder;
  }

  /// Handles a write tool call; [content] is the tool's raw `content` argument.
  WriteOutcome onWriteOutput(Object? content) {
    if (exhausted) return const WriteOutcome.failed(probeReasonMaxSteps);
    _stepCount++;
    final text = content is String ? content : null;
    if (text == null || text.isEmpty) {
      if (_probeRetries < _maxProbeRetries) {
        _probeRetries++;
        return const WriteOutcome.retryWithToolError(
          "Invalid arguments: expected JSON object with string field "
          "'content'. Please retry.",
        );
      }
      return const WriteOutcome.failed(probeReasonInvalidArguments);
    }
    if (!_hasReadInput) {
      if (_probeRetries < _maxProbeRetries) {
        _probeRetries++;
        return WriteOutcome.retryWithToolError(
          'Error: must call `$readToolName` first before `$writeToolName`.',
        );
      }
      // A response without a prior read is still usable.
      return const WriteOutcome.accepted();
    }
    return const WriteOutcome.accepted();
  }

  /// Handles an assistant turn that called no tool.
  NoToolOutcome onNoToolCalls(String assistantText) {
    if (exhausted) return const NoToolOutcome.failed(probeReasonMaxSteps);
    _stepCount++;
    if (!_hasReadInput && _probeRetries < _maxProbeRetries) {
      _probeRetries++;
      return NoToolOutcome.nudge(
        'Please call `$readToolName` first and submit via `$writeToolName`.',
      );
    }
    if (assistantText.trim().isEmpty) {
      return const NoToolOutcome.failed(probeReasonEmptyText);
    }
    return NoToolOutcome.acceptText(assistantText);
  }
}
