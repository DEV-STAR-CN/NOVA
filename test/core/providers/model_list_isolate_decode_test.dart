// Regression: large model list bodies are decoded in a background isolate with
// the same decoder as small bodies, and batched row resolution keeps results
// identical while yielding between batches.
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/providers/model_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/model_catalog/catalog_entry.dart';
import 'package:Kelivo/core/services/model_catalog/model_catalog_service.dart';
import 'package:Kelivo/core/services/model_spec/model_list_metadata_cache.dart';
import 'package:Kelivo/core/services/model_spec/model_spec_resolver.dart';
import 'package:Kelivo/core/services/model_spec/ollama_model_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Ollama discovery must not reach the fixture server, so it fails at once.
class _FailingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future<http.StreamedResponse>.error(http.ClientException('no ollama'));
}

String _payload(int count) => jsonEncode({
  'object': 'list',
  'data': [
    for (var i = 0; i < count; i++)
      {
        'id': 'relay/model-$i',
        'name': 'Relay model $i — ünïcode',
        'context_length': 65536 + i,
        'max_completion_tokens': 4096,
        'pricing': {'prompt': '0.000001', 'completion': '0.000002'},
      },
  ],
});

Future<HttpServer> _serve(String body) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (request.uri.path == '/api/tags') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(body);
    await request.response.close();
  });
  return server;
}

ProviderConfig _config(Uri base) => ProviderConfig(
  id: 'Relay',
  enabled: true,
  name: 'Relay',
  apiKey: 'test-key',
  baseUrl: base.toString(),
  providerType: ProviderKind.openai,
);

/// [isolateThreshold] 1 forces the isolate branch; the default keeps the
/// main-isolate path for the same payload.
OpenAIProvider _provider({int? isolateThreshold}) => OpenAIProvider(
  ollama: OllamaModelService(clientFactory: (_) => _FailingClient()),
  modelListTimeout: const Duration(seconds: 5),
  modelListDeadline: const Duration(seconds: 10),
  isolateDecodeThresholdBytes: isolateThreshold ?? (128 * 1024),
);

void main() {
  // No TestWidgetsFlutterBinding here: it stubs HttpClient with a 400
  // responder, and both paths need the loopback fixture server.

  setUp(() {
    ModelCatalogService.instance.debugSetData(
      ModelCatalogData(
        schemaVersion: 1,
        generatedAt: DateTime.utc(2026),
        providers: const {},
      ),
    );
  });

  test(
    'isolate decode returns the same rows as the main-isolate path',
    () async {
      final body = _payload(400);
      final server = await _serve(body);
      addTearDown(() => server.close(force: true));
      final cfg = _config(
        Uri.parse('http://${server.address.address}:${server.port}/v1'),
      );

      final mainPath = await _provider(
        isolateThreshold: 64 * 1024 * 1024,
      ).listModels(cfg);
      ModelSpecResolver.instance.invalidate();
      await ModelListMetadataCache.instance.clearProvider(cfg.id);
      final isolatePath = await _provider(isolateThreshold: 1).listModels(cfg);

      expect(isolatePath.map((m) => m.id), mainPath.map((m) => m.id));
      expect(isolatePath, hasLength(400));
      expect(isolatePath.first.id, 'relay/model-0');
      expect(isolatePath.last.id, 'relay/model-399');
      // The rows travelled back intact: metadata parsing still fills the cache.
      expect(isolatePath.first.contextWindow, 65536);
      expect(isolatePath.first.pricing?.output, 2);
    },
  );

  test(
    'a payload without a data list is still "no models" on both paths',
    () async {
      final server = await _serve(jsonEncode({'object': 'list', 'models': []}));
      addTearDown(() => server.close(force: true));
      final cfg = _config(
        Uri.parse('http://${server.address.address}:${server.port}/v1'),
      );

      expect(await _provider(isolateThreshold: 1).listModels(cfg), isEmpty);
      expect(
        await _provider(isolateThreshold: 64 * 1024 * 1024).listModels(cfg),
        isEmpty,
      );
    },
  );
}
