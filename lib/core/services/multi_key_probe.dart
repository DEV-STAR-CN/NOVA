// Nova: shared key probing for multi-key providers.
//
// Probing is split in two: [runKeyProbe] only tests keys and returns outcomes,
// [applyKeyProbeOutcomes] writes them back. The write-back merges into the
// newest in-memory keys instead of the snapshot the probe started with, so keys
// added, edited or deleted while a probe runs are never overwritten by it.
//
// Batches are tracked per key, not per provider: two probes running at the same
// time only invalidate each other for the keys they share, so adding A and B in
// quick succession keeps both results whichever finishes first.
//
// A request already handed to the network cannot be cancelled; when a probe is
// abandoned (auto probing switched off) it finishes that one request, starts no
// further ones, and its outcome is discarded on write-back.
import '../models/api_keys.dart';
import '../providers/model_provider.dart';
import '../providers/settings_provider.dart';
import 'api/multi_key_dispatch.dart';
import 'api_key_manager.dart';

/// One key's probe result.
class KeyProbeOutcome {
  const KeyProbeOutcome({
    required this.id,
    required this.keyAtStart,
    required this.ok,
    this.error,
  });

  /// Identity of the probed key.
  final String id;

  /// The key text when the probe started. A key whose credential changed
  /// meanwhile is left untouched by the write-back.
  final String keyAtStart;

  final bool ok;
  final String? error;
}

/// A probe run over [keyIds], started at [sequence].
class KeyProbeBatch {
  const KeyProbeBatch({
    required this.providerKey,
    required this.sequence,
    required this.keyIds,
    required this.auto,
    required this.autoEpoch,
  });

  final String providerKey;
  final int sequence;
  final Set<String> keyIds;

  /// Whether the probe was started by auto probing rather than by the user.
  final bool auto;

  /// The auto-probe switch epoch this batch was started in.
  final int autoEpoch;
}

/// Marks which batch most recently started on each key, so a slow run cannot
/// overwrite a newer result for the same key.
class MultiKeyProbeGeneration {
  MultiKeyProbeGeneration._();

  static final Map<String, Map<String, int>> _owners =
      <String, Map<String, int>>{};
  static int _sequence = 0;

  /// Claims [keys] for a new batch and returns it.
  ///
  /// Only the given keys get a new sequence; results other probes still hold
  /// for other keys stay valid.
  static KeyProbeBatch begin(
    String providerKey,
    Iterable<String> keys, {
    bool auto = false,
    int autoEpoch = 0,
  }) {
    final sequence = ++_sequence;
    final owned = _owners.putIfAbsent(providerKey, () => <String, int>{});
    final ids = <String>{};
    for (final id in keys) {
      owned[id] = sequence;
      ids.add(id);
    }
    return KeyProbeBatch(
      providerKey: providerKey,
      sequence: sequence,
      keyIds: ids,
      auto: auto,
      autoEpoch: autoEpoch,
    );
  }

  /// Whether no newer batch started on [keyId] since [batch].
  static bool owns(KeyProbeBatch batch, String keyId) =>
      _owners[batch.providerKey]?[keyId] == batch.sequence;

  /// Clears the bookkeeping; only used to isolate tests.
  static void reset() {
    _owners.clear();
    _sequence = 0;
    MultiKeyAutoDetectEpoch.reset();
  }
}

/// Per-provider epoch of the auto-probe switch.
///
/// Bumped only when that provider's own switch changes, so an automatic batch
/// started before the change is dropped while other providers are untouched.
class MultiKeyAutoDetectEpoch {
  MultiKeyAutoDetectEpoch._();

  static final Map<String, bool> _lastEnabled = <String, bool>{};
  static final Map<String, int> _epochs = <String, int>{};

  /// Records the switch value now in effect for [providerKey] and returns the
  /// epoch to stamp on a batch.
  static int observe(String providerKey, bool enabled) {
    final previous = _lastEnabled[providerKey];
    if (previous != null && previous != enabled) {
      _epochs[providerKey] = (_epochs[providerKey] ?? 0) + 1;
    }
    _lastEnabled[providerKey] = enabled;
    return _epochs[providerKey] ?? 0;
  }

  /// The newest epoch observed for [providerKey].
  static int current(String providerKey) => _epochs[providerKey] ?? 0;

  /// Clears the counters; only used to isolate tests.
  static void reset() {
    _lastEnabled.clear();
    _epochs.clear();
  }
}

/// Sends one connection test with [cfg].
typedef KeyProbeTester =
    Future<void> Function(ProviderConfig cfg, String modelId);

/// Pause between two tests, keep the UI responsive.
typedef KeyProbePause = Future<void> Function();

/// Probes [keys] one by one, with only each key's own credential and protocol.
///
/// [shouldContinue] is asked before every test: returning false ends the run
/// without starting further requests (e.g. auto probing was switched off).
/// [resolve] returns the live record for a queued key, so a key that was
/// deleted, switched off or edited while the probe waited is skipped instead of
/// being tested with credentials that are no longer saved.
/// Nothing is written here.
Future<List<KeyProbeOutcome>> runKeyProbe({
  required ProviderConfig base,
  required List<ApiKeyConfig> keys,
  required String modelId,
  KeyProbeTester? tester,
  KeyProbePause? pause,
  bool Function()? shouldContinue,
  ApiKeyConfig? Function(ApiKeyConfig target)? resolve,
}) async {
  final test = tester ?? _testConnection;
  final wait = pause ?? _defaultPause;
  final outcomes = <KeyProbeOutcome>[];
  for (var index = 0; index < keys.length; index++) {
    if (shouldContinue != null && !shouldContinue()) break;
    var key = keys[index];
    if (resolve != null) {
      final live = resolve(key);
      if (live == null ||
          !live.isEnabled ||
          live.status == ApiKeyStatus.disabled) {
        continue;
      }
      key = live;
    }
    var ok = true;
    String? error;
    try {
      // Use the key's own request format, on a model this key can see.
      await test(
        configForKey(base, key).copyWith(apiKeys: const []),
        ModelKeyGrouping.testModelForKey(base, key.id, modelId),
      );
    } catch (e) {
      ok = false;
      error = 'Test failed';
    }
    outcomes.add(
      KeyProbeOutcome(
        id: key.id,
        keyAtStart: key.key.trim(),
        ok: ok,
        error: error,
      ),
    );
    if (index < keys.length - 1) await wait();
  }
  return outcomes;
}

/// Applies [outcomes] to [latest].
///
/// Order and every field the probe does not own come from [latest]. A key the
/// user turned off or disabled keeps its state, and an outcome for a key whose
/// credential changed since the probe started is ignored.
List<ApiKeyConfig> mergeProbeOutcomes(
  List<ApiKeyConfig> latest,
  List<KeyProbeOutcome> outcomes, {
  required int updatedAt,
}) {
  if (outcomes.isEmpty) return latest;
  final byId = <String, KeyProbeOutcome>{
    for (final outcome in outcomes) outcome.id: outcome,
  };
  final merged = <ApiKeyConfig>[];
  for (final key in latest) {
    final outcome = byId[key.id];
    final applies =
        outcome != null &&
        outcome.keyAtStart == key.key.trim() &&
        key.isEnabled &&
        key.status != ApiKeyStatus.disabled;
    merged.add(
      applies
          ? key.withProbeResult(
              ok: outcome.ok,
              error: outcome.error,
              updatedAt: updatedAt,
            )
          : key,
    );
  }
  return merged;
}

/// Merges probe results into the newest saved keys.
///
/// Results for a key that a newer batch started on meanwhile are dropped; the
/// other keys of this batch still land. An auto-probe batch is also dropped
/// once this provider's switch changed, so flipping it off and on never lets an
/// older automatic run win.
Future<void> applyKeyProbeOutcomes(
  SettingsProvider settings,
  KeyProbeBatch batch, {
  String? displayName,
  required List<KeyProbeOutcome> outcomes,
}) async {
  if (outcomes.isEmpty) return;
  // Read the newest in-memory state before any await so the write-back cannot
  // resurrect a snapshot that is already out of date.
  final latest = settings.getProviderConfig(
    batch.providerKey,
    defaultName: displayName,
  );
  if (batch.auto &&
      (latest.keyManagement?.autoDetectEnabled != true ||
          MultiKeyAutoDetectEpoch.current(batch.providerKey) !=
              batch.autoEpoch)) {
    return;
  }
  final accepted = <KeyProbeOutcome>[
    for (final outcome in outcomes)
      if (MultiKeyProbeGeneration.owns(batch, outcome.id)) outcome,
  ];
  if (accepted.isEmpty) return;
  final merged = mergeProbeOutcomes(
    latest.apiKeys ?? const <ApiKeyConfig>[],
    accepted,
    updatedAt: DateTime.now().millisecondsSinceEpoch,
  );
  await settings.setProviderConfig(
    batch.providerKey,
    latest.copyWith(apiKeys: merged),
  );
}

Future<void> _testConnection(ProviderConfig cfg, String modelId) =>
    ProviderManager.testConnection(cfg, modelId);

Future<void> _defaultPause() =>
    Future<void>.delayed(const Duration(milliseconds: 120));
