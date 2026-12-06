// Local fixtures: the image panel's request values reach the Creation adapters
// in each wire shape, and an explicit Creation control still wins.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:Kelivo/core/models/media_creation.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_params.dart';
import 'package:Kelivo/core/services/media/adapters/gemini_images.dart';
import 'package:Kelivo/core/services/media/adapters/openai_images.dart';
import 'package:Kelivo/core/services/media/adapters/openrouter_media.dart';
import 'package:Kelivo/core/services/media/media_adapter.dart';
import 'package:Kelivo/core/services/media/media_image_parameters.dart';
import 'package:Kelivo/core/services/media/media_request.dart';

ProviderConfig _relay(
  String base, {
  Map<String, dynamic> overrides = const {},
}) => ProviderConfig(
  id: 'Relay',
  enabled: true,
  name: 'Relay',
  apiKey: 'test-key',
  baseUrl: base,
  providerType: ProviderKind.openai,
  modelOverrides: overrides,
);

ProviderConfig _gemini(Map<String, dynamic> overrides) =>
    ProviderConfig.defaultsFor(
      'Gemini',
    ).copyWith(modelOverrides: overrides);

MediaContext _context(
  ProviderConfig provider,
  http.Client client, {
  bool fromChat = false,
}) => MediaContext(
  provider: provider,
  client: client,
  apiKey: 'fixture-key',
  cancelToken: CancelToken(),
  requestId: 'fixture',
  delay: (_) async {},
  fromChat: fromChat,
);

Map<String, dynamic> _imageResponse() => {
  'data': [
    {'b64_json': 'AQID'},
  ],
};

Map<String, dynamic> _geminiResponse(List<Map<String, dynamic>> parts) => {
  'candidates': [
    {
      'content': {'parts': parts},
    },
  ],
};

const _picked = <String, Object>{
  'aspect_ratio': '16:9',
  'resolution': '2K',
  'quality': 'high',
  'n': 3,
};

void main() {
  group('request shapes', () {
    test('OpenAI Images fields become one size, count stays a request field', () {
      const params = MediaImageParameters(
        ImageParamTarget.openAIImages,
        _picked,
        ImageSizeFormat.size,
      );
      expect(params.openAiFields(), {'size': '2048x1152', 'quality': 'high'});
      expect(params.count, 3);
    });

    test('a relay that takes raw fields keeps their own names', () {
      const params = MediaImageParameters(
        ImageParamTarget.openAIImages,
        _picked,
        ImageSizeFormat.raw,
      );
      expect(params.openAiFields(), {
        'aspect_ratio': '16:9',
        'resolution': '2K',
        'quality': 'high',
      });
    });

    test('a selected preset keeps its own text even when it matches a tier', () {
      const preset = MediaImageParameters(
        ImageParamTarget.openAIImages,
        {'aspect_ratio': '16:9', 'resolution': '2K'},
        ImageSizeFormat.size,
        resolutionPresets: ['2K'],
      );
      expect(preset.openAiFields(), {'size': '2K'});
      const native = MediaImageParameters(
        ImageParamTarget.openAIImages,
        {'aspect_ratio': '16:9', 'resolution': '2K'},
        ImageSizeFormat.size,
      );
      expect(native.openAiFields(), {'size': '2048x1152'});
    });

    test('OpenRouter keeps the picked and user-defined names', () {
      const params = MediaImageParameters(
        ImageParamTarget.openRouter,
        {
          'aspect_ratio': '16:9',
          'resolution': '2K',
          'quality': 'high',
          'n': 3,
          'style': 'vivid',
        },
        ImageSizeFormat.size,
      );
      expect(params.rawFields(), {
        'aspect_ratio': '16:9',
        'resolution': '2K',
        'quality': 'high',
        'style': 'vivid',
      });
    });

    test('Gemini maps ratio and resolution into imageConfig', () {
      const params = MediaImageParameters(
        ImageParamTarget.gemini,
        {'aspect_ratio': '3:4', 'resolution': '1K'},
        ImageSizeFormat.raw,
      );
      expect(params.geminiImageConfig(), {
        'aspectRatio': '3:4',
        'imageSize': '1K',
      });
      const automatic = MediaImageParameters(
        ImageParamTarget.gemini,
        {'aspect_ratio': 'auto'},
        ImageSizeFormat.raw,
      );
      expect(automatic.geminiImageConfig(), isNull);
    });

    test('Gemini sends user-defined parameters as generationConfig siblings', () {
      const params = MediaImageParameters(
        ImageParamTarget.gemini,
        {'aspect_ratio': '3:4', 'style': 'vivid'},
        ImageSizeFormat.raw,
      );
      expect(params.geminiExtraConfig(), {'style': 'vivid'});
    });

    test('stored panel values resolve for an image model', () {
      final cfg = _relay(
        'https://relay.test/v1',
        overrides: {
          'gpt-image-2': {
            ImageGenParams.overrideKey: {'quality': 'high', 'n': 2},
            ImageGenParams.customParamsKey: [
              {'key': 'style', 'value': 'vivid', 'enabled': true},
              {'key': 'seed', 'value': 7, 'enabled': false},
            ],
          },
        },
      );
      final params = MediaImageParameters.resolve(cfg, 'gpt-image-2');
      expect(params?.target, ImageParamTarget.openAIImages);
      expect(params?.sizeFormat, ImageSizeFormat.size);
      expect(params?.openAiFields(), {'quality': 'high', 'style': 'vivid'});
      expect(params?.count, 2);
    });

    test('a stored resolution preset resolves as a preset', () {
      final cfg = _relay(
        'https://relay.test/v1',
        overrides: {
          'gpt-image-2': {
            ImageGenParams.overrideKey: {
              'aspect_ratio': '16:9',
              'resolution': '2K',
            },
            ImageGenParams.resolutionPresetsKey: ['2K'],
          },
        },
      );
      final params = MediaImageParameters.resolve(cfg, 'gpt-image-2');
      expect(params?.resolutionPresets, ['2K']);
      expect(params?.openAiFields(), {'size': '2K'});
    });

    test('nothing set resolves to nothing', () {
      expect(
        MediaImageParameters.resolve(
          _relay('https://relay.test/v1'),
          'gpt-image-2',
        ),
        isNull,
      );
    });
  });

  group('adapter wire bodies', () {
    ProviderConfig relayWithPanel() => _relay(
      'https://gateway.test/v1',
      overrides: {
        'gpt-image-2': {
          ImageGenParams.overrideKey: {
            'aspect_ratio': '16:9',
            'resolution': '2K',
            'quality': 'high',
          },
        },
      },
    );

    test('OpenAI Images sends the panel size for a chat default', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode(_imageResponse()), 200);
      });
      await const OpenAiImagesAdapter()
          .generate(
            _context(relayWithPanel(), client, fromChat: true),
            const MediaRequest(
              modelId: 'gpt-image-2',
              mode: MediaMode.image,
              prompt: 'Draw',
            ),
          )
          .drain<void>();
      expect(body['size'], '2048x1152');
      expect(body['quality'], 'high');
      expect(body.containsKey('aspect_ratio'), isFalse);
      expect(body.containsKey('resolution'), isFalse);
    });

    test('OpenAI Images keeps an explicit Creation ratio over the panel', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode(_imageResponse()), 200);
      });
      await const OpenAiImagesAdapter()
          .generate(
            _context(relayWithPanel(), client),
            const MediaRequest(
              modelId: 'gpt-image-2',
              mode: MediaMode.image,
              prompt: 'Draw',
              aspectRatio: '3:2',
            ),
          )
          .drain<void>();
      expect(body['size'], '1536x1024');
      // A value the Creation request does not set still comes from the panel.
      expect(body['quality'], 'high');
    });

    test('an explicit Creation ratio wins even when it derives no size', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode(_imageResponse()), 200);
      });
      final provider = _relay(
        'https://gateway.test/v1',
        overrides: {
          'gpt-image-2.5': {
            ImageGenParams.overrideKey: {'aspect_ratio': '16:9'},
          },
        },
      );
      // gpt-image-2.5 has no built-in pixel size for 16:9, so the Creation
      // request itself sends no size.
      await const OpenAiImagesAdapter()
          .generate(
            _context(provider, client),
            const MediaRequest(
              modelId: 'gpt-image-2.5',
              mode: MediaMode.image,
              prompt: 'Draw',
              aspectRatio: '16:9',
            ),
          )
          .drain<void>();
      expect(body.containsKey('size'), isFalse);
      expect(body.containsKey('aspect_ratio'), isFalse);
      expect(body.containsKey('resolution'), isFalse);

      // The same model keeps the panel's ratio for a chat default.
      await const OpenAiImagesAdapter()
          .generate(
            _context(provider, client, fromChat: true),
            const MediaRequest(
              modelId: 'gpt-image-2.5',
              mode: MediaMode.image,
              prompt: 'Draw',
            ),
          )
          .drain<void>();
      expect(body['size'], '1824x1024');
    });

    test('an explicit Creation size and quality win over the panel', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode(_imageResponse()), 200);
      });
      await const OpenAiImagesAdapter()
          .generate(
            _context(relayWithPanel(), client),
            const MediaRequest(
              modelId: 'gpt-image-2',
              mode: MediaMode.image,
              prompt: 'Draw',
              parameters: {'size': '1K', 'quality': 'low'},
            ),
          )
          .drain<void>();
      expect(body['size'], '1024x1024');
      expect(body['quality'], 'low');
    });

    test('OpenRouter sends the panel names whatever target it stored', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode(_imageResponse()), 200);
      });
      await const OpenRouterMediaAdapter(MediaMode.image, null)
          .generate(
            _context(relayWithPanel(), client),
            const MediaRequest(
              modelId: 'gpt-image-2',
              mode: MediaMode.image,
              prompt: 'Draw',
            ),
          )
          .drain<void>();
      expect(body['aspect_ratio'], '16:9');
      expect(body['resolution'], '2K');
      expect(body.containsKey('size'), isFalse);
    });

    test('Gemini sends a preset size and user-defined parameters', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(
            _geminiResponse([
              {
                'inlineData': {'mimeType': 'image/png', 'data': 'AAAA'},
              },
            ]),
          ),
          200,
        );
      });
      final provider = _gemini({
        'gemini-nano-banana-2.1': {
          ImageGenParams.overrideKey: {
            'aspect_ratio': '3:4',
            'resolution': 'Portrait',
          },
          ImageGenParams.customParamsKey: [
            {'key': 'style', 'value': 'vivid', 'enabled': true},
          ],
          ImageGenParams.resolutionPresetsKey: ['Portrait'],
        },
      });
      expect(
        const GeminiImagesAdapter().capabilities(
          provider,
          'gemini-nano-banana-2.1',
        ).sizes,
        isNot(contains('Portrait')),
      );
      await const GeminiImagesAdapter()
          .generate(
            _context(provider, client),
            const MediaRequest(
              modelId: 'gemini-nano-banana-2.1',
              mode: MediaMode.image,
              prompt: 'Draw',
            ),
          )
          .drain<void>();
      final config = body['generationConfig'] as Map<String, dynamic>;
      expect(config['imageConfig'], {
        'aspectRatio': '3:4',
        'imageSize': 'Portrait',
      });
      expect(config['style'], 'vivid');
    });

    test('Imagen predict sends a preset size the model takes', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'predictions': [
              {'bytesBase64Encoded': 'AAAA', 'mimeType': 'image/png'},
            ],
          }),
          200,
        );
      });
      final provider = _gemini({
        'imagen-4.0-generate-001': {
          ImageGenParams.overrideKey: {
            'aspect_ratio': '4:3',
            'resolution': '2K',
          },
          ImageGenParams.resolutionPresetsKey: ['2K'],
        },
      });
      await const GeminiImagesAdapter()
          .generate(
            _context(provider, client),
            const MediaRequest(
              modelId: 'imagen-4.0-generate-001',
              mode: MediaMode.image,
              prompt: 'Draw',
            ),
          )
          .drain<void>();
      expect(body['parameters'], {
        'sampleCount': 1,
        'aspectRatio': '4:3',
        'sampleImageSize': '2K',
      });
    });

    test('Imagen predict passes through custom preset size verbatim', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'predictions': [
              {'bytesBase64Encoded': 'AAAA', 'mimeType': 'image/png'},
            ],
          }),
          200,
        );
      });
      final provider = _gemini({
        'imagen-4.0-generate-001': {
          ImageGenParams.overrideKey: {'resolution': '4K'},
          ImageGenParams.resolutionPresetsKey: ['4K'],
        },
      });
      await const GeminiImagesAdapter()
          .generate(
            _context(provider, client),
            const MediaRequest(
              modelId: 'imagen-4.0-generate-001',
              mode: MediaMode.image,
              prompt: 'Draw',
            ),
          )
          .drain<void>();
      expect(body['parameters'], {
        'sampleCount': 1,
        'sampleImageSize': '4K',
      });
    });
  });
}
