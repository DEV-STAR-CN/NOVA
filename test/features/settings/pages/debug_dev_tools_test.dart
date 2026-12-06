import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/custom_test_tool.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/dev_search_config.dart';
import 'package:Kelivo/desktop/setting/search_services_pane.dart';
import 'package:Kelivo/features/search/pages/search_services_page.dart';
import 'package:Kelivo/features/settings/pages/custom_test_tool_editor_page.dart';
import 'package:Kelivo/features/settings/pages/debug_page.dart';
import 'package:Kelivo/features/settings/utils/dev_tool_conflicts.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import '../../../support/business_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(700, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: home,
      ),
    );
    await tester.pump();
  }

  Future<SettingsProvider> pumpDebugPage(WidgetTester tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    addTearDown(settings.dispose);
    await settings.loaded;
    await pump(
      tester,
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: const DebugPage(),
      ),
    );
    return settings;
  }

  Finder fieldOf(Key key) =>
      find.descendant(of: find.byKey(key), matching: find.byType(TextField));

  testWidgets('DEV search starts off and shows only its switch', (
    tester,
  ) async {
    await pumpDebugPage(tester);

    expect(find.byKey(debugDevSearchSwitchKey), findsOneWidget);
    expect(find.text(l10n.devToolsDevSearchRisk), findsOneWidget);
    expect(find.byKey(debugDevSearchModelRowKey), findsNothing);
    expect(find.byKey(debugDevSearchNetworkSwitchKey), findsNothing);
    expect(find.byKey(debugDevSearchSystemTemplateFieldKey), findsNothing);
  });

  testWidgets('enabling DEV search reveals the model and network controls', (
    tester,
  ) async {
    final settings = await pumpDebugPage(tester);

    await tester.tap(find.byKey(debugDevSearchSwitchKey));
    await tester.pumpAndSettle();

    expect(settings.devSearch.enabled, isTrue);
    expect(find.byKey(debugDevSearchModelRowKey), findsOneWidget);
    // Network access is opt-in: the engine row stays hidden until it is on.
    expect(find.byKey(debugDevSearchEngineRowKey), findsNothing);
    expect(find.byKey(debugDevSearchNetworkSwitchKey), findsOneWidget);

    await tester.tap(find.byKey(debugDevSearchNetworkSwitchKey));
    await tester.pumpAndSettle();

    expect(settings.devSearch.networkSearchEnabled, isTrue);
    expect(find.byKey(debugDevSearchEngineRowKey), findsOneWidget);
  });

  testWidgets('the answer format is chosen independently of the network flag', (
    tester,
  ) async {
    final settings = await pumpDebugPage(tester);
    await settings.setDevSearch(
      settings.devSearch.copyWith(
        enabled: true,
        modelProviderKey: 'providers-a',
        modelId: 'model-a',
      ),
    );
    await tester.pumpAndSettle();

    // Network stays off while both format options are offered.
    expect(settings.devSearch.networkSearchEnabled, isFalse);
    expect(find.byKey(debugDevSearchFormatTabsKey), findsOneWidget);
    expect(settings.devSearch.format, DevSearchFormat.json);

    await tester.tap(find.text(l10n.devToolsFormatText));
    await tester.pumpAndSettle();

    expect(settings.devSearch.format, DevSearchFormat.text);
    expect(settings.devSearch.networkSearchEnabled, isFalse);

    // Turning the network on keeps the chosen format.
    await tester.tap(find.byKey(debugDevSearchNetworkSwitchKey));
    await tester.pumpAndSettle();
    expect(settings.devSearch.networkSearchEnabled, isTrue);
    expect(settings.devSearch.format, DevSearchFormat.text);
  });

  testWidgets('template edits are written to the settings provider', (
    tester,
  ) async {
    final settings = await pumpDebugPage(tester);
    await settings.setDevSearch(settings.devSearch.copyWith(enabled: true));
    await tester.pumpAndSettle();

    await tester.enterText(
      fieldOf(debugDevSearchUserTemplateFieldKey),
      'Edited {{query}}',
    );
    await tester.pump();

    expect(settings.devSearch.userTemplate, 'Edited {{query}}');
  });

  testWidgets('DEV search and custom tools load from their preferences', (
    tester,
  ) async {
    final harness = await createBusinessTestHarness(
      initial: <String, Object?>{
        DevSearchConfig.preferenceKey: jsonEncode(
          const DevSearchConfig(
            enabled: true,
            modelProviderKey: 'providers-a',
            modelId: 'model-a',
            preferredEngineId: 'svc-1',
          ).toJson(),
        ),
        CustomTestTool.preferenceKey: jsonEncode([
          const CustomTestTool(
            id: 'tool-1',
            name: 'custom_probe',
            enabled: true,
          ).toJson(),
        ]),
      },
    );
    final settings = SettingsProvider(harness.preferences);
    addTearDown(settings.dispose);
    await settings.loaded;

    expect(settings.devSearch.enabled, isTrue);
    expect(settings.devSearch.modelId, 'model-a');
    expect(settings.devSearch.preferredEngineId, 'svc-1');
    expect(settings.customTestTools, hasLength(1));
    expect(settings.customTestTools.single.id, 'tool-1');
    expect(settings.customTestTools.single.name, 'custom_probe');
  });

  testWidgets('the editor rejects a name owned by the native search tool', (
    tester,
  ) async {
    await pump(
      tester,
      const CustomTestToolEditorPage(
        initialTool: CustomTestTool(id: 'tool-1', name: 'custom_tool'),
        isNew: true,
      ),
    );

    await tester.enterText(fieldOf(customToolEditorNameFieldKey), 'search_web');
    await tester.tap(find.byKey(customToolEditorSaveButtonKey));
    await tester.pump();

    expect(find.text(l10n.devToolsErrorReservedName), findsOneWidget);
  });

  testWidgets('saving a new tool stores it with a generated stable id', (
    tester,
  ) async {
    final settings = await pumpDebugPage(tester);

    await tester.tap(find.byKey(debugAddCustomToolButtonKey));
    await tester.pumpAndSettle();
    expect(find.byKey(customToolEditorNameFieldKey), findsOneWidget);

    await tester.tap(find.byKey(customToolEditorSaveButtonKey));
    await tester.pumpAndSettle();

    expect(settings.customTestTools, hasLength(1));
    final tool = settings.customTestTools.single;
    expect(tool.id, isNotEmpty);
    expect(tool.name, 'custom_tool');
    // Back on the debug page the stored tool has its own row.
    expect(find.byKey(debugCustomToolRowKey(tool.id)), findsOneWidget);
  });

  group('DEV tools persistence contract', () {
    test('both preference keys route as preferences for import and clone', () {
      expect(
        BusinessKeyRegistry.classify(DevSearchConfig.preferenceKey),
        BusinessKeyDisposition.preference,
      );
      expect(
        BusinessKeyRegistry.classify(CustomTestTool.preferenceKey),
        BusinessKeyDisposition.preference,
      );
    });

    test('a routed snapshot keeps both DEV tool values through export', () {
      final searchJson = jsonEncode(
        const DevSearchConfig(enabled: true, modelId: 'model-a').toJson(),
      );
      final toolsJson = jsonEncode([
        const CustomTestTool(id: 'tool-1', name: 'custom_probe').toJson(),
      ]);
      final snapshot = BusinessSettingsRouter.normalizeAndRoute({
        DevSearchConfig.preferenceKey: searchJson,
        CustomTestTool.preferenceKey: toolsJson,
      });
      final exported = BusinessSettingsRouter.exportSnapshot(snapshot);

      expect(exported[DevSearchConfig.preferenceKey], searchJson);
      expect(exported[CustomTestTool.preferenceKey], toolsJson);
    });

    test('custom tool names report probe and MCP collisions', () {
      final conflicts = devToolNameConflicts(
        tools: const [
          CustomTestTool(id: 'a', name: 'read_input'),
          CustomTestTool(id: 'b', name: 'mcp_lookup'),
          CustomTestTool(id: 'c', name: 'free_name'),
        ],
        builtInNames: const <String>{},
        probeNames: probeToolNames(
          enabled: true,
          readToolName: 'read_input',
          writeToolName: 'write_output',
        ),
        mcpNames: const <String>{'mcp_lookup'},
        searchToolName: 'search_web',
      );

      expect(conflicts, <String>['read_input', 'mcp_lookup']);
    });

    test('the probe names stop counting while the probe is off', () {
      expect(
        probeToolNames(
          enabled: false,
          readToolName: 'read_input',
          writeToolName: 'write_output',
        ),
        isEmpty,
      );
    });
  });

  group('selection and management surfaces', () {
    testWidgets('the mobile management page lists the DEV source while on', (
      tester,
    ) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;
      await pump(
        tester,
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: const SearchServicesPage(),
        ),
      );

      expect(find.byKey(searchServicesDevSearchRowKey), findsNothing);

      await settings.setDevSearch(settings.devSearch.copyWith(enabled: true));
      await tester.pumpAndSettle();
      expect(find.byKey(searchServicesDevSearchRowKey), findsOneWidget);

      await settings.setDevSearch(settings.devSearch.copyWith(enabled: false));
      await tester.pumpAndSettle();
      expect(find.byKey(searchServicesDevSearchRowKey), findsNothing);
    });

    testWidgets('the desktop pane lists the DEV source outside the engines', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;
      await settings.setDevSearch(settings.devSearch.copyWith(enabled: true));
      // Snapshot the engine list: SettingsProvider seeds one default engine.
      final engineIds = settings.searchServices
          .map((service) => service.id)
          .toList();
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: Scaffold(body: DesktopSearchServicesPane()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(desktopSearchServicesDevSearchKey), findsOneWidget);
      // The entry is not engine data: the stored engines are untouched and no
      // engine id is the DEV declaration name.
      expect(
        settings.searchServices.map((service) => service.id).toList(),
        engineIds,
      );
      expect(engineIds, isNot(contains(DevSearchConfig.toolName)));
    });

    testWidgets('turning the master switch off revokes the selection', (
      tester,
    ) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;
      await settings.setDevSearch(
        settings.devSearch.copyWith(
          enabled: true,
          modelProviderKey: 'providers-a',
          modelId: 'model-a',
        ),
      );
      await settings.setDevSearchSelected(true);
      expect(settings.devSearchSelected, isTrue);

      await settings.setDevSearch(settings.devSearch.copyWith(enabled: false));

      expect(settings.devSearchSelected, isFalse);
      expect(settings.devSearchSelectionStored, isFalse);
    });

    testWidgets('an incomplete config cannot be selected', (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      await settings.loaded;
      await settings.setDevSearch(settings.devSearch.copyWith(enabled: true));

      await settings.setDevSearchSelected(true);

      // Missing model: the ordinary engine stays selected.
      expect(settings.devSearchSelected, isFalse);
    });
  });
}
