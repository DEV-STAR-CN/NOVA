import "support/business_test_harness.dart";
import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/providers/settings_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SettingsProvider background execution', () {
    test('defaults to off for both switches', () async {
      final harness = await createBusinessTestHarness(initial: {});
      final settings = SettingsProvider(harness.preferences);

      await settings.loaded;

      expect(settings.backgroundExecutionEnabled, isFalse);
      expect(settings.defaultBackgroundExecution, isFalse);
    });

    test('loads persisted values', () async {
      final harness = await createBusinessTestHarness(
        initial: {
          'display_background_execution_v1': true,
          'display_default_background_execution_v1': true,
        },
      );
      final settings = SettingsProvider(harness.preferences);

      await settings.loaded;

      expect(settings.backgroundExecutionEnabled, isTrue);
      expect(settings.defaultBackgroundExecution, isTrue);
    });

    test('persists both switches', () async {
      final harness = await createBusinessTestHarness(initial: {});
      final settings = SettingsProvider(harness.preferences);

      await settings.loaded;
      await settings.setBackgroundExecutionEnabled(true);
      await settings.setDefaultBackgroundExecution(true);

      expect(
        harness.preferences.getBool('display_background_execution_v1'),
        isTrue,
      );
      expect(
        harness.preferences.getBool('display_default_background_execution_v1'),
        isTrue,
      );
    });

    test('copyWith clones both switches', () async {
      final harness = await createBusinessTestHarness(initial: {});
      final settings = SettingsProvider(harness.preferences);

      await settings.loaded;
      await settings.setBackgroundExecutionEnabled(true);
      await settings.setDefaultBackgroundExecution(true);

      final copy = settings.copyWith();

      expect(copy.backgroundExecutionEnabled, isTrue);
      expect(copy.defaultBackgroundExecution, isTrue);
    });
  });
}
