import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/database/app_database.dart';
import 'package:Kelivo/core/database/extension_entity_store.dart';
import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/workspace_provider.dart';
import 'package:Kelivo/features/assistant/pages/assistant_settings_edit_page.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import '../../../support/business_test_harness.dart';

/// Horizontal inset the nav rows apply inside their card.
const _rowInset = 12.0;

const _assistantId = 'assistant-nav-row-align';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getApplicationCachePath() async => p.join(path, 'cache');

  @override
  Future<String?> getTemporaryPath() async => p.join(path, 'tmp');
}

/// Entry screen that pushes the basic settings tab through its public opener.
Widget _basicTabEntry() {
  return Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () =>
              openAssistantBasicSettings(context, assistantId: _assistantId),
          child: const Text('Open settings'),
        ),
      ),
    ),
  );
}

/// The nav row that owns [label]: its card is the only ancestor `Row` holding a
/// width-capped trailing group.
Finder _navRow(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Row &&
            widget.children.any((child) => child is ConstrainedBox),
      ),
    )
    .first;

Finder _chevronOf(Finder row) =>
    find.descendant(of: row, matching: find.byIcon(Lucide.ChevronRight));

/// Right edge of the row's own container: the horizontal padding that wraps the
/// row `Row`, measured inside the card border. The chevron must end exactly
/// [_rowInset] before it.
double _rowRight(WidgetTester tester, Finder row) => tester
    .getTopRight(find.ancestor(of: row, matching: find.byType(Padding)).first)
    .dx;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final bytes = await File(
      'test/fixtures/fonts/JetBrainsMono-Regular.ttf',
    ).readAsBytes();
    await (FontLoader(
      'WorkspaceTest',
    )..addFont(Future.value(bytes.buffer.asByteData()))).load();
  });

  late Directory tempDir;
  late PathProviderPlatform previousPathProvider;
  late AppDatabase database;
  late WorkspaceProvider workspaces;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('kelivo_nav_row_align_');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
    database = AppDatabase(NativeDatabase.memory());
    await database.customSelect('SELECT 1;').getSingle();
    workspaces = WorkspaceProvider(store: ExtensionEntityStore(database));
    await workspaces.loaded;
  });

  tearDown(() async {
    PathProviderPlatform.instance = previousPathProvider;
    await database.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Future<void> pumpSettings(
    WidgetTester tester,
    Assistant assistant, {
    required SettingsProvider settings,
    required Widget home,
  }) async {
    final harness = await createBusinessTestHarness(
      initial: {
        'assistants_v1': Assistant.encodeList([assistant]),
      },
    );
    final assistants = AssistantProvider(preferences: harness.preferences);
    await tester.runAsync(() => assistants.loaded);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AssistantProvider>.value(value: assistants),
          ChangeNotifierProvider<WorkspaceProvider>.value(value: workspaces),
        ],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'WorkspaceTest'),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
  }

  testWidgets('basic tab rows end the chevron at the card right edge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    final settings = SettingsProvider(createBusinessTestPreferences());
    addTearDown(settings.dispose);
    await settings.loaded;

    await pumpSettings(
      tester,
      Assistant(id: _assistantId, name: 'Nav Row', temperature: 0.6),
      settings: settings,
      home: _basicTabEntry(),
    );
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();

    for (final label in [
      l10n.assistantEditContextMessagesTitle,
      l10n.assistantEditMaxTokensTitle,
      l10n.assistantEditThinkingBudgetTitle,
    ]) {
      final row = _navRow(label);
      expect(row, findsOneWidget, reason: label);
      final chevron = _chevronOf(row);
      expect(chevron, findsOneWidget, reason: label);
      expect(
        tester.getTopRight(chevron).dx,
        closeTo(_rowRight(tester, row) - _rowInset, 0.5),
        reason: label,
      );
    }
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('outline rows end the chevron at the card right edge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    final settings = SettingsProvider(createBusinessTestPreferences());
    addTearDown(settings.dispose);
    await settings.loaded;
    await settings.setMobileAssistantDetailOutlineEnabled(true);

    await pumpSettings(
      tester,
      Assistant(id: _assistantId, name: 'Nav Row'),
      settings: settings,
      home: const AssistantSettingsEditPage(assistantId: _assistantId),
    );
    await tester.pumpAndSettle();

    final label = l10n.assistantEditPageBasicTab;
    final row = _navRow(label);
    expect(row, findsOneWidget);
    final chevron = _chevronOf(row);
    expect(chevron, findsOneWidget);
    expect(
      tester.getTopRight(chevron).dx,
      closeTo(_rowRight(tester, row) - _rowInset, 0.5),
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('long detail labels keep half the row without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    final settings = SettingsProvider(createBusinessTestPreferences());
    addTearDown(settings.dispose);
    await settings.loaded;

    // Longest detail label the page can produce ("Disabled (uses provider
    // default)") beside a six-digit context size and a nine-digit token cap.
    await pumpSettings(
      tester,
      Assistant(
        id: _assistantId,
        name: 'Nav Row',
        maxTokens: 999999999,
        contextMessageSize: 999999,
        limitContextMessages: false,
      ),
      settings: settings,
      home: _basicTabEntry(),
    );
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(l10n.assistantEditParameterDisabled), findsWidgets);

    final label = l10n.assistantEditContextMessagesTitle;
    final row = _navRow(label);
    expect(row, findsOneWidget);
    final trailing = find
        .descendant(of: row, matching: find.byType(ConstrainedBox))
        .first;
    expect(
      tester.getSize(trailing).width,
      lessThanOrEqualTo(tester.getSize(row).width / 2 + 0.5),
    );
    expect(tester.getSize(find.text(label)).width, greaterThan(0));
    expect(
      tester.getTopRight(_chevronOf(row)).dx,
      closeTo(_rowRight(tester, row) - _rowInset, 0.5),
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
