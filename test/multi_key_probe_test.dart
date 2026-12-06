import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/api_keys.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/multi_key_probe.dart';

import 'support/business_test_harness.dart';

const _providerKey = 'relay';

ApiKeyConfig _key(
  String id, {
  bool isEnabled = true,
  ApiKeyStatus status = ApiKeyStatus.active,
  int updatedAt = 1,
  int priority = 5,
}) => ApiKeyConfig(
  id: id,
  key: 'sk-$id',
  isEnabled: isEnabled,
  priority: priority,
  status: status,
  createdAt: 1,
  updatedAt: updatedAt,
);

KeyProbeOutcome _outcome(String id, {bool ok = true}) => KeyProbeOutcome(
  id: id,
  keyAtStart: 'sk-$id',
  ok: ok,
  error: ok ? null : 'Test failed',
);

ProviderConfig _provider(List<ApiKeyConfig> keys, {bool autoDetect = false}) =>
    ProviderConfig.defaultsFor(_providerKey, displayName: 'Relay').copyWith(
      multiKeyEnabled: true,
      apiKeys: keys,
      models: const ['test-model'],
      keyManagement: KeyManagementConfig(
        autoDetectEnabled: autoDetect ? true : null,
      ),
    );

Future<SettingsProvider> _settingsWith(
  List<ApiKeyConfig> keys, {
  bool autoDetect = false,
}) async {
  final harness = await createBusinessTestHarness();
  final settings = SettingsProvider(harness.preferences);
  await settings.loaded;
  await settings.setProviderConfig(
    _providerKey,
    _provider(keys, autoDetect: autoDetect),
  );
  return settings;
}

List<String> _ids(List<ApiKeyConfig> keys) =>
    keys.map((k) => k.id).toList(growable: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(MultiKeyProbeGeneration.reset);

  group('mergeProbeOutcomes', () {
    test('keeps saved order and only touches the probed key', () {
      final latest = [_key('a'), _key('b'), _key('c')];

      final merged = mergeProbeOutcomes(latest, [
        _outcome('b', ok: false),
      ], updatedAt: 1000);

      expect(_ids(merged), ['a', 'b', 'c']);
      expect(merged[0].status, ApiKeyStatus.active);
      expect(merged[0].usage.totalRequests, 0);
      expect(merged[1].status, ApiKeyStatus.error);
      expect(merged[1].usage.totalRequests, 1);
      expect(merged[1].usage.failedRequests, 1);
      expect(merged[1].usage.consecutiveFailures, 1);
      expect(merged[1].lastError, 'Test failed');
      expect(merged[1].updatedAt, 1000);
      expect(merged[2].status, ApiKeyStatus.active);
    });

    test('a key added while probing stays, a deleted one never returns', () {
      final latest = [_key('a'), _key('added')];

      final merged = mergeProbeOutcomes(latest, [
        _outcome('a'),
        _outcome('deleted'),
      ], updatedAt: 10);

      expect(_ids(merged), ['a', 'added']);
    });

    test('a key whose credential changed is left alone', () {
      final edited = _key('a').withLabel(
        name: null,
        multiplier: null,
        key: 'sk-a-replaced',
        priority: 5,
        requestFormat: null,
      );

      final merged = mergeProbeOutcomes(
        [edited],
        [_outcome('a', ok: false)],
        updatedAt: 10,
      );

      expect(merged.single.status, ApiKeyStatus.active);
      expect(merged.single.usage.totalRequests, 0);
      expect(merged.single.key, 'sk-a-replaced');
    });

    test('a key the user switched off or disabled is never re-enabled', () {
      final off = _key('off', isEnabled: false);
      final disabled = _key('disabled', status: ApiKeyStatus.disabled);

      final merged = mergeProbeOutcomes(
        [off, disabled],
        [_outcome('off'), _outcome('disabled')],
        updatedAt: 10,
      );

      expect(merged[0].isEnabled, isFalse);
      expect(merged[0].status, ApiKeyStatus.active);
      expect(merged[0].usage.totalRequests, 0);
      expect(merged[1].status, ApiKeyStatus.disabled);
      expect(merged[1].usage.totalRequests, 0);
    });

    test('a success clears the previous error and its counter', () {
      final failed = _key(
        'a',
      ).withProbeResult(ok: false, error: 'HTTP 401', updatedAt: 5);
      expect(failed.lastError, 'HTTP 401');
      expect(failed.usage.consecutiveFailures, 1);

      final recovered = failed.withProbeResult(
        ok: true,
        error: null,
        updatedAt: 6,
      );

      expect(recovered.lastError, isNull);
      expect(recovered.status, ApiKeyStatus.active);
      expect(recovered.usage.consecutiveFailures, 0);
      expect(recovered.usage.totalRequests, 2);
      expect(recovered.usage.failedRequests, 1);
      expect(recovered.usage.successfulRequests, 1);
    });
  });

  group('probe batches', () {
    test(
      'two independent probes both land when the later one finishes first',
      () async {
        final settings = await _settingsWith([_key('a'), _key('b')]);
        final batchA = MultiKeyProbeGeneration.begin(_providerKey, ['a']);
        final batchB = MultiKeyProbeGeneration.begin(_providerKey, ['b']);

        // B finishes first, then the older A.
        await applyKeyProbeOutcomes(
          settings,
          batchB,
          outcomes: [_outcome('b')],
        );
        await applyKeyProbeOutcomes(
          settings,
          batchA,
          outcomes: [_outcome('a', ok: false)],
        );

        final saved = settings.getProviderConfig(_providerKey).apiKeys!;
        expect(_ids(saved), ['a', 'b']);
        expect(saved[0].status, ApiKeyStatus.error);
        expect(saved[0].usage.totalRequests, 1);
        expect(saved[1].status, ApiKeyStatus.active);
        expect(saved[1].usage.totalRequests, 1);
        expect(saved[1].usage.successfulRequests, 1);
      },
    );

    test('a newer probe on the same key wins', () async {
      final settings = await _settingsWith([_key('a')]);
      final first = MultiKeyProbeGeneration.begin(_providerKey, ['a']);
      final second = MultiKeyProbeGeneration.begin(_providerKey, ['a']);

      await applyKeyProbeOutcomes(settings, second, outcomes: [_outcome('a')]);
      await applyKeyProbeOutcomes(
        settings,
        first,
        outcomes: [_outcome('a', ok: false)],
      );

      final saved = settings.getProviderConfig(_providerKey).apiKeys!.single;
      expect(saved.status, ApiKeyStatus.active);
      expect(saved.usage.totalRequests, 1);
    });

    test('a manual probe lands with auto probing off', () async {
      final settings = await _settingsWith([_key('a')]);
      final batch = MultiKeyProbeGeneration.begin(_providerKey, [
        'a',
      ], auto: false);

      await applyKeyProbeOutcomes(
        settings,
        batch,
        outcomes: [_outcome('a', ok: false)],
      );

      expect(
        settings.getProviderConfig(_providerKey).apiKeys!.single.status,
        ApiKeyStatus.error,
      );
    });

    test('an auto probe is dropped once the switch is off', () async {
      final settings = await _settingsWith([_key('a')]);
      final batch = MultiKeyProbeGeneration.begin(
        _providerKey,
        ['a'],
        auto: true,
        autoEpoch: MultiKeyAutoDetectEpoch.observe(_providerKey, false),
      );

      await applyKeyProbeOutcomes(
        settings,
        batch,
        outcomes: [_outcome('a', ok: false)],
      );

      expect(
        settings.getProviderConfig(_providerKey).apiKeys!.single.status,
        ApiKeyStatus.active,
      );
    });

    test('off then on again rejects the earlier auto probe', () async {
      final settings = await _settingsWith([_key('a')], autoDetect: true);
      final batch = MultiKeyProbeGeneration.begin(
        _providerKey,
        ['a'],
        auto: true,
        autoEpoch: MultiKeyAutoDetectEpoch.observe(_providerKey, true),
      );
      // The user flips the provider switch off and back on while it runs.
      final on = settings.getProviderConfig(_providerKey);
      await settings.setProviderConfig(
        _providerKey,
        on.copyWith(keyManagement: on.keyManagement!.withAutoDetect(false)),
      );
      MultiKeyAutoDetectEpoch.observe(_providerKey, false);
      final off = settings.getProviderConfig(_providerKey);
      await settings.setProviderConfig(
        _providerKey,
        off.copyWith(keyManagement: off.keyManagement!.withAutoDetect(true)),
      );
      MultiKeyAutoDetectEpoch.observe(_providerKey, true);

      await applyKeyProbeOutcomes(
        settings,
        batch,
        outcomes: [_outcome('a', ok: false)],
      );

      expect(
        settings.getProviderConfig(_providerKey).apiKeys!.single.status,
        ApiKeyStatus.active,
      );
    });

    test('the epoch of one provider never invalidates another', () async {
      final settings = await _settingsWith([_key('a')], autoDetect: true);
      final batch = MultiKeyProbeGeneration.begin(
        _providerKey,
        ['a'],
        auto: true,
        autoEpoch: MultiKeyAutoDetectEpoch.observe(_providerKey, true),
      );
      // Another provider's switch changes.
      MultiKeyAutoDetectEpoch.observe('other_provider', true);
      MultiKeyAutoDetectEpoch.observe('other_provider', false);

      await applyKeyProbeOutcomes(
        settings,
        batch,
        outcomes: [_outcome('a', ok: false)],
      );

      expect(
        settings.getProviderConfig(_providerKey).apiKeys!.single.status,
        ApiKeyStatus.error,
      );
    });

    test('results of a probe are persisted with the keys', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setProviderConfig(
        _providerKey,
        _provider([_key('a'), _key('b'), _key('c')]),
      );
      final batch = MultiKeyProbeGeneration.begin(_providerKey, ['b']);

      await applyKeyProbeOutcomes(
        settings,
        batch,
        outcomes: [_outcome('b', ok: false)],
      );

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;
      final saved = reloaded.getProviderConfig(_providerKey).apiKeys!;

      expect(_ids(saved), ['a', 'b', 'c']);
      expect(saved[1].status, ApiKeyStatus.error);
      expect(saved[1].usage.failedRequests, 1);
      expect(saved[0].status, ApiKeyStatus.active);
      expect(saved[2].usage.totalRequests, 0);
    });
  });

  group('runKeyProbe', () {
    ProviderConfig base() => _provider([_key('a'), _key('b'), _key('c')]);

    test('tests every key and records failures separately', () async {
      final tried = <String>[];

      final outcomes = await runKeyProbe(
        base: base(),
        keys: base().apiKeys!,
        modelId: 'test-model',
        pause: () async {},
        tester: (cfg, model) async {
          tried.add(cfg.apiKey);
          if (cfg.apiKey == 'sk-b') throw Exception('HTTP 401');
        },
      );

      expect(tried, ['sk-a', 'sk-b', 'sk-c']);
      expect(outcomes.map((o) => o.ok).toList(), [true, false, true]);
    });

    test('stops starting requests once it is told to', () async {
      var stop = false;
      final tried = <String>[];

      final outcomes = await runKeyProbe(
        base: base(),
        keys: base().apiKeys!,
        modelId: 'test-model',
        pause: () async {},
        shouldContinue: () => !stop,
        tester: (cfg, model) async {
          tried.add(cfg.apiKey);
          stop = true;
        },
      );

      expect(tried, ['sk-a']);
      expect(outcomes.length, 1);
    });

    test('records the credential it probed', () async {
      final outcomes = await runKeyProbe(
        base: _provider([_key('a')]),
        keys: [_key('a')],
        modelId: 'test-model',
        pause: () async {},
        tester: (cfg, model) async {},
      );

      expect(outcomes.single.keyAtStart, 'sk-a');
      expect(outcomes.single.id, 'a');
    });

    test('skips a key that was deleted while the probe waited', () async {
      final tried = <String>[];

      final outcomes = await runKeyProbe(
        base: base(),
        keys: base().apiKeys!,
        modelId: 'test-model',
        pause: () async {},
        resolve: (target) => target.id == 'b' ? null : target,
        tester: (cfg, model) async => tried.add(cfg.apiKey),
      );

      expect(tried, ['sk-a', 'sk-c']);
      expect(outcomes.map((o) => o.id).toList(), ['a', 'c']);
    });

    test('skips a key the user switched off while the probe waited', () async {
      final tried = <String>[];
      final off = _key('b', isEnabled: false);

      await runKeyProbe(
        base: base(),
        keys: base().apiKeys!,
        modelId: 'test-model',
        pause: () async {},
        resolve: (target) => target.id == 'b' ? off : target,
        tester: (cfg, model) async => tried.add(cfg.apiKey),
      );

      expect(tried, ['sk-a', 'sk-c']);
    });

    test('tests the saved credential, not the queued one', () async {
      final tried = <String>[];
      final edited = _key('b').withLabel(
        name: null,
        multiplier: null,
        key: 'sk-b-new',
        priority: 5,
        requestFormat: null,
      );

      final outcomes = await runKeyProbe(
        base: base(),
        keys: [_key('b')],
        modelId: 'test-model',
        pause: () async {},
        resolve: (_) => edited,
        tester: (cfg, model) async => tried.add(cfg.apiKey),
      );

      expect(tried, ['sk-b-new']);
      expect(outcomes.single.keyAtStart, 'sk-b-new');
    });
  });

  group('concurrent writes', () {
    test('two interleaved write-backs both persist, in saved order', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setProviderConfig(
        _providerKey,
        _provider([_key('a'), _key('b'), _key('c')]),
      );
      final batchA = MultiKeyProbeGeneration.begin(_providerKey, ['a']);
      final batchB = MultiKeyProbeGeneration.begin(_providerKey, ['b']);

      // Both write-backs in flight at the same time, B first.
      await Future.wait([
        applyKeyProbeOutcomes(settings, batchB, outcomes: [_outcome('b')]),
        applyKeyProbeOutcomes(
          settings,
          batchA,
          outcomes: [_outcome('a', ok: false)],
        ),
      ]);

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;
      final saved = reloaded.getProviderConfig(_providerKey).apiKeys!;

      expect(_ids(saved), ['a', 'b', 'c']);
      expect(saved[0].status, ApiKeyStatus.error);
      expect(saved[0].usage.failedRequests, 1);
      expect(saved[1].status, ApiKeyStatus.active);
      expect(saved[1].usage.successfulRequests, 1);
      expect(saved[2].usage.totalRequests, 0);
    });

    test('the newest list wins and is what gets persisted', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;

      // Two writes issued without an await in between, as the UI does.
      final first = settings.setProviderConfig(
        _providerKey,
        _provider([_key('a')]),
      );
      final second = settings.setProviderConfig(
        _providerKey,
        _provider([_key('a'), _key('b')]),
      );
      await Future.wait([first, second]);

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;

      expect(_ids(reloaded.getProviderConfig(_providerKey).apiKeys!), [
        'a',
        'b',
      ]);
    });
  });
}
