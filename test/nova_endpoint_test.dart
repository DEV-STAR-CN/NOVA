import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/models/api_keys.dart';
import 'package:Kelivo/core/models/model_spec.dart';
import 'package:Kelivo/core/models/provider_endpoint.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/multi_key_dispatch.dart';
import 'package:Kelivo/core/services/endpoint_latency_service.dart';
import 'package:Kelivo/core/services/model_catalog/openrouter_image_catalog.dart';
import 'package:Kelivo/core/services/model_spec/model_spec_resolver.dart';
import 'package:Kelivo/core/services/multi_key_models.dart';

ProviderConfig _cfg({
  String id = 'relay',
  String base = 'https://main.test/v1',
  List<ProviderEndpoint> extra = const [],
}) => ProviderConfig(
  id: id,
  enabled: true,
  name: id,
  apiKey: 'k',
  baseUrl: base,
  providerType: ProviderKind.openai,
  extraEndpoints: extra,
);

ProviderEndpoint _ep(
  String id,
  String url, {
  bool image = false,
  String? path,
}) => ProviderEndpoint(id: id, url: url, isImage: image, imagePath: path);

/// Probe whose answers the test controls.
class _FakeProbe {
  final calls = <String>[];
  final pending = <String, Completer<int?>>{};

  Future<int?> call(ProviderConfig cfg, String url) {
    calls.add(url);
    return (pending[url] = Completer<int?>()).future;
  }

  void answer(String url, int? ms) => pending[url]!.complete(ms);
}

void main() {
  group('ProviderEndpoint', () {
    test('JSON round trip and defaults', () {
      final e = _ep('a', 'https://x.test/v1', image: true, path: '/img');
      final back = ProviderEndpoint.fromJson(e.toJson())!;
      expect(back.url, 'https://x.test/v1');
      expect(back.isImage, isTrue);
      expect(back.imagePath, '/img');
      expect(back.name, isNull);
    });

    test('malformed entries are skipped', () {
      final list = ProviderEndpoint.listFromJson([
        {'id': 'a', 'url': 'https://a.test'},
        {'id': '', 'url': 'https://b.test'},
        {'url': 'https://c.test'},
        'junk',
      ]);
      expect(list.map((e) => e.id), ['a']);
      expect(ProviderEndpoint.listFromJson('not a list'), isEmpty);
    });

    test('image URL uses the default path unless one is set', () {
      expect(
        _ep('a', 'https://x.test/v1/', image: true).imageUrl,
        'https://x.test/v1/images/generations',
      );
      expect(
        _ep('a', 'https://x.test/v1', image: true, path: 'draw').imageUrl,
        'https://x.test/v1/draw',
      );
    });

    test('provider JSON keeps the list; old JSON has none', () {
      final cfg = _cfg(extra: [_ep('a', 'https://b.test/v1')]);
      final back = ProviderConfig.fromJson(cfg.toJson());
      expect(back.extraEndpoints.single.url, 'https://b.test/v1');
      final old = Map<String, dynamic>.from(_cfg().toJson())
        ..remove('extraEndpoints');
      expect(ProviderConfig.fromJson(old).extraEndpoints, isEmpty);
      expect(_cfg().toJson().containsKey('extraEndpoints'), isFalse);
    });
  });

  test('backup addresses and multi-key fields survive the business store', () {
    final cfg = _cfg(extra: [_ep('a', 'https://b.test/v1', image: true)])
        .copyWith(
          multiKeyEnabled: true,
          apiKeys: [
            ApiKeyConfig(
              id: 'k1',
              key: 'sk-test',
              createdAt: 1,
              updatedAt: 1,
              multiplier: 1.5,
              requestFormat: KeyRequestFormat.anthropic,
            ),
          ],
          keyManagement: const KeyManagementConfig(
            selectedKeyId: 'k1',
            modelKeyTags: {
              'm': ['k1'],
            },
          ),
        );
    final snapshot = BusinessSettingsRouter.normalizeAndRoute({
      'provider_configs_v1': jsonEncode({'relay': cfg.toJson()}),
    });
    final exported = BusinessSettingsRouter.exportSnapshot(snapshot);
    final back = ProviderConfig.fromJson(
      (jsonDecode(exported['provider_configs_v1'] as String) as Map)['relay']
          as Map<String, dynamic>,
    );
    expect(back.extraEndpoints.single.isImage, isTrue);
    expect(back.apiKeys!.single.multiplier, 1.5);
    expect(back.apiKeys!.single.requestFormat, KeyRequestFormat.anthropic);
    expect(back.keyManagement!.selectedKeyId, 'k1');
    expect(back.keyManagement!.modelKeyTags, {
      'm': ['k1'],
    });
  });

  group('chatUrls', () {
    test('main first, image endpoints and duplicates left out', () {
      final cfg = _cfg(
        extra: [
          _ep('a', 'https://b.test/v1'),
          _ep('b', 'https://main.test/v1/'),
          _ep('c', 'https://img.test/v1', image: true),
          _ep('d', '  '),
        ],
      );
      expect(EndpointLatencyService.chatUrls(cfg), [
        'https://main.test/v1',
        'https://b.test/v1',
      ]);
    });
  });

  group('orderForRequest', () {
    late DateTime now;
    late _FakeProbe probe;
    late EndpointLatencyService service;
    final cfg = _cfg(
      extra: [_ep('a', 'https://b.test/v1'), _ep('c', 'https://c.test/v1')],
    );

    setUp(() {
      now = DateTime(2026, 10, 23, 12);
      probe = _FakeProbe();
      service = EndpointLatencyService(
        probe: probe.call,
        now: () => now,
        random: Random(1),
      );
    });

    test('a single address is never probed', () async {
      expect(await service.orderForRequest(_cfg()), ['https://main.test/v1']);
      expect(probe.calls, isEmpty);
    });

    test('first answer wins without waiting for the rest', () async {
      final order = service.orderForRequest(cfg);
      expect(probe.calls.length, 3);
      probe.answer('https://c.test/v1', 40);
      final got = await order;
      expect(got.first, 'https://c.test/v1');
      expect(got.toSet().length, 3);
      // The others still land in the results for the provider page.
      probe.answer('https://main.test/v1', 90);
      probe.answer('https://b.test/v1', null);
      await pumpEventQueue();
      expect(service.latencyOf('relay', 'https://main.test/v1')?.ms, 90);
      expect(service.latencyOf('relay', 'https://b.test/v1')?.reachable, false);
    });

    test(
      'fresh results are reused; after 30 minutes it probes again',
      () async {
        final first = service.orderForRequest(cfg);
        probe.answer('https://main.test/v1', 120);
        probe.answer('https://b.test/v1', 30);
        probe.answer('https://c.test/v1', null);
        await first;
        await pumpEventQueue();
        probe.calls.clear();

        now = now.add(const Duration(minutes: 29));
        expect(await service.orderForRequest(cfg), [
          'https://b.test/v1',
          'https://main.test/v1',
          'https://c.test/v1', // unreachable last, kept as a last resort
        ]);
        expect(probe.calls, isEmpty);

        now = now.add(const Duration(minutes: 2));
        final again = service.orderForRequest(cfg);
        expect(probe.calls.length, 3);
        probe.answer('https://main.test/v1', 10);
        expect((await again).first, 'https://main.test/v1');
      },
    );

    test('equal latency picks either address', () async {
      final seen = <String>{};
      for (var seed = 0; seed < 20; seed++) {
        final p = _FakeProbe();
        final s = EndpointLatencyService(
          probe: p.call,
          now: () => now,
          random: Random(seed),
        );
        final two = _cfg(extra: [_ep('a', 'https://b.test/v1')]);
        final f = s.orderForRequest(two);
        p.answer('https://main.test/v1', 50);
        p.answer('https://b.test/v1', 50);
        await f;
        await pumpEventQueue();
        seen.add((await s.orderForRequest(two)).first);
      }
      expect(seen, {'https://main.test/v1', 'https://b.test/v1'});
    });

    test('a newly added address makes the results stale', () async {
      final two = _cfg(extra: [_ep('a', 'https://b.test/v1')]);
      final f = service.orderForRequest(two);
      probe.answer('https://main.test/v1', 50);
      probe.answer('https://b.test/v1', 60);
      await f;
      await pumpEventQueue();
      probe.calls.clear();
      unawaited(service.orderForRequest(cfg));
      expect(probe.calls, contains('https://c.test/v1'));
    });

    test('marked unreachable addresses go last', () async {
      final f = service.orderForRequest(cfg);
      probe.answer('https://main.test/v1', 10);
      probe.answer('https://b.test/v1', 20);
      probe.answer('https://c.test/v1', 30);
      await f;
      await pumpEventQueue();
      service.markUnreachable('relay', 'https://main.test/v1');
      expect(await service.orderForRequest(cfg), [
        'https://b.test/v1',
        'https://c.test/v1',
        'https://main.test/v1',
      ]);
    });

    test('nobody answering keeps the configured order', () async {
      final f = service.orderForRequest(cfg);
      for (final u in probe.calls.toList()) {
        probe.answer(u, null);
      }
      expect(await f, [
        'https://main.test/v1',
        'https://b.test/v1',
        'https://c.test/v1',
      ]);
    });
  });

  group('withEndpointFallback', () {
    Future<List<String>> run(
      List<String> urls,
      Object Function(String url) failure, {
      bool outputFirst = false,
    }) async {
      final tried = <String>[];
      final down = <String>[];
      final stream = withEndpointFallback<String>(() async => urls, (
        url,
      ) async* {
        tried.add(url ?? 'own');
        if (outputFirst) yield 'partial';
        if (url != urls.last) throw failure(url!);
        yield 'ok';
      }, onUnreachable: down.add);
      try {
        await stream.toList();
      } catch (_) {}
      return [...tried, '|', ...down];
    }

    test('network failure moves to the next address', () async {
      expect(await run(['a', 'b'], (u) => SocketException('down $u')), [
        'a',
        'b',
        '|',
        'a',
      ]);
    });

    test('an HTTP error from the server does not', () async {
      expect(await run(['a', 'b'], (_) => Exception('HTTP 401')), ['a', '|']);
    });

    test('a failure after output does not', () async {
      expect(
        await run(['a', 'b'], (_) => SocketException('x'), outputFirst: true),
        ['a', '|'],
      );
    });

    test('one address sends with the config as it is', () async {
      final got = <String?>[];
      await withEndpointFallback<String>(() async => ['only'], (url) async* {
        got.add(url);
        yield 'ok';
      }).toList();
      expect(got, [null]);
    });

    test('configForBaseUrl swaps only when needed', () {
      final c = _cfg();
      expect(configForBaseUrl(c, null), same(c));
      expect(configForBaseUrl(c, c.baseUrl), same(c));
      expect(configForBaseUrl(c, 'https://b.test').baseUrl, 'https://b.test');
    });
  });

  group('image URLs', () {
    test('first image endpoint, else OpenRouter, else base', () {
      expect(
        imageGenerationUrl(
          _cfg(
            extra: [
              _ep('a', 'https://chat.test/v1'),
              _ep('b', 'https://img.test/v1', image: true, path: '/draw'),
            ],
          ),
        ),
        'https://img.test/v1/draw',
      );
      expect(
        imageGenerationUrl(_cfg(base: 'https://openrouter.ai/api/v1')),
        'https://openrouter.ai/api/v1/images',
      );
      expect(
        imageGenerationUrl(_cfg()),
        'https://main.test/v1/images/generations',
      );
      expect(imageEditUrl(_cfg()), 'https://main.test/v1/images/edits');
    });

    test('the OpenRouter image API stays on the OpenRouter host', () {
      final relay = _cfg(base: 'https://relay.test/v1');
      final forced = relay.copyWith(imageProtocol: 'openRouter');
      expect(isOpenRouterConfig(forced), isTrue);
      expect(
        imageGenerationUrl(forced),
        'https://relay.test/v1/images/generations',
      );
      expect(imageEditUrl(forced), 'https://relay.test/v1/images/edits');

      final autoOpenRouter = _cfg(base: 'https://openrouter.ai/api/v1');
      expect(isOpenRouterConfig(autoOpenRouter), isTrue);
      expect(
        imageGenerationUrl(autoOpenRouter),
        'https://openrouter.ai/api/v1/images',
      );
      expect(
        imageGenerationUrl(autoOpenRouter.copyWith(imageProtocol: 'openai')),
        'https://openrouter.ai/api/v1/images',
      );
      expect(
        isOpenRouterConfig(autoOpenRouter.copyWith(imageProtocol: 'openai')),
        isFalse,
      );
      expect(
        isOpenRouterConfig(_cfg(base: 'https://openrouter.ai/api/v1')),
        isTrue,
      );
      expect(isOpenRouterConfig(relay), isFalse);
    });
  });

  group('OpenRouter image catalog', () {
    const sample = {
      'data': [
        {
          'id': 'openai/gpt-image-2',
          'name': 'OpenAI: GPT Image 2',
          'architecture': {
            'input_modalities': ['text', 'image'],
            'output_modalities': ['image'],
          },
          'supported_parameters': {
            'aspect_ratio': {
              'type': 'enum',
              'values': ['1:1', '16:9'],
            },
            'n': {'type': 'range', 'min': 1, 'max': 10},
            'broken': 'x',
          },
        },
        {'name': 'no id'},
      ],
    };

    tearDown(() => OpenRouterImageCatalog.instance.setModels(const []));

    test('parses models and their parameters', () {
      final models = OpenRouterImageCatalog.parse(sample);
      expect(models.single.id, 'openai/gpt-image-2');
      expect(models.single.acceptsImages, isTrue);
      expect(models.single.parameters['aspect_ratio']!.values, ['1:1', '16:9']);
      expect(models.single.parameters['n']!.max, 10);
      expect(models.single.parameters.containsKey('broken'), isFalse);
    });

    test('listed models become image models on OpenRouter only', () {
      // A neutral ID leaves classification to the injected catalog, not the
      // built-in GPT Image family rules.
      const modelId = 'fixture/catalog-only-aurora';
      final or = _cfg(id: 'or', base: 'https://openrouter.ai/api/v1');
      final other = _cfg(id: 'other');
      final resolver = ModelSpecResolver.instance;
      expect(resolver.spec(or, modelId).type, isNot(ModelType.image));
      OpenRouterImageCatalog.instance.setModels(const [
        OpenRouterImageModel(
          id: modelId,
          name: 'Catalog-only Aurora',
          inputModalities: ['text', 'image'],
        ),
      ]);
      final spec = resolver.spec(or, modelId);
      expect(spec.type, ModelType.image);
      expect(spec.input, contains(Modality.image));
      final otherSpec = resolver.spec(other, modelId);
      expect(otherSpec.type, isNot(ModelType.image));
      expect(otherSpec.input, isNot(contains(Modality.image)));

      OpenRouterImageCatalog.instance.setModels(const []);
      expect(resolver.spec(or, modelId).type, isNot(ModelType.image));
    });

    test(
      'fetch merges image models; a failing image list is ignored',
      () async {
        final or = _cfg(id: 'or2', base: 'https://openrouter.ai/api/v1');
        final chat = ModelSpec(id: 'x/chat', displayName: 'chat');
        final merged = await withOpenRouterImageModels(or, [
          chat,
        ], (_) async => OpenRouterImageCatalog.parse(sample));
        expect(merged.map((m) => m.id), ['x/chat', 'openai/gpt-image-2']);
        final kept = await withOpenRouterImageModels(or, [
          chat,
        ], (_) async => throw Exception('offline'));
        expect(kept.map((m) => m.id), ['x/chat']);
      },
    );
  });
}
