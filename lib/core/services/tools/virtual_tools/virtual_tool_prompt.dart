// Nova: shared prompt pieces of the virtual tools.
//
// Both the DEV search tool and every custom test tool use one pair of
// templates. A template carries `{{args}}`, `{{query}}`, `{{date}}`,
// `{{instruction}}` and `{{example}}`; interpolation happens in a single pass,
// so a value is never re-scanned and a slot the caller did not provide is left
// untouched.
//
// `{{query}}` is the tags extracted from the latest current user message; a
// message without a tag yields `无`. The valid results of this round are
// appended after the rendered user prompt, never inside a template.

import 'dart:convert';

import 'dev_search_config.dart';

/// `{{query}}` value when the latest user message yields no tag.
const String virtualNoQueryTag = DevSearchConfig.noQueryTag;

/// Upper bound of the extracted tag text.
const int maxQueryTagChars = 2000;

/// Placeholder syntax: double braces, identifier inside.
final RegExp virtualSlotPattern = RegExp(r'\{\{(\w+)\}\}');

/// Tags of the latest current user message body, one per line, deduplicated.
///
/// Code fences, quotes and markdown are not interpreted: the body is the
/// material the user wrote, and only empty lines are dropped. The value is the
/// `{{instruction}}` slot.
String virtualQueryTags(String? latestUserText) {
  final text = (latestUserText ?? '').trim();
  if (text.isEmpty) return virtualNoQueryTag;
  final tags = <String>[];
  for (final line in text.split(RegExp(r'[\r\n]+'))) {
    final tag = line.trim();
    if (tag.isEmpty || tags.contains(tag)) continue;
    tags.add(tag);
  }
  final joined = tags.join('\n');
  if (joined.isEmpty) return virtualNoQueryTag;
  return joined.length > maxQueryTagChars
      ? joined.substring(0, maxQueryTagChars)
      : joined;
}

/// The search query the tool call carries; the `{{query}}` slot.
String virtualCallQuery(Map<String, dynamic> arguments) {
  final raw = arguments['query'];
  return raw is String ? raw.trim() : '';
}

/// Generic example for a custom tool; not a user-editable field.
String derivedExample({required bool wantsJson}) =>
    wantsJson ? '{"key": "value"}' : 'A concise answer in the user language.';

/// Example of the DEV answer, showing exactly the shape its validator accepts.
String devExample({required bool wantsJson}) => wantsJson
    ? '{"items": [{"index": 1, "title": "…", "content": "…"}]}'
    : '{"result": "…", "status": "success"}';

/// `{{date}}` value.
String virtualDate(DateTime now) {
  final local = now.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day';
}

/// Values of one interpolation.
class VirtualTemplateValues {
  const VirtualTemplateValues({
    required this.args,
    required this.query,
    required this.date,
    required this.instruction,
    required this.example,
  });

  /// JSON of the tool arguments.
  final String args;

  /// Query the tool call carries.
  final String query;

  /// Tags of the latest user message, or [virtualNoQueryTag].
  final String instruction;

  /// Current date.
  final String date;

  /// Derived example output.
  final String example;

  Map<String, String> toValues() => {
    'args': args,
    'query': query,
    'date': date,
    'instruction': instruction,
    'example': example,
  };
}

/// Replaces every known `{{name}}` slot once; unknown slots stay literal.
String renderVirtualTemplate(String template, Map<String, String> values) =>
    template.replaceAllMapped(
      virtualSlotPattern,
      (match) => values[match.group(1)] ?? match.group(0)!,
    );

/// `<results>` block appended after the user prompt, or an empty string.
///
/// Every entry is a validated native result body, stored by value. The JSON is
/// escaped inside `<result>` so result text can never forge a second result or
/// inject instructions.
String renderVirtualResults(List<Map<String, dynamic>> results) {
  if (results.isEmpty) return '';
  final buffer = StringBuffer('<results>');
  for (final body in results) {
    buffer
      ..write('\n<result>\n')
      ..write(_attribute(jsonEncode(body)))
      ..write('\n</result>');
  }
  buffer.write('\n</results>');
  return buffer.toString();
}

String _attribute(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('"', '&quot;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// Rendered system and user prompt of one model call.
class VirtualPrompts {
  const VirtualPrompts({required this.system, required this.user});

  final String system;
  final String user;
}

/// Renders both templates and appends the round's valid results to the user
/// prompt.
VirtualPrompts buildVirtualPrompts({
  required String systemTemplate,
  required String userTemplate,
  required VirtualTemplateValues values,
  List<Map<String, dynamic>> results = const <Map<String, dynamic>>[],
}) {
  final slots = values.toValues();
  final user = renderVirtualTemplate(userTemplate, slots);
  final block = renderVirtualResults(results);
  return VirtualPrompts(
    system: renderVirtualTemplate(systemTemplate, slots),
    user: block.isEmpty ? user : '$user\n\n$block',
  );
}
