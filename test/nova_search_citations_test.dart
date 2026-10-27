import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/models/tool_schema_override.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/app_exit_flush.dart';
import 'package:Kelivo/core/services/search/search_tool_service.dart';

import 'support/business_test_harness.dart';

const _overridesKey = 'tool_schema_overrides_v1';
const _markerKey = 'nova_search_citations_in_tool_v1';

Map<String, Object?> _saved(Map<String, Object> overrides) => {
  _overridesKey: jsonEncode(overrides),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(AppExitFlush.debugReset);

  test('a customised search_web description gets the rules once', () async {
    final harness = await createBusinessTestHarness(
      initial: _saved({
        'search_web': {
          'description': 'My search  \n',
          'paramDescriptions': {'query': 'Look this up'},
        },
      }),
    );
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;

    final migrated = settings.toolSchemaOverrides['search_web']!;
    expect(
      migrated.description,
      'My search\n\n${SearchToolService.citationRules}',
    );
    expect(migrated.paramDescriptions, {'query': 'Look this up'});
    expect((await SharedPreferences.getInstance()).getBool(_markerKey), isTrue);

    // Saved, and not appended a second time on the next start.
    final reloaded = SettingsProvider(harness.preferences);
    await reloaded.loaded;
    expect(reloaded.toolSchemaOverrides['search_web'], migrated);
  });

  test('rules the user deletes later stay deleted', () async {
    final harness = await createBusinessTestHarness(
      initial: _saved({
        'search_web': {'description': 'My search'},
      }),
    );
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;
    await settings.setToolSchemaOverride(
      'search_web',
      const ToolSchemaOverride(description: 'No citations please'),
    );

    final reloaded = SettingsProvider(harness.preferences);
    await reloaded.loaded;
    expect(
      reloaded.toolSchemaOverrides['search_web']!.description,
      'No citations please',
    );
  });

  test('descriptions with the rules, or other tools, are left alone', () async {
    final withRules =
        'Mine\n\n${SearchToolService.citationsTag}\nmy rules\n</citations>';
    final harness = await createBusinessTestHarness(
      initial: _saved({
        'search_web': {'description': withRules},
        'web_fetch': {'description': 'Fetch it'},
      }),
    );
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;

    expect(settings.toolSchemaOverrides['search_web']!.description, withRules);
    expect(settings.toolSchemaOverrides['web_fetch']!.description, 'Fetch it');
  });

  test('only parameter overrides: nothing to append', () async {
    final harness = await createBusinessTestHarness(
      initial: _saved({
        'search_web': {
          'paramDescriptions': {'query': 'q'},
        },
      }),
    );
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;

    final override = settings.toolSchemaOverrides['search_web']!;
    expect(override.description, isNull);
    expect(override.paramDescriptions, {'query': 'q'});
    expect((await SharedPreferences.getInstance()).getBool(_markerKey), isTrue);
  });

  test('the marker stays on this device', () {
    expect(
      BusinessKeyRegistry.classify(_markerKey),
      BusinessKeyDisposition.localOnly,
    );
  });
}
