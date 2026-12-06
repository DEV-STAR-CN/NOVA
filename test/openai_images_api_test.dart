import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:Kelivo/core/models/image_context.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/request_image_context.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_params.dart';
import 'package:Kelivo/core/utils/multimodal_input_utils.dart';
import 'package:Kelivo/utils/sandbox_path_resolver.dart';
import 'support/collect_generation.dart';

ProviderConfig _openAiConfig(String baseUrl, {bool useResponseApi = false}) {
  return ProviderConfig(
    id: 'OpenAITest',
    enabled: true,
    name: 'OpenAITest',
    apiKey: 'test-key',
    baseUrl: baseUrl,
    providerType: ProviderKind.openai,
    useResponseApi: useResponseApi,
  );
}

String _baseUrl(HttpServer server) {
  return 'http://${server.address.address}:${server.port}/v1';
}

Future<List<int>> _readBytes(HttpRequest request) async {
  final chunks = <int>[];
  await for (final chunk in request) {
    chunks.addAll(chunk);
  }
  return chunks;
}

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.path);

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

void main() {
  group('OpenAI Images API', () {
    test('Creation-only routes do not fall through to chat', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      server.listen((request) async {
        requests.add(request.uri.path);
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"choices":[{"message":{"content":"chat"}}]}');
        await request.response.close();
      });
      const modelId = 'fal-ai/flux/schnell';
      final config = _openAiConfig(_baseUrl(server)).copyWith(
        id: 'fal',
        modelOverrides: {
          modelId: {'type': 'image'},
        },
      );
      expect(
        ChatApiService.supportsOpenAIImagesApiRouting(config, modelId),
        isFalse,
      );
      expect(
        ChatApiService.supportsOpenAIImagesApiRouting(
          config.copyWith(imageProtocol: 'openai'),
          modelId,
        ),
        isTrue,
      );
      Future<List<StreamChunk>> dispatch({required bool allowImages}) =>
          ChatApiService.sendMessageStream(
            config: config,
            modelId: modelId,
            messages: const [
              {'role': 'user', 'content': 'draw a cat'},
            ],
            allowImagesApiRouting: allowImages,
            stream: false,
          ).toList();
      await expectLater(dispatch(allowImages: true), throwsUnsupportedError);
      expect(requests, isEmpty);
      await expectLater(dispatch(allowImages: false), throwsUnsupportedError);
      expect(requests, isEmpty);
    });

    for (final openRouter in [false, true]) {
      final route = openRouter ? 'OpenRouter' : 'OpenAI';
      test(
        '$route projects only authorized original reference bytes',
        () async {
          final tempDir = await Directory.systemTemp.createTemp(
            'nova_legacy_refs_',
          );
          SandboxPathResolver.debugSetDirs(docsDir: tempDir.path);
          addTearDown(() async {
            SandboxPathResolver.debugSetDirs();
            await tempDir.delete(recursive: true);
          });
          const originalBytes = [0, 17, 127, 128, 255];
          final original = File(
            '${tempDir.path}/generations/batch/artwork.png',
          );
          await original.create(recursive: true);
          await original.writeAsBytes(originalBytes);
          final image = ChatContextImage(
            identity: const ContextImageIdentity('user-turn', 'part:0'),
            uri: 'kelivo-file:///generations/batch/artwork.png',
            source: ContextImageSource.user,
            mime: 'image/png',
            label: 'Original',
          );
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          final requests = <({String path, String mime, List<int> bytes})>[];
          server.listen((request) async {
            requests.add((
              path: request.uri.path,
              mime: request.headers.contentType?.mimeType ?? '',
              bytes: await _readBytes(request),
            ));
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              '{"data":[{"url":"https://example.com/out.png"}]}',
            );
            await request.response.close();
          });
          final config = _openAiConfig(
            _baseUrl(server),
          ).copyWith(imageProtocol: openRouter ? 'openrouter' : null);
          Future<void> dispatch({
            bool? ownsImage,
            String owner = 'user-turn',
            String? reference,
          }) async {
            final context = ownsImage == null
                ? null
                : RequestImageContext(
                    settings: const ImageContextSettings(automatic: false),
                    images: [image],
                    latestUserId: 'user-turn',
                    ownsCreationImage: (uri) async =>
                        ownsImage && uri == image.uri,
                  );
            await ChatApiService.sendMessageStream(
              allowImagesApiRouting: true,
              config: config,
              modelId: 'gpt-image-2',
              messages: [
                {
                  'role': 'user',
                  'content': 'Edit this original',
                  imageContextOwnerKey: owner,
                  multimodalInternalMediaPathsKey: [
                    encodeInternalMediaRef(
                      uri: reference ?? image.reference,
                      mime: 'image/png',
                    ),
                  ],
                },
              ],
              imageContext: context,
              stream: false,
            ).drain<void>();
          }

          await dispatch(ownsImage: true);
          final valid = requests.single;
          if (openRouter) {
            expect(valid.path, '/v1/images/generations');
            final body = jsonDecode(utf8.decode(valid.bytes)) as Map;
            final refs = body['input_references'] as List;
            final url = refs.single['image_url']['url'] as String;
            expect(
              UriData.parse(url).contentAsBytes(),
              orderedEquals(originalBytes),
            );
          } else {
            expect(valid.path, '/v1/images/edits');
            expect(valid.mime, 'multipart/form-data');
            final body = latin1.decode(valid.bytes);
            expect(body, contains('name="image[]"'));
            expect(
              body,
              contains('\r\n\r\n${latin1.decode(originalBytes)}\r\n'),
            );
          }
          expect(
            latin1.decode(valid.bytes),
            isNot(contains('kelivo-image-ref:')),
          );

          await dispatch();
          await dispatch(reference: image.uri);
          await dispatch(ownsImage: false);
          await dispatch(ownsImage: true, owner: 'other-turn');
          expect(requests, hasLength(5));
          for (final omitted in requests.skip(1)) {
            expect(omitted.path, '/v1/images/generations');
            expect(omitted.mime, ContentType.json.mimeType);
            final raw = utf8.decode(omitted.bytes);
            expect(raw, isNot(contains('kelivo-image-ref:')));
            expect(raw, isNot(contains('input_references')));
            expect(raw, isNot(contains('kelivo-file:')));
          }
        },
      );
    }

    for (final revoke in [false, true]) {
      test(
        revoke
            ? 'stops size fallback when the reference is revoked'
            : 'retries size fallback with the still-owned reference',
        () async {
          final tempDir = await Directory.systemTemp.createTemp(
            'nova_edit_retry_',
          );
          SandboxPathResolver.debugSetDirs(docsDir: tempDir.path);
          addTearDown(() async {
            SandboxPathResolver.debugSetDirs();
            await tempDir.delete(recursive: true);
          });
          const bytes = [0, 17, 127, 128, 255];
          final original = File(
            '${tempDir.path}/generations/batch/artwork.png',
          );
          await original.create(recursive: true);
          await original.writeAsBytes(bytes);
          final image = ChatContextImage(
            identity: const ContextImageIdentity('user-turn', 'part:0'),
            uri: 'kelivo-file:///generations/batch/artwork.png',
            source: ContextImageSource.user,
            mime: 'image/png',
            label: 'Original',
          );
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          var ownsImage = true;
          var rechecked = false;
          final requests = <({String path, String mime, String body})>[];
          server.listen((request) async {
            requests.add((
              path: request.uri.path,
              mime: request.headers.contentType?.mimeType ?? '',
              body: latin1.decode(await _readBytes(request)),
            ));
            request.response.headers.contentType = ContentType.json;
            if (requests.length == 1) {
              if (revoke) ownsImage = false;
              request.response.statusCode = 422;
              request.response.write('{"error":"unsupported size"}');
            } else {
              request.response.write(
                '{"data":[{"url":"https://example.com/out.png"}]}',
              );
            }
            await request.response.close();
          });
          const modelId = 'gpt-image-2';
          final config = _openAiConfig(_baseUrl(server)).copyWith(
            id: 'EditSizeFallback-$revoke',
            modelOverrides: {
              modelId: {
                ImageGenParams.overrideKey: {'aspect_ratio': '3:2'},
              },
            },
          );
          final result = ChatApiService.sendMessageStream(
            allowImagesApiRouting: true,
            config: config,
            modelId: modelId,
            messages: [
              {
                'role': 'user',
                'content': 'Edit this original',
                imageContextOwnerKey: image.identity.messageId,
                multimodalInternalMediaPathsKey: [
                  encodeInternalMediaRef(
                    uri: image.reference,
                    mime: 'image/png',
                  ),
                ],
              },
            ],
            imageContext: RequestImageContext(
              settings: const ImageContextSettings(automatic: false),
              images: [image],
              latestUserId: image.identity.messageId,
              ownsCreationImage: (uri) async {
                if (requests.isNotEmpty) rechecked = true;
                return ownsImage && uri == image.uri;
              },
            ),
            stream: false,
          ).toList();
          if (revoke) {
            await expectLater(
              result,
              throwsA(
                isA<StateError>().having(
                  (e) => e.message,
                  'message',
                  contains('reference image changed or is no longer available'),
                ),
              ),
            );
            expect(requests, hasLength(1));
          } else {
            expect((await result).firstImageUri, 'https://example.com/out.png');
            expect(requests, hasLength(2));
            expect(
              requests.last.body,
              contains('name="aspect_ratio"\r\n\r\n3:2'),
            );
            expect(requests.last.body, isNot(contains('name="size"')));
          }
          expect(rechecked, isTrue);
          expect(requests.first.body, contains('name="size"'));
          for (final request in requests) {
            expect(request.path, '/v1/images/edits');
            expect(request.mime, 'multipart/form-data');
            expect(request.body, contains('name="image[]"'));
            expect(
              request.body,
              contains('\r\n\r\n${latin1.decode(bytes)}\r\n'),
            );
          }
        },
      );
    }

    test('routes image model without input images to generations', () async {
      late Uri requestUri;
      late Map<String, dynamic> requestBody;
      late String? authorization;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestUri = request.uri;
        authorization = request.headers.value(HttpHeaders.authorizationHeader);
        requestBody =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/generated.png'},
            ],
            'usage': {'input_tokens': 3, 'output_tokens': 5},
          }),
        );
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: const [
          {'role': 'user', 'content': 'draw a tabby cat'},
        ],
        stream: false,
      ).toList();

      expect(requestUri.path, '/v1/images/generations');
      expect(authorization, 'Bearer test-key');
      expect(requestBody['model'], 'gpt-image-2');
      expect(requestBody['prompt'], 'draw a tabby cat');
      expect(chunks.firstImageUri, 'https://example.com/generated.png');
      expect(chunks.lastUsage?.totalTokens, 8);
    });

    test(
      'routes image models to Images API even when Responses is enabled',
      () async {
        late Uri requestUri;
        late Map<String, dynamic> requestBody;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          await server.close(force: true);
        });

        server.listen((request) async {
          requestUri = request.uri;
          requestBody =
              jsonDecode(await utf8.decoder.bind(request).join())
                  as Map<String, dynamic>;
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'data': [
                {'url': 'https://example.com/generated.png'},
              ],
            }),
          );
          await request.response.close();
        });

        await ChatApiService.sendMessageStream(
          allowImagesApiRouting: true,
          config: _openAiConfig(_baseUrl(server), useResponseApi: true),
          modelId: 'gpt-image-2',
          messages: const [
            {'role': 'user', 'content': 'generate an empty image'},
          ],
          stream: false,
        ).toList();

        expect(requestUri.path, '/v1/images/generations');
        expect(requestBody['model'], 'gpt-image-2');
        expect(requestBody.containsKey('input'), isFalse);
        expect(requestBody.containsKey('stream'), isFalse);
      },
    );

    test('routes Agnes image models to generations', () async {
      late Uri requestUri;
      late Map<String, dynamic> requestBody;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestUri = request.uri;
        requestBody =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/agnes-generated.png'},
            ],
          }),
        );
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server), useResponseApi: true),
        modelId: 'agnes-image-2.1-flash',
        messages: const [
          {'role': 'user', 'content': 'draw a clean app icon'},
        ],
        stream: false,
      ).toList();

      expect(requestUri.path, '/v1/images/generations');
      expect(requestBody['model'], 'agnes-image-2.1-flash');
      expect(requestBody['prompt'], 'draw a clean app icon');
      expect(chunks.firstImageUri, contains('agnes-generated.png'));
    });

    test('standalone media is rejected by default before dispatch', () async {
      var dispatched = false;
      for (final (kind, modelId, type) in const [
        (ProviderKind.openai, 'gpt-image-2', 'image'),
        (ProviderKind.openai, 'separate-video', 'video'),
        (ProviderKind.google, 'gemini-2.5-flash-image', 'image'),
      ]) {
        final config =
            _openAiConfig(
              'http://127.0.0.1:1/v1',
              useResponseApi: true,
            ).copyWith(
              providerType: kind,
              modelOverrides: {
                modelId: {'type': type},
              },
            );
        const messages = [
          {'role': 'user', 'content': 'draw a cat'},
        ];
        await expectLater(
          ChatApiService.sendMessageStream(
            config: config,
            modelId: modelId,
            messages: messages,
            onRequestDispatched: () => dispatched = true,
          ).toList(),
          throwsUnsupportedError,
        );
        await expectLater(
          ChatApiService.generateMessage(
            config: config,
            modelId: modelId,
            messages: messages,
          ),
          throwsUnsupportedError,
        );
      }
      expect(dispatched, isFalse);
    });

    test('routes image model with input image to edits multipart', () async {
      late Uri requestUri;
      late String contentType;
      late String requestBody;
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openai_image_edit_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final inputImage = File('${tempDir.path}/source.png');
      await inputImage.writeAsBytes(const [1, 2, 3, 4]);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestUri = request.uri;
        contentType = request.headers.contentType?.mimeType ?? '';
        requestBody = latin1.decode(await _readBytes(request));
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/edited.png'},
            ],
          }),
        );
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: const [
          {'role': 'user', 'content': 'make the background blue'},
        ],
        userImagePaths: [inputImage.path],
        stream: false,
      ).toList();

      expect(requestUri.path, '/v1/images/edits');
      expect(contentType, 'multipart/form-data');
      expect(requestBody, contains('name="model"'));
      expect(requestBody, contains('gpt-image-2'));
      expect(requestBody, contains('name="prompt"'));
      expect(requestBody, contains('make the background blue'));
      expect(requestBody, contains('name="image[]"'));
      expect(requestBody, contains('content-type: image/png'));
      expect(requestBody, contains('filename="source.png"'));
      expect(chunks.firstImageUri, 'https://example.com/edited.png');
    });

    test('sets jpeg content type for jpg image edit uploads', () async {
      late String requestBody;
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openai_jpeg_edit_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final inputImage = File('${tempDir.path}/source.jpg');
      await inputImage.writeAsBytes(const [1, 2, 3, 4]);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestBody = latin1.decode(await _readBytes(request));
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/edited.jpg'},
            ],
          }),
        );
        await request.response.close();
      });

      await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: const [
          {'role': 'user', 'content': 'make it cinematic'},
        ],
        userImagePaths: [inputImage.path],
        stream: false,
      ).toList();

      expect(requestBody, contains('filename="source.jpg"'));
      expect(requestBody, contains('content-type: image/jpeg'));
    });

    test('routes structured user input images to edits multipart', () async {
      late Uri requestUri;
      late String contentType;
      late String requestBody;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestUri = request.uri;
        contentType = request.headers.contentType?.mimeType ?? '';
        requestBody = latin1.decode(await _readBytes(request));
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/structured-edit.png'},
            ],
          }),
        );
        await request.response.close();
      });

      await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: const [
          {
            'role': 'user',
            'content': [
              {'type': 'input_text', 'text': 'make the background blue'},
              {
                'type': 'input_image',
                'input_image': {
                  'type': 'base64',
                  'media_type': 'image/png',
                  'data': ['AQIDBA=='],
                },
              },
            ],
          },
        ],
        stream: false,
      ).toList();

      expect(requestUri.path, '/v1/images/edits');
      expect(contentType, 'multipart/form-data');
      expect(requestBody, contains('name="prompt"'));
      expect(requestBody, contains('make the background blue'));
      expect(requestBody, contains('name="image[]"'));
      expect(requestBody, contains('content-type: image/png'));
    });

    test('prefers structured media mime over bare userImagePaths', () async {
      late String requestBody;
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openai_structured_mime_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      // Extension implies png; structured mime should win as jpeg.
      final inputImage = File('${tempDir.path}/source.png');
      await inputImage.writeAsBytes(const [1, 2, 3, 4]);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestBody = latin1.decode(await _readBytes(request));
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/structured-mime-edit.png'},
            ],
          }),
        );
        await request.response.close();
      });

      await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: [
          {
            'role': 'user',
            'content': 'make the background blue',
            multimodalInternalMediaPathsKey: [
              encodeInternalMediaRef(uri: inputImage.path, mime: 'image/jpeg'),
            ],
          },
        ],
        userImagePaths: [inputImage.path],
        stream: false,
      ).toList();

      expect(requestBody, contains('name="image[]"'));
      expect(requestBody, contains('content-type: image/jpeg'));
      expect(requestBody, isNot(contains('content-type: image/png')));
    });

    test('routes multimodalInternalMediaPathsKey to edits multipart', () async {
      late Uri requestUri;
      late String contentType;
      late String requestBody;
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openai_media_paths_edit_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final inputImage = File('${tempDir.path}/source.png');
      await inputImage.writeAsBytes(const [1, 2, 3, 4]);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestUri = request.uri;
        contentType = request.headers.contentType?.mimeType ?? '';
        requestBody = latin1.decode(await _readBytes(request));
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/media-paths-edit.png'},
            ],
          }),
        );
        await request.response.close();
      });

      await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: [
          {
            'role': 'user',
            'content': 'make the background blue',
            multimodalInternalMediaPathsKey: [inputImage.path],
          },
        ],
        stream: false,
      ).toList();

      expect(requestUri.path, '/v1/images/edits');
      expect(contentType, 'multipart/form-data');
      expect(requestBody, contains('name="prompt"'));
      expect(requestBody, contains('make the background blue'));
      expect(requestBody, contains('name="image[]"'));
      expect(requestBody, contains('filename="source.png"'));
      expect(requestBody, contains('content-type: image/png'));
    });

    test('skips non-image structured media refs for /images/edits', () async {
      late Uri requestUri;
      late String contentType;
      late String requestBody;
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openai_non_image_refs_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final png = File('${tempDir.path}/keep.png');
      final mp3 = File('${tempDir.path}/skip.mp3');
      final mp4 = File('${tempDir.path}/skip.mp4');
      final octet = File('${tempDir.path}/skip.bin');
      await png.writeAsBytes(const [1, 2, 3, 4]);
      await mp3.writeAsBytes(const [9, 9, 9]);
      await mp4.writeAsBytes(const [8, 8, 8]);
      await octet.writeAsBytes(const [7, 7, 7]);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestUri = request.uri;
        contentType = request.headers.contentType?.mimeType ?? '';
        requestBody = latin1.decode(await _readBytes(request));
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/filtered-edit.png'},
            ],
          }),
        );
        await request.response.close();
      });

      await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: [
          {
            'role': 'user',
            'content': 'edit using only the image',
            multimodalInternalMediaPathsKey: [
              encodeInternalMediaRef(uri: png.path, mime: 'image/png'),
              encodeInternalMediaRef(uri: mp3.path, mime: 'audio/mpeg'),
              encodeInternalMediaRef(uri: mp4.path, mime: 'video/mp4'),
              encodeInternalMediaRef(
                uri: octet.path,
                mime: 'application/octet-stream',
              ),
            ],
          },
        ],
        stream: false,
      ).toList();

      expect(requestUri.path, '/v1/images/edits');
      expect(contentType, 'multipart/form-data');
      expect(requestBody, contains('name="image[]"'));
      expect(requestBody, contains('filename="keep.png"'));
      expect(requestBody, contains('content-type: image/png'));
      expect(requestBody, isNot(contains('skip.mp3')));
      expect(requestBody, isNot(contains('skip.mp4')));
      expect(requestBody, isNot(contains('skip.bin')));
      expect(requestBody, isNot(contains('audio/mpeg')));
      expect(requestBody, isNot(contains('video/mp4')));
      expect(requestBody, isNot(contains('application/octet-stream')));
    });

    test('non-image-only structured refs do not force /images/edits', () async {
      late Uri requestUri;
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openai_audio_only_refs_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final mp3 = File('${tempDir.path}/only.mp3');
      await mp3.writeAsBytes(const [9, 9, 9]);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestUri = request.uri;
        await request.drain<void>();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/generations.png'},
            ],
          }),
        );
        await request.response.close();
      });

      await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: [
          {
            'role': 'user',
            'content': 'draw something',
            multimodalInternalMediaPathsKey: [
              encodeInternalMediaRef(uri: mp3.path, mime: 'audio/mpeg'),
              encodeInternalMediaRef(
                uri: 'data:video/mp4;base64,AAAA',
                mime: 'video/mp4',
              ),
            ],
          },
        ],
        stream: false,
      ).toList();

      expect(requestUri.path, '/v1/images/generations');
    });

    test('literal [image:...] markers are not used as edit inputs', () async {
      late Uri requestUri;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestUri = request.uri;
        await request.drain<void>();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {'url': 'https://example.com/generated.png'},
            ],
          }),
        );
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: const [
          {
            'role': 'user',
            'content': 'draw a cat [image:data:image/png;base64,AQIDBA==]',
          },
        ],
        stream: false,
      ).toList();

      // Marker text must not force edits; generations path is used instead.
      expect(requestUri.path, '/v1/images/generations');
      expect(chunks.firstImageUri, 'https://example.com/generated.png');
    });

    test('rejects dall-e-3 edits before sending a request', () async {
      await expectLater(
        ChatApiService.sendMessageStream(
          allowImagesApiRouting: true,
          config: _openAiConfig('http://127.0.0.1:9/v1'),
          modelId: 'dall-e-3',
          messages: const [
            {'role': 'user', 'content': 'edit this image'},
          ],
          userImagePaths: const ['/tmp/source.png'],
          stream: false,
        ).toList(),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.message,
            'message',
            contains('does not support image edits'),
          ),
        ),
      );
    });

    test('saves base64 image responses with requested output format', () async {
      late Map<String, dynamic> requestBody;
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openai_b64_output_',
      );
      final previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
      SandboxPathResolver.debugSetDirs(docsDir: tempDir.path);
      addTearDown(() async {
        PathProviderPlatform.instance = previousPathProvider;
        SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        requestBody =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': [
              {
                'b64_json': base64Encode(const [1, 2, 3, 4]),
              },
            ],
          }),
        );
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        allowImagesApiRouting: true,
        config: _openAiConfig(_baseUrl(server)),
        modelId: 'gpt-image-2',
        messages: const [
          {'role': 'user', 'content': 'draw a tabby cat'},
        ],
        extraBody: const {'output_format': 'webp'},
        stream: false,
      ).toList();

      final imageUri = chunks.firstImageUri!;
      expect(requestBody['output_format'], 'webp');
      expect(imageUri, startsWith('kelivo-file:///'));
      expect(imageUri.endsWith('.webp'), isTrue);
      final imagePath = SandboxPathResolver.fix(imageUri);
      expect(await File(imagePath).readAsBytes(), const [1, 2, 3, 4]);
    });

    test(
      'throws instead of rendering null when base64 image save fails',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'kelivo_openai_b64_failure_',
        );
        final previousPathProvider = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
        SandboxPathResolver.debugSetDirs(docsDir: tempDir.path);
        addTearDown(() async {
          PathProviderPlatform.instance = previousPathProvider;
          SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          await server.close(force: true);
        });

        server.listen((request) async {
          await request.drain<void>();
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'data': [
                {'b64_json': 'not valid base64'},
              ],
            }),
          );
          await request.response.close();
        });

        await expectLater(
          ChatApiService.sendMessageStream(
            allowImagesApiRouting: true,
            config: _openAiConfig(_baseUrl(server)),
            modelId: 'gpt-image-2',
            messages: const [
              {'role': 'user', 'content': 'draw a tabby cat'},
            ],
            stream: false,
          ).toList(),
          throwsA(
            isA<FileSystemException>().having(
              (error) => error.message,
              'message',
              contains('Failed to save OpenAI Images API base64 image'),
            ),
          ),
        );
      },
    );

    test(
      'uses structured assistant image as edit input for follow-up turns',
      () async {
        late Uri requestUri;
        late String contentType;
        late String requestBody;
        final tempDir = await Directory.systemTemp.createTemp(
          'kelivo_openai_assistant_image_edit_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        final generatedImage = File('${tempDir.path}/generated.png');
        await generatedImage.writeAsBytes(const [1, 2, 3, 4]);

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          await server.close(force: true);
        });

        server.listen((request) async {
          requestUri = request.uri;
          contentType = request.headers.contentType?.mimeType ?? '';
          requestBody = latin1.decode(await _readBytes(request));
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'data': [
                {'url': 'https://example.com/follow-up-edit.png'},
              ],
            }),
          );
          await request.response.close();
        });

        final chunks = await ChatApiService.sendMessageStream(
          allowImagesApiRouting: true,
          config: _openAiConfig(_baseUrl(server)),
          modelId: 'gpt-image-2',
          messages: [
            const {'role': 'user', 'content': 'draw a landscape'},
            {
              'role': 'assistant',
              'content': '',
              multimodalInternalMediaPathsKey: [
                encodeInternalMediaRef(
                  uri: generatedImage.path,
                  mime: 'image/png',
                ),
              ],
            },
            const {'role': 'user', 'content': 'add a dragon'},
          ],
          stream: false,
        ).toList();

        expect(requestUri.path, '/v1/images/edits');
        expect(contentType, 'multipart/form-data');
        expect(requestBody, contains('name="image[]"'));
        expect(requestBody, contains('filename="generated.png"'));
        expect(requestBody, contains('add a dragon'));
        expect(chunks.firstImageUri, 'https://example.com/follow-up-edit.png');
      },
    );

    test(
      'uses the latest assistant image as edit input for follow-up turns',
      () async {
        late Uri requestUri;
        late String contentType;
        late String requestBody;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          await server.close(force: true);
        });

        server.listen((request) async {
          requestUri = request.uri;
          contentType = request.headers.contentType?.mimeType ?? '';
          requestBody = latin1.decode(await _readBytes(request));
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'data': [
                {'url': 'https://example.com/follow-up-edit.png'},
              ],
            }),
          );
          await request.response.close();
        });

        final chunks = await ChatApiService.sendMessageStream(
          allowImagesApiRouting: true,
          config: _openAiConfig(_baseUrl(server)),
          modelId: 'gpt-image-2',
          messages: const [
            {'role': 'user', 'content': 'draw a tabby cat'},
            {
              'role': 'assistant',
              'content': '![image](data:image/png;base64,AQIDBA==)',
            },
            {'role': 'user', 'content': 'make it realistic'},
          ],
          stream: false,
        ).toList();

        expect(requestUri.path, '/v1/images/edits');
        expect(contentType, 'multipart/form-data');
        expect(requestBody, contains('name="image[]"'));
        expect(requestBody, contains('make it realistic'));
        expect(requestBody, isNot(contains('draw a tabby cat')));
        expect(requestBody, isNot(contains('Original image request:')));
        expect(requestBody, isNot(contains('Edit request:')));
        expect(chunks.firstImageUri, 'https://example.com/follow-up-edit.png');
      },
    );

    test(
      'throws useful exception on non-success Images API response',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          await server.close(force: true);
        });

        server.listen((request) async {
          await request.drain<void>();
          request.response.statusCode = HttpStatus.badRequest;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'error': 'bad image request'}));
          await request.response.close();
        });

        expect(
          ChatApiService.sendMessageStream(
            allowImagesApiRouting: true,
            config: _openAiConfig(_baseUrl(server)),
            modelId: 'gpt-image-2',
            messages: const [
              {'role': 'user', 'content': 'draw'},
            ],
            stream: false,
          ).toList(),
          throwsA(
            isA<HttpException>().having(
              (error) => error.message,
              'message',
              contains('HTTP 400'),
            ),
          ),
        );
      },
    );
  });

  group('OpenAI Responses image generation', () {
    test('renders OpenRouter imageUrl and imageB64 outputs', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openrouter_responses_image_',
      );
      final previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
      SandboxPathResolver.debugSetDirs(docsDir: tempDir.path);
      addTearDown(() async {
        PathProviderPlatform.instance = previousPathProvider;
        SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'output_text': 'Done',
            'output': [
              {
                'type': 'openrouter:image_generation',
                'imageUrl': 'https://example.com/generated.png',
              },
              {
                'type': 'openrouter:image_generation',
                'imageB64': base64Encode(const [1, 2, 3, 4]),
              },
            ],
            'usage': {'input_tokens': 1, 'output_tokens': 1},
          }),
        );
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        config: _openAiConfig(_baseUrl(server), useResponseApi: true),
        modelId: 'gpt-5.6-luna',
        messages: const [
          {'role': 'user', 'content': 'draw a cat'},
        ],
        stream: false,
      ).toList();

      expect(chunks.joinedContent, contains('Done'));
      final imageUris = chunks
          .whereType<ImageSnapshot>()
          .map((chunk) => chunk.data)
          .toList();
      // Remote URLs pass through untouched; base64 is saved to a local file.
      expect(imageUris, contains('https://example.com/generated.png'));
      final imageUri = imageUris.singleWhere(
        (uri) => uri.startsWith('kelivo-file:///'),
      );
      expect(imageUri, startsWith('kelivo-file:///'));
      expect(imageUri.endsWith('.png'), isTrue);
      expect(
        await File(SandboxPathResolver.fix(imageUri)).readAsBytes(),
        const [1, 2, 3, 4],
      );
      expect(chunks.isGenerationDone, isTrue);
    });

    test('emits Image events from non-stream output array', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openrouter_responses_image_events_',
      );
      final previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
      SandboxPathResolver.debugSetDirs(docsDir: tempDir.path);
      addTearDown(() async {
        PathProviderPlatform.instance = previousPathProvider;
        SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'output_text': 'Done',
            'output': [
              {
                'type': 'openrouter:image_generation',
                'result':
                    'data:image/png;base64,${base64Encode(const [1, 2, 3, 4])}',
              },
            ],
            'usage': {'input_tokens': 1, 'output_tokens': 1},
          }),
        );
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        config: _openAiConfig(_baseUrl(server), useResponseApi: true),
        modelId: 'gpt-5.6-luna',
        messages: const [
          {'role': 'user', 'content': 'draw a cat'},
        ],
        stream: false,
      ).toList();

      expect(chunks.whereType<ImageStart>(), hasLength(1));
      expect(chunks.whereType<ImageStart>().single.mimeType, 'image/png');
      final uri = chunks.whereType<ImageSnapshot>().single.data;
      expect(uri, startsWith('kelivo-file:///'));
      expect(uri.endsWith('.png'), isTrue);
      expect(chunks.whereType<ImageEnd>(), hasLength(1));
      expect(chunks.whereType<TextDelta>().single.text, 'Done');
      expect(chunks.whereType<Finish>(), hasLength(1));
      expect(await File(SandboxPathResolver.fix(uri)).readAsBytes(), const [
        1,
        2,
        3,
        4,
      ]);
    });

    test('renders partial image when completed output is empty', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'kelivo_openai_responses_partial_image_',
      );
      final previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
      SandboxPathResolver.debugSetDirs(docsDir: tempDir.path);
      addTearDown(() async {
        PathProviderPlatform.instance = previousPathProvider;
        SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.headers.set('Transfer-Encoding', 'chunked');

        request.response.write(
          'data: ${jsonEncode({
            'type': 'response.output_item.added',
            'item': {'id': 'ig_1', 'type': 'image_generation_call', 'status': 'in_progress'},
            'output_index': 0,
          })}\n\n',
        );
        request.response.write(
          'data: ${jsonEncode({
            'type': 'response.image_generation_call.partial_image',
            'item_id': 'ig_1',
            'output_index': 0,
            'output_format': 'png',
            'partial_image_b64': base64Encode(const [1, 2, 3, 4]),
          })}\n\n',
        );
        request.response.write(
          'data: ${jsonEncode({
            'type': 'response.output_item.done',
            'item': {
              'id': 'msg_1',
              'type': 'message',
              'status': 'completed',
              'content': [
                {'type': 'output_text', 'text': ''},
              ],
              'role': 'assistant',
            },
            'output_index': 1,
          })}\n\n',
        );
        request.response.write(
          'data: ${jsonEncode({
            'type': 'response.completed',
            'response': {
              'output': [],
              'usage': {'input_tokens': 1, 'output_tokens': 1},
            },
          })}\n\n',
        );
        request.response.write('data: [DONE]\n\n');
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        config: _openAiConfig(_baseUrl(server), useResponseApi: true),
        modelId: 'gpt-5.5',
        messages: const [
          {'role': 'user', 'content': 'draw a puppy'},
        ],
      ).toList();

      expect(chunks.whereType<ImageStart>(), hasLength(1));
      expect(chunks.firstImageUri, base64Encode(const [1, 2, 3, 4]));
      expect(chunks.whereType<ImageEnd>(), hasLength(1));
      expect(chunks.isGenerationDone, isTrue);
    });

    test('renders streamed OpenRouter result URL', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });

      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.write(
          'data: ${jsonEncode({
            'type': 'response.output_item.done',
            'item': {'id': 'ig_1', 'type': 'openrouter:image_generation', 'status': 'completed', 'result': 'https://example.com/streamed.png'},
            'output_index': 0,
          })}\n\n',
        );
        request.response.write(
          'data: ${jsonEncode({
            'type': 'response.completed',
            'response': {
              'output': [],
              'usage': {'input_tokens': 1, 'output_tokens': 1},
            },
          })}\n\n',
        );
        request.response.write('data: [DONE]\n\n');
        await request.response.close();
      });

      final chunks = await ChatApiService.sendMessageStream(
        config: _openAiConfig(_baseUrl(server), useResponseApi: true),
        modelId: 'gpt-5.6-luna',
        messages: const [
          {'role': 'user', 'content': 'draw a skyline'},
        ],
      ).toList();

      expect(
        chunks.whereType<ImageSnapshot>().map((chunk) => chunk.data),
        contains('https://example.com/streamed.png'),
      );
      expect(chunks.isGenerationDone, isTrue);
    });
  });
}
