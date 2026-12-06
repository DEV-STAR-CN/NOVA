import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:Kelivo/core/models/image_param_definition.dart';
import 'package:Kelivo/core/models/image_param_keys.dart';
import 'package:Kelivo/core/models/media_creation.dart';
import 'package:Kelivo/core/models/provider_endpoint.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_params.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_provider_config.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_service_config.dart';
import 'package:Kelivo/core/services/media/adapters/gemini_images.dart';
import 'package:Kelivo/core/services/media/media_adapter.dart';
import 'package:Kelivo/core/services/media/media_request.dart';
import 'package:Kelivo/core/services/network/provider_failure_text.dart';

import 'support/business_test_harness.dart';

/// Records every request and answers with [reply] (status, JSON body).
class _Server {
  _Server._(this._server);

  final HttpServer _server;
  final bodies = <Map<String, dynamic>>[];

  late (int, Object) Function(Map<String, dynamic> body) reply;

  static Future<_Server> start() async {
    final s = _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    s.reply = (_) => (
      200,
      {
        'data': [
          {'url': 'https://example.test/out.png'},
        ],
      },
    );
    s._server.listen((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      s.bodies.add(body);
      final (status, json) = s.reply(body);
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(json));
      await request.response.close();
    });
    return s;
  }

  String get base => 'http://${_server.address.address}:${_server.port}/v1';

  Future<void> close() => _server.close(force: true);
}

ProviderConfig _relay(
  String base, {
  Map<String, dynamic> overrides = const {},
  String id = 'Relay',
}) => ProviderConfig(
  id: id,
  enabled: true,
  name: id,
  apiKey: 'test-key',
  baseUrl: base,
  providerType: ProviderKind.openai,
  modelOverrides: overrides,
);

Map<String, dynamic> _stored(
  String model, {
  Map<String, Object> params = const {},
  List<ImageCustomParam> custom = const [],
  List<String> presets = const [],
  List<Map<String, String>> body = const [],
  String? sizeFormat,
}) => {
  model: {
    'type': 'image',
    'input': ['text', 'image'],
    'output': ['image'],
    if (params.isNotEmpty) ImageParamKeys.params: params,
    if (custom.isNotEmpty)
      ImageParamKeys.customParams: ImageCustomParam.listToJson(custom),
    if (presets.isNotEmpty) ImageParamKeys.presets: presets,
    if (body.isNotEmpty) ImageParamKeys.body: body,
    if (sizeFormat != null) ImageParamKeys.sizeFormat: sizeFormat,
  },
};

Future<List<StreamChunk>> _send(ProviderConfig cfg, String model) =>
    ChatApiService.sendMessageStream(
      config: cfg,
      modelId: model,
      messages: const [
        {'role': 'user', 'content': 'a cat'},
      ],
      stream: false,
      // The released images adapter is opt-in; the image service tool
      // (image_generate_tool.dart) routes through it the same way.
      allowImagesApiRouting: true,
    ).toList();

void main() {
  group('custom parameters', () {
    test('a user-typed resolution goes into the field the format uses', () {
      const values = {'resolution': '3k', 'seed': 42};
      expect(ImageGenParams.openAIImagesFields(values, ImageSizeFormat.size), {
        'size': '3k',
        'seed': 42,
      });
      expect(ImageGenParams.openAIImagesFields(values, ImageSizeFormat.raw), {
        'resolution': '3k',
        'seed': 42,
      });
    });

    test('a selected preset stays raw even when it equals a built-in tier', () {
      const values = {'resolution': '2K'};
      expect(
        ImageGenParams.openAIImagesFields(
          values,
          ImageSizeFormat.size,
          resolutionIsPreset: true,
        ),
        {'size': '2K'},
      );
      // Without a preset it is the model's own tier and keeps converting.
      expect(ImageGenParams.openAIImagesFields(values, ImageSizeFormat.size), {
        'size': '2048x2048',
      });
    });

    test('a known tier still becomes WxH in size mode', () {
      expect(
        ImageGenParams.openAIImagesFields({
          'aspect_ratio': '16:9',
          'resolution': '2K',
        }, ImageSizeFormat.size),
        {'size': '2048x1152'},
      );
    });

    test('rows are validated for empty, repeated and generated names', () {
      final issues = validateImageCustomParams(const [
        ImageCustomParam(key: '', value: 'x'),
        ImageCustomParam(key: 'seed', value: 1),
        ImageCustomParam(key: 'seed', value: 2),
        ImageCustomParam(key: 'size', value: '1'),
      ], reservedKeys: ImageGenParams.reservedCustomKeys);
      expect(issues, [
        ImageCustomParamIssue.emptyKey,
        null,
        ImageCustomParamIssue.duplicateKey,
        ImageCustomParamIssue.reservedKey,
      ]);
    });

    test('custom values and presets travel with a provider config', () {
      final cfg = _relay(
        'https://relay.test/v1',
        overrides: _stored(
          'gpt-image-2',
          params: const {'resolution': '3k'},
          custom: const [ImageCustomParam(key: 'seed', value: 42)],
          presets: const ['3k'],
          body: const [
            {'key': 'style', 'value': 'vivid'},
          ],
        ),
      );
      expect(ImageGenParams.valuesFor(cfg, 'gpt-image-2'), {
        'resolution': '3k',
      });
      expect(ImageGenParams.requestValues(cfg, 'gpt-image-2'), {
        'resolution': '3k',
        'seed': 42,
      });
      expect(ImageGenParams.hasUserDefinedValues(cfg, 'gpt-image-2'), isTrue);
      expect(ImageGenParams.bodyRowsFor(cfg, 'gpt-image-2'), [
        {'key': 'style', 'value': 'vivid'},
      ]);
    });

    test('a disabled row is kept but never sent', () {
      final cfg = _relay(
        'https://relay.test/v1',
        overrides: _stored(
          'gpt-image-2',
          custom: const [
            ImageCustomParam(key: 'seed', value: 42, enabled: false),
          ],
        ),
      );
      expect(ImageGenParams.customParamsFor(cfg, 'gpt-image-2'), hasLength(1));
      expect(ImageGenParams.requestValues(cfg, 'gpt-image-2'), isEmpty);
      expect(ImageGenParams.hasUserDefinedValues(cfg, 'gpt-image-2'), isFalse);
    });

    test('a reserved name is stored but never overrides a generated field', () {
      final cfg = _relay(
        'https://relay.test/v1',
        overrides: _stored(
          'gpt-image-2',
          custom: const [ImageCustomParam(key: 'size', value: '1x1')],
        ),
      );
      expect(ImageGenParams.requestValues(cfg, 'gpt-image-2'), isEmpty);
    });
  });

  group('requests', () {
    late _Server server;
    setUp(() async => server = await _Server.start());
    tearDown(() async {
      await server.close();
      ImageGenParams.persistSizeFormat = null;
    });

    test(
      'relay: a preset named like a built-in tier is sent as typed',
      () async {
        final withPreset = _relay(
          server.base,
          id: 'RelayPreset',
          overrides: _stored(
            'nano-banana-2.1',
            params: const {'resolution': '2K'},
            presets: const ['2K'],
          ),
        );
        await _send(withPreset, 'nano-banana-2.1');
        expect(server.bodies.last['size'], '2K');

        final nativeTier = _relay(
          server.base,
          id: 'RelayNative',
          overrides: _stored(
            'nano-banana-2.1',
            params: const {'resolution': '2K'},
          ),
        );
        await _send(nativeTier, 'nano-banana-2.1');
        expect(server.bodies.last['size'], '2048x2048');
      },
    );

    test('relay: preset becomes size, custom parameters go as typed', () async {
      final cfg = _relay(
        server.base,
        overrides: _stored(
          'gpt-image-2',
          params: const {'resolution': '3k'},
          custom: const [ImageCustomParam(key: 'seed', value: 42)],
          presets: const ['3k'],
        ),
      );
      await _send(cfg, 'gpt-image-2');
      final body = server.bodies.single;
      expect(body['size'], '3k');
      expect(body.containsKey('resolution'), isFalse);
      expect(body['seed'], 42);
    });

    test('relay in raw format: preset is sent as resolution', () async {
      final cfg = _relay(
        server.base,
        overrides: _stored(
          'gpt-image-2',
          params: const {'resolution': '3k'},
          presets: const ['3k'],
          sizeFormat: 'raw',
        ),
      );
      await _send(cfg, 'gpt-image-2');
      expect(server.bodies.single['resolution'], '3k');
      expect(server.bodies.single.containsKey('size'), isFalse);
    });

    test('a refused custom value is reported once, never retried', () async {
      ImageGenParams.persistSizeFormat = (_, _, _) {};
      server.reply = (_) => (400, {'error': 'invalid resolution: 3k'});
      final cfg = _relay(
        server.base,
        overrides: _stored(
          'gpt-image-2',
          params: const {'resolution': '3k'},
          presets: const ['3k'],
        ),
      );
      await expectLater(
        _send(cfg, 'gpt-image-2'),
        throwsA(predicate((e) => e.toString().contains('HTTP 400'))),
      );
      expect(server.bodies, hasLength(1));
    });

    test('OpenRouter: preset and custom parameter stay as they are', () async {
      final cfg = ProviderConfig(
        id: 'OR',
        enabled: true,
        name: 'OR',
        apiKey: 'test-key',
        baseUrl: 'https://openrouter.ai/api/v1',
        providerType: ProviderKind.openai,
        extraEndpoints: [
          ProviderEndpoint(
            id: 'img',
            url: server.base,
            isImage: true,
            imagePath: '/images',
          ),
        ],
        modelOverrides: _stored(
          'acme/image',
          params: const {'resolution': '3k'},
          custom: const [ImageCustomParam(key: 'seed', value: 7)],
          presets: const ['3k'],
        ),
      );
      await _send(cfg, 'acme/image');
      final body = server.bodies.single;
      expect(body['resolution'], '3k');
      expect(body['seed'], 7);
      expect(body.containsKey('size'), isFalse);
    });

    test('Gemini: custom parameters go into generationConfig', () async {
      final bodies = <Map<String, dynamic>>[];
      final gemini = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => gemini.close(force: true));
      gemini.listen((request) async {
        bodies.add(
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>,
        );
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'ok'},
                  ],
                },
              },
            ],
          }),
        );
        await request.response.close();
      });
      const model = 'gemini-3.1-flash-image';
      final cfg = ProviderConfig(
        id: 'Gem',
        enabled: true,
        name: 'Gem',
        apiKey: 'test-key',
        baseUrl: 'http://${gemini.address.address}:${gemini.port}/v1beta',
        providerType: ProviderKind.google,
        modelOverrides: _stored(
          model,
          params: const {'resolution': '3k'},
          custom: const [ImageCustomParam(key: 'seed', value: 11)],
          presets: const ['3k'],
        ),
      );
      // The direct chat images chain is Creation-only for Google providers, so
      // the canonical media adapter carries this parameter contract.
      final client = http.Client();
      addTearDown(client.close);
      await const GeminiImagesAdapter()
          .generate(
            MediaContext(
              provider: cfg,
              client: client,
              apiKey: cfg.apiKey,
              cancelToken: CancelToken(),
              requestId: 'image-params-fixture',
            ),
            const MediaRequest(
              modelId: model,
              mode: MediaMode.image,
              prompt: 'a cat',
            ),
          )
          .drain<void>();
      final config = bodies.single['generationConfig'] as Map;
      expect(config['imageConfig'], {'imageSize': '3k'});
      expect(config['seed'], 11);
      // No tier the model did not get from the user.
      expect(config.containsKey('resolution'), isFalse);
    });
  });

  group('storage', () {
    test('image service parameters survive a reload', () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      await settings.setImageGenProviders([
        ImageGenProviderConfig(
          id: 'p1',
          name: 'Relay',
          baseUrl: 'https://relay.test/v1',
          protocol: ImageGenProtocol.openai,
          models: const [
            ImageGenModelConfig(
              id: 'm1',
              model: 'gpt-image-2',
              params: {'resolution': '3k'},
              customParams: [ImageCustomParam(key: 'seed', value: 42)],
              resolutionPresets: ['3k'],
              body: [
                {'key': 'style', 'value': 'vivid'},
              ],
            ),
          ],
        ),
      ]);
      // Parameters live on the model, never in a synthetic provider config.
      expect(
        settings.providerConfigs.keys.where(isImageServiceProviderKey),
        isEmpty,
      );

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;
      final service = reloaded.imageGenServices.single;
      expect(service.params, {'resolution': '3k'});
      expect(service.customParams, [
        const ImageCustomParam(key: 'seed', value: 42),
      ]);
      expect(service.resolutionPresets, ['3k']);
      expect(service.body, [
        {'key': 'style', 'value': 'vivid'},
      ]);
    });

    test('old synthetic provider parameters are read, not rewritten', () async {
      final legacyOverride = _stored(
        'gpt-image-2',
        params: const {'resolution': '3k'},
        custom: const [ImageCustomParam(key: 'seed', value: 5)],
        presets: const ['3k'],
        body: const [
          {'key': 'style', 'value': 'vivid'},
        ],
        sizeFormat: 'raw',
      );
      final harness = await createBusinessTestHarness(
        initial: {
          'provider_configs_v1': jsonEncode({
            'nova-image-service:m1': _relay(
              'https://relay.test/v1',
              overrides: legacyOverride,
            ).toJson(),
          }),
          'image_gen_providers_v1': jsonEncode(
            ImageGenProviderConfig.listToJson([
              const ImageGenProviderConfig(
                id: 'p1',
                name: 'Relay',
                baseUrl: 'https://relay.test/v1',
                models: [ImageGenModelConfig(id: 'm1', model: 'gpt-image-2')],
              ),
            ]),
          ),
        },
      );
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      final service = settings.imageGenServices.single;
      expect(service.params, {'resolution': '3k'});
      expect(service.customParams.single.key, 'seed');
      expect(service.resolutionPresets, ['3k']);
      expect(service.body.single['key'], 'style');
      expect(service.sizeFormat, 'raw');
      // Read-only: the old record is still there, untouched.
      expect(
        settings.providerConfigs.containsKey('nova-image-service:m1'),
        isTrue,
      );
      expect(isImageServiceProviderKey('nova-image-service:m1'), isTrue);
    });

    test(
      'an owned empty model does not revive the old storage on reload',
      () async {
        final harness = await createBusinessTestHarness(
          initial: {
            'provider_configs_v1': jsonEncode({
              'nova-image-service:m1': _relay(
                'https://relay.test/v1',
                overrides: _stored(
                  'gpt-image-2',
                  params: const {'resolution': '3k'},
                  custom: const [ImageCustomParam(key: 'seed', value: 5)],
                ),
              ).toJson(),
            }),
            'image_gen_providers_v1': jsonEncode(
              ImageGenProviderConfig.listToJson([
                const ImageGenProviderConfig(
                  id: 'p1',
                  name: 'Relay',
                  baseUrl: 'https://relay.test/v1',
                  models: [
                    ImageGenModelConfig(
                      id: 'm1',
                      model: 'gpt-image-2',
                      paramsOwned: true,
                    ),
                  ],
                ),
              ]),
            ),
          },
        );
        final settings = SettingsProvider(harness.preferences);
        await settings.loaded;
        final service = settings.imageGenServices.single;
        expect(service.params, isEmpty);
        expect(service.customParams, isEmpty);
        // The old record is still kept, it is just not read any more.
        expect(
          settings.providerConfigs.containsKey('nova-image-service:m1'),
          isTrue,
        );
      },
    );

    test('ownership survives JSON and stops the legacy fallback', () {
      const owned = ImageGenModelConfig(
        id: 'm1',
        model: 'gpt-image-2',
        paramsOwned: true,
      );
      final back = ImageGenModelConfig.fromJson(owned.toJson());
      expect(back, owned);
      const legacy = ImageGenModelConfig(
        id: 'm1',
        model: 'gpt-image-2',
        params: {'quality': 'high'},
      );
      expect(back!.withLegacy(legacy).params, isEmpty);
      expect(
        const ImageGenModelConfig(
          id: 'm1',
          model: 'gpt-image-2',
        ).withLegacy(legacy).params,
        {'quality': 'high'},
      );
    });

    test('a stored null or malformed picked value is dropped', () {
      final model = ImageGenModelConfig.fromJson(const {
        'id': 'm1',
        'model': 'x',
        'imageParams': {
          'quality': null,
          'n': 2,
          'background': {'a': 1},
          'output_format': 'png',
        },
      });
      expect(model!.params, {'n': 2, 'output_format': 'png'});
    });

    test('a model entry keeps its parameters through edit and storage', () {
      const model = ImageGenModelConfig(
        id: 'm1',
        model: 'gpt-image-2',
        params: {'resolution': '3k'},
        customParams: [
          ImageCustomParam(key: 'seed', value: 42, enabled: false),
        ],
        resolutionPresets: ['3k', '4k'],
        body: [
          {'key': 'style', 'value': 'vivid'},
        ],
        sizeFormat: 'raw',
      );
      final back = ImageGenModelConfig.fromJson(model.toJson());
      expect(back, model);
      expect(
        ImageGenServiceConfig.resolve(
          const ImageGenProviderConfig(
            id: 'p1',
            name: 'Relay',
            baseUrl: 'https://relay.test/v1',
          ),
          model,
        ).toOverrides()['type'],
        'image',
      );
    });
  });

  group('failure text', () {
    test('keeps the provider body and redacts the key it echoes', () {
      final error = HttpException(
        'HTTP 400: {"error":"bad resolution","key":"test-key-123456"}',
      );
      final text = providerFailureText(error, apiKey: 'test-key-123456');
      expect(text, contains('HTTP 400'));
      expect(text, contains('bad resolution'));
      expect(text, isNot(contains('test-key-123456')));
    });
  });
}
