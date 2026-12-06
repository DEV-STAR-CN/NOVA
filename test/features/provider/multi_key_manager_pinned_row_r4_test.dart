import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/models/api_keys.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/features/provider/pages/multi_key_manager_page.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import '../../support/business_test_harness.dart';

Future<void> _pumpMultiKeyPage(
  WidgetTester tester, {
  required String keyName,
  Size viewport = const Size(400, 900),
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final settings = SettingsProvider(createBusinessTestPreferences());
  await tester.pump(const Duration(milliseconds: 300));
  addTearDown(settings.dispose);

  await settings.setProviderConfig(
    'TestProvider',
    ProviderConfig(
      id: 'TestProvider',
      enabled: true,
      name: 'Test Provider',
      apiKey: 'sk-test-1',
      baseUrl: 'https://example.test',
      providerType: ProviderKind.openai,
      apiKeys: [
        ApiKeyConfig(
          id: 'k1',
          key: 'sk-test-1',
          name: keyName,
          createdAt: 1,
          updatedAt: 1,
        ),
      ],
      keyManagement: const KeyManagementConfig(selectedKeyId: 'k1'),
    ),
  );

  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: settings,
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const MultiKeyManagerPage(
          providerKey: 'TestProvider',
          providerDisplayName: 'Test Provider',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'pinned key row right-aligns key label against the trailing chevron',
    (tester) async {
      await _pumpMultiKeyPage(tester, keyName: 'Anti-Ultra');

      final pinnedTitleFinder = find.text('优先使用的 Key');
      expect(pinnedTitleFinder, findsOneWidget);

      final rowFinder = find.ancestor(
        of: pinnedTitleFinder,
        matching: find.byType(Row),
      ).first;
      final keyTextFinder = find.descendant(
        of: rowFinder,
        matching: find.text('Anti-Ultra'),
      );
      expect(keyTextFinder, findsOneWidget);

      final keyTextWidget = tester.widget<Text>(keyTextFinder);
      expect(keyTextWidget.textAlign, TextAlign.end);
      expect(keyTextWidget.overflow, TextOverflow.ellipsis);

      final chevronFinder = find.descendant(
        of: rowFinder,
        matching: find.byType(Icon),
      );
      expect(chevronFinder, findsOneWidget);

      final rowRect = tester.getRect(rowFinder);
      final keyRect = tester.getRect(keyTextFinder);
      final chevronRect = tester.getRect(chevronFinder);

      // Right edge of the Expanded text should sit 6px left of the chevron,
      // rather than hugging the horizontal midline of the row.
      expect(keyRect.right, closeTo(chevronRect.left - 6, 0.5));
      expect(keyRect.right, greaterThan(rowRect.center.dx + 40));
    },
  );

  testWidgets(
    'pinned key row handles very long key name without overflow',
    (tester) async {
      const longKeyName =
          'VeryLongPinnedKeyNameForOverflowVerification_1234567890_ABCDEFG';
      await _pumpMultiKeyPage(
        tester,
        keyName: longKeyName,
        viewport: const Size(320, 800),
      );

      expect(tester.takeException(), isNull);
      final rowFinder = find.ancestor(
        of: find.text('优先使用的 Key'),
        matching: find.byType(Row),
      ).first;
      final keyTextFinder = find.descendant(
        of: rowFinder,
        matching: find.text(longKeyName),
      );
      expect(keyTextFinder, findsOneWidget);

      final keyTextWidget = tester.widget<Text>(keyTextFinder);
      expect(keyTextWidget.textAlign, TextAlign.end);
      expect(keyTextWidget.overflow, TextOverflow.ellipsis);
    },
  );
}
