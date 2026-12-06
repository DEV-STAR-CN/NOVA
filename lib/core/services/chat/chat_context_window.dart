part of 'chat_service.dart';

/// Shared rolling-window decision.
///
/// A real send and a read-only preview both call [ChatContextWindowRules
/// .resolveContextWindow] so they agree on the range. Resolution never writes:
/// the request path commits [pendingStartGroupId] explicitly once the request
/// body is ready, so a send that fails before dispatch leaves no trace.
typedef ContextWindowResolution = ({
  String? startGroupId,
  String? pendingStartGroupId,
  String? baselineStartGroupId,
  int effectiveCount,
  int readLimit,
  bool advanced,
});

extension ChatContextWindowRules on ChatService {
  /// Whether a manual fixed start owns this conversation's boundary. While one
  /// exists the rolling window stays inert: no decision, no write.
  bool hasFixedContextStart(String conversationId) => contextOperationsFor(
    conversationId,
  ).any((op) => op.isFixedStart && !op.revoked);

  /// Resolves the rolling window for one conversation. Never persists.
  ///
  /// Returns null when the assistant keeps the legacy fixed count (no pair, or
  /// equal bounds), the context switch is off, a fixed start is pinned, or the
  /// conversation is unknown.
  Future<ContextWindowResolution?> resolveContextWindow(
    String conversationId, {
    required Assistant? assistant,
  }) async {
    final target = assistant?.contextWindowTarget;
    final limit = assistant?.contextWindowLimit;
    if (assistant == null ||
        !assistant.limitContextMessages ||
        target == null ||
        limit == null ||
        target >= limit) {
      return null;
    }
    if (!_initialized) return null;
    final conversation = getConversation(conversationId);
    if (conversation == null) return null;
    // Load operations first: on a cold conversation the in-memory list is empty
    // and a pinned start would go unnoticed until the SQL fetch had already run.
    await loadContextOperations(conversationId);
    if (hasFixedContextStart(conversationId)) return null;

    final stored = ConversationContextWindow.fromExtras(conversation.extras);
    final bool temporary =
        _temporaryConversationIds.contains(conversationId) ||
        _draftConversations.containsKey(conversationId);
    final ContextWindowDecision decision;
    try {
      decision = temporary
          ? await _memoryContextWindowDecision(
              conversationId,
              startGroupId: stored?.startGroupId,
              target: target,
              limit: limit,
            )
          : await _repo.decideContextWindow(
              conversationId,
              startGroupId: stored?.startGroupId,
              target: target,
              limit: limit,
            );
    } catch (error) {
      // A window that cannot be computed must never block a send.
      debugPrint('Context window decision failed: $error');
      return null;
    }
    final nextStart = decision.nextStartGroupId;
    final baseline = stored?.startGroupId;
    final cap = decision.count < limit ? decision.count : limit;
    return (
      startGroupId: nextStart ?? baseline,
      pendingStartGroupId: nextStart != null && nextStart != baseline
          ? nextStart
          : null,
      baselineStartGroupId: baseline,
      effectiveCount: decision.count,
      readLimit: cap < 1 ? 1 : cap,
      advanced: false,
    );
  }

  /// Temporary and draft conversations have no database rows, so the same rules
  /// run over the in-memory selection. Values match the SQL path: real,
  /// non-empty messages only, and the window is bounded by [limit] + 2.
  Future<ContextWindowDecision> _memoryContextWindowDecision(
    String conversationId, {
    required String? startGroupId,
    required int target,
    required int limit,
  }) async {
    final operations = await loadContextOperations(conversationId);
    final raw = await loadRawSelectedContextMessages(
      conversationId,
      limit: 0x7fffffff,
    );
    final scoped = () {
      if (startGroupId == null) return raw;
      final index = raw.indexWhere(
        (m) => ContextHistory.group(m) == startGroupId,
      );
      if (index < 0) return raw;
      return raw.sublist(index);
    }();
    final metadata = scoped
        .map(ContextMessageMetadata.fromMessage)
        .toList(growable: false);
    final projected = operations.every((op) => op.revoked)
        ? metadata
        : ContextHistory.project(metadata, operations);
    var count = 0;
    for (final message in projected) {
      if (message.isSummary || isCarriedMessageId(message.id)) continue;
      if (!message.hasContent) continue;
      count++;
    }
    final anchor = startGroupId == null
        ? null
        : scoped.any((m) => ContextHistory.group(m) == startGroupId)
        ? startGroupId
        : null;
    final anchorMissing = startGroupId != null && anchor == null;
    String? nextStart;
    if (startGroupId == null) {
      nextStart = count >= limit
          ? _memoryWindowStart(projected, target)
          : _memoryFirstGroup(projected);
    } else if (anchor == null) {
      nextStart = count > target
          ? _memoryWindowStart(projected, target)
          : _memoryFirstGroup(projected);
    } else if (count >= limit) {
      nextStart = _memoryWindowStart(projected, target);
    }
    return (
      count: count,
      nextStartGroupId: nextStart,
      anchorMissing: anchorMissing,
    );
  }

  String? _memoryFirstGroup(List<ContextMessageMetadata> projected) {
    for (final message in projected) {
      if (message.isSummary || isCarriedMessageId(message.id)) continue;
      if (!message.hasContent) continue;
      return message.groupId;
    }
    return null;
  }

  String? _memoryWindowStart(
    List<ContextMessageMetadata> projected,
    int target,
  ) {
    // Same rule as the SQL path: keep exactly [target] messages and let the
    // walk move back to a user turn only when the newest one is not a prompt.
    final floor = target;
    var kept = 0;
    for (var i = projected.length - 1; i >= 0; i--) {
      final message = projected[i];
      if (message.isSummary || isCarriedMessageId(message.id)) continue;
      if (!message.hasContent) continue;
      kept++;
      if (kept < floor) continue;
      if (message.role == 'user') return message.groupId;
      if (kept > floor + 64) return null;
    }
    return null;
  }

  /// Commits a resolved advance once the request body is ready.
  ///
  /// Compare-and-set on the stored anchor: another writer that advanced first is
  /// followed instead of overwritten. Never waits for an idle conversation and
  /// never enters `runContextChange` (that path would wait on this very send).
  Future<bool> commitContextWindow(
    String conversationId, {
    required String pendingStartGroupId,
    required String? expectedStartGroupId,
    required Assistant? assistant,
  }) async {
    final target = assistant?.contextWindowTarget;
    final limit = assistant?.contextWindowLimit;
    if (target == null || limit == null || target >= limit) return false;
    return persistContextWindow(
      conversationId,
      ConversationContextWindow(
        startGroupId: pendingStartGroupId,
        target: target,
        limit: limit,
      ),
      expectedStart: expectedStartGroupId,
    );
  }

  /// Compare-and-set write of the window anchor.
  Future<bool> persistContextWindow(
    String conversationId,
    ConversationContextWindow next, {
    required String? expectedStart,
  }) async {
    final draft = _draftConversations[conversationId];
    if (draft != null) {
      if (ConversationContextWindow.fromExtras(draft.extras)?.startGroupId !=
          expectedStart) {
        return false;
      }
      _draftConversations[conversationId] = draft.copyWith(
        extras: next.applyTo(draft.extras),
      );
      _bumpContextRevision(conversationId);
      notifyListeners();
      return true;
    }
    var written = false;
    try {
      await _repo.updateConversationExtras(conversationId, (current) {
        final stored = ConversationContextWindow.fromExtras(current);
        if (stored?.startGroupId != expectedStart) return current;
        written = true;
        return next.applyTo(current);
      });
    } catch (error) {
      debugPrint('Context window advance failed: $error');
      return false;
    }
    if (!written) return false;
    await _refreshConversation(conversationId);
    _bumpContextRevision(conversationId);
    notifyListeners();
    return true;
  }

  /// Anchor a fork should keep. Group ids change in a copy, so a window whose
  /// anchor did not survive is dropped and the fork falls back to its newest
  /// target messages.
  Map<String, dynamic> contextWindowForFork(
    Map<String, dynamic> extras,
    Map<String, String> groups,
  ) => ConversationContextWindow.remapExtras(extras, groups);
}
