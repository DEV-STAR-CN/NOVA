import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/models/provider_endpoint.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_params.dart';
import 'package:Kelivo/core/services/model_catalog/openrouter_image_catalog.dart';
import 'package:Kelivo/utils/sandbox_path_resolver.dart';
import 'support/collect_generation.dart';

/// Records every request and answers with [reply] (status, JSON body).
class _Server {
  _Server._(this._server);

  final HttpServer _server;
  final bodies = <Map<String, dynamic>>[];
  final paths = <String>[];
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
      s.paths.add(request.uri.path);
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

Map<String, dynamic> _params(String model, Map<String, Object> values) => {
  model: {ImageGenParams.overrideKey: values},
};

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getApplicationCachePath() async => '$path/cache';

  @override
  Future<String?> getTemporaryPath() async => '$path/tmp';
}

Future<List<StreamChunk>> _send(
  ProviderConfig cfg,
  String model, {
  List<String>? images,
}) => ChatApiService.sendMessageStream(
  config: cfg,
  modelId: model,
  messages: const [
    {'role': 'user', 'content': 'a cat'},
  ],
  userImagePaths: images,
  allowImagesApiRouting: true,
  stream: false,
).toList();

void main() {
  group('sizeFor', () {
    test('ratio and resolution become WxH in multiples of 16', () {
      expect(ImageGenParams.sizeFor(null, null), isNull);
      expect(ImageGenParams.sizeFor('1:1', null), '1024x1024');
      expect(ImageGenParams.sizeFor('3:2', null), '1536x1024');
      expect(ImageGenParams.sizeFor('2:3', null), '1024x1536');
      expect(ImageGenParams.sizeFor('16:9', null), '1824x1024');
      expect(ImageGenParams.sizeFor('auto', null), 'auto');
      expect(ImageGenParams.sizeFor('16:9', '2K'), '2048x1152');
      expect(ImageGenParams.sizeFor(null, '2K'), '2048x2048');
      expect(ImageGenParams.sizeFor('9:16', '4K'), '2304x4096');
      expect(ImageGenParams.sizeFor('1:1', 'huge'), isNull);
    });
  });

  group('parameter tables', () {
    test('built-in models by name; unknown ones have none', () {
      Map<String, Object?> quality(String id) => {
        'q': ImageGenParams.builtInSpecs(id)['quality']?.values,
      };
      expect(quality('openai/gpt-image-2.5-flare')['q'], contains('max'));
      expect(quality('gpt-image-2')['q'], isNot(contains('xhigh')));
      expect(
        ImageGenParams.builtInSpecs('nano-banana-2.1')['resolution']!.values,
        ['1K', '2K', '4K'],
      );
      expect(
        ImageGenParams.builtInSpecs(
          'MAI-image-2.6',
        )[ImageGenParams.referencesKey]!.max,
        5,
      );
      expect(ImageGenParams.builtInSpecs('nai-diffusion-5'), isEmpty);
    });

    test('stored values that do not fit are dropped', () {
      final cfg = _relay(
        'https://relay.test/v1',
        overrides: _params('gpt-image-2', {
          'aspect_ratio': '16:9',
          'quality': 'xhigh', // only gpt-image-2.5 has it
          'n': 11, // over the range
          'output_compression': 80,
          'unknown': 'x',
        }),
      );
      expect(ImageGenParams.valuesFor(cfg, 'gpt-image-2'), {
        'aspect_ratio': '16:9',
        'output_compression': 80,
      });
      expect(
        ImageGenParams.specsFor(cfg, 'gpt-image-2').keys,
        isNot(contains(ImageGenParams.referencesKey)),
      );
      expect(ImageGenParams.maxReferences(cfg, 'gpt-image-2'), 16);
    });

    test('withValues keeps the other override keys', () {
      final cfg = _relay(
        'https://relay.test/v1',
        overrides: {
          'gpt-image-2': {
            'body': [
              {'key': 'style', 'value': 'vivid'},
            ],
          },
        },
      );
      final next = ImageGenParams.withValues(cfg, 'gpt-image-2', {
        'quality': 'high',
      });
      final ov = next.modelOverrides['gpt-image-2'] as Map;
      expect(ov['body'], isNotEmpty);
      expect(ov[ImageGenParams.overrideKey], {'quality': 'high'});
      final cleared = ImageGenParams.withValues(next, 'gpt-image-2', {});
      expect(
        (cleared.modelOverrides['gpt-image-2'] as Map).containsKey(
          ImageGenParams.overrideKey,
        ),
        isFalse,
      );
    });

    test('picked values travel with backups', () {
      final cfg = _relay(
        'https://relay.test/v1',
        overrides: _params('gpt-image-2', {'aspect_ratio': '3:2', 'n': 2}),
      );
      final snapshot = BusinessSettingsRouter.normalizeAndRoute({
        'provider_configs_v1': jsonEncode({'Relay': cfg.toJson()}),
      });
      final exported = BusinessSettingsRouter.exportSnapshot(snapshot);
      final back = ProviderConfig.fromJson(
        (jsonDecode(exported['provider_configs_v1'] as String) as Map)['Relay']
            as Map<String, dynamic>,
      );
      expect(ImageGenParams.valuesFor(back, 'gpt-image-2'), {
        'aspect_ratio': '3:2',
        'n': 2,
      });
    });
  });

  group('relay requests', () {
    late _Server server;
    setUp(() async => server = await _Server.start());
    tearDown(() async {
      await server.close();
      ImageGenParams.persistSizeFormat = null;
    });

    test('picked values are sent, ratio as size; custom body wins', () async {
      final cfg = _relay(
        server.base,
        id: 'RelaySize',
        overrides: {
          'gpt-image-2': {
            ImageGenParams.overrideKey: {
              'aspect_ratio': '16:9',
              'quality': 'high',
              'n': 2,
            },
            'body': [
              {'key': 'quality', 'value': 'low'},
            ],
          },
        },
      );
      await _send(cfg, 'gpt-image-2');
      final body = server.bodies.single;
      expect(body['size'], '1824x1024');
      expect(body.containsKey('aspect_ratio'), isFalse);
      expect(body['n'], 2);
      expect(body['quality'], 'low');
    });

    test('nothing picked sends only model and prompt', () async {
      await _send(_relay(server.base, id: 'RelayPlain'), 'gpt-image-2');
      expect(server.bodies.single.keys.toSet(), {'model', 'prompt'});
    });

    test('a refused size is sent again as-is, and remembered', () async {
      final saved = <String>[];
      ImageGenParams.persistSizeFormat = (p, m, f) => saved.add('$p/$m/$f');
      server.reply = (body) => body.containsKey('size')
          ? (400, {'error': 'unknown parameter: size'})
          : (
              200,
              {
                'data': [
                  {'url': 'https://example.test/out.png'},
                ],
              },
            );
      final cfg = _relay(
        server.base,
        id: 'RelayRaw',
        overrides: _params('gpt-image-2', {'aspect_ratio': '3:2'}),
      );
      final chunks = await _send(cfg, 'gpt-image-2');
      expect(chunks.firstImageUri, isNotNull);
      expect(server.bodies.length, 2);
      expect(server.bodies.last['aspect_ratio'], '3:2');
      expect(saved, ['RelayRaw/gpt-image-2/ImageSizeFormat.raw']);

      // The next request goes straight to the format that worked.
      await _send(cfg, 'gpt-image-2');
      expect(server.bodies.length, 3);
      expect(server.bodies.last['aspect_ratio'], '3:2');
    });

    test('other errors are not retried', () async {
      server.reply = (_) => (401, {'error': 'bad key'});
      final cfg = _relay(
        server.base,
        id: 'RelayAuth',
        overrides: _params('gpt-image-2', {'aspect_ratio': '3:2'}),
      );
      await expectLater(_send(cfg, 'gpt-image-2'), throwsA(anything));
      expect(server.bodies.length, 1);
    });

    test('too many reference images fail before sending', () async {
      final dir = await Directory.systemTemp.createTemp('nova_refs_');
      addTearDown(() => dir.delete(recursive: true));
      final files = [
        for (var i = 0; i < 6; i++)
          (await File(
            '${dir.path}/r$i.png',
          ).writeAsBytes(const [1, 2, 3])).path,
      ];
      final cfg = _relay(server.base, id: 'RelayMai');
      await expectLater(
        _send(
          cfg.copyWith(
            modelOverrides: {
              'mai-image-2.6': {
                'type': 'image',
                'input': ['text', 'image'],
              },
            },
          ),
          'mai-image-2.6',
          images: files,
        ),
        throwsA(
          predicate((e) => e.toString().contains('Too many reference images')),
        ),
      );
      expect(server.bodies, isEmpty);
    });
  });

  group('OpenRouter requests', () {
    late _Server server;
    late Directory dir;
    late PathProviderPlatform previous;

    setUp(() async {
      server = await _Server.start();
      dir = await Directory.systemTemp.createTemp('nova_or_');
      previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProvider(dir.path);
      SandboxPathResolver.debugSetDirs(docsDir: dir.path);
      OpenRouterImageCatalog.instance.setModels(
        OpenRouterImageCatalog.parse({
          'data': [
            {
              'id': 'openai/gpt-image-2',
              'architecture': {
                'input_modalities': ['text', 'image'],
                'output_modalities': ['image'],
              },
              'supported_parameters': {
                'aspect_ratio': {
                  'type': 'enum',
                  'values': ['1:1', '16:9'],
                },
                'resolution': {
                  'type': 'enum',
                  'values': ['1K', '2K'],
                },
                'input_references': {'type': 'range', 'min': 0, 'max': 2},
              },
            },
          ],
        }),
      );
    });

    tearDown(() async {
      await server.close();
      PathProviderPlatform.instance = previous;
      SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
      OpenRouterImageCatalog.instance.setModels(const []);
      await dir.delete(recursive: true);
    });

    // OpenRouter's own URL cannot be reached in tests; an image endpoint
    // pointing at the local server stands in for it.
    ProviderConfig openRouter(Map<String, Object> values) => ProviderConfig(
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
      modelOverrides: _params('openai/gpt-image-2', values),
    );

    test('fields as they are; reference images as input_references', () async {
      server.reply = (_) => (
        200,
        {
          'data': [
            {
              'b64_json': base64Encode(const [1, 2, 3]),
              'media_type': 'image/webp',
            },
          ],
        },
      );
      final ref = await File('${dir.path}/ref.png').writeAsBytes(const [9, 9]);
      final chunks = await _send(
        openRouter({'aspect_ratio': '16:9', 'resolution': '2K'}),
        'openai/gpt-image-2',
        images: [ref.path],
      );
      expect(server.paths.single, '/v1/images');
      final body = server.bodies.single;
      expect(body['aspect_ratio'], '16:9');
      expect(body['resolution'], '2K');
      expect(body.containsKey('size'), isFalse);
      final refs = body['input_references'] as List;
      expect(refs.single['type'], 'image_url');
      expect(
        (refs.single['image_url'] as Map)['url'],
        'data:image/png;base64,${base64Encode(const [9, 9])}',
      );
      expect(chunks.firstImageUri, endsWith('.webp'));
    });

    test('panel parameters come from OpenRouter\'s list', () {
      final cfg = openRouter(const {});
      expect(ImageGenParams.specsFor(cfg, 'openai/gpt-image-2').keys, [
        'aspect_ratio',
        'resolution',
      ]);
      expect(ImageGenParams.maxReferences(cfg, 'openai/gpt-image-2'), 2);
    });
  });

  group('Gemini requests', () {
    test('ratio and resolution go into imageConfig', () async {
      final bodies = <Map<String, dynamic>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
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
      ProviderConfig gemini(Map<String, dynamic> overrides) => ProviderConfig(
        id: 'Gem',
        enabled: true,
        name: 'Gem',
        apiKey: 'test-key',
        baseUrl: 'http://${server.address.address}:${server.port}/v1beta',
        providerType: ProviderKind.google,
        modelOverrides: overrides,
      );
      const model = 'gemini-3.1-flash-image';
      await _send(
        gemini(_params(model, {'aspect_ratio': '16:9', 'resolution': '2K'})),
        model,
      );
      await _send(gemini(const {}), model);
      final config = bodies.first['generationConfig'] as Map;
      expect(config['imageConfig'], {'aspectRatio': '16:9', 'imageSize': '2K'});
      expect(config['responseModalities'], ['TEXT', 'IMAGE']);
      expect(
        (bodies.last['generationConfig'] as Map).containsKey('imageConfig'),
        isFalse,
      );
    });
  });
}
