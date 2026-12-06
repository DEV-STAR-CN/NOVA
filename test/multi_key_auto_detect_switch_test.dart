import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/api_keys.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';

import 'support/business_test_harness.dart';

const _providerA = 'relay_a';
const _providerB = 'relay_b';

ProviderConfig _provider(
  String key, {
  bool? autoDetect,
  List<ApiKeyConfig>? keys,
}) => ProviderConfig.defaultsFor(key, displayName: key).copyWith(
  multiKeyEnabled: true,
  apiKeys: keys ?? [ApiKeyConfig.create('sk_$key')],
  models: const ['test-model'],
  keyManagement: KeyManagementConfig(autoDetectEnabled: autoDetect),
);

bool _autoOn(SettingsProvider settings, String key) =>
    settings.getProviderConfig(key).keyManagement?.autoDetectEnabled == true;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('KeyManagementConfig auto detect', () {
    test('is off unless set', () {
      expect(const KeyManagementConfig().autoDetectEnabled, isNull);
      expect(
        const KeyManagementConfig()
            .copyWith(strategy: LoadBalanceStrategy.random)
            .autoDetectEnabled,
        isNull,
      );
    });

    test('survives a JSON round trip next to the other Nova fields', () {
      const config = KeyManagementConfig(
        selectedKeyId: 'key_a',
        modelKeyTags: {
          'gpt-4o': ['key_a'],
        },
        autoDetectEnabled: true,
      );

      final back = KeyManagementConfig.fromJson(config.toJson());

      expect(back.autoDetectEnabled, isTrue);
      expect(back.selectedKeyId, 'key_a');
      expect(back.modelKeyTags, {
        'gpt-4o': ['key_a'],
      });
    });

    test('a damaged value falls back to "not set" instead of throwing', () {
      final bad = KeyManagementConfig.fromJson({
        'strategy': 'random',
        'autoDetectEnabled': 'yes',
      });
      final alsoBad = KeyManagementConfig.fromJson({'autoDetectEnabled': 1});

      expect(bad.autoDetectEnabled, isNull);
      expect(alsoBad.autoDetectEnabled, isNull);
      expect(bad.strategy, LoadBalanceStrategy.random);
    });

    test('withAutoDetect keeps strategy, pin and tags', () {
      const base = KeyManagementConfig(
        strategy: LoadBalanceStrategy.random,
        selectedKeyId: 'key_b',
        modelKeyTags: {
          'm': ['key_a'],
        },
      );

      final on = base.withAutoDetect(true);
      final off = on.withAutoDetect(false);

      expect(on.autoDetectEnabled, isTrue);
      expect(on.strategy, LoadBalanceStrategy.random);
      expect(on.selectedKeyId, 'key_b');
      expect(on.modelKeyTags, base.modelKeyTags);
      expect(off.autoDetectEnabled, isFalse);
      expect(off.selectedKeyId, 'key_b');
    });
  });

  group('per provider switch', () {
    test('defaults to off for a saved provider', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setProviderConfig(_providerA, _provider(_providerA));

      expect(_autoOn(settings, _providerA), isFalse);
    });

    test('is stored on that provider and survives a reload', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setProviderConfig(
        _providerA,
        _provider(_providerA, autoDetect: true),
      );

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;

      expect(_autoOn(reloaded, _providerA), isTrue);
    });

    test('turning it off again is persisted too', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setProviderConfig(
        _providerA,
        _provider(_providerA, autoDetect: true),
      );
      final latest = settings.getProviderConfig(_providerA);
      await settings.setProviderConfig(
        _providerA,
        latest.copyWith(
          keyManagement: latest.keyManagement!.withAutoDetect(false),
        ),
      );

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;

      expect(_autoOn(reloaded, _providerA), isFalse);
    });

    test('one provider never enables another', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setProviderConfig(
        _providerA,
        _provider(_providerA, autoDetect: true),
      );
      await settings.setProviderConfig(_providerB, _provider(_providerB));

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;

      expect(_autoOn(reloaded, _providerA), isTrue);
      expect(_autoOn(reloaded, _providerB), isFalse);
    });

    test('keys keep their saved order around the switch', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      final keys = [
        ApiKeyConfig.create('sk_one'),
        ApiKeyConfig.create('sk_two'),
        ApiKeyConfig.create('sk_three'),
      ];
      await settings.setProviderConfig(
        _providerA,
        _provider(_providerA, autoDetect: true, keys: keys),
      );

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;
      final saved = reloaded.getProviderConfig(_providerA).apiKeys!;

      expect(saved.map((k) => k.id).toList(), keys.map((k) => k.id).toList());
      expect(saved.map((k) => k.key).toList(), [
        'sk_one',
        'sk_two',
        'sk_three',
      ]);
    });
  });
}
