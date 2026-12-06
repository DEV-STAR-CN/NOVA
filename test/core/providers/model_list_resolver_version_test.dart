// Regression: batched spec resolution must not mix two metadata generations.
//
// Every key of a provider shares one model-list metadata scope, so a refresh
// for another key can land between two yields. The rows resolved before and
// after that point would then come from different metadata. The resolver's
// metadata version detects it, and the whole list is recomputed once.
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/providers/model_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/model_spec/model_list_metadata_cache.dart';
import 'package:Kelivo/core/services/model_spec/model_spec_resolver.dart';
import 'package:Kelivo/core/services/model_spec/ollama_model_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _FailingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future<http.StreamedResponse>.error(http.ClientException('no ollama'));
}

/// Resolver whose metadata generation flips at a chosen call, standing in for a
/// refresh from another key of the same provider.
class _FlipResolver extends ModelSpecResolver {
  _FlipResolver({required this.flipAt})
    : super(modelLists: ModelListMetadataCache());

  final int flipAt;
  int _calls = 0;
  int _version = 0;

  int get resolveCalls => _calls;

  @override
  int get metadataVersion => _version;

  @override
  ModelSpec spec(ProviderConfig cfg, String modelKey, {String? displayName}) {
    _calls++;
    if (_calls == flipAt) _version = 1;
    return ModelSpec(
      id: modelKey,
      displayName: displayName ?? modelKey,
      contextWindow: _version == 0 ? 8192 : 16384,
    );
  }
}

String _payload(int count) => jsonEncode({
  'object': 'list',
  'data': [
    for (var i = 0; i < count; i++)
      {'id': 'relay/model-$i', 'context_length': 65536 + i},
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

OpenAIProvider _provider(ModelSpecResolver resolver) => OpenAIProvider(
  resolver: resolver,
  ollama: OllamaModelService(clientFactory: (_) => _FailingClient()),
  modelListTimeout: const Duration(seconds: 5),
  modelListDeadline: const Duration(seconds: 10),
  isolateDecodeThresholdBytes: 64 * 1024 * 1024,
);

const int _rowCount = 200;

void main() {
  // No TestWidgetsFlutterBinding here: it stubs HttpClient with a 400
  // responder, and this regression needs the loopback fixture server.

  test('a refresh between batches yields one metadata generation', () async {
    final server = await _serve(_payload(_rowCount));
    addTearDown(() => server.close(force: true));
    final cfg = _config(
      Uri.parse('http://${server.address.address}:${server.port}/v1'),
    );
    // The flip lands inside the first batch window (batches are 64 rows).
    final resolver = _FlipResolver(flipAt: 70);

    final models = await _provider(resolver).listModels(cfg);

    expect(models, hasLength(_rowCount));
    expect(models.map((m) => m.id).toList(), [
      for (var i = 0; i < _rowCount; i++) 'relay/model-$i',
    ]);
    // No mixed generations: every row reflects the newest metadata.
    expect(models.map((m) => m.contextWindow).toSet(), {16384});
  });

  test(
    'without a mid-flight refresh every row keeps the first generation',
    () async {
      final server = await _serve(_payload(_rowCount));
      addTearDown(() => server.close(force: true));
      final cfg = _config(
        Uri.parse('http://${server.address.address}:${server.port}/v1'),
      );
      final resolver = _FlipResolver(flipAt: -1);

      final models = await _provider(resolver).listModels(cfg);

      expect(models, hasLength(_rowCount));
      expect(models.map((m) => m.contextWindow).toSet(), {8192});
      // Exactly one resolution per row: batching alone never re-resolves.
      expect(resolver.resolveCalls, _rowCount);
    },
  );
}
