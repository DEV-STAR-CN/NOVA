import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/assistant.dart';
import '../../../core/models/context_operation.dart';
import '../../../core/providers/assistant_provider.dart';
import '../../../core/services/chat/chat_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/app_font_weights.dart';

/// Counts the effective history using the same projection as model requests.
/// Summaries are separate from the assistant's ordinary-message limit.
class ContextMessageCount extends StatefulWidget {
  const ContextMessageCount({super.key, this.conversationId});

  final String? conversationId;

  @override
  State<ContextMessageCount> createState() => _ContextMessageCountState();
}

class _ContextMessageCountState extends State<ContextMessageCount> {
  (ChatService, String?, int, int?, int?, int?)? _request;
  Future<({int actual, int? configured, int? target, int? limit})>? _count;

  Future<({int actual, int? configured, int? target, int? limit})> _load(
    ChatService chat,
    String? id,
    Assistant? assistant,
    int? fixedLimit,
    int? windowTarget,
    int? windowLimit,
  ) async {
    final isRolling = windowTarget != null && windowLimit != null;
    if (id == null) {
      return isRolling
          ? (actual: 0, configured: null, target: windowTarget, limit: windowLimit)
          : (actual: 0, configured: fixedLimit, target: null, limit: null);
    }
    if (isRolling && assistant != null) {
      final window = await chat.resolveContextWindow(id, assistant: assistant);
      if (window != null) {
        return (
          actual: window.effectiveCount,
          configured: null,
          target: windowTarget,
          limit: windowLimit,
        );
      }
      final counts = await chat.loadContextMessageCounts(id, limit: 0x7fffffff);
      final fixedStart = ContextHistory.fixedStart(
        await chat.loadContextOperations(id),
      );
      return fixedStart == null
          ? (
              actual: counts.messages,
              configured: null,
              target: windowTarget,
              limit: windowLimit,
            )
          : (actual: counts.messages, configured: null, target: null, limit: null);
    }
    final counts = await chat.loadContextMessageCounts(
      id,
      limit: fixedLimit ?? 0x7fffffff,
    );
    final fixedStart = ContextHistory.fixedStart(
      await chat.loadContextOperations(id),
    );
    return (
      actual: counts.messages,
      configured: fixedStart == null ? fixedLimit : null,
      target: null,
      limit: null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.conversationId;
    final (chat, revision, assistantId) = context
        .select<ChatService, (ChatService, int, String?)>(
          (chat) => (
            chat,
            id == null ? 0 : chat.contextRevision(id),
            id == null ? null : chat.getConversation(id)?.assistantId,
          ),
        );
    final config = context.select<
      AssistantProvider,
      ({Assistant? assistant, int? fixedLimit, int? windowTarget, int? windowLimit})
    >((assistants) {
      final assistant = assistants.resolveConversationAssistant(assistantId);
      if (assistant == null || !assistant.limitContextMessages) {
        return (assistant: assistant, fixedLimit: null, windowTarget: null, windowLimit: null);
      }
      final t = assistant.contextWindowTarget;
      final l = assistant.contextWindowLimit;
      if (t != null && l != null && t < l) {
        return (
          assistant: assistant,
          fixedLimit: null,
          windowTarget: t.clamp(
            Assistant.minContextMessageSize,
            Assistant.maxContextMessageSize,
          ),
          windowLimit: l.clamp(
            Assistant.minContextMessageSize,
            Assistant.maxContextMessageSize,
          ),
        );
      }
      final fixed = assistant.contextMessageSize > 0
          ? assistant.contextMessageSize.clamp(
              Assistant.minContextMessageSize,
              Assistant.maxContextMessageSize,
            )
          : null;
      return (assistant: assistant, fixedLimit: fixed, windowTarget: null, windowLimit: null);
    });
    final request = (
      chat,
      id,
      revision,
      config.fixedLimit,
      config.windowTarget,
      config.windowLimit,
    );
    if (_request != request) {
      _request = request;
      _count = _load(
        chat,
        id,
        config.assistant,
        config.fixedLimit,
        config.windowTarget,
        config.windowLimit,
      );
    }
    return FutureBuilder<({int actual, int? configured, int? target, int? limit})>(
      future: _count,
      builder: (context, snapshot) {
        // Never present a previous conversation/revision's count as current.
        if (snapshot.connectionState != ConnectionState.done ||
            !snapshot.hasData) {
          return const SizedBox.shrink();
        }
        final count = snapshot.data!;
        final l10n = AppLocalizations.of(context)!;
        final text = count.target != null && count.limit != null
            ? l10n.contextMessageCountRangeLimited(
                count.actual,
                count.target!,
                count.limit!,
              )
            : count.configured == null
            ? l10n.contextMessageCount(count.actual)
            : l10n.contextMessageCountLimited(
                count.actual,
                count.configured!,
              );
        return Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: AppFontWeights.medium,
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: .55),
          ),
        );
      },
    );
  }
}
