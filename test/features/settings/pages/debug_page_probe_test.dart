import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/models/tool_availability_probe_config.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/features/settings/pages/debug_page.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import '../../../support/business_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  /// Pumps the debug page over an isolated in-memory settings provider.
  Future<SettingsProvider> pumpDebugPage(
    WidgetTester tester, {
    ToolAvailabilityProbeConfig? initial,
  }) async {
    tester.view.physicalSize = const Size(600, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = SettingsProvider(createBusinessTestPreferences());
    addTearDown(settings.dispose);
    await settings.loaded;
    if (initial != null) {
      await settings.setToolAvailabilityProbe(initial);
    }

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('en'),
          home: DebugPage(),
        ),
      ),
    );
    await tester.pump();
    return settings;
  }

  testWidgets('a disabled probe shows only the switch row', (tester) async {
    await pumpDebugPage(tester);

    expect(find.byKey(debugProbeSwitchKey), findsOneWidget);
    // The product risk warning stays visible while the probe is off.
    expect(find.text(l10n.debugProbeRisk), findsOneWidget);
    expect(find.byKey(debugProbeReadToolNameFieldKey), findsNothing);
    expect(find.byKey(debugProbeWriteToolNameFieldKey), findsNothing);
    expect(find.byKey(debugProbePackFormatTabsKey), findsNothing);
  });

  testWidgets('enabling the probe reveals the fields with the defaults', (
    tester,
  ) async {
    final settings = await pumpDebugPage(tester);

    await tester.tap(find.byKey(debugProbeSwitchKey));
    await tester.pump();

    expect(settings.toolAvailabilityProbe.enabled, isTrue);
    expect(find.byKey(debugProbeReadToolNameFieldKey), findsOneWidget);
    expect(find.byKey(debugProbeWriteToolNameFieldKey), findsOneWidget);
    expect(find.byKey(debugProbePackFormatTabsKey), findsOneWidget);
    expect(
      find.text(ToolAvailabilityProbeConfig.defaultReadToolName),
      findsOneWidget,
    );
    expect(
      find.text(ToolAvailabilityProbeConfig.defaultWriteToolName),
      findsOneWidget,
    );
  });

  testWidgets(
    'a write tool named like the read tool shows the same-name error',
    (tester) async {
      final settings = await pumpDebugPage(
        tester,
        initial: ToolAvailabilityProbeConfig.defaults.copyWith(enabled: true),
      );

      await tester.enterText(
        find.byKey(debugProbeWriteToolNameFieldKey),
        ToolAvailabilityProbeConfig.defaultReadToolName,
      );
      await tester.pump();

      expect(find.text(l10n.debugProbeErrorSameName), findsOneWidget);
      // The invalid name is still stored; the request layer skips the probe.
      expect(
        settings.toolAvailabilityProbe.writeToolName,
        ToolAvailabilityProbeConfig.defaultReadToolName,
      );
    },
  );

  testWidgets('a built-in tool name shows the reserved-name error', (
    tester,
  ) async {
    await pumpDebugPage(
      tester,
      initial: ToolAvailabilityProbeConfig.defaults.copyWith(enabled: true),
    );

    await tester.enterText(
      find.byKey(debugProbeReadToolNameFieldKey),
      'search_web',
    );
    await tester.pump();

    expect(find.text(l10n.debugProbeErrorReservedName), findsOneWidget);
    expect(find.text(l10n.debugProbeErrorSameName), findsNothing);
  });

  testWidgets('restoring the default template rewrites the activation prompt', (
    tester,
  ) async {
    final settings = await pumpDebugPage(
      tester,
      initial: ToolAvailabilityProbeConfig.defaults.copyWith(
        enabled: true,
        activationContent: 'custom activation prompt',
      ),
    );
    expect(find.text('custom activation prompt'), findsOneWidget);

    await tester.tap(find.text(l10n.debugProbeRestoreDefault));
    await tester.pump();

    expect(
      settings.toolAvailabilityProbe.activationContent,
      ToolAvailabilityProbeConfig.defaultActivationContent,
    );
    expect(
      find.text(ToolAvailabilityProbeConfig.defaultActivationContent),
      findsOneWidget,
    );
  });

  testWidgets('switching the pack format stores JSON', (tester) async {
    final settings = await pumpDebugPage(
      tester,
      initial: ToolAvailabilityProbeConfig.defaults.copyWith(enabled: true),
    );
    expect(settings.toolAvailabilityProbe.packFormat, ProbePackFormat.xml);

    await tester.tap(find.text(l10n.debugProbePackFormatJson));
    await tester.pump();

    expect(settings.toolAvailabilityProbe.packFormat, ProbePackFormat.json);
  });
}
