// Nova: the boundary between a virtual tool outcome and the native tool result
// the chat protocol sends back.
//
// Two shapes exist and neither is configurable:
//
//   search   → {"items": [{"index": 1, "title": "...", "content": "..."}]}
//   prepared → {"result": <text or any JSON value>, "status": "success"}
//
// Errors keep the project's tool_error envelope and a status code; a failed
// search always reports 500. A generated answer may not invent clickable
// sources: links and `[cite:id]` markers outside the round's real results are
// stripped before the answer is shaped.

import 'dart:convert';

import 'custom_test_tool.dart' show decodeJsonValue;
import 'virtual_search_adapter.dart';

/// Status of a failed search.
const int virtualToolSearchFailedStatus = 500;

/// Status of a call that was cancelled by the user.
const int virtualToolCancelledStatus = 499;

/// Status of a disabled tool or an unusable config.
const int virtualToolRejectedStatus = 403;

/// Status of arguments the tool cannot serve in this batch.
const int virtualToolBatchStatus = 429;

/// Search shape: `items` with index, title and content only.
Map<String, dynamic> devSearchBody(List<VirtualSearchItem> items) => {
  'items': [
    for (final item in items)
      {'index': item.index, 'title': item.title, 'content': item.text},
  ],
};

/// Prepared shape: the value plus an explicit success status.
Map<String, dynamic> preparedResultBody(Object? result) => {
  'result': result,
  'status': 'success',
};

/// Failure shape of the DEV search tool: exactly `{"error":"Error500"}`.
Map<String, dynamic> devSearchErrorBody() => {'error': 'Error500'};

/// Busy shape of the DEV search tool: the ordinary search wording, so the
/// model retries on its next message instead of seeing an internal state.
Map<String, dynamic> devSearchBusyBody() => {
  'error': 'Search failed: the search already ran for this message',
};

/// Error shape shared with the existing built-in tools.
Map<String, dynamic> virtualToolError({
  required String tool,
  required String code,
  String? message,
  int status = virtualToolSearchFailedStatus,
}) => {
  'type': 'tool_error',
  'error': code,
  'message': message ?? code,
  'tool': tool,
  'status': status,
};

/// Content string of a tool result, ready for the handler return value.
String virtualToolContent(Map<String, dynamic> body) => jsonEncode(body);

final RegExp _markdownLink = RegExp(r'\[([^\]\n]*)\]\(([^)\s]+)\)');
final RegExp _bareUrl = RegExp(r'https?://[^\s<>\)\]\}"]+');
final RegExp _citeMarker = RegExp(r'\[cite:([^\]\s]+)\]');
final RegExp _codeSegment = RegExp('```[\\s\\S]*?```|`[^`\\n]*`');

/// Removes clickable sources that do not come from a real result.
///
/// A markdown link to an unknown target keeps its label, a bare unknown url is
/// dropped, and a `[cite:id]` marker for an unknown id disappears. With no
/// [results] every source is removed, because nothing grounds it.
String stripFictionalSources(
  String text, {
  List<Map<String, dynamic>> results = const <Map<String, dynamic>>[],
}) {
  final allowedUrls = <String>{};
  final allowedIds = <String>{};
  void scan(Object? value) {
    if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key.toString();
        final child = entry.value;
        if ((key == 'url' || key == 'id') && child is String) {
          final trimmed = child.trim();
          if (trimmed.isEmpty) continue;
          if (key == 'id') {
            allowedIds.add(trimmed);
            continue;
          }
          final url = normalizeSearchUrl(trimmed);
          if (url != null) {
            allowedUrls
              ..add(url)
              ..add(url.replaceFirst(RegExp(r'/$'), ''));
          }
          continue;
        }
        scan(child);
      }
      return;
    }
    if (value is Iterable) {
      for (final child in value) {
        scan(child);
      }
    }
  }

  for (final body in results) {
    scan(body);
  }

  bool urlAllowed(String raw) {
    final url = normalizeSearchUrl(raw);
    if (url == null) return false;
    return allowedUrls.contains(url) ||
        allowedUrls.contains(url.replaceFirst(RegExp(r'/$'), ''));
  }

  // Code spans and fences are quoted material: copied untouched.
  final out = StringBuffer();
  var index = 0;
  for (final match in _codeSegment.allMatches(text)) {
    out.write(
      _sanitizeProse(
        text.substring(index, match.start),
        urlAllowed,
        allowedIds,
      ),
    );
    out.write(match.group(0));
    index = match.end;
  }
  out.write(_sanitizeProse(text.substring(index), urlAllowed, allowedIds));
  return out.toString().trim();
}

/// Filters links and citations of one prose segment.
String _sanitizeProse(
  String part,
  bool Function(String url) urlAllowed,
  Set<String> allowedIds,
) {
  var cleaned = part.replaceAllMapped(_markdownLink, (match) {
    final label = match.group(1)!;
    final target = match.group(2)!;
    return urlAllowed(target) ? match.group(0)! : label;
  });
  cleaned = cleaned.replaceAllMapped(_bareUrl, (match) {
    final candidate = match.group(0)!.replaceFirst(RegExp(r'[.,;:!?]+$'), '');
    return urlAllowed(candidate) ? match.group(0)! : '';
  });
  return cleaned.replaceAllMapped(
    _citeMarker,
    (match) =>
        allowedIds.contains(match.group(1)!.trim()) ? match.group(0)! : '',
  );
}

/// Text or JSON value of a prepared answer, when it is usable.
///
/// `null` means the text is neither non-empty nor valid JSON; [wantsJson]
/// additionally requires a JSON value.
({Object? value, bool ok}) decodePreparedAnswer(
  String text, {
  required bool wantsJson,
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return (value: null, ok: false);
  final decoded = decodeJsonValue(trimmed, fallback: _notJson);
  final isJson = !identical(decoded, _notJson);
  if (wantsJson) return (value: isJson ? decoded : null, ok: isJson);
  // Text mode keeps the text as written; it never coerces a JSON-looking answer
  // into a value.
  return (value: trimmed, ok: true);
}

const Object _notJson = Object();

/// Canonical DEV JSON answer: `{"items":[{"index","title","content"}]}`.
///
/// Every item needs a string title and content and a positive, unique integer
/// index. Contents are passed through [stripFictionalSources] so the canonical
/// shape is preserved after filtering. Null means the answer is not canonical.
Map<String, dynamic>? validateDevItemsAnswer(
  String text, {
  List<Map<String, dynamic>> results = const <Map<String, dynamic>>[],
}) {
  final decoded = _decodeObject(text);
  if (decoded == null) return null;
  final rawItems = decoded['items'];
  if (rawItems is! List || rawItems.isEmpty) return null;
  final seen = <int>{};
  final items = <Map<String, dynamic>>[];
  for (final raw in rawItems) {
    if (raw is! Map) return null;
    final index = raw['index'];
    final title = raw['title'];
    final content = raw['content'];
    if (index is! int || index < 1 || !seen.add(index)) return null;
    if (title is! String || content is! String) return null;
    items.add({
      'index': index,
      'title': title,
      'content': stripFictionalSources(content, results: results),
    });
  }
  return {'items': items};
}

/// Canonical natural-language answer:
/// `{"result": <non-empty string>, "status": "success"}`.
///
/// The text is filtered for fictional sources but the object itself is returned
/// exactly as validated. Null means the answer is not canonical.
Map<String, dynamic>? validateDevResultAnswer(
  String text, {
  List<Map<String, dynamic>> results = const <Map<String, dynamic>>[],
}) {
  final decoded = _decodeObject(text);
  if (decoded == null) return null;
  final result = decoded['result'];
  if (result is! String || result.trim().isEmpty) return null;
  if (decoded['status'] != 'success') return null;
  return {
    'result': stripFictionalSources(result, results: results),
    'status': 'success',
  };
}

Map<String, dynamic>? _decodeObject(String text) {
  final trimmed = text.trim();
  if (!trimmed.startsWith('{')) return null;
  try {
    final decoded = jsonDecode(trimmed);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } catch (_) {
    return null;
  }
}
