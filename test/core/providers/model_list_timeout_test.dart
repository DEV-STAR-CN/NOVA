// Regression: a stalled model list request must give up instead of hanging the
// fetch screen forever, and the surfaced error must stay credential-free.
import 'dart:async';
import 'dart:io';

import 'package:Kelivo/core/providers/model_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/model_spec/ollama_model_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Ollama discovery must not reach the fixture server, so it fails at once.
class _FailingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future<http.StreamedResponse>.error(http.ClientException('no ollama'));
}

ProviderConfig _config(String id, ProviderKind kind, Uri base) =>
    ProviderConfig(
      id: id,
      enabled: true,
      name: 'Timeout fixture',
      apiKey: 'test-key',
      baseUrl: base.toString(),
      providerType: kind,
    );

/// Binds a server that accepts the request and then holds the response open,
/// which is how a stalled gateway looks.
Future<HttpServer> _stalledServer(Completer<void> seen) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((incoming) {
    if (!seen.isCompleted) seen.complete();
  });
  return server;
}

void main() {
  // No TestWidgetsFlutterBinding here: it replaces HttpClient with a stub that
  // answers 400, which would hide the stalled-request path under test.
  test('total deadline aborts a response that never arrives', () async {
    final seen = Completer<void>();
    final server = await _stalledServer(seen);
    addTearDown(() => server.close(force: true));
    final provider = OpenAIProvider(
      ollama: OllamaModelService(clientFactory: (_) => _FailingClient()),
      modelListTimeout: const Duration(seconds: 30),
      modelListDeadline: const Duration(milliseconds: 300),
    );
    final watch = Stopwatch()..start();
    await expectLater(
      provider.listModels(
        _config(
          'timeout-deadline',
          ProviderKind.openai,
          Uri.parse('http://${server.address.address}:${server.port}/v1'),
        ),
      ),
      throwsA(isA<ModelListTimeoutException>()),
    );
    watch.stop();
    expect(seen.isCompleted, isTrue);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test(
    'socket timeout gives up before the deadline, without the endpoint',
    () async {
      final seen = Completer<void>();
      final server = await _stalledServer(seen);
      addTearDown(() => server.close(force: true));
      final provider = ClaudeProvider(
        modelListTimeout: const Duration(milliseconds: 150),
        modelListDeadline: const Duration(seconds: 30),
      );
      final watch = Stopwatch()..start();
      Object? failure;
      try {
        await provider.listModels(
          _config(
            'timeout-socket',
            ProviderKind.claude,
            Uri.parse('http://${server.address.address}:${server.port}/v1'),
          ),
        );
      } catch (error) {
        failure = error;
      }
      watch.stop();

      expect(failure, isNotNull);
      expect(failure, isNot(isA<ModelListTimeoutException>()));
      expect(failure, isA<ModelListTransportException>());
      expect(failure.toString(), isNot(contains('http')));
      expect(failure.toString(), isNot(contains('key')));
      expect(seen.isCompleted, isTrue);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    },
  );

  test('the timeout message carries no endpoint or credential', () {
    const failure = ModelListTimeoutException(Duration(seconds: 25));
    expect(failure.toString(), isNot(contains('http')));
    expect(failure.toString(), isNot(contains('key')));
  });
}
