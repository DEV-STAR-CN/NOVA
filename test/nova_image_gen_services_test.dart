import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/database/business_settings_merger.dart';
import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/backup/backup_settings_validator.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_service_config.dart';
import 'package:Kelivo/features/image_gen/pages/image_gen_services_page.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/shared/widgets/ios_switch.dart';

import 'support/business_test_harness.dart';

const _key = 'image_gen_services_v1';

ImageGenServiceConfig _service({
  String id = 's1',
  String name = 'OR group',
  String provider = 'OpenRouter01',
  String url = 'https://openrouter.ai/api/v1/images',
  String model = 'openai/gpt-image-2',
}) => ImageGenServiceConfig(
  id: id,
  name: name,
  providerName: provider,
  url: url,
  model: model,
  apiKey: 'test-key',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ImageGenServiceConfig', () {
    test('names the agent can use', () {
      final s = _service();
      expect(s.fullModelName, 'OpenRouter01/openai/gpt-image-2');
      expect(s.listLabel, 'OR group:OpenRouter01/openai/gpt-image-2');
      expect(s.matches('OR group'), isTrue);
      expect(s.matches('  or GROUP '), isTrue);
      expect(s.matches('OpenRouter01/openai/gpt-image-2'), isTrue);
      expect(s.matches('OR group:OpenRouter01/openai/gpt-image-2'), isTrue);
      expect(s.matches('openai/gpt-image-2'), isFalse);
      expect(s.matches(''), isFalse);
    });

    test('the address is split into a base URL and an image path', () {
      ({String base, String imagePath}) split(String url) =>
          _service(url: url).splitUrl;
      expect(split('https://openrouter.ai/api/v1/images'), (
        base: 'https://openrouter.ai/api/v1',
        imagePath: '/images',
      ));
      expect(split('https://relay.test/v1/images/generations/'), (
        base: 'https://relay.test/v1',
        imagePath: '/images/generations',
      ));
      expect(split('https://relay.test/v1'), (
        base: 'https://relay.test/v1',
        imagePath: '/images/generations',
      ));
      expect(
        _service(url: 'https://relay.test/v1/').requestUrl,
        'https://relay.test/v1/images/generations',
      );
      expect(_service().requestUrl, 'https://openrouter.ai/api/v1/images');
    });

    test('stored lists skip bad entries and repeated ids', () {
      final list = ImageGenServiceConfig.listFromJson([
        _service().toJson(),
        {'id': 's1', 'url': 'https://x.test', 'model': 'dup'},
        {'id': 's2', 'url': '', 'model': 'm'},
        {'id': '', 'url': 'https://x.test', 'model': 'm'},
        {'id': 's3', 'url': 'https://x.test', 'model': 'm', 'name': 7},
        'not a map',
      ]);
      expect(list.map((s) => s.id), ['s1', 's3']);
      expect(list.first, _service());
      expect(list.last.name, '');
      expect(list.last.enabled, isTrue);
      expect(ImageGenServiceConfig.listFromJson('oops'), isEmpty);
    });
  });

  group('SettingsProvider', () {
    test('defaults: no services, confirmation on', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      expect(settings.imageGenServices, isEmpty);
      expect(settings.imageGenConfirm, isTrue);
    });

    test('services and the switch are saved and read back', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setImageGenServices([
        _service(),
        _service(id: 's2', name: 'Relay').copyWith(enabled: false),
      ]);
      await settings.setImageGenConfirm(false);

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;
      expect(reloaded.imageGenServices.map((s) => s.id), ['s1', 's2']);
      expect(reloaded.imageGenServices.last.enabled, isFalse);
      expect(reloaded.imageGenConfirm, isFalse);

      await reloaded.setImageGenServices(const []);
      expect(harness.preferences.getString(_key), isNull);
    });

    test('a corrupt stored value reads as no services', () async {
      final harness = await createBusinessTestHarness(initial: {_key: '{'});
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      expect(settings.imageGenServices, isEmpty);
    });
  });

  group('backups', () {
    test('both keys are portable preferences', () {
      for (final key in [_key, 'image_gen_confirm_v1']) {
        expect(
          BusinessKeyRegistry.classify(key),
          BusinessKeyDisposition.preference,
          reason: key,
        );
      }
    });

    test('the list is validated like other service lists', () {
      BackupSettingsValidator.validate({
        _key: jsonEncode([_service().toJson()]),
      });
      expect(
        () => BackupSettingsValidator.validate({_key: '{"not":"a list"}'}),
        throwsA(isA<FormatException>()),
      );
    });

    test('merging keeps local entries and adds new ones by id', () {
      final merged = BusinessSettingsMerger.merge(
        {
          _key: jsonEncode([_service(name: 'Local').toJson()]),
        },
        {
          _key: jsonEncode([
            _service(name: 'Backup').toJson(),
            _service(id: 's2', name: 'New').toJson(),
          ]),
        },
      );
      final list = ImageGenServiceConfig.listFromJson(
        jsonDecode(merged[_key]! as String),
      );
      expect(list.map((s) => s.name), ['Local', 'New']);
    });
  });

  group('page', () {
    // The provider is created and [services] seeded in real time: a provider
    // created inside the widget test's fake time leaves start-up writes that
    // never finish there, and later awaited writes queue behind them.
    Future<SettingsProvider> open(
      WidgetTester tester, {
      List<ImageGenServiceConfig> services = const [],
    }) async {
      final settings = (await tester.runAsync(() async {
        final s = SettingsProvider(createBusinessTestPreferences());
        await s.loaded;
        if (services.isNotEmpty) await s.setImageGenServices(services);
        return s;
      }))!;
      addTearDown(settings.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ImageGenServicesPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return settings;
    }

    Future<void> fill(WidgetTester tester, List<String> values) async {
      final fields = find.byType(TextField);
      for (var i = 0; i < values.length; i++) {
        await tester.enterText(fields.at(i), values[i]);
      }
    }

    testWidgets('add a service; required fields and the address are checked', (
      tester,
    ) async {
      final settings = await open(tester);
      expect(find.text('还没有生图服务'), findsOneWidget);

      await tester.tap(find.byTooltip('添加生图服务'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('必填'), findsNWidgets(4));

      await fill(tester, ['OR group', 'OpenRouter01', 'openrouter.ai', 'm']);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 http 或 https 开头的地址'), findsOneWidget);

      await fill(tester, [
        ' OR group ',
        'OpenRouter01',
        'https://openrouter.ai/api/v1/images',
        'openai/gpt-image-2',
        'test-key',
      ]);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();

      final saved = settings.imageGenServices.single;
      expect(saved.name, 'OR group');
      expect(saved.apiKey, 'test-key');
      expect(saved.enabled, isTrue);
      expect(find.text('OpenRouter01/openai/gpt-image-2'), findsOneWidget);
    });

    testWidgets('a second service may not reuse a name', (tester) async {
      final settings = await open(tester, services: [_service()]);

      await tester.tap(find.byTooltip('添加生图服务'));
      await tester.pumpAndSettle();
      await fill(tester, ['or group', 'P', 'https://relay.test/v1', 'm']);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('已有同名的生图服务'), findsOneWidget);
      expect(settings.imageGenServices, hasLength(1));
    });

    testWidgets('edit, switch off, delete; confirmation switch', (
      tester,
    ) async {
      final settings = await open(tester, services: [_service()]);

      await tester.tap(find.text('OR group'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).at(3),
        'openai/gpt-image-2.5',
      );
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(settings.imageGenServices.single.model, 'openai/gpt-image-2.5');
      expect(settings.imageGenServices.single.id, 's1');

      await tester.tap(find.byType(IosSwitch).first);
      await tester.pumpAndSettle();
      expect(settings.imageGenServices.single.enabled, isFalse);

      await tester.tap(find.byType(IosSwitch).last);
      await tester.pumpAndSettle();
      expect(settings.imageGenConfirm, isFalse);

      await tester.tap(find.byTooltip('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(settings.imageGenServices, isEmpty);
    });
  });
}
