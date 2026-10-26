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
Stream<T> withKeyFallback<T>(
  List<ProviderConfig> configs,
  Stream<T> Function(ProviderConfig cfg) send, {
  bool Function(T event)? isOutput,
  bool firstIsPinned = false,
  bool? allowOverloadSwitch,
}) async* {
  final overloadSwitch =
      allowOverloadSwitch ?? KeyFallbackConfig.allowOverloadSwitch;
  for (var i = 0; i < configs.length; i++) {
    final isLast = i == configs.length - 1;
    var produced = false;
    try {
      await for (final event in send(configs[i])) {
        if (isOutput == null || isOutput(event)) produced = true;
        yield event;
      }
      return;
    } catch (e) {
      if (isLast || produced || isUserCancelError(e)) rethrow;
      final pinnedFailed = i == 0 && firstIsPinned;
      final switchable =
          isKeyRejectedError(e) || (overloadSwitch && isOverloadError(e));
      if (!pinnedFailed && !switchable) rethrow;
    }
  }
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
