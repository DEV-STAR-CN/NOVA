import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/models/tool_schema_override.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/mcp_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/endpoint_latency_service.dart'
    show imageGenerationUrl;
import 'package:Kelivo/core/services/image_gen/image_gen_params.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_service_config.dart';
import 'package:Kelivo/core/services/mcp/mcp_tool_service.dart';
import 'package:Kelivo/core/services/memory/memory_prompts.dart';
import 'package:Kelivo/core/services/tools/built_in_tool_catalog.dart';
import 'package:Kelivo/core/services/tools/tool_schema_overrides.dart';
import 'package:Kelivo/features/chat/widgets/timeline_visibility.dart';
import 'package:Kelivo/features/home/services/built_in_tool_names.dart';
import 'package:Kelivo/features/home/services/image_generate_tool.dart';
import 'package:Kelivo/features/home/services/local_tools_service.dart';
import 'package:Kelivo/features/home/services/tool_approval_service.dart';
import 'package:Kelivo/features/home/services/tool_handler_service.dart';
import 'package:Kelivo/utils/mcp_structured_image.dart';
import 'package:Kelivo/utils/sandbox_path_resolver.dart';

import 'support/business_test_harness.dart';

/// A relay that records image requests and serves the image it returns.
class _Relay {
  _Relay._(this._server);

  final HttpServer _server;
  final bodies = <Map<String, dynamic>>[];
  final imageBytes = const [137, 80, 78, 71, 1, 2, 3];

  static Future<_Relay> start() async {
    final r = _Relay._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    r._server.listen((request) async {
      if (request.uri.path == '/files/out.png') {
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(r.imageBytes);
        await request.response.close();
        return;
      }
      r.bodies.add(
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>,
      );
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'data': [
            {'url': '${r.root}/files/out.png'},
          ],
        }),
      );
      await request.response.close();
    });
    return r;
  }

  String get root => 'http://${_server.address.address}:${_server.port}';

  Future<void> close() => _server.close(force: true);
}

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

ImageGenServiceConfig _service({
  String id = 's1',
  String name = 'OR group',
  String provider = 'Relay01',
  String url = 'https://relay.test/v1/images/generations',
  String model = 'gpt-image-2',
  bool enabled = true,
}) => ImageGenServiceConfig(
  id: id,
  name: name,
  providerName: provider,
  url: url,
  model: model,
  apiKey: 'test-key',
  enabled: enabled,
);

Map<String, dynamic> _json(String result) =>
    jsonDecode(result.split('\n').first) as Map<String, dynamic>;

String _description(List<Map<String, dynamic>> defs) =>
    (defs.single['function'] as Map)['description'] as String;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('registration', () {
    test('a local tool on every platform, editable in Tool descriptions', () {
      expect(LocalToolNames.all, contains(ImageGenerateTool.name));
      expect(BuiltInToolNames.all, contains(ImageGenerateTool.name));
      expect(
        LocalToolsService.isAvailableOnThisPlatform(ImageGenerateTool.name),
        isTrue,
      );
      expect(
        BuiltInToolCatalog.entries(
          lang: MemoryPromptLang.en,
          legacyMemoryMode: false,
        ).map((e) => e.name),
        contains(ImageGenerateTool.name),
      );
      // Only generating needs approval; looking a model up never does.
      expect(
        LocalToolNames.requiresUserApproval,
        isNot(contains('image_generate')),
      );
      expect(ImageGenerateTool.isGenerateCall({'generate_model': 'x'}), isTrue);
      expect(ImageGenerateTool.isGenerateCall({'search_model': 'x'}), isFalse);
    });
  });

  group('Available list', () {
    final defs = [ImageGenerateTool.definition];

    test('appended after the description; disabled services left out', () {
      final out = ImageGenerateTool.withAvailableList(defs, [
        _service(),
        _service(id: 's2', name: 'Off', enabled: false),
        _service(id: 's3', name: 'B', provider: 'OpenRouter01', model: 'm2'),
      ]);
      expect(
        _description(out),
        endsWith(
          '\n\nAvailable list: "OR group:Relay01/gpt-image-2", '
          '"B:OpenRouter01/m2"',
        ),
      );
      expect(_description(defs), ImageGenerateTool.description);
    });

    test('kept after a custom description', () {
      final custom = ToolSchemaOverrides.apply(defs, {
        ImageGenerateTool.name: const ToolSchemaOverride(
          description: 'Draw only when asked.',
        ),
      });
      final out = ImageGenerateTool.withAvailableList(custom, [_service()]);
      expect(
        _description(out),
        'Draw only when asked.\n\nAvailable list: "OR group:Relay01/gpt-image-2"',
      );
    });

    test('the tool is dropped while no service is usable', () {
      expect(
        ImageGenerateTool.withAvailableList(defs, [_service(enabled: false)]),
        isEmpty,
      );
      final others = [
        {
          'type': 'function',
          'function': {'name': 'search_web'},
        },
      ];
      expect(
        identical(
          ImageGenerateTool.withAvailableList(others, const []),
          others,
        ),
        isTrue,
      );
    });
  });

  group('provider config', () {
    test('relay address, image model type and parameters', () {
      final cfg = ImageGenerateTool.providerConfigFor(
        _service(url: 'https://relay.test/v1'),
        params: {'quality': 'high'},
      );
      expect(
        imageGenerationUrl(cfg),
        'https://relay.test/v1/images/generations',
      );
      expect(
        ImageGenParams.targetFor(cfg, 'gpt-image-2'),
        ImageParamTarget.openAIImages,
      );
      expect(ImageGenParams.valuesFor(cfg, 'gpt-image-2'), {'quality': 'high'});
    });

    test('OpenRouter by its address', () {
      final cfg = ImageGenerateTool.providerConfigFor(
        _service(url: 'https://openrouter.ai/api/v1/images', model: 'x/y'),
      );
      expect(imageGenerationUrl(cfg), 'https://openrouter.ai/api/v1/images');
      expect(ImageGenParams.targetFor(cfg, 'x/y'), ImageParamTarget.openRouter);
    });
  });

  group('handle', () {
    test(
      'search_model by name or provider/model returns the parameters',
      () async {
        for (final query in ['OR group', 'relay01/GPT-IMAGE-2']) {
          final result = _json(
            await ImageGenerateTool.handle(
              {'search_model': query},
              [_service()],
            ),
          );
          expect(
            result['model'],
            'OR group:Relay01/gpt-image-2',
            reason: query,
          );
          final params = result['parameters'] as Map;
          expect(params['aspect_ratio']['type'], 'enum');
          expect(params['quality']['values'], contains('high'));
          expect(result['max_reference_images'], 16);
        }
      },
    );

    test('unknown or disabled models list what is available', () async {
      final result = _json(
        await ImageGenerateTool.handle(
          {'generate_model': 'Off', 'prompt': 'a cat'},
          [_service(), _service(id: 's2', name: 'Off', enabled: false)],
        ),
      );
      expect(result['error'], 'unknown_model');
      expect(result['available'], ['OR group:Relay01/gpt-image-2']);

      final missing = _json(await ImageGenerateTool.handle({}, [_service()]));
      expect(missing['error'], 'missing_model');
    });

    test('bad input fails before anything is sent', () async {
      var sent = 0;
      Future<String> call(Map<String, dynamic> args) =>
          ImageGenerateTool.handle(
            {'generate_model': 'OR group', 'prompt': 'a cat', ...args},
            [_service()],
            send: (_, _, _, _) {
              sent++;
              return const Stream.empty();
            },
          );
      Future<String> code(Map<String, dynamic> args) async =>
          _json(await call(args))['error'] as String;

      expect(await code({'prompt': ' '}), 'missing_prompt');
      expect(await code({'params': 'x'}), 'invalid_params');
      expect(
        await code({
          'params': {'style': 'vivid'},
        }),
        'invalid_params',
      );
      expect(
        await code({
          'params': {'quality': 'ultra'},
        }),
        'invalid_params',
      );
      expect(
        await code({
          'params': {'n': 99},
        }),
        'invalid_params',
      );
      expect(
        await code({
          'reference_images': ['/data/user/0/secret.png'],
        }),
        'invalid_reference_images',
      );
      expect(
        await code({
          'reference_images': ['file:///etc/passwd'],
        }),
        'invalid_reference_images',
      );
      expect(
        await code({
          'reference_images': [
            for (var i = 0; i < 17; i++) 'https://x.test/$i.png',
          ],
        }),
        'too_many_reference_images',
      );
      expect(sent, 0);
    });

    group('with a relay', () {
      late _Relay relay;
      late Directory dir;
      late PathProviderPlatform previous;
      late HttpOverrides? previousHttp;

      setUp(() async {
        // The test binding answers every HttpClient request with 400; this
        // group talks to the local relay for real.
        previousHttp = HttpOverrides.current;
        HttpOverrides.global = null;
        relay = await _Relay.start();
        dir = await Directory.systemTemp.createTemp('nova_gen_');
        previous = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _FakePathProvider(dir.path);
        SandboxPathResolver.debugSetDirs(docsDir: dir.path);
      });

      tearDown(() async {
        ImageGenerateTool.onGenerated = null;
        HttpOverrides.global = previousHttp;
        await relay.close();
        PathProviderPlatform.instance = previous;
        SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
        await dir.delete(recursive: true);
      });

      test('generates, downloads the image and shows it on the card', () async {
        final generated = <ImageGenerateResult>[];
        ImageGenerateTool.onGenerated = generated.add;
        final service = _service(url: '${relay.root}/v1');

        final result = await ImageGenerateTool.handle(
          {
            'generate_model': 'Relay01/gpt-image-2',
            'prompt': 'a cat on a sofa',
            'params': {'aspect_ratio': '16:9', 'quality': 'high'},
          },
          [service],
        );

        final body = relay.bodies.single;
        expect(body['model'], 'gpt-image-2');
        expect(body['prompt'], 'a cat on a sofa');
        expect(body['size'], '1824x1024');
        expect(body['quality'], 'high');

        final summary = _json(result);
        expect(summary['status'], 'ok');
        expect(summary['images'], 1);
        expect(summary['params'], {'aspect_ratio': '16:9', 'quality': 'high'});

        final (text, images) = parseToolResultImages(result);
        expect(jsonDecode(text)['status'], 'ok');
        expect(images, hasLength(1));
        expect(images.single, isNot(startsWith('http')));
        final file = File(SandboxPathResolver.fix(images.single));
        expect(await file.readAsBytes(), relay.imageBytes);

        final record = generated.single;
        expect(record.service.id, 's1');
        expect(record.prompt, 'a cat on a sofa');
        expect(record.images, images);
      });
    });
  });

  group('tool handler', () {
    testWidgets('generating waits for approval while confirmation is on', (
      tester,
    ) async {
      final assistants = AssistantProvider(
        preferences: createBusinessTestPreferences(),
      );
      final settings = SettingsProvider(createBusinessTestPreferences());
      final approval = ToolApprovalService();
      addTearDown(assistants.dispose);
      addTearDown(settings.dispose);
      addTearDown(approval.dispose);
      await assistants.loaded;
      await settings.loaded;
      await settings.setImageGenServices([_service()]);
      // The handler re-reads the assistant before asking for approval, so the
      // assistant must exist in the provider and have the tool enabled.
      final assistantId = await assistants.addAssistant(name: 'A');
      await assistants.updateAssistant(
        assistants.getById(assistantId)!.copyWith(
          localToolIds: [LocalToolNames.imageGenerate],
        ),
      );
      final assistant = assistants.getById(assistantId)!;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsProvider>.value(value: settings),
            ChangeNotifierProvider<AssistantProvider>.value(value: assistants),
            ChangeNotifierProvider<McpProvider>(
              create: (_) =>
                  McpProvider(preferences: createBusinessTestPreferences()),
            ),
            ChangeNotifierProvider<McpToolService>(
              create: (_) => McpToolService(),
            ),
          ],
          child: const SizedBox.shrink(),
        ),
      );
      final service = ToolHandlerService(
        contextProvider: tester.element(find.byType(SizedBox)),
      );

      final defs = service.buildToolDefinitions(
        settings,
        assistant,
        'openai',
        'gpt-4.1',
        false,
        isToolModel: (_, _) => true,
      );
      final def = defs.singleWhere(
        (d) => (d['function'] as Map)['name'] == ImageGenerateTool.name,
      );
      expect(
        (def['function'] as Map)['description'],
        endsWith('Available list: "OR group:Relay01/gpt-image-2"'),
      );

      final handler = service.buildToolCallHandler(
        settings,
        assistant,
        approvalService: approval,
        conversationId: 'conv-1',
      )!;

      // Looking up is answered at once.
      final lookup = await handler(ImageGenerateTool.name, {
        'search_model': 'OR group',
      }, toolCallId: 'c1');
      expect(jsonDecode(lookup as String)['model'], isNotNull);
      expect(approval.pendingRequests, isEmpty);

      // Generating asks first; a refusal sends nothing.
      final future = handler(ImageGenerateTool.name, {
        'generate_model': 'OR group',
        'prompt': 'a cat',
      }, toolCallId: 'c2');
      await tester.pump();
      final pending = approval.pendingFor(
        toolCallId: 'c2',
        conversationId: 'conv-1',
      );
      expect(pending?.toolName, ImageGenerateTool.name);
      approval.deny('c2', conversationId: 'conv-1');
      // Upstream now wraps permission errors in ClientToolResult with a
      // toolPermissionError metadata code instead of returning a bare string.
      final denied = ClientToolResult.fromHandler(await future);
      expect(denied.metadata?['toolPermissionError'], 'approval_denied');
      expect(jsonDecode(denied.content)['error'], 'approval_denied');
    });

    testWidgets('no approval while confirmation is off', (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      final approval = ToolApprovalService();
      addTearDown(settings.dispose);
      addTearDown(approval.dispose);
      await settings.loaded;
      // A disabled service: the call fails as an unknown model instead of
      // reaching the network, which is enough to see no approval was asked.
      await settings.setImageGenServices([_service(enabled: false)]);
      await settings.setImageGenConfirm(false);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsProvider>.value(value: settings),
            ChangeNotifierProvider<AssistantProvider>(
              create: (_) => AssistantProvider(
                preferences: createBusinessTestPreferences(),
              ),
            ),
            ChangeNotifierProvider<McpProvider>(
              create: (_) =>
                  McpProvider(preferences: createBusinessTestPreferences()),
            ),
            ChangeNotifierProvider<McpToolService>(
              create: (_) => McpToolService(),
            ),
          ],
          child: const SizedBox.shrink(),
        ),
      );
      final handler =
          ToolHandlerService(
            contextProvider: tester.element(find.byType(SizedBox)),
          ).buildToolCallHandler(
            settings,
            const Assistant(
              id: 'a1',
              name: 'A',
              localToolIds: [LocalToolNames.imageGenerate],
            ),
            approvalService: approval,
            conversationId: 'conv-1',
          )!;
      final result = await handler(ImageGenerateTool.name, {
        'generate_model': 'OR group',
        'prompt': 'a cat',
      }, toolCallId: 'c1');
      expect(approval.pendingRequests, isEmpty);
      expect(jsonDecode(result as String)['error'], 'unknown_model', reason: result);
    });
  });
}
