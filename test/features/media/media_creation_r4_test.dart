import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/database/app_database.dart';
import 'package:Kelivo/core/database/media_repository.dart';
import 'package:Kelivo/core/models/image_param_definition.dart';
import 'package:Kelivo/core/models/image_param_keys.dart';
import 'package:Kelivo/core/models/media_creation.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/media/adapters/gemini_images.dart';
import 'package:Kelivo/core/services/media/adapters/openrouter_media.dart';
import 'package:Kelivo/core/services/media/media_adapter.dart';
import 'package:Kelivo/core/services/media/media_file_store.dart';
import 'package:Kelivo/core/services/media/media_generation_runner.dart';
import 'package:Kelivo/core/services/media/media_request.dart';
import 'package:Kelivo/features/media/providers/media_creation_controller.dart';
import 'package:Kelivo/features/model/widgets/model_spec_form/model_spec_form_controller.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/business_test_harness.dart';

Future<
  ({
    SettingsProvider settings,
    MediaCreationController controller,
    List<Map<String, dynamic>> sentBodies,
  })
>
_createController({
  required ProviderConfig provider,
  bool captureRequests = false,
}) async {
  final dir = await Directory.systemTemp.createTemp('media_creation_r4_');
  final db = AppDatabase(NativeDatabase.memory());
  final prefs = createBusinessTestPreferences();
  final settings = SettingsProvider(prefs);
  await settings.loaded;
  await settings.setProviderConfig(provider.id, provider);

  final sentBodies = <Map<String, dynamic>>[];
  final client = MockClient((req) async {
    if (captureRequests) {
      sentBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
    }
    return http.Response(
      jsonEncode({
        'data': [
          {'b64_json': 'AQID'},
        ],
      }),
      200,
    );
  });

  final runner = MediaGenerationRunner(
    repository: MediaRepository(db),
    files: MediaFileStore(directory: () async => Directory('${dir.path}/gen')),
    clientFactory: (_, _) => client,
    delay: (_) async {},
  );
  final controller = MediaCreationController(
    runner: runner,
    settings: settings,
    preferences: prefs,
  );
  await Future<void>.delayed(Duration.zero);

  addTearDown(() async {
    controller.dispose();
    await runner.shutdown();
    runner.dispose();
    settings.dispose();
    await db.close();
    if (await dir.exists()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  return (settings: settings, controller: controller, sentBodies: sentBodies);
}

MediaContext _mediaContext(ProviderConfig provider, http.Client client) =>
    MediaContext(
      provider: provider,
      client: client,
      apiKey: 'test-key',
      cancelToken: CancelToken(),
      requestId: 'r4-test',
      delay: (_) async {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('imageSizesFor merges custom resolution presets deduplicated in order', () async {
    const modelId = 'gpt-image-2';
    final provider = ProviderConfig(
      id: 'openai-presets',
      name: 'Test OpenAI',
      baseUrl: 'https://images.example.test/v1',
      enabled: true,
      apiKey: 'k',
      providerType: ProviderKind.openai,
      models: const [modelId],
      modelOverrides: {
        modelId: {
          'type': 'image',
          ImageParamKeys.presets: ['1K', '3K', '1440x900', '3K'],
        },
      },
    );
    final env = await _createController(provider: provider);
    final choice = env.controller.model!;
    final sizes = env.controller.imageSizesFor(choice, 'auto');

    expect(sizes, containsAllInOrder(['3K', '1440x900', 'custom']));
    expect(sizes.where((s) => s == '1K').length, 1);
    expect(sizes.where((s) => s == '3K').length, 1);
    expect(sizes.last, 'custom');
  });

  test('canSubmit does not block free-form customSize and blocks only blank', () async {
    const modelId = 'gpt-image-2';
    final provider = ProviderConfig(
      id: 'openai-freeform',
      name: 'Test OpenAI',
      baseUrl: 'https://images.example.test/v1',
      enabled: true,
      apiKey: 'k',
      providerType: ProviderKind.openai,
      models: const [modelId],
    );
    final env = await _createController(provider: provider);
    final media = env.controller;

    media.setParameter('size', 'custom');
    expect(media.canSubmit(null), isFalse);

    media.setParameter('customSize', '511x511');
    expect(media.canSubmit(null), isTrue);

    media.setParameter('customSize', '3000x2000');
    expect(media.canSubmit(null), isTrue);
  });

  test('submit passes custom preset and free-form size without whitelist drop', () async {
    const modelId = 'gpt-image-2';
    final provider = ProviderConfig(
      id: 'openai-submit',
      name: 'Test OpenAI',
      baseUrl: 'https://images.example.test/v1',
      enabled: true,
      apiKey: 'k',
      providerType: ProviderKind.openai,
      models: const [modelId],
      modelOverrides: {
        modelId: {
          'type': 'image',
          ImageParamKeys.presets: ['3K'],
        },
      },
    );
    final env = await _createController(
      provider: provider,
      captureRequests: true,
    );
    final media = env.controller;

    media.updatePrompt(null, 'a red fox');
    media.setParameter('size', '3K');
    final topicA = await media.submit(null);
    expect(topicA, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(env.sentBodies.last['size'], '3K');

    media.updatePrompt(null, 'a blue fox');
    media.setParameter('size', 'custom');
    media.setParameter('customSize', '511x511');
    final topicB = await media.submit(null);
    expect(topicB, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(env.sentBodies.last['size'], '511x511');
  });

  test('ModelSpecFormController.save reads/writes ImageParamKeys and preserves media', () async {
    const modelId = 'gpt-image-2';
    final initial = ProviderConfig(
      id: 'openai-form',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      enabled: true,
      apiKey: 'k',
      providerType: ProviderKind.openai,
      models: const [modelId],
      modelOverrides: {
        modelId: {
          'type': 'image',
          'media': {'maxPerRequest': 2},
          ImageParamKeys.params: {'quality': 'high'},
          ImageParamKeys.presets: ['2.5K'],
          ImageParamKeys.customParams: [
            {'key': 'seed', 'value': 42, 'enabled': true},
          ],
        },
      },
    );
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    await settings.setProviderConfig(initial.id, initial);
    addTearDown(settings.dispose);

    final controller = ModelSpecFormController(
      config: settings.getProviderConfig(initial.id),
      modelKey: modelId,
      isNew: false,
    );
    addTearDown(controller.dispose);

    expect(controller.imageParamsDraft.values, {'quality': 'high'});
    expect(controller.imageParamsDraft.presets, ['2.5K']);
    expect(controller.imageParamsDraft.customParams, [
      const ImageCustomParam(key: 'seed', value: 42, enabled: true),
    ]);

    controller.setImageParamsDraft(
      const ImageParamsDraft(
        values: {'quality': 'medium', 'resolution': '3K'},
        presets: ['3K', '1440x900'],
        customParams: [ImageCustomParam(key: 'style', value: 'vivid')],
      ),
    );
    final saved = await controller.save(settings);
    expect(saved, isTrue);

    final updated = settings.getProviderConfig(initial.id);
    final ov = updated.modelOverrides[modelId] as Map<String, dynamic>;
    expect(ov['media'], {'maxPerRequest': 2});
    expect(ov[ImageParamKeys.params], {'quality': 'medium', 'resolution': '3K'});
    expect(ov[ImageParamKeys.presets], ['3K', '1440x900']);
    expect(ov[ImageParamKeys.customParams], [
      {'key': 'style', 'value': 'vivid', 'enabled': true},
    ]);
  });

  test('OpenRouterMediaAdapter pixelSizing passes custom preset and free-form size verbatim', () async {
    const modelId = 'openai/gpt-image-2.6-flare';
    final provider = ProviderConfig(
      id: 'openrouter',
      name: 'OpenRouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      enabled: true,
      apiKey: 'k',
      providerType: ProviderKind.openai,
      models: const [modelId],
      modelOverrides: {
        modelId: {
          'type': 'image',
          ImageParamKeys.presets: ['3K'],
        },
      },
    );
    const adapter = OpenRouterMediaAdapter(MediaMode.image, null);
    final bodies = <Map<String, dynamic>>[];
    final client = MockClient((req) async {
      bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response(
        jsonEncode({
          'data': [
            {'b64_json': 'AQID'},
          ],
        }),
        200,
      );
    });

    await adapter
        .generate(
          _mediaContext(provider, client),
          const MediaRequest(
            modelId: modelId,
            mode: MediaMode.image,
            prompt: 'fox',
            parameters: {'size': '3K'},
          ),
        )
        .drain<void>();
    expect(bodies.last['size'], '3K');

    await adapter
        .generate(
          _mediaContext(provider, client),
          const MediaRequest(
            modelId: modelId,
            mode: MediaMode.image,
            prompt: 'fox',
            parameters: {'size': '511x511'},
          ),
        )
        .drain<void>();
    expect(bodies.last['size'], '511x511');
  });

  test('GeminiImagesAdapter Imagen branch passes custom preset verbatim as sampleImageSize', () async {
    const modelId = 'imagen-4.0-fast-generate-001';
    final provider = ProviderConfig.defaultsFor('Gemini').copyWith(
      apiKey: 'k',
      models: const [modelId],
      modelOverrides: {
        modelId: {
          'type': 'image',
          'output': ['image'],
          ImageParamKeys.presets: ['3K'],
          ImageParamKeys.params: {'resolution': '3K'},
        },
      },
    );
    const adapter = GeminiImagesAdapter();
    final bodies = <Map<String, dynamic>>[];
    final client = MockClient((req) async {
      bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response(
        jsonEncode({
          'predictions': [
            {'bytesBase64Encoded': 'AQID', 'mimeType': 'image/png'},
          ],
        }),
        200,
      );
    });

    await adapter
        .generate(
          _mediaContext(provider, client),
          const MediaRequest(
            modelId: modelId,
            mode: MediaMode.image,
            prompt: 'fox',
          ),
        )
        .drain<void>();
    expect(bodies.last['parameters']['sampleImageSize'], '3K');
  });
}
