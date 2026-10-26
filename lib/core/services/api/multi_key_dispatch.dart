// Nova: per-key request dispatch for multi-key providers.
//
// Instead of threading a key through every vendor implementation, each
// attempt gets a single-key copy of the provider config (that key's secret,
// and its own protocol when the key overrides it). Upstream's request code then
// runs unchanged. If a key is rejected before any output arrives, the next
// candidate key is tried.
//
// Around that sits the base-URL layer: a provider with extra addresses tries
// them fastest first (see endpoint_latency_service.dart) and moves on when one
// cannot be reached.
import 'dart:async';

import '../../models/api_keys.dart';
import '../../providers/settings_provider.dart';
import '../api_key_manager.dart';
import '../endpoint_latency_service.dart';
import 'retry_policy.dart';

/// The provider protocol a key's [KeyRequestFormat] maps to.
ProviderKind providerKindForFormat(KeyRequestFormat format) => switch (format) {
  KeyRequestFormat.openai => ProviderKind.openai,
  KeyRequestFormat.gemini => ProviderKind.google,
  KeyRequestFormat.anthropic => ProviderKind.claude,
};

/// Single-key copy of [cfg] that sends with [key].
///
/// When the key overrides the protocol, the base URL's trailing version
/// segment is adapted: Gemini endpoints live under `/v1beta`, OpenAI and
/// Anthropic ones under `/v1`. Other base URLs are left as they are.
ProviderConfig configForKey(ProviderConfig cfg, ApiKeyConfig key) {
  final format = key.requestFormat;
  final currentKind = ProviderConfig.classify(
    cfg.id,
    explicitType: cfg.providerType,
  );
  final kind = format == null ? currentKind : providerKindForFormat(format);
  return cfg.copyWith(
    apiKey: key.key,
    multiKeyEnabled: false,
    providerType: kind,
    baseUrl: kind == currentKind
        ? cfg.baseUrl
        : _adaptBaseUrl(cfg.baseUrl, kind),
  );
}

String _adaptBaseUrl(String baseUrl, ProviderKind kind) {
  final trimmed = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  if (kind == ProviderKind.google && trimmed.endsWith('/v1')) {
    return '${trimmed}beta';
  }
  if (kind != ProviderKind.google && trimmed.endsWith('/v1beta')) {
    return trimmed.substring(0, trimmed.length - 4);
  }
  return baseUrl;
}

/// Configs to try, in order, for one request to [modelId].
///
/// Returns `[cfg]` unchanged when multi-key does not apply (single key, OAuth,
/// or no usable keys), so callers keep upstream's behaviour in those cases.
List<ProviderConfig> keyedConfigsForRequest(
  ProviderConfig cfg,
  String modelId, {
  ApiKeyManager? manager,
}) => planKeyedRequest(cfg, modelId, manager: manager).configs;

/// Configs to try for one request, and whether the first one is the key the
/// user picked by hand (see [withKeyFallback.firstIsPinned]).
({List<ProviderConfig> configs, bool firstIsPinned}) planKeyedRequest(
  ProviderConfig cfg,
  String modelId, {
  ApiKeyManager? manager,
}) {
  if (cfg.multiKeyEnabled != true || cfg.oauthProvider != null) {
    return (configs: [cfg], firstIsPinned: false);
  }
  final keys = (manager ?? ApiKeyManager()).candidateKeysForRequest(
    cfg,
    modelId,
  );
  if (keys.isEmpty) return (configs: [cfg], firstIsPinned: false);
  return (
    configs: [for (final k in keys) configForKey(cfg, k)],
    firstIsPinned: keys.first.id == cfg.keyManagement?.selectedKeyId,
  );
}

const List<String> _keyRejectedPhrases = [
  'invalid api key',
  'incorrect api key',
  'invalid_api_key',
  'insufficient_quota',
  'no available channel',
  '无可用渠道',
];

/// True when [error] says the key itself was refused (bad, out of quota, rate
/// limited, or not allowed for the model), so another key may succeed.
bool isKeyRejectedError(Object error) {
  if (isUserCancelError(error)) return false;
  final status = httpStatusFromError(error);
  if (status == 401 || status == 402 || status == 403 || status == 429) {
    return true;
  }
  final text = error.toString().toLowerCase();
  return _keyRejectedPhrases.any(text.contains);
}

/// Words in an error that suggest the line is overloaded or rate limited
/// rather than the key being bad. Matched case-insensitively.
const List<String> overloadErrorPhrases = ['并发', '频繁', '429', 'limit', '上游'];

/// True when [error] looks like overload or rate limiting (see
/// [overloadErrorPhrases]). Never true for a user cancel.
bool isOverloadError(Object error) {
  if (isUserCancelError(error)) return false;
  final text = error.toString().toLowerCase();
  return overloadErrorPhrases.any(text.contains);
}

/// Device setting: whether overload errors (see [isOverloadError]) may also
/// move a request to the next key. Loaded at startup by NovaPrefs; off until
/// the user allows it.
class KeyFallbackConfig {
  static bool allowOverloadSwitch = false;
}

/// Runs [send] with each config in turn, moving to the next one only when
/// the current one fails with [isKeyRejectedError] before producing output
/// (or with [isOverloadError] when [allowOverloadSwitch] is true).
///
/// [isOutput] decides which events count as output; status events such as
/// retry notices should return false so they do not block the fallback.
///
/// When [firstIsPinned] is true the first config is a key the user chose by
/// hand: if it fails for any reason (except the user cancelling) before
/// output, the remaining, automatically chosen keys are tried.
///
/// With a [timeout], each config gets up to [FirstOutputTimeout.triesPerKey]
/// tries: a try that shows nothing that [isFirstOutput] accepts (default
/// [isOutput]) within [FirstOutputTimeout.perTry] is dropped and sent again,
/// and after the last of them the next config takes over. The very last try
/// is never dropped; it waits until [FirstOutputTimeout.maxWait] has passed
/// since the first send and then fails with [RequestTimeoutException].
Stream<T> withKeyFallback<T>(
  List<ProviderConfig> configs,
  Stream<T> Function(ProviderConfig cfg) send, {
  bool Function(T event)? isOutput,
  bool Function(T event)? isFirstOutput,
  bool firstIsPinned = false,
  bool? allowOverloadSwitch,
  FirstOutputTimeout? timeout,
}) async* {
  final overloadSwitch =
      allowOverloadSwitch ?? KeyFallbackConfig.allowOverloadSwitch;
  final tries = timeout?.triesPerKey ?? 1;
  keys:
  for (var i = 0; i < configs.length; i++) {
    final isLast = i == configs.length - 1;
    for (var t = 0; t < tries; t++) {
      if (timeout != null && timeout._disposed) return;
      var produced = false;
      try {
        var events = send(configs[i]);
        if (timeout != null) {
          events = _guardFirstOutput(
            events,
            isOutput: isFirstOutput ?? isOutput ?? (_) => true,
            perTry: isLast && t == tries - 1 ? null : timeout.perTry,
            timeout: timeout,
          );
        }
        await for (final event in events) {
          if (isOutput == null || isOutput(event)) produced = true;
          yield event;
        }
        return;
      } on _TryTimedOut {
        continue;
      } catch (e) {
        if (isLast ||
            produced ||
            isUserCancelError(e) ||
            e is RequestTimeoutException) {
          rethrow;
        }
        final pinnedFailed = i == 0 && firstIsPinned;
        final switchable =
            isKeyRejectedError(e) || (overloadSwitch && isOverloadError(e));
        if (!pinnedFailed && !switchable) rethrow;
        continue keys;
      }
    }
  }
}

/// Nova: the request showed no output within the user's longest wait (see
/// AutoRetryOptions.firstOutputMaxWaitSec).
class RequestTimeoutException implements Exception {
  const RequestTimeoutException();

  @override
  String toString() => 'TIMEOUT 请求超时';
}

/// Nova: first-output timeout settings for one request (see
/// [withKeyFallback]). Make a new one per request: [maxWait] counts from the
/// first try. Pass the request's stream through [bind] so the clocks stop
/// when it ends or its listener leaves.
class FirstOutputTimeout {
  FirstOutputTimeout({
    required this.perTry,
    required this.maxWait,
    this.triesPerKey = 3,
  });

  final Duration perTry;
  final Duration maxWait;
  final int triesPerKey;

  final Completer<void> _expired = Completer<void>();
  final Set<void Function()> _onDispose = {};
  Timer? _timer;
  bool _disposed = false;

  Future<void> get _deadline {
    _timer ??= Timer(maxWait, () {
      if (!_expired.isCompleted) _expired.complete();
    });
    return _expired.future;
  }

  /// Stops the clocks, ends a try still waiting for output, and keeps new
  /// tries from starting. A listener that leaves a stream does not interrupt
  /// [withKeyFallback] while it waits for the next event, so without this a
  /// stopped request could still time out, or even send another try.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    for (final f in _onDispose.toList()) {
      f();
    }
    _onDispose.clear();
  }

  /// Forwards [source] and calls [dispose] once it ends or is cancelled.
  Stream<T> bind<T>(Stream<T> source) {
    late final StreamController<T> out;
    StreamSubscription<T>? sub;
    out = StreamController<T>(
      onListen: () {
        sub = source.listen(
          out.add,
          onError: out.addError,
          onDone: () {
            dispose();
            out.close();
          },
        );
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () {
        dispose();
        return sub?.cancel();
      },
    );
    return out.stream;
  }
}

/// A try was dropped for showing no output in time; the next one follows.
class _TryTimedOut implements Exception {
  const _TryTimedOut();
}

/// Forwards [source]. Until an event that [isOutput] accepts arrives, it
/// fails with [_TryTimedOut] after [perTry] (when given), or with
/// [RequestTimeoutException] once the [timeout]'s longest wait is over, and
/// ends quietly when [timeout] is disposed; each time [source] is cancelled.
Stream<T> _guardFirstOutput<T>(
  Stream<T> source, {
  required bool Function(T event) isOutput,
  required Duration? perTry,
  required FirstOutputTimeout timeout,
}) {
  late final StreamController<T> out;
  StreamSubscription<T>? sub;
  Timer? tryTimer;
  var waiting = true;
  late final void Function() onDispose;

  void disarm() {
    waiting = false;
    tryTimer?.cancel();
    timeout._onDispose.remove(onDispose);
  }

  void drop([Object? error]) {
    if (!waiting) return;
    disarm();
    final abandoned = sub;
    sub = null;
    // The dropped try may still report errors while it winds down; nobody
    // is interested in them any more.
    unawaited(abandoned?.cancel().catchError((Object _) {}));
    if (error != null) out.addError(error);
    out.close();
  }

  onDispose = drop;

  out = StreamController<T>(
    onListen: () {
      sub = source.listen(
        (event) {
          if (waiting && isOutput(event)) disarm();
          out.add(event);
        },
        onError: out.addError,
        onDone: () {
          disarm();
          out.close();
        },
      );
      if (timeout._disposed) return drop();
      timeout._onDispose.add(onDispose);
      if (perTry != null) {
        tryTimer = Timer(perTry, () => drop(const _TryTimedOut()));
      }
      timeout._deadline.then((_) => drop(const RequestTimeoutException()));
    },
    onPause: () => sub?.pause(),
    onResume: () => sub?.resume(),
    onCancel: () {
      disarm();
      return sub?.cancel();
    },
  );
  return out.stream;
}

/// True when multi-key is on and some key sends with the Anthropic protocol,
/// so Claude-only provider options (e.g. prompt caching) apply to it.
bool hasAnthropicFormatKey(ProviderConfig cfg) =>
    cfg.multiKeyEnabled == true &&
    (cfg.apiKeys ?? const <ApiKeyConfig>[]).any(
      (k) => k.isEnabled && k.requestFormat == KeyRequestFormat.anthropic,
    );

/// Runs [send] against each base URL from [order] in turn, moving to the next
/// one only when the current one fails with a network error (cannot connect,
/// timeout) before producing output. [order] returning one or no address
/// sends once with the config's own base URL ([send] gets null).
///
/// [onUnreachable] is told about addresses that failed this way.
Stream<T> withEndpointFallback<T>(
  Future<List<String>> Function() order,
  Stream<T> Function(String? baseUrl) send, {
  bool Function(T event)? isOutput,
  void Function(String baseUrl)? onUnreachable,
}) async* {
  final urls = await order();
  if (urls.length < 2) {
    yield* send(null);
    return;
  }
  for (var i = 0; i < urls.length; i++) {
    final isLast = i == urls.length - 1;
    var produced = false;
    try {
      await for (final event in send(urls[i])) {
        if (isOutput == null || isOutput(event)) produced = true;
        yield event;
      }
      return;
    } catch (e) {
      if (isLast || produced || !isNetworkError(e)) rethrow;
      onUnreachable?.call(urls[i]);
    }
  }
}

/// [cfg] sending to [baseUrl] instead of its main address.
ProviderConfig configForBaseUrl(ProviderConfig cfg, String? baseUrl) =>
    baseUrl == null || baseUrl == cfg.baseUrl
    ? cfg
    : cfg.copyWith(baseUrl: baseUrl);

/// Address order for one request of [cfg]: by latency when it has extra chat
/// addresses, otherwise just its own (OAuth providers are never rerouted).
Future<List<String>> baseUrlsForRequest(
  ProviderConfig cfg, {
  EndpointLatencyService? latency,
}) async {
  if (cfg.isOAuth) return [cfg.baseUrl];
  return (latency ?? EndpointLatencyService.instance).orderForRequest(cfg);
}
