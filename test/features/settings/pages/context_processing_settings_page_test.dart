import '../../../support/business_test_harness.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/desktop/desktop_settings_page.dart';
import 'package:Kelivo/desktop/widgets/desktop_labeled_control.dart';
import 'package:Kelivo/features/settings/pages/display_settings_page.dart';
import 'package:Kelivo/features/settings/search/settings_search_index.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/l10n/app_localizations_en.dart';
import 'package:Kelivo/shared/widgets/ios_switch.dart';
import 'package:Kelivo/shared/widgets/tip_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Info icon that carries [message] in place of a flat subtitle.
Finder _tipIcon(String message) => find.byWidgetPredicate(
  (widget) => widget is TipIcon && widget.message == message,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
  });

  testWidgets('context rows appear only while saving is enabled', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    addTearDown(settings.dispose);
    await settings.loaded;

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ContextProcessingSettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    expect(find.text('Context handling'), findsOneWidget);
    expect(find.text('Save context'), findsOneWidget);
    expect(find.text('Turns to keep'), findsNothing);
    expect(find.text('Max items shown'), findsNothing);

    // The description rides on the info icon instead of a flat subtitle.
    expect(find.text(l10n.contextSavingEnableDesc), findsNothing);
    expect(_tipIcon(l10n.contextSavingEnableDesc), findsOneWidget);
    expect(find.byIcon(Lucide.BadgeInfo), findsOneWidget);

    await tester.tap(find.text('Save context'));
    await tester.pumpAndSettle();
    expect(settings.contextSavingEnabled, isTrue);
    expect(find.text('Turns to keep'), findsOneWidget);
    expect(find.text('Max items shown'), findsOneWidget);

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.first, '3');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.contextSavingKeepTurns, 3);

    // Out-of-range input is clamped instead of stored.
    await tester.enterText(fields.last, '250');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.contextRecallMaxItems, 200);

    await tester.tap(find.text('Save context'));
    await tester.pumpAndSettle();
    expect(settings.contextSavingEnabled, isFalse);
    expect(find.text('Turns to keep'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop card edits the same context values', (tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    addTearDown(settings.dispose);
    await settings.loaded;

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: DesktopSettingsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollable = find
        .descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Save context'),
      320,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Turns to keep'), findsNothing);

    // The desktop card reuses the same info-icon treatment.
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    expect(find.text(l10n.contextSavingEnableDesc), findsNothing);
    expect(_tipIcon(l10n.contextSavingEnableDesc), findsOneWidget);

    final card = find
        .ancestor(of: find.text('Save context'), matching: find.byType(Row))
        .first;
    await tester.tap(
      find.descendant(of: card, matching: find.byType(IosSwitch)).first,
    );
    await tester.pumpAndSettle();
    expect(settings.contextSavingEnabled, isTrue);

    await tester.scrollUntilVisible(
      find.text('Turns to keep'),
      320,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    final turnsField = find.descendant(
      of: find
          .ancestor(
            of: find.text('Turns to keep'),
            matching: find.byType(DesktopLabeledControl),
          )
          .first,
      matching: find.byType(TextField),
    );
    await tester.enterText(turnsField, '4');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.contextSavingKeepTurns, 4);

    await tester.scrollUntilVisible(
      find.text('Max items shown'),
      320,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    final itemsField = find.descendant(
      of: find
          .ancestor(
            of: find.text('Max items shown'),
            matching: find.byType(DesktopLabeledControl),
          )
          .first,
      matching: find.byType(TextField),
    );
    await tester.enterText(itemsField, '12');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.contextRecallMaxItems, 12);
    expect(tester.takeException(), isNull);
  });

  test('settings search finds the context handling page', () {
    final index = SettingsSearchIndex(
      AppLocalizationsEn(),
      platform: TargetPlatform.iOS,
    );
    expect(
      index
          .search('context saving')
          .map((entry) => entry.destination),
      contains(SettingsSearchDestination.contextProcessing),
    );
    expect(
      index.search('召回').map((entry) => entry.id),
      contains('contextProcessing'),
    );
  });
}
