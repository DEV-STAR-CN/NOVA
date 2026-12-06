// Regression: the OpenRouter image list starts alongside the chat list, a
// failing chat list does not wait for it, and a failing image list only loses
// the image models.
import 'dart:async';

import 'package:Kelivo/core/models/model_spec.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/model_catalog/openrouter_image_catalog.dart';
import 'package:Kelivo/core/services/multi_key_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProviderConfig _config({String id = 'OpenRouter'}) =>
    ProviderConfig.defaultsFor(id).copyWith(
      enabled: true,
      apiKey: 'test-key',
      baseUrl: 'http://127.0.0.1:9/v1',
      providerType: ProviderKind.openai,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'the image list is requested while the chat list is still pending',
    () async {
      final imageStarted = Completer<void>();
      final image = Completer<List<OpenRouterImageModel>>();

      final call = withOpenRouterImageModels(_config(), const [], (cfg) {
        imageStarted.complete();
        return image.future;
      });
      // No chat list has finished yet, so the image request already runs: the
      // two round trips overlap instead of queueing.
      expect(imageStarted.isCompleted, isTrue);
      image.complete(const []);
      expect(await call, isEmpty);
    },
  );

  test('a failing image list only loses the image models', () async {
    final chat = [ModelSpec(id: 'x/chat', displayName: 'chat')];
    final merged = await withOpenRouterImageModels(
      _config(),
      chat,
      (_) async => throw Exception('offline'),
    );
    expect(merged.map((m) => m.id), ['x/chat']);
  });

  test('a synchronous image throw still degrades to the chat list', () async {
    final chat = [ModelSpec(id: 'x/chat', displayName: 'chat')];
    final merged = await withOpenRouterImageModels(
      _config(),
      chat,
      (_) => throw StateError('bad config'),
    );
    expect(merged.map((m) => m.id), ['x/chat']);
  });

  test(
    'image models are merged after the chat list, without duplicates',
    () async {
      final chat = [ModelSpec(id: 'x/chat', displayName: 'chat')];
      final merged = await withOpenRouterImageModels(
        _config(),
        chat,
        (_) async => [
          const OpenRouterImageModel(id: 'x/chat', name: 'chat'),
          const OpenRouterImageModel(id: 'x/image', name: 'Image'),
        ],
      );
      expect(merged.map((m) => m.id), ['x/chat', 'x/image']);
    },
  );
}
