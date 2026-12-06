// Nova: the shared search adapter of the virtual tools.
//
// One controlled real search keeps every configured engine a candidate: the
// preferred engine first, then the others in a random order that never repeats
// an engine. A failed engine releases the run and the next candidate is tried;
// only a run with at least one valid item counts as a success.
//
// The transport is injectable, so tests never touch the network.

import 'dart:math';

import 'package:flutter/widgets.dart' show Locale;
import 'package:uuid/uuid.dart';

import '../../search/search_service.dart';

/// One real result of a controlled search.
class VirtualSearchItem {
  const VirtualSearchItem({
    required this.index,
    required this.id,
    required this.title,
    required this.url,
    required this.text,
  });

  /// 1-based position in the result list.
  final int index;

  /// Short id the model may cite.
  final String id;

  final String title;

  /// Normalized absolute http(s) url.
  final String url;

  final String text;

  Map<String, dynamic> toJson() => {
    'index': index,
    'id': id,
    'title': title,
    'url': url,
    'text': text,
  };
}

/// Runs one engine request. Default implementation calls the real service.
typedef VirtualSearchTransport =
    Future<SearchResult> Function({
      required SearchServiceOptions engine,
      required String query,
      required SearchCommonOptions commonOptions,
      required Locale? locale,
    });

/// Production transport: the engine's own service, no retry of its own.
Future<SearchResult> defaultVirtualSearchTransport({
  required SearchServiceOptions engine,
  required String query,
  required SearchCommonOptions commonOptions,
  required Locale? locale,
}) {
  final service = SearchService.getService(engine, locale: locale);
  return service.search(
    query: query,
    commonOptions: commonOptions,
    serviceOptions: engine,
  );
}

/// One engine attempt, for the DEV status line.
class VirtualSearchAttempt {
  const VirtualSearchAttempt({
    required this.engineId,
    required this.engineType,
    required this.ok,
    this.error,
  });

  final String engineId;
  final String engineType;
  final bool ok;

  /// Failure detail: `cancelled`, `empty` or the transport error text.
  final String? error;

  Map<String, dynamic> toJson() => {
    'engineId': engineId,
    'engineType': engineType,
    'ok': ok,
    if (error != null) 'error': error,
  };
}

/// Outcome of one controlled search.
class VirtualSearchRun {
  const VirtualSearchRun({
    required this.ok,
    this.engineId,
    this.items = const <VirtualSearchItem>[],
    this.answer,
    this.attempts = const <VirtualSearchAttempt>[],
    this.reason,
  });

  final bool ok;

  /// Engine that produced [items].
  final String? engineId;

  final List<VirtualSearchItem> items;

  /// Engine-provided pre-synthesized answer, when any.
  final String? answer;

  final List<VirtualSearchAttempt> attempts;

  /// Failure reason: `cancelled`, `noEngines` or `searchFailed`.
  final String? reason;
}

/// Engine ids ordered for one run: [preferredEngineId] first, the rest
/// shuffled without repeats. The input list is never modified.
List<SearchServiceOptions> orderVirtualSearchCandidates({
  required List<SearchServiceOptions> services,
  String preferredEngineId = '',
  Random? random,
}) {
  final seen = <String>{};
  final unique = <SearchServiceOptions>[];
  for (final service in services) {
    if (seen.add(service.id)) unique.add(service);
  }
  final preferred = preferredEngineId.trim();
  final ordered = <SearchServiceOptions>[];
  if (preferred.isNotEmpty) {
    for (final service in unique) {
      if (service.id == preferred) {
        ordered.add(service);
        break;
      }
    }
  }
  final rest = [
    for (final service in unique)
      if (ordered.isEmpty || !identical(service, ordered.first)) service,
  ];
  rest.shuffle(random ?? Random());
  ordered.addAll(rest);
  return ordered;
}

/// Normalizes a result url; null when it is not an absolute http(s) url.
String? normalizeSearchUrl(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return null;
  if ((value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))) {
    value = value.substring(1, value.length - 1).trim();
  }
  if (value.isEmpty) return null;
  if (value.startsWith('//')) value = 'https:$value';
  if (!_schemePattern.hasMatch(value)) value = 'https://$value';
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  return value;
}

final RegExp _schemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');
final Uuid _uuid = const Uuid();

String defaultValueId() => _uuid.v4().substring(0, 6);

/// Results that may reach the model: an absolute http(s) url and some text.
List<VirtualSearchItem> validSearchItems(
  SearchResult result, {
  int limit = 0,
  String Function()? newId,
}) {
  final idFactory = newId ?? defaultValueId;
  final items = <VirtualSearchItem>[];
  for (final item in result.items) {
    final url = normalizeSearchUrl(item.url);
    if (url == null) continue;
    final title = item.title.trim();
    final text = item.text.trim();
    if (title.isEmpty && text.isEmpty) continue;
    items.add(
      VirtualSearchItem(
        index: items.length + 1,
        id: idFactory(),
        title: title.isEmpty ? url : title,
        url: url,
        text: text,
      ),
    );
    if (limit > 0 && items.length >= limit) break;
  }
  return items;
}

/// Runs one controlled search over [services].
Future<VirtualSearchRun> runVirtualSearch({
  required List<SearchServiceOptions> services,
  required String query,
  SearchCommonOptions commonOptions = const SearchCommonOptions(),
  Locale? locale,
  String preferredEngineId = '',
  VirtualSearchTransport? transport,
  Random? random,
  String Function()? newId,
  bool Function()? isCancelled,
  void Function(VirtualSearchAttempt attempt)? onAttempt,
  int limit = 0,
}) async {
  if (isCancelled?.call() == true) {
    return const VirtualSearchRun(ok: false, reason: 'cancelled');
  }
  final ordered = orderVirtualSearchCandidates(
    services: services,
    preferredEngineId: preferredEngineId,
    random: random,
  );
  if (ordered.isEmpty) {
    return const VirtualSearchRun(ok: false, reason: 'noEngines');
  }
  final run = transport ?? defaultVirtualSearchTransport;
  final attempts = <VirtualSearchAttempt>[];
  for (final engine in ordered) {
    if (isCancelled?.call() == true) {
      return VirtualSearchRun(
        ok: false,
        attempts: List.unmodifiable(attempts),
        reason: 'cancelled',
      );
    }
    final engineType = engineTypeOf(engine);
    try {
      final result = await run(
        engine: engine,
        query: query,
        commonOptions: commonOptions,
        locale: locale,
      );
      final items = validSearchItems(result, limit: limit, newId: newId);
      final answer = (result.answer ?? '').trim();
      final ok = items.isNotEmpty || answer.isNotEmpty;
      final attempt = VirtualSearchAttempt(
        engineId: engine.id,
        engineType: engineType,
        ok: ok,
        error: ok ? null : 'empty',
      );
      attempts.add(attempt);
      onAttempt?.call(attempt);
      if (ok) {
        return VirtualSearchRun(
          ok: true,
          engineId: engine.id,
          items: List.unmodifiable(items),
          answer: answer.isEmpty ? null : answer,
          attempts: List.unmodifiable(attempts),
        );
      }
    } catch (error) {
      final failed = VirtualSearchAttempt(
        engineId: engine.id,
        engineType: engineType,
        ok: false,
        error: error.toString(),
      );
      attempts.add(failed);
      onAttempt?.call(failed);
    }
  }
  return VirtualSearchRun(
    ok: false,
    attempts: List.unmodifiable(attempts),
    reason: 'searchFailed',
  );
}

/// Stored type of an engine, e.g. `exa`; never its key material.
String engineTypeOf(SearchServiceOptions engine) {
  final json = engine.toJson();
  final type = json['type'];
  return type is String && type.isNotEmpty
      ? type
      : engine.runtimeType.toString();
}
