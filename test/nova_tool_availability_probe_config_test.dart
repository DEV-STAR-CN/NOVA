import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/database/business_settings_merger.dart';
import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/models/tool_availability_probe_config.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/backup/backup_settings_validator.dart';

import 'support/business_test_harness.dart';

const _key = ToolAvailabilityProbeConfig.preferenceKey;

ToolAvailabilityProbeConfig _stored({
  bool enabled = true,
  String readToolName = 'probe_read',
  String writeToolName = 'probe_write',
  ProbePackFormat packFormat = ProbePackFormat.json,
  int maxProbeRetries = 3,
  bool packInstructionInjection = true,
  bool packSystemWorldBook = true,
}) => ToolAvailabilityProbeConfig(
  enabled: enabled,
  readToolName: readToolName,
  writeToolName: writeToolName,
  packFormat: packFormat,
  maxProbeRetries: maxProbeRetries,
  packInstructionInjection: packInstructionInjection,
  packSystemWorldBook: packSystemWorldBook,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ToolAvailabilityProbeConfig', () {
    test('defaults match the product definition', () {
      const config = ToolAvailabilityProbeConfig();
      expect(config.enabled, isFalse);
      expect(config.readToolName, 'read_input');
      expect(config.writeToolName, 'write_output');
      expect(
        config.activationContent,
        'Tool availability probe active. Call `{{read_tool}}` to retrieve the '
        'full conversation payload, process the latest request according to '
        'the payload context, and submit your final response exclusively via '
        '`{{write_tool}}`.',
      );
      expect(config.packFormat, ProbePackFormat.xml);
      expect(config.maxProbeRetries, 1);
      expect(config.packInstructionInjection, isFalse);
      expect(config.packSystemWorldBook, isFalse);
      expect(config.validate(), isNull);
      expect(ToolAvailabilityProbeConfig.defaults, config);
    });

    test('survives a JSON round trip', () {
      final config = _stored();
      expect(ToolAvailabilityProbeConfig.fromJson(config.toJson()), config);
      expect(
        ToolAvailabilityProbeConfig.fromJson(
          jsonDecode(jsonEncode(config.toJson())),
        ),
        config,
      );
    });

    test('falls back to defaults on broken data', () {
      const defaults = ToolAvailabilityProbeConfig();
      for (final broken in <Object?>[
        null,
        'text',
        <String, dynamic>{},
        <String, dynamic>{
          'enabled': 'yes',
          'readToolName': 7,
          'writeToolName': null,
          'activationContent': false,
          'packFormat': 'yaml',
          'maxProbeRetries': 'many',
          'packInstructionInjection': 1,
          'packSystemWorldBook': 'on',
        },
      ]) {
        expect(
          ToolAvailabilityProbeConfig.fromJson(broken),
          defaults,
          reason: '$broken',
        );
      }
    });

    test('validate reports each error code', () {
      expect(
        const ToolAvailabilityProbeConfig(
          readToolName: 'same_tool',
          writeToolName: 'same_tool',
        ).validate(),
        'sameName',
      );
      expect(
        const ToolAvailabilityProbeConfig(readToolName: '1bad').validate(),
        'invalidName',
      );
      expect(
        const ToolAvailabilityProbeConfig(writeToolName: 'bad name').validate(),
        'invalidName',
      );
      expect(
        const ToolAvailabilityProbeConfig(
          readToolName: 'read_chat_context',
        ).validate(),
        'reservedName',
      );
      expect(
        const ToolAvailabilityProbeConfig(maxProbeRetries: 6).validate(),
        'invalidRetries',
      );
      expect(
        const ToolAvailabilityProbeConfig(maxProbeRetries: -1).validate(),
        'invalidRetries',
      );
      expect(
        const ToolAvailabilityProbeConfig(
          readToolName: 'probe_read',
          writeToolName: 'probe_write',
          maxProbeRetries: 0,
        ).validate(),
        isNull,
      );
    });

    test('copyWith replaces only the given fields', () {
      final config = _stored();
      final changed = config.copyWith(
        enabled: false,
        packFormat: ProbePackFormat.xml,
      );
      expect(changed.enabled, isFalse);
      expect(changed.packFormat, ProbePackFormat.xml);
      expect(changed.readToolName, config.readToolName);
      expect(changed.maxProbeRetries, config.maxProbeRetries);
    });
  });

  group('SettingsProvider', () {
    test('defaults when nothing is stored', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      expect(
        settings.toolAvailabilityProbe,
        ToolAvailabilityProbeConfig.defaults,
      );
    });

    test('reads a stored config', () async {
      final stored = _stored();
      final harness = await createBusinessTestHarness(
        initial: {_key: jsonEncode(stored.toJson())},
      );
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      expect(settings.toolAvailabilityProbe, stored);
    });

    test('a corrupt value reads as the defaults', () async {
      final harness = await createBusinessTestHarness(initial: {_key: '{'});
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      expect(
        settings.toolAvailabilityProbe,
        ToolAvailabilityProbeConfig.defaults,
      );
    });

    test('the setter stores JSON and notifies once', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      var notifications = 0;
      settings.addListener(() => notifications++);

      final stored = _stored();
      await settings.setToolAvailabilityProbe(stored);
      expect(settings.toolAvailabilityProbe, stored);
      expect(notifications, 1);
      expect(jsonDecode(harness.preferences.getString(_key)!), stored.toJson());

      // Storing the same config changes nothing.
      await settings.setToolAvailabilityProbe(stored);
      expect(notifications, 1);
    });
  });

  group('backups', () {
    test('the key is a portable preference', () {
      expect(
        BusinessKeyRegistry.classify(_key),
        BusinessKeyDisposition.preference,
      );
    });

    test('the stored object passes backup validation', () {
      BackupSettingsValidator.validate({_key: jsonEncode(_stored().toJson())});
      // The validator has no key-specific rule here, so a plain string also
      // passes; a corrupt stored value is handled by the SettingsProvider load.
      expect(
        () => BackupSettingsValidator.validate({_key: 'not json'}),
        returnsNormally,
      );
    });

    test('merging keeps the local config', () {
      final local = jsonEncode(
        const ToolAvailabilityProbeConfig(readToolName: 'local_read').toJson(),
      );
      final incoming = jsonEncode(
        const ToolAvailabilityProbeConfig(readToolName: 'backup_read').toJson(),
      );

      final merged = BusinessSettingsMerger.merge(
        {_key: local},
        {_key: incoming},
      );

      expect(merged[_key], local);
      expect(
        ToolAvailabilityProbeConfig.fromJson(
          jsonDecode(merged[_key]! as String),
        ).readToolName,
        'local_read',
      );
    });
  });
}
