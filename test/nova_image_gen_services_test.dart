import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/database/business_settings_merger.dart';
import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/backup/backup_settings_validator.dart';
import 'package:Kelivo/core/services/endpoint_latency_service.dart'
    show isOpenRouterConfig;
import 'package:Kelivo/core/services/image_gen/image_gen_params.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_provider_config.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_service_config.dart';
import 'package:Kelivo/features/home/services/image_generate_tool.dart';
import 'package:Kelivo/features/image_gen/pages/image_gen_services_page.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/shared/widgets/ios_switch.dart';

import 'support/business_test_harness.dart';

const _providersKey = 'image_gen_providers_v1';
const _servicesKey = 'image_gen_services_v1';

ImageGenServiceConfig _service({
  String id = 's1',
  String name = 'OR group',
  String provider = 'OpenRouter01',
  String url = 'https://openrouter.ai/api/v1/images',
  String model = 'openai/gpt-image-2',
  String apiKey = 'test-key',
  bool enabled = true,
}) => ImageGenServiceConfig(
  id: id,
  name: name,
  providerName: provider,
  url: url,
  model: model,
  apiKey: apiKey,
  enabled: enabled,
);

ImageGenModelConfig _model({
  String id = 'm1',
  String model = 'openai/gpt-image-2',
  String? displayName,
  bool enabled = true,
}) => ImageGenModelConfig(
  id: id,
  model: model,
  displayName: displayName,
  enabled: enabled,
);

ImageGenProviderConfig _provider({
  String id = 'p1',
  String name = 'OR group',
  String url = 'https://openrouter.ai/api/v1/images',
  String apiKey = 'test-key',
  bool enabled = true,
  ImageGenProtocol protocol = ImageGenProtocol.auto,
  List<ImageGenModelConfig>? models,
}) => ImageGenProviderConfig(
  id: id,
  name: name,
  baseUrl: url,
  apiKey: apiKey,
  enabled: enabled,
  protocol: protocol,
  models: models ?? [_model()],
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
      expect(list.first.protocol, ImageGenProtocol.auto);
      expect(list.last.name, '');
      expect(list.last.enabled, isTrue);
      expect(ImageGenServiceConfig.listFromJson('oops'), isEmpty);
    });
  });

  group('ImageGenProviderConfig', () {
    test('a flat list is grouped by base URL and API key', () {
      final migrated = ImageGenProviderConfig.migrateFromLegacyServices([
        _service(),
        _service(id: 's2', name: 'GB group', model: 'google/nano-banana'),
        _service(
          id: 's3',
          name: 'Relay',
          provider: 'Relay01',
          url: 'https://relay.test/v1',
        ),
      ]);
      expect(migrated, hasLength(2));
      final openRouter = migrated.first;
      expect(openRouter.baseUrl, 'https://openrouter.ai/api/v1/images');
      expect(openRouter.apiKey, 'test-key');
      expect(openRouter.name, 'OpenRouter01');
      expect(openRouter.protocol, ImageGenProtocol.auto);
      expect(openRouter.models.map((m) => m.id), ['s1', 's2']);
      expect(openRouter.models.map((m) => m.displayName), [
        'OR group',
        'GB group',
      ]);
      expect(migrated.last.name, 'Relay01');
      expect(migrated.last.models.single.model, 'openai/gpt-image-2');
    });

    test('a different key or address stays a separate provider', () {
      expect(
        ImageGenProviderConfig.migrateFromLegacyServices([
          _service(),
          _service(id: 's2', apiKey: 'other-key'),
        ]),
        hasLength(2),
      );
      expect(
        ImageGenProviderConfig.migrateFromLegacyServices([
          _service(),
          _service(id: 's2', url: 'https://relay.test/v1/images/generations'),
        ]),
        hasLength(2),
      );
    });

    test('a migrated provider is on when any of its entries was', () {
      final migrated = ImageGenProviderConfig.migrateFromLegacyServices([
        _service(enabled: false),
        _service(id: 's2', enabled: true),
      ]);
      expect(migrated.single.enabled, isTrue);
      expect(migrated.single.models.map((m) => m.enabled), [false, true]);
      expect(migrated.single.resolvedServices().map((s) => s.enabled), [
        false,
        true,
      ]);
    });

    test('a provider without a provider name falls back to the entry name', () {
      final migrated = ImageGenProviderConfig.migrateFromLegacyServices([
        _service(provider: '', name: 'OR group'),
      ]);
      expect(migrated.single.name, 'OR group');
    });

    test('resolve reuses the provider and keeps both switches', () {
      final resolved = _provider(
        models: [_model(displayName: 'Main')],
      ).resolvedServices().single;
      expect(resolved.id, 'm1');
      expect(resolved.name, 'Main');
      expect(resolved.model, 'openai/gpt-image-2');
      expect(resolved.providerName, 'OR group');
      expect(resolved.url, 'https://openrouter.ai/api/v1/images');
      expect(resolved.apiKey, 'test-key');
      expect(resolved.enabled, isTrue);
      expect(resolved.protocol, ImageGenProtocol.auto);

      final off = _provider(
        enabled: false,
        protocol: ImageGenProtocol.openRouter,
        models: [_model()],
      ).resolvedServices().single;
      expect(off.enabled, isFalse);
      expect(off.name, 'openai/gpt-image-2');
      expect(off.protocol, ImageGenProtocol.openRouter);
    });

    test('stored providers keep ids, protocol and models', () {
      final stored = ImageGenProviderConfig.listToJson([
        _provider(protocol: ImageGenProtocol.openRouter),
      ]);
      final back = ImageGenProviderConfig.listFromJson(
        jsonDecode(jsonEncode(stored)),
      );
      expect(back.single, _provider(protocol: ImageGenProtocol.openRouter));
      expect(back.single.modelById('m1')?.model, 'openai/gpt-image-2');
      expect(back.single.modelById('nope'), isNull);
      expect(ImageGenProtocol.fromName('nope'), ImageGenProtocol.auto);
      expect(ImageGenProtocol.fromName(null), ImageGenProtocol.auto);
      expect(
        ImageGenProviderConfig.listFromJson([
          {'id': 'p9', 'name': 'no address'},
          {'name': 'no id', 'baseUrl': 'https://x.test'},
        ]),
        isEmpty,
      );
    });
  });

  group('SettingsProvider', () {
    test('defaults: no providers, confirmation on', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      expect(settings.imageGenProviders, isEmpty);
      expect(settings.imageGenServices, isEmpty);
      expect(settings.imageGenConfirm, isTrue);
    });

    test('the old flat list is grouped once, then dropped', () async {
      final harness = await createBusinessTestHarness(
        initial: {
          _servicesKey: jsonEncode([
            _service().toJson(),
            _service(
              id: 's2',
              name: 'GB group',
              model: 'google/nano-banana',
            ).toJson(),
          ]),
        },
      );
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      expect(settings.imageGenProviders, hasLength(1));
      expect(settings.imageGenServices.map((s) => s.id), ['s1', 's2']);
      expect(harness.preferences.getString(_servicesKey), isNull);
      expect(
        jsonDecode(harness.preferences.getString(_providersKey)!),
        hasLength(1),
      );
    });

    test('the new key wins when both are stored', () async {
      final harness = await createBusinessTestHarness(
        initial: {
          _providersKey: jsonEncode(
            ImageGenProviderConfig.listToJson([_provider(name: 'New')]),
          ),
          _servicesKey: jsonEncode([_service(name: 'Old').toJson()]),
        },
      );
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      expect(settings.imageGenProviders.single.name, 'New');
      // Resolved view: provider name comes from the provider, entry name falls back to the model id.
      expect(settings.imageGenServices.single.providerName, 'New');
      expect(settings.imageGenServices.single.name, 'openai/gpt-image-2');
      expect(harness.preferences.getString(_servicesKey), isNull);
    });

    test('providers are saved and read back', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setImageGenProviders([
        _provider(),
        _provider(
          id: 'p2',
          name: 'Relay',
          url: 'https://relay.test/v1',
          models: const [],
        ),
      ]);
      await settings.setImageGenConfirm(false);

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;
      expect(reloaded.imageGenProviders.map((p) => p.id), ['p1', 'p2']);
      expect(reloaded.imageGenProviders.last.models, isEmpty);
      expect(reloaded.imageGenServices.map((s) => s.id), ['m1']);
      expect(reloaded.imageGenConfirm, isFalse);

      await reloaded.setImageGenProviders(const []);
      expect(harness.preferences.getString(_providersKey), isNull);
    });
  });

  group('backups', () {
    test('all three keys are portable preferences', () {
      for (final key in [_providersKey, _servicesKey, 'image_gen_confirm_v1']) {
        expect(
          BusinessKeyRegistry.classify(key),
          BusinessKeyDisposition.preference,
          reason: key,
        );
      }
    });

    test('the provider list is validated like other service lists', () {
      BackupSettingsValidator.validate({
        _providersKey: jsonEncode(
          ImageGenProviderConfig.listToJson([_provider()]),
        ),
      });
      expect(
        () => BackupSettingsValidator.validate({
          _providersKey: '{"not":"a list"}',
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('merging keeps local providers and models, adds new ones', () {
      final merged = BusinessSettingsMerger.merge(
        {
          _providersKey: jsonEncode(
            ImageGenProviderConfig.listToJson([
              _provider(
                name: 'Local',
                models: [_model(displayName: 'Local model')],
              ),
            ]),
          ),
        },
        {
          _providersKey: jsonEncode(
            ImageGenProviderConfig.listToJson([
              _provider(
                name: 'Backup',
                models: [
                  _model(displayName: 'Backup model'),
                  _model(id: 'm2', model: 'x/y'),
                ],
              ),
              _provider(id: 'p2', name: 'New'),
            ]),
          ),
        },
      );
      final list = ImageGenProviderConfig.listFromJson(
        jsonDecode(merged[_providersKey]! as String),
      );
      expect(list.map((p) => p.name), ['Local', 'New']);
      expect(list.first.models.map((m) => m.id), ['m1', 'm2']);
      expect(list.first.models.first.displayName, 'Local model');
      expect(list.first.models.last.model, 'x/y');
    });
  });

  group('protocol', () {
    test('a chosen protocol overrides the address judgement', () {
      final orAddress = _service(model: 'gpt-image-2');
      final relayAddress = _service(
        url: 'https://relay.test/v1',
        model: 'gpt-image-2',
      );

      expect(isOpenRouterConfig(ImageGenerateTool.providerConfigFor(orAddress)),
          isTrue);
      expect(
        isOpenRouterConfig(ImageGenerateTool.providerConfigFor(relayAddress)),
        isFalse,
      );

      final forcedOpenAI = ImageGenerateTool.providerConfigFor(
        orAddress.copyWith(protocol: ImageGenProtocol.openai),
      );
      expect(isOpenRouterConfig(forcedOpenAI), isFalse);
      expect(
        ImageGenParams.targetFor(forcedOpenAI, 'gpt-image-2'),
        ImageParamTarget.openAIImages,
      );

      final forcedOpenRouter = ImageGenerateTool.providerConfigFor(
        relayAddress.copyWith(protocol: ImageGenProtocol.openRouter),
      );
      expect(isOpenRouterConfig(forcedOpenRouter), isTrue);
      expect(
        ImageGenParams.targetFor(forcedOpenRouter, 'gpt-image-2'),
        ImageParamTarget.openRouter,
      );
    });
  });

  group('page', () {
    // The provider is created and [providers] seeded in real time: a provider
    // created inside the widget test's fake time leaves start-up writes that
    // never finish there, and later awaited writes queue behind them.
    Future<SettingsProvider> open(
      WidgetTester tester, {
      List<ImageGenProviderConfig> providers = const [],
    }) async {
      final settings = (await tester.runAsync(() async {
        final s = SettingsProvider(createBusinessTestPreferences());
        await s.loaded;
        if (providers.isNotEmpty) await s.setImageGenProviders(providers);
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

    testWidgets('add a provider; required fields and the address are checked', (
      tester,
    ) async {
      final settings = await open(tester);
      expect(find.text('还没有生图服务'), findsOneWidget);

      await tester.tap(find.byTooltip('添加供应商'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('必填'), findsNWidgets(2));

      await fill(tester, ['OR group', 'openrouter.ai']);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 http 或 https 开头的地址'), findsOneWidget);

      await fill(tester, [
        ' OR group ',
        'https://openrouter.ai/api/v1/images',
        'test-key',
      ]);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();

      final saved = settings.imageGenProviders.single;
      expect(saved.name, 'OR group');
      expect(saved.baseUrl, 'https://openrouter.ai/api/v1/images');
      expect(saved.apiKey, 'test-key');
      expect(saved.enabled, isTrue);
      expect(saved.protocol, ImageGenProtocol.auto);
      expect(saved.models, isEmpty);
      expect(find.text('尚未添加模型'), findsOneWidget);
    });

    testWidgets('a second provider may not reuse a name', (tester) async {
      final settings = await open(tester, providers: [_provider()]);

      await tester.tap(find.byTooltip('添加供应商'));
      await tester.pumpAndSettle();
      await fill(tester, ['or group', 'https://relay.test/v1']);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('已有同名的生图服务'), findsOneWidget);
      expect(settings.imageGenProviders, hasLength(1));
    });

    testWidgets('add a model under a provider; it reuses the address', (
      tester,
    ) async {
      final settings = await open(
        tester,
        providers: [_provider(models: const [])],
      );
      expect(find.text('尚未添加模型'), findsOneWidget);

      await tester.tap(find.byTooltip('添加模型'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('必填'), findsOneWidget);

      await fill(tester, ['openai/gpt-image-2', 'OR main']);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();

      final model = settings.imageGenProviders.single.models.single;
      expect(model.model, 'openai/gpt-image-2');
      expect(model.displayName, 'OR main');
      expect(model.enabled, isTrue);
      expect(find.text('OR main'), findsOneWidget);
      expect(find.text('openai/gpt-image-2'), findsOneWidget);

      final resolved = settings.imageGenServices.single;
      expect(resolved.url, 'https://openrouter.ai/api/v1/images');
      expect(resolved.name, 'OR main');
    });

    testWidgets('a model is edited by tapping its row', (tester) async {
      final settings = await open(
        tester,
        providers: [
          _provider(models: [_model(displayName: 'OR main')]),
        ],
      );

      await tester.tap(find.text('OR main'));
      await tester.pumpAndSettle();
      expect(find.text('编辑模型'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(1), 'OR main 2');
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();

      final model = settings.imageGenProviders.single.models.single;
      expect(model.id, 'm1');
      expect(model.model, 'openai/gpt-image-2');
      expect(model.displayName, 'OR main 2');
      expect(find.text('OR main 2'), findsOneWidget);
    });

    testWidgets('a model may not repeat an id under the same provider', (
      tester,
    ) async {
      final settings = await open(tester, providers: [_provider()]);

      await tester.tap(find.byTooltip('添加模型'));
      await tester.pumpAndSettle();
      await fill(tester, ['openai/gpt-image-2']);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('已有同名的生图服务'), findsOneWidget);
      expect(settings.imageGenProviders.single.models, hasLength(1));
    });

    testWidgets('edit the provider, switch a model off, delete both', (
      tester,
    ) async {
      final settings = await open(tester, providers: [_provider()]);

      await tester.tap(find.text('OR group'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).at(1),
        'https://relay.test/v1',
      );
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(settings.imageGenProviders.single.baseUrl, 'https://relay.test/v1');
      expect(settings.imageGenProviders.single.id, 'p1');

      // The provider's switch comes first, the model's next, then the agent's.
      await tester.tap(find.byType(IosSwitch).at(1));
      await tester.pumpAndSettle();
      expect(settings.imageGenProviders.single.models.single.enabled, isFalse);
      expect(settings.imageGenServices.single.enabled, isFalse);

      await tester.tap(find.byType(IosSwitch).last);
      await tester.pumpAndSettle();
      expect(settings.imageGenConfirm, isFalse);

      await tester.tap(find.byTooltip('删除').last);
      await tester.pumpAndSettle();
      expect(find.text('删除模型「openai/gpt-image-2」？'), findsOneWidget);
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(settings.imageGenProviders.single.models, isEmpty);

      await tester.tap(find.byTooltip('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除供应商「OR group」及其全部模型？'), findsOneWidget);
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(settings.imageGenProviders, isEmpty);
      expect(find.text('还没有生图服务'), findsOneWidget);
    });
  });
}
