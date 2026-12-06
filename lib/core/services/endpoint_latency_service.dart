// Nova: latency of a provider's base URLs, and which one a request uses.
//
// Only providers that are actually sent to get probed: the first request
// after the results expire (or after the address list changes) probes every
// chat address at once and goes with whichever answers first. The remaining
// results arrive in the background and show up on the provider page.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/provider_endpoint.dart';
import '../providers/settings_provider.dart';
import 'network/provider_http_client.dart';

/// One measurement. [ms] is null when the address did not answer.
class EndpointLatency {
  const EndpointLatency(this.ms, this.at);

  final int? ms;
  final DateTime at;

  bool get reachable => ms != null;
}

/// Measures [url] for [cfg]; returns the round trip in ms, or null when there
/// was no answer.
typedef EndpointProbe = Future<int?> Function(ProviderConfig cfg, String url);

class _Round {
  final Completer<String?> firstReachable = Completer<String?>();
  late final Future<void> done;
}

class EndpointLatencyService extends ChangeNotifier {
  EndpointLatencyService({
    EndpointProbe? probe,
    DateTime Function()? now,
    Random? random,
  }) : _probe = probe ?? probeEndpoint,
       _now = now ?? DateTime.now,
       _random = random ?? Random();

  static final EndpointLatencyService instance = EndpointLatencyService();

  /// How long a measurement stays valid.
  static const Duration ttl = Duration(minutes: 30);

  /// Longest wait for one address before it counts as unreachable.
  static const Duration probeTimeout = Duration(seconds: 5);

  final EndpointProbe _probe;
  final DateTime Function() _now;
  final Random _random;

  // providerKey -> url -> latest measurement
  final Map<String, Map<String, EndpointLatency>> _results = {};
  // providerKey -> round in progress
  final Map<String, _Round> _rounds = {};

  /// Latest measurement of [url], if any (expired ones included, for display).
  EndpointLatency? latencyOf(String providerKey, String url) =>
      _results[providerKey]?[_norm(url)];

  bool isProbing(String providerKey) => _rounds.containsKey(providerKey);

  /// Addresses a chat request may use: the main base URL, then the extra
  /// non-image ones; blanks and duplicates dropped.
  static List<String> chatUrls(ProviderConfig cfg) {
    final seen = <String>{};
    return [
      for (final url in [
        cfg.baseUrl,
        for (final e in cfg.extraEndpoints)
          if (!e.isImage) e.url,
      ])
        if (url.trim().isNotEmpty && seen.add(_norm(url))) url.trim(),
    ];
  }

  /// Addresses in the order a request should try them. Probes first when the
  /// results are missing or older than [ttl]; returns as soon as one answers.
  Future<List<String>> orderForRequest(ProviderConfig cfg) async {
    final urls = chatUrls(cfg);
    if (urls.length < 2) return urls;
    if (!_isFresh(cfg.id, urls)) {
      final round = _rounds[cfg.id] ?? _startRound(cfg, urls);
      final winner = await round.firstReachable.future;
      final order = _sorted(cfg.id, urls);
      if (winner != null) {
        order
          ..remove(winner)
          ..insert(0, winner);
      }
      return order;
    }
    return _sorted(cfg.id, urls);
  }

  /// Probes every address of [cfg] now (chat and image ones), e.g. when the
  /// user taps the latency area. Completes when all have answered.
  Future<void> refresh(ProviderConfig cfg) {
    final seen = <String>{};
    final urls = [
      for (final url in [
        cfg.baseUrl,
        for (final e in cfg.extraEndpoints) e.url,
      ])
        if (url.trim().isNotEmpty && seen.add(_norm(url))) url.trim(),
    ];
    if (urls.isEmpty) return Future.value();
    return (_rounds[cfg.id] ?? _startRound(cfg, urls)).done;
  }

  bool _isFresh(String providerKey, List<String> urls) {
    final results = _results[providerKey];
    if (results == null) return false;
    final now = _now();
    return urls.every((u) {
      final r = results[_norm(u)];
      return r != null && now.difference(r.at) < ttl;
    });
  }

  _Round _startRound(ProviderConfig cfg, List<String> urls) {
    final round = _Round();
    _rounds[cfg.id] = round;
    notifyListeners();
    Future<void> one(String url) async {
      int? ms;
      try {
        ms = await _probe(
          cfg,
          url,
        ).timeout(probeTimeout, onTimeout: () => null);
      } catch (_) {
        ms = null; // unreachable
      }
      (_results[cfg.id] ??= {})[_norm(url)] = EndpointLatency(ms, _now());
      if (ms != null && !round.firstReachable.isCompleted) {
        round.firstReachable.complete(url);
      }
      notifyListeners();
    }

    round.done = Future.wait([for (final u in urls) one(u)]).then((_) {
      if (!round.firstReachable.isCompleted) {
        round.firstReachable.complete(null);
      }
      if (identical(_rounds[cfg.id], round)) _rounds.remove(cfg.id);
      notifyListeners();
    });
    return round;
  }

  /// Reachable addresses by latency (ties in random order), then ones not
  /// measured yet, then unreachable ones (still tried as a last resort).
  List<String> _sorted(String providerKey, List<String> urls) {
    final results = _results[providerKey] ?? const {};
    final reachable = <String>[];
    final pending = <String>[];
    final down = <String>[];
    for (final u in urls) {
      final r = results[_norm(u)];
      if (r == null) {
        pending.add(u);
      } else if (r.reachable) {
        reachable.add(u);
      } else {
        down.add(u);
      }
    }
    reachable
      ..shuffle(_random)
      ..sort(
        (a, b) => results[_norm(a)]!.ms!.compareTo(results[_norm(b)]!.ms!),
      );
    return [...reachable, ...pending, ...down];
  }

  /// Records that a request could not reach [url], so the next requests try
  /// it last until it is measured again.
  void markUnreachable(String providerKey, String url) {
    (_results[providerKey] ??= {})[_norm(url)] = EndpointLatency(null, _now());
    notifyListeners();
  }

  @visibleForTesting
  void clear() {
    _results.clear();
    _rounds.clear();
  }

  static String _norm(String url) =>
      url.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase();
}

/// Default probe: a HEAD request to the address itself, without the API key,
/// through the provider's proxy. Any HTTP answer counts as reachable.
Future<int?> probeEndpoint(ProviderConfig cfg, String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) return null;
  final client = providerHttpClient(cfg);
  final watch = Stopwatch()..start();
  try {
    final res = await client.send(http.Request('HEAD', uri));
    await res.stream.drain<void>();
    return watch.elapsedMilliseconds;
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

/// Image generation URL for [cfg]: the first image endpoint, OpenRouter's
/// own image API, or upstream's `<base>/images/generations`.
String imageGenerationUrl(ProviderConfig cfg) {
  for (final e in cfg.extraEndpoints) {
    if (e.isImage && e.url.trim().isNotEmpty) return e.imageUrl;
  }
  // Only OpenRouter's own host gets its image API: a relay that chose the
  // OpenRouter protocol keeps its own address (and its own key).
  if (_isOpenRouterHost(cfg.baseUrl)) return openRouterImagesUrl;
  return joinUrl(cfg.baseUrl, ProviderEndpoint.defaultImagePath);
}

/// Image edit URL for [cfg]: `/images/edits` under the first image endpoint,
/// else under the main base URL (upstream's behaviour).
String imageEditUrl(ProviderConfig cfg) {
  for (final e in cfg.extraEndpoints) {
    if (e.isImage && e.url.trim().isNotEmpty) {
      return joinUrl(e.url, '/images/edits');
    }
  }
  return joinUrl(cfg.baseUrl, '/images/edits');
}

const String openRouterImagesUrl = 'https://openrouter.ai/api/v1/images';
const String openRouterImageModelsUrl =
    'https://openrouter.ai/api/v1/images/models';

/// Whether [cfg] talks to OpenRouter's image API. An image service that chose
/// a protocol decides it (see ProviderConfig.imageProtocol); otherwise the
/// address does.
bool isOpenRouterConfig(ProviderConfig cfg) {
  switch (cfg.imageProtocol?.trim().toLowerCase()) {
    case 'openrouter':
      return true;
    case 'openai':
      return false;
  }
  return _isOpenRouterHost(cfg.baseUrl);
}

/// True when [baseUrl] points at OpenRouter itself.
bool _isOpenRouterHost(String baseUrl) =>
    Uri.tryParse(baseUrl.trim())?.host.toLowerCase() == 'openrouter.ai';
