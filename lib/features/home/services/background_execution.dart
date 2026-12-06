import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../../utils/mcp_structured_image.dart';

/// One tool call's execution mode and wake intent.
class BackgroundExecutionDecision {
  const BackgroundExecutionDecision({
    required this.background,
    required this.wake,
  });

  /// Runs detached from the current turn (the model gets a receipt at once).
  final bool background;

  /// Re-invokes the assistant once the task finishes.
  final bool wake;
}

/// What a finished background task reports back to its conversation.
class BackgroundToolOutcome {
  const BackgroundToolOutcome({
    required this.conversationId,
    required this.toolName,
    required this.taskId,
    required this.args,
    required this.isError,
    required this.wake,
    this.toolCallId,
    this.content,
    this.metadata,
  });

  final String conversationId;
  final String toolName;
  final String taskId;
  final String? toolCallId;
  final Map<String, dynamic> args;
  final String? content;
  final Object? metadata;
  final bool isError;
  final bool wake;
}

/// Per-turn tally of tool calls that decides whether the turn may end after
/// the results instead of asking the model for a follow-up.
class BackgroundExecutionTurnState {
  int _foregroundTotal = 0;
  int _foregroundNoWake = 0;
  int _backgroundStarted = 0;

  void noteForeground({required bool wake}) {
    _foregroundTotal++;
    if (!wake) _foregroundNoWake++;
  }

  void noteBackgroundStarted() {
    _backgroundStarted++;
  }

  /// True only when every call this turn ran in the foreground and none of
  /// them asked to continue. The tally resets on every call.
  bool consumeShouldStop() {
    final stop =
        _foregroundTotal > 0 &&
        _foregroundNoWake == _foregroundTotal &&
        _backgroundStarted == 0;
    _foregroundTotal = 0;
    _foregroundNoWake = 0;
    _backgroundStarted = 0;
    return stop;
  }
}

/// Decides foreground/background per tool call and exposes the two parameter
/// names to the model.
class BackgroundExecutionPolicy {
  const BackgroundExecutionPolicy({
    this.enabled = false,
    this.defaultBackground = false,
  });

  static const String wakeUpParam = 'wake-up';
  static const String foregroundParam = 'Foreground-Execution';

  /// Tools whose result the model needs in the same turn: they never go
  /// background, and these parameters are not advertised for them.
  static const Set<String> forcedForegroundTools = {
    'ask_user',
    'view_image',
    'context_recall',
    'read_input',
    'write_output',
  };

  static const Duration backgroundTimeout = Duration(minutes: 10);

  /// A memory delete above this many characters wakes the assistant.
  static const int forcedWakeDeletedChars = 2000;

  /// Result characters echoed in a notice's preview line.
  static const int noticePreviewChars = 200;

  /// Failure characters echoed in a notice's error line.
  static const int noticeErrorChars = 300;

  static const String foregroundDescription =
      'If true, the tool runs in the foreground: this turn waits for it and '
      'the result is returned directly. If absent or false, the call may run '
      'in the background (see wake-up).';

  static const String wakeUpDescription =
      'For background calls (Foreground-Execution not true): providing '
      'wake-up (true or false) forces background execution. true = re-invoke '
      'the assistant with the result when the task finishes; false = deliver '
      'silently (the user still sees the result). If absent, the user\'s '
      'default setting decides. For foreground calls: absent = the assistant '
      'continues after the result; false = stop after the result without '
      'continuing.';

  final bool enabled;
  final bool defaultBackground;

  /// Whether [toolName] may run detached from the current turn.
  bool appliesTo(String toolName) =>
      enabled && !forcedForegroundTools.contains(toolName);

  /// Behavior matrix: the master switch off keeps the original foreground
  /// path, and a foreground call still wakes unless wake-up says otherwise.
  BackgroundExecutionDecision decide({bool? wakeUp, bool? foreground}) {
    if (!enabled) {
      return const BackgroundExecutionDecision(background: false, wake: true);
    }
    if (foreground == true) {
      return BackgroundExecutionDecision(
        background: false,
        wake: wakeUp ?? true,
      );
    }
    if (wakeUp != null) {
      return BackgroundExecutionDecision(background: true, wake: wakeUp);
    }
    return BackgroundExecutionDecision(
      background: defaultBackground,
      wake: !defaultBackground,
    );
  }

  /// Adds the two optional boolean properties to every definition that may run
  /// background. Definitions and their inputs are copied, never mutated.
  List<Map<String, dynamic>> injectParams(
    List<Map<String, dynamic>> definitions,
  ) {
    if (!enabled) return definitions;
    return [for (final definition in definitions) _withParams(definition)];
  }

  Map<String, dynamic> _withParams(Map<String, dynamic> definition) {
    final copy = _deepCopy(definition);
    final function = copy['function'];
    if (function is! Map) return copy;
    final name = function['name'];
    if (name is! String || !appliesTo(name)) return copy;
    final parameters = function['parameters'];
    if (parameters is! Map) return copy;
    final properties = parameters['properties'];
    if (properties is! Map) return copy;
    properties[foregroundParam] = <String, dynamic>{
      'type': 'boolean',
      'description': foregroundDescription,
    };
    properties[wakeUpParam] = <String, dynamic>{
      'type': 'boolean',
      'description': wakeUpDescription,
    };
    return copy;
  }

  /// Arguments as a specific tool sees them: the two control parameters are
  /// consumed by the policy, not by the tool.
  Map<String, dynamic> stripParams(Map<String, dynamic> args) =>
      Map<String, dynamic>.from(args)
        ..remove(wakeUpParam)
        ..remove(foregroundParam);

  /// Characters a `memory_delete` result removed from memory, or 0.
  static int memoryDeletedChars(String toolName, String? content) {
    if (toolName != 'memory_delete' || content == null || content.isEmpty) {
      return 0;
    }
    try {
      final decoded = jsonDecode(content);
      if (decoded is Map) {
        final value = decoded['deleted_chars'];
        if (value is int) return value;
      }
    } catch (_) {}
    return 0;
  }

  /// A failed task, or one that deleted a large memory, must wake even when
  /// the call asked not to.
  static bool forceWake({
    required bool isError,
    required String toolName,
    String? content,
  }) =>
      isError || memoryDeletedChars(toolName, content) > forcedWakeDeletedChars;

  /// Immediate result handed to the model while the task keeps running.
  static String receiptJson({
    required String toolName,
    required String taskId,
    required bool wake,
  }) => jsonEncode({
    'type': 'background_task',
    'status': 'started',
    'task_id': taskId,
    'tool': toolName,
    'wake_up': wake,
    'message': wake
        ? 'The task is running in the background. Do not wait for it; the '
              'assistant is woken with its result when it finishes.'
        : 'The task is running in the background. Do not wait for it; its '
              'result is written to the tool card when it finishes.',
  });

  /// Header prefixes of [noticeMessage]; the chat marks such messages apart.
  static const String noticeCompletedPrefix = '[Background task completed · ';
  static const String noticeFailedPrefix = '[Background task failed · ';

  /// Tool name and failure state when [text] is a background-task notice.
  static ({String toolName, bool isError})? noticeOf(String text) {
    for (final (prefix, isError) in [
      (noticeCompletedPrefix, false),
      (noticeFailedPrefix, true),
    ]) {
      if (!text.startsWith(prefix)) continue;
      final end = text.indexOf(']');
      if (end <= prefix.length) return null;
      return (toolName: text.substring(prefix.length, end), isError: isError);
    }
    return null;
  }

  /// User-visible message that re-opens the turn for a finished task.
  ///
  /// Only a short preview is inlined: the full result stays on the tool card,
  /// and [recallId] lets the assistant read it back on demand.
  static String noticeMessage({
    required String toolName,
    required bool isError,
    required String? content,
    String? recallId,
  }) {
    final body = content ?? '';
    final header = isError
        ? '$noticeFailedPrefix$toolName]'
        : '$noticeCompletedPrefix$toolName]';
    final lines = <String>[
      header,
      'Status: ${isError ? 'failed' : 'success'} · ${body.length} chars',
    ];
    final preview = _singleLine(body);
    if (preview.isNotEmpty) {
      final limit = isError ? noticeErrorChars : noticePreviewChars;
      lines.add('${isError ? 'Error' : 'Preview'}: ${_clip(preview, limit)}');
    }
    if (recallId != null && recallId.isNotEmpty) {
      lines.add(
        'Recall: call context_recall with item_id "$recallId" to read the '
        '${isError ? 'full output' : 'full result (also on the tool card)'}.',
      );
    }
    return lines.join('\n');
  }

  /// Folds every whitespace run into one space so a preview stays on one line.
  static String _singleLine(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Cuts [text] to [maxChars] UTF-16 code units without splitting a surrogate
  /// pair, which would leave a lone high surrogate in the notice.
  static String _clip(String text, int maxChars) {
    if (text.length <= maxChars) return text;
    var end = maxChars;
    final last = text.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end -= 1;
    return text.substring(0, end < 0 ? 0 : end);
  }

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> input) =>
      jsonDecode(jsonEncode(input)) as Map<String, dynamic>;
}

/// Runs [run] detached and returns the receipt immediately.
Future<ClientToolResult> runWithBackgroundExecution({
  required Future<ClientToolResult> Function() run,
  required BackgroundExecutionDecision decision,
  required String toolName,
  required String conversationId,
  required Map<String, dynamic> toolArgs,
  String? toolCallId,
  BackgroundExecutionTurnState? turnState,
  Future<void> Function(BackgroundToolOutcome outcome)? onCompleted,
  Duration timeout = BackgroundExecutionPolicy.backgroundTimeout,
}) {
  turnState?.noteBackgroundStarted();
  final trimmedId = toolCallId?.trim() ?? '';
  final taskId = trimmedId.isEmpty ? 'bg_${const Uuid().v4()}' : trimmedId;
  unawaited(
    _completeInBackground(
      run: run,
      decision: decision,
      toolName: toolName,
      conversationId: conversationId,
      toolArgs: toolArgs,
      toolCallId: trimmedId.isEmpty ? null : trimmedId,
      taskId: taskId,
      timeout: timeout,
      onCompleted: onCompleted,
    ),
  );
  return Future.value(
    ClientToolResult(
      BackgroundExecutionPolicy.receiptJson(
        toolName: toolName,
        taskId: taskId,
        wake: decision.wake,
      ),
    ),
  );
}

Future<void> _completeInBackground({
  required Future<ClientToolResult> Function() run,
  required BackgroundExecutionDecision decision,
  required String toolName,
  required String conversationId,
  required Map<String, dynamic> toolArgs,
  required String? toolCallId,
  required String taskId,
  required Duration timeout,
  required Future<void> Function(BackgroundToolOutcome outcome)? onCompleted,
}) async {
  var isError = false;
  String? content;
  Map<String, dynamic>? metadata;
  try {
    final result = await run().timeout(timeout);
    content = result.content;
    metadata = result.metadata;
  } catch (error) {
    // A timeout is a failure too: it must wake the assistant.
    isError = true;
    content = error.toString();
  }
  final completed = onCompleted;
  if (completed == null) return;
  try {
    await completed(
      BackgroundToolOutcome(
        conversationId: conversationId,
        toolName: toolName,
        taskId: taskId,
        toolCallId: toolCallId,
        args: toolArgs,
        content: content,
        metadata: metadata,
        isError: isError,
        wake:
            decision.wake ||
            BackgroundExecutionPolicy.forceWake(
              isError: isError,
              toolName: toolName,
              content: content,
            ),
      ),
    );
  } catch (_) {}
}
