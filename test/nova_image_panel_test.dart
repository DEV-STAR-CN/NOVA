import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_params.dart';
import 'package:Kelivo/features/image_gen/widgets/image_params_panel.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import 'support/business_test_harness.dart';

ProviderConfig _relay(String base) => ProviderConfig(
  id: 'Relay',
  enabled: true,
  name: 'Relay',
  apiKey: 'test-key',
  baseUrl: base,
  providerType: ProviderKind.openai,
);

void main() {
  group('panel', () {
    Future<SettingsProvider> open(WidgetTester tester, String model) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.setProviderConfig(
        'Relay',
        _relay('https://relay.test/v1'),
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: ImageParamsPanel(providerKey: 'Relay', modelId: model),
              ),
            ),
          ),
        ),
      );
      return settings;
    }

    Map<String, Object> values(SettingsProvider s, String model) =>
        ImageGenParams.valuesFor(s.getProviderConfig('Relay'), model);

    testWidgets('picking, un-picking and resetting values', (tester) async {
      final settings = await open(tester, 'gpt-image-2');
      expect(find.text('比例'), findsOneWidget);
      expect(find.text('质量'), findsOneWidget);

      await tester.tap(find.text('16:9'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('高'));
      await tester.pumpAndSettle();
      expect(values(settings, 'gpt-image-2'), {
        'aspect_ratio': '16:9',
        'quality': 'high',
      });

      // "Default" under Aspect ratio is the first of the default chips.
      await tester.tap(find.text('默认').first);
      await tester.pumpAndSettle();
      expect(values(settings, 'gpt-image-2'), {'quality': 'high'});

      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(values(settings, 'gpt-image-2'), isEmpty);
      expect(find.text('重置'), findsNothing);
    });

    testWidgets('unknown models only offer custom fields', (tester) async {
      await open(tester, 'nai-diffusion-5');
      expect(find.textContaining('暂时不了解'), findsOneWidget);
      expect(find.text('比例'), findsNothing);
    });

    test('summary shows ratio, resolution, quality and count', () async {
      final l10n = await AppLocalizations.delegate.load(const Locale('zh'));
      expect(
        imageParamsSummary({
          'aspect_ratio': '16:9',
          'resolution': '2K',
          'quality': 'high',
          'n': 3,
          'background': 'opaque',
        }, l10n),
        '16:9 · 2K · 高 · ×3',
      );
      expect(imageParamsSummary(const {}, l10n), isNull);
    });
  });
}
