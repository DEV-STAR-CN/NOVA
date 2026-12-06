import '../services/context/context_recall.dart';

/// One generated summary of an omitted image or tool result.
class ContextRecallSummaryEntry {
  const ContextRecallSummaryEntry({
    required this.summary,
    required this.kind,
    required this.label,
    required this.createdAtMillis,
    this.failed = false,
  });

  final String summary;
  final ContextRecallKind kind;
  final String label;
  final int createdAtMillis;

  /// Generation was attempted and will not be retried.
  final bool failed;

  Map<String, dynamic> toJson() => {
    'summary': summary,
    'kind': kind.name,
    'label': label,
    'createdAtMillis': createdAtMillis,
    if (failed) 'failed': true,
  };

  factory ContextRecallSummaryEntry.fromJson(Map<String, dynamic> json) {
    final kind = json['kind'] == ContextRecallKind.image.name
        ? ContextRecallKind.image
        : ContextRecallKind.toolResult;
    return ContextRecallSummaryEntry(
      summary: (json['summary'] as String?) ?? '',
      kind: kind,
      label: (json['label'] as String?) ?? '',
      createdAtMillis: (json['createdAtMillis'] as num?)?.toInt() ?? 0,
      failed: json['failed'] == true,
    );
  }

  ContextRecallSummaryEntry copyWith({bool? failed}) =>
      ContextRecallSummaryEntry(
        summary: summary,
        kind: kind,
        label: label,
        createdAtMillis: createdAtMillis,
        failed: failed ?? this.failed,
      );
}

/// Conversation-scoped recall state: generated summaries and pinned tool
/// results. Images keep their pins in [ImageContextSettings.pinned].
class ContextRecallStore {
  const ContextRecallStore({
    this.summaries = const {},
    this.pinnedToolResults = const {},
  });

  static const String entityKind = 'conversationContextRecall';

  final Map<String, ContextRecallSummaryEntry> summaries;
  final Set<String> pinnedToolResults;

  String? summaryOf(String itemId) => summaries[itemId]?.summary;

  bool hasSummaryOrFailure(String itemId) => summaries.containsKey(itemId);

  Map<String, dynamic> toJson() => {
    'summaries': {
      for (final entry in summaries.entries) entry.key: entry.value.toJson(),
    },
    if (pinnedToolResults.isNotEmpty)
      'pinnedToolResults': pinnedToolResults.toList()..sort(),
  };

  factory ContextRecallStore.fromJson(Map<String, dynamic> json) {
    final rawSummaries = json['summaries'];
    return ContextRecallStore(
      summaries: {
        if (rawSummaries is Map)
          for (final entry in rawSummaries.entries)
            if (entry.value is Map)
              entry.key.toString(): ContextRecallSummaryEntry.fromJson(
                (entry.value as Map).cast<String, dynamic>(),
              ),
      },
      pinnedToolResults: {
        for (final id in (json['pinnedToolResults'] as List?) ?? const [])
          if (id is String && id.isNotEmpty) id,
      },
    );
  }

  ContextRecallStore copyWith({
    Map<String, ContextRecallSummaryEntry>? summaries,
    Set<String>? pinnedToolResults,
  }) => ContextRecallStore(
    summaries: summaries ?? this.summaries,
    pinnedToolResults: pinnedToolResults ?? this.pinnedToolResults,
  );

  /// Pins or unpins one tool result item.
  ContextRecallStore pinToolResult(String itemId, bool value) => copyWith(
    pinnedToolResults: value
        ? {...pinnedToolResults, itemId}
        : pinnedToolResults.difference({itemId}),
  );

  ContextRecallStore withSummary(
    String itemId,
    ContextRecallSummaryEntry entry,
  ) => copyWith(summaries: {...summaries, itemId: entry});
}
