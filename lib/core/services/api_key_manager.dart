import 'dart:collection';
import 'dart:math';
import '../models/api_keys.dart';
import '../providers/settings_provider.dart';

class KeySelectionResult {
  final ApiKeyConfig? key;
  final String reason;
  const KeySelectionResult(this.key, this.reason);
}

/// Helper for filtering keys by model grouping.
class ModelKeyGrouping {
  /// Get the set of key IDs that support a given model.
  /// Checks manual overrides first, then auto-discovered tags.
  static Set<String> keysForModel(KeyManagementConfig? config, String modelId) {
    final manual = config?.modelKeyTagsManual?[modelId];
    if (manual != null && manual.isNotEmpty) {
      return manual.toSet();
    }
    final auto = config?.modelKeyTags?[modelId];
    if (auto != null && auto.isNotEmpty) {
      return auto.toSet();
    }
    return const {};
  }

  /// Filter a list of keys to only those that support the given model.
  /// If no grouping info exists, returns all keys (permissive fallback).
  static List<ApiKeyConfig> filterByModel(
    List<ApiKeyConfig> keys,
    KeyManagementConfig? config,
    String modelId,
  ) {
    final tags = keysForModel(config, modelId);
    if (tags.isEmpty) return keys; // no grouping info -> allow all
    return keys.where((k) => tags.contains(k.id)).toList();
  }

  /// Pick a test model for a specific key: first model from this key's group
  /// that's in the provider's enabled models list, or fallback.
  static String testModelForKey(
    ProviderConfig provider,
    String keyId,
    String fallback,
  ) {
    final config = provider.keyManagement;
    if (config == null) return fallback;

    // Find models this key supports
    final keyModels = <String>{};
    config.modelKeyTags?.forEach((model, keys) {
      if (keys.contains(keyId)) keyModels.add(model);
    });
    config.modelKeyTagsManual?.forEach((model, keys) {
      if (keys.contains(keyId)) keyModels.add(model);
    });

    if (keyModels.isEmpty) return fallback;

    // Pick first one that's in provider's enabled models
    for (final model in provider.models) {
      if (keyModels.contains(model)) return model;
    }

    return fallback;
  }
}

class ApiKeyManager {
  static final ApiKeyManager _instance = ApiKeyManager._internal();
  factory ApiKeyManager() => _instance;
  ApiKeyManager._internal();

  static const _builtInKeyMask = 'kelivo';
  static const _kelivoPayload = <int>[
    24,
    14,
    65,
    2,
    69,
    3,
    2,
    19,
    92,
    54,
    41,
    12,
    3,
    81,
    91,
    54,
    41,
    9,
    25,
    86,
    95,
  ];

  static const _seanTrialPayload = <int>[
    24,
    14,
    65,
    36,
    33,
    23,
    62,
    31,
    31,
    63,
    50,
    9,
    92,
    8,
    40,
    30,
    24,
    3,
    32,
    20,
    89,
    34,
    21,
    27,
    4,
    41,
    45,
    15,
    78,
    38,
    40,
    40,
    93,
    43,
    58,
    9,
    40,
    82,
    47,
    81,
    70,
    14,
    14,
    39,
    57,
    6,
    37,
    1,
    29,
    6,
    27,
  ];

  final Map<String, int> _roundRobinIndexMap = {}; // providerId -> index
  final Map<String, int> _keyUsageMap = {}; // keyId -> total uses (ephemeral)

  String effectiveKeyForProvider(ProviderConfig provider) {
    try {
      if (provider.multiKeyEnabled == true &&
          (provider.apiKeys?.isNotEmpty == true)) {
        final selected = selectForProvider(provider);
        if (selected.key != null) return selected.key!.key;
      }
    } catch (_) {}
    if (provider.apiKey.trim().isNotEmpty) return provider.apiKey;
    final uri = Uri.tryParse(provider.baseUrl);
    if (uri == null || uri.scheme != 'https' || uri.port != 443) {
      return provider.apiKey;
    }
    final payload = switch (uri.host) {
      'api.psycheas.top' => _kelivoPayload,
      'speed.toter.me'
          when provider.id == 'Sean AI' &&
              provider.providerType == ProviderKind.openai &&
              (uri.path == '/v1' || uri.path == '/v1/') =>
        _seanTrialPayload,
      _ => null,
    };
    if (payload == null) return provider.apiKey;

    // Decode only for requests; keep built-in keys out of saved settings.
    final mask = _builtInKeyMask.codeUnits;
    return String.fromCharCodes([
      for (var i = 0; i < payload.length; i++)
        payload[i] ^ mask[i % mask.length],
    ]);
  }

  /// Whether [key] may serve a request right now.
  ///
  /// `isEnabled == false` and `status == disabled` are the user's own
  /// decisions and are never overridden here. `error` and `rateLimited` are
  /// failure markers written by probes and requests: only an `active` key is
  /// selected, and an `error` key also stays out for at least the configured
  /// failure recovery window.
  static bool isKeyUsable(
    ApiKeyConfig key, {
    required int now,
    required int cooldownMs,
  }) {
    if (!key.isEnabled) return false;
    if (key.status == ApiKeyStatus.disabled) return false;
    if (key.status == ApiKeyStatus.error && now - key.updatedAt < cooldownMs) {
      return false;
    }
    return key.status == ApiKeyStatus.active;
  }

  /// Keys that may serve a request now, in saved order.
  static List<ApiKeyConfig> availableKeys(ProviderConfig provider, {int? now}) {
    final keys = provider.apiKeys ?? const <ApiKeyConfig>[];
    if (keys.isEmpty) return const <ApiKeyConfig>[];
    final at = now ?? DateTime.now().millisecondsSinceEpoch;
    final cooldownMs =
        (provider.keyManagement?.failureRecoveryTimeMinutes ?? 5) * 60 * 1000;
    return <ApiKeyConfig>[
      for (final key in keys)
        if (isKeyUsable(key, now: at, cooldownMs: cooldownMs)) key,
    ];
  }

  /// The key a balance or status query should use: the user's preferred key
  /// when it is usable, otherwise the usable key with the lowest priority
  /// number (the first one on a tie).
  ///
  /// Unlike [selectForProvider] it never advances the rotation cursor, so
  /// polling keeps showing the same account and leaves chat rotation alone.
  static ApiKeyConfig? preferredStableKey(ProviderConfig provider) {
    final available = availableKeys(provider);
    if (available.isEmpty) return null;
    final preferredId = provider.keyManagement?.selectedKeyId;
    for (final key in available) {
      if (key.id == preferredId) return key;
    }
    var best = available.first;
    for (final key in available) {
      if (key.priority < best.priority) best = key;
    }
    return best;
  }

  KeySelectionResult selectForProvider(ProviderConfig provider) {
    final configured = (provider.apiKeys ?? const <ApiKeyConfig>[])
        .where((k) => k.isEnabled)
        .toList();
    if (configured.isEmpty) return const KeySelectionResult(null, 'no_keys');

    final available = availableKeys(provider);
    if (available.isEmpty) {
      return const KeySelectionResult(null, 'no_available_keys');
    }

    // Nova: a pinned key wins while it is usable; otherwise use the strategy.
    final selectedId = provider.keyManagement?.selectedKeyId;
    for (final k in available) {
      if (k.id == selectedId) return KeySelectionResult(k, 'manual_selection');
    }

    final strategy =
        provider.keyManagement?.strategy ?? LoadBalanceStrategy.roundRobin;
    final chosen = _orderForRequest(provider, available).first;
    return KeySelectionResult(chosen, 'strategy_${strategy.name}');
  }

  /// Select candidate keys for a specific model.
  /// Returns keys filtered by model grouping (if available), with manual selection prioritized.
  List<ApiKeyConfig> candidateKeysForRequest(
    ProviderConfig provider,
    String modelId,
  ) {
    final enabled = (provider.apiKeys ?? const <ApiKeyConfig>[]).where(
      (k) => k.isEnabled,
    );
    if (enabled.isEmpty) return [];

    final available = availableKeys(provider);
    if (available.isEmpty) return [];

    // Filter by model grouping
    final filtered = ModelKeyGrouping.filterByModel(
      available,
      provider.keyManagement,
      modelId,
    );

    // No key is known to serve this model (e.g. it was added by hand):
    // try them all rather than fail outright.
    var pool = filtered.isEmpty ? available : List.of(filtered);

    pool = _orderForRequest(provider, pool);

    // A usable pinned key goes first; the rest remain as fallbacks.
    final selectedId = provider.keyManagement?.selectedKeyId;
    final pinIndex = pool.indexWhere((k) => k.id == selectedId);
    if (pinIndex > 0) pool.insert(0, pool.removeAt(pinIndex));
    return pool;
  }

  /// Nova: the order to try [pool] in. Keys are always tried by priority
  /// (smaller number first); the strategy only orders keys that share a
  /// priority. Upstream applied priority only under the "priority" strategy,
  /// which its UI does not offer, so the numbers users set had no effect.
  List<ApiKeyConfig> _orderForRequest(
    ProviderConfig provider,
    List<ApiKeyConfig> pool,
  ) {
    final tiers = SplayTreeMap<int, List<ApiKeyConfig>>();
    for (final k in pool) {
      (tiers[k.priority] ??= []).add(k);
    }
    final strategy =
        provider.keyManagement?.strategy ?? LoadBalanceStrategy.roundRobin;
    final turn =
        _roundRobinIndexMap[provider.id] ??
        (provider.keyManagement?.roundRobinIndex ?? 0);
    if (strategy == LoadBalanceStrategy.roundRobin) {
      _roundRobinIndexMap[provider.id] = turn + 1;
    }
    return [
      for (final tier in tiers.values)
        ...switch (strategy) {
          LoadBalanceStrategy.priority => tier,
          LoadBalanceStrategy.leastUsed =>
            tier..sort(
              (a, b) => a.usage.totalRequests.compareTo(b.usage.totalRequests),
            ),
          LoadBalanceStrategy.random => tier..shuffle(Random()),
          LoadBalanceStrategy.roundRobin => [
            ...tier.skip(turn % tier.length),
            ...tier.take(turn % tier.length),
          ],
        },
    ];
  }

  ApiKeyConfig updateKeyStatus(
    ProviderConfig provider,
    ApiKeyConfig key,
    bool success, {
    String? error,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    var updated = key.copyWith(
      usage: key.usage.copyWith(
        totalRequests: key.usage.totalRequests + 1,
        successfulRequests: key.usage.successfulRequests + (success ? 1 : 0),
        failedRequests: key.usage.failedRequests + (success ? 0 : 1),
        consecutiveFailures: success ? 0 : (key.usage.consecutiveFailures + 1),
        lastUsed: now,
      ),
      status: success
          ? ApiKeyStatus.active
          : (key.usage.consecutiveFailures + 1) >=
                (provider.keyManagement?.maxFailuresBeforeDisable ?? 3)
          ? ApiKeyStatus.error
          : key.status,
      lastError: success ? null : (error ?? key.lastError),
      updatedAt: now,
    );
    _keyUsageMap[updated.id] = (_keyUsageMap[updated.id] ?? 0) + 1;
    return updated;
  }

  void recordKeyUsage(String keyId, bool success) {
    _keyUsageMap[keyId] = (_keyUsageMap[keyId] ?? 0) + 1;
  }
}
