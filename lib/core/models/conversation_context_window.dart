import 'dart:convert';

/// Rolling context window owned by one conversation, persisted in its Drift
/// extras.
///
/// The window is a single forward-only start anchor: the end is always the
/// current tail, so nothing about the newest messages is stored. [target] is
/// the lower water mark (how many recent messages to keep after an advance)
/// and [limit] is the upper water mark (the count that triggers an advance).
/// Equal values mean the legacy fixed message count and are never stored.
class ConversationContextWindow {
  const ConversationContextWindow({
    required this.startGroupId,
    required this.target,
    required this.limit,
  });

  /// Extras key. One key keeps an advance/replace/fork-clear atomic.
  static const String key = 'context.window';

  static const int minTarget = 1;
  static const int maxLimit = 4096;

  /// Inclusive lower bound of the requested history, as a message group id.
  final String startGroupId;

  /// Lower water mark: recent messages kept once an advance happens.
  final int target;

  /// Upper water mark: reaching this many messages advances the start.
  final int limit;

  /// Bounds must satisfy `1 <= target <= limit <= 4096`. Equal values are the
  /// legacy fixed count and are stored verbatim so the editor can show `[K,K]`;
  /// they never roll.
  static bool isValidTargets(int target, int limit) =>
      target >= minTarget && limit <= maxLimit && target <= limit;

  /// Reads a stored count without trusting its type. Imported or hand-edited
  /// extras can carry strings, bools, or non-finite doubles; anything unusable
  /// yields null so the caller falls back instead of throwing on a read path.
  static int? _count(Object? value) {
    if (value is int) return value;
    if (value is num && value.isFinite) return value.toInt();
    return null;
  }

  static ConversationContextWindow? fromExtras(Map<String, dynamic> extras) {
    final raw = extras[key];
    if (raw is! Map) return null;
    final start = raw['start'];
    final target = _count(raw['n']);
    final limit = _count(raw['m']);
    if (start is! String || start.isEmpty || target == null || limit == null) {
      return null;
    }
    if (!isValidTargets(target, limit)) return null;
    return ConversationContextWindow(
      startGroupId: start,
      target: target,
      limit: limit,
    );
  }

  /// Values as stored, without validation. Used by tests and diagnostics.
  Map<String, dynamic> toJson() => {'start': startGroupId, 'n': target, 'm': limit};

  Map<String, dynamic> applyTo(Map<String, dynamic> extras) =>
      {...extras, key: toJson()};

  static Map<String, dynamic> clearFrom(Map<String, dynamic> extras) {
    if (!extras.containsKey(key)) return extras;
    return Map<String, dynamic>.from(extras)..remove(key);
  }

  /// A fork owns new group ids. Returning null drops the window so the fork
  /// falls back to "newest [target] messages" instead of pointing at a group
  /// that does not exist in the copy.
  ConversationContextWindow? remap(Map<String, String> groups) {
    final mapped = groups[startGroupId];
    if (mapped == null) return null;
    return ConversationContextWindow(
      startGroupId: mapped,
      target: target,
      limit: limit,
    );
  }

  static Map<String, dynamic> remapExtras(
    Map<String, dynamic> extras,
    Map<String, String> groups,
  ) {
    if (!extras.containsKey(key)) return extras;
    final window = fromExtras(extras);
    final remapped = window?.remap(groups);
    if (remapped == null) return clearFrom(extras);
    return remapped.applyTo(extras);
  }

  /// Debug helper for logs and startup traces.
  @override
  String toString() => jsonEncode(toJson());
}
