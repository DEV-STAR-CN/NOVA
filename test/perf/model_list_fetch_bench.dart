// Model list fetch timings: payload size, decode, field mapping, resolution,
// grouping, the initial row builds of an eager vs lazy list, and the
// end-to-end provider call over loopback.
//
// Run explicitly; this file does not match the default `_test.dart` glob:
//   flutter test --no-pub test/perf/model_list_fetch_bench.dart
//
// Everything measured is production code (`jsonDecode`, `listModels`,
// `parseModelListMetadata`, `ModelSpecResolver.spec`,
// `ModelGrouping.groupFor`). No external network.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/providers/model_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/model_catalog/catalog_entry.dart';
import 'package:Kelivo/core/services/model_catalog/model_catalog_service.dart';
import 'package:Kelivo/core/services/model_spec/model_list_metadata_cache.dart';
import 'package:Kelivo/core/services/model_spec/model_spec_resolver.dart';
import 'package:Kelivo/utils/model_grouping.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const int _rowCount = 450;
const int _warmups = 3;
const int _samples = 7;

/// A realistic OpenRouter `/models` row: the fields the app reads plus the
/// bulky ones the payload really carries.
Map<String, Object?> _openRouterRow(int i) => {
  'id': 'vendor$i/model-$i-instruct',
  'canonical_slug': 'vendor$i/model-$i-instruct-2026-01-01',
  'name': 'Vendor $i Model $i Instruct',
  'created': 1767225600 + i,
  'description':
      'A long marketing description for model $i that the client parses but '
          'does not render in the fetch dialog. ' *
      3,
  'context_length': 131072 + i,
  'architecture': {
    'modality': 'text+image->text',
    'input_modalities': ['text', 'image'],
    'output_modalities': ['text'],
    'tokenizer': 'Other',
    'instruct_type': null,
  },
  'pricing': {
    'prompt': '0.000001${i % 10}',
    'completion': '0.000002${i % 10}',
    'request': '0',
    'image': '0.0001',
    'web_search': '0.001',
    'internal_reasoning': '0.000002',
  },
  'top_provider': {
    'context_length': 131072 + i,
    'max_completion_tokens': 16384 + i,
    'is_moderated': false,
  },
  'per_request_limits': null,
  'supported_parameters': [
    'max_tokens',
    'temperature',
    'top_p',
    'tools',
    'tool_choice',
    'reasoning',
    'include_reasoning',
    'response_format',
    'structured_outputs',
    'stop',
  ],
};

/// A Kilo Gateway style row: OpenAI-compatible ids with a thin metadata block
/// plus the larger relay variants that also report context and pricing.
Map<String, Object?> _kiloRow(int i, {required bool rich}) => {
  'id': 'vendor$i/model-$i',
  'object': 'model',
  'created': 1767225600 + i,
  'owned_by': 'vendor$i',
  'name': 'Kilo Vendor $i Model $i',
  if (rich) 'display_name': 'Kilo Vendor $i Model $i',
  if (rich) 'context_length': 200000 + i,
  if (rich) 'max_completion_tokens': 8192 + i,
  if (rich) 'pricing': {'input': '0.0000005', 'output': '0.0000015'},
  if (rich)
    'architecture': {
      'input_modalities': ['text', 'image'],
      'output_modalities': ['text'],
    },
};

String _body(String kind) {
  final rows = <Map<String, Object?>>[
    for (var i = 0; i < _rowCount; i++)
      if (kind == 'openrouter')
        _openRouterRow(i)
      else
        _kiloRow(i, rich: kind == 'kilo-rich'),
  ];
  return jsonEncode({'data': rows, 'object': 'list'});
}

/// Kilo is a plain OpenAI-compatible gateway, so it keeps its own host and id:
/// catalog matching then uses the guess path instead of OpenRouter's entries.
ProviderConfig _kiloConfig([String? baseUrl]) => ProviderConfig(
  id: 'Kilo',
  enabled: true,
  name: 'Kilo Gateway',
  apiKey: 'bench-key',
  baseUrl: baseUrl ?? 'https://api.kilocode.ai/api/gateway/v1',
  providerType: ProviderKind.openai,
);

ProviderConfig _openRouterConfig([String? baseUrl]) =>
    ProviderConfig.defaultsFor('OpenRouter').copyWith(
      enabled: true,
      apiKey: 'bench-key',
      baseUrl: baseUrl ?? 'https://openrouter.ai/api/v1',
      providerType: ProviderKind.openai,
    );

ProviderConfig _configFor(String kind, [String? baseUrl]) =>
    kind == 'openrouter' ? _openRouterConfig(baseUrl) : _kiloConfig(baseUrl);

List<int> _medianP95(List<int> micros) {
  final sorted = List<int>.of(micros)..sort();
  final median = sorted[sorted.length ~/ 2];
  final p95 = sorted[(sorted.length * 95 / 100).ceil() - 1];
  return [median, p95];
}

Future<List<int>> _measureMicros(
  int samples,
  FutureOr<void> Function() body,
) async {
  final out = <int>[];
  for (var i = 0; i < _warmups + samples; i++) {
    final watch = Stopwatch()..start();
    await body();
    watch.stop();
    if (i >= _warmups) out.add(watch.elapsedMicroseconds);
  }
  return out;
}

void _report(String label, List<int> micros) {
  final stats = _medianP95(micros);
  debugPrint(
    '$label: median ${(stats[0] / 1000).toStringAsFixed(2)} ms, '
    'p95 ${(stats[1] / 1000).toStringAsFixed(2)} ms',
  );
}

/// Counts how many row widgets a list constructs. Construction is the cost an
/// eager `ListView(children: ...)` pays for every row, while
/// `ListView.builder` only constructs the rows inside the viewport.
class _CountedRow extends StatelessWidget {
  _CountedRow(this.id, this.counter) {
    counter();
  }

  final String id;
  final void Function() counter;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 28, child: Icon(Icons.circle, size: 16)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(id, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // A catalog shaped like models.dev for the OpenRouter host, so the measured
    // lookup path is the production one. Kilo has no entry here, which is how
    // a relay behaves: its ids fall back to the guess path.
    final models = <String, CatalogModel>{
      for (var i = 0; i < _rowCount; i++)
        'vendor$i/model-$i-instruct': CatalogModel(
          id: 'vendor$i/model-$i-instruct',
          name: 'Vendor $i Model $i',
          contextLimit: 131072 + i,
          outputLimit: 16384 + i,
          toolCall: true,
          reasoning: true,
          inputModalities: const ['text', 'image'],
          outputModalities: const ['text'],
        ),
    };
    ModelCatalogService.instance.debugSetData(
      ModelCatalogData(
        schemaVersion: 1,
        generatedAt: DateTime.utc(2026),
        providers: {
          'openrouter': CatalogProvider(
            id: 'openrouter',
            name: 'OpenRouter',
            api: 'https://openrouter.ai/api/v1',
            models: models,
          ),
        },
      ),
    );
  });

  for (final kind in ['openrouter', 'kilo-rich', 'kilo-minimal']) {
    test(
      '$kind: size, decode, metadata, resolve, grouping (all $_rowCount)',
      () async {
        final body = _body(kind);
        final bytes = utf8.encode(body);
        debugPrint(
          '[$kind] $_rowCount rows, ${bytes.length} UTF8 bytes '
          '(${(bytes.length / _rowCount).toStringAsFixed(0)} B/row)',
        );

        _report(
          '[$kind] jsonDecode',
          await _measureMicros(_samples, () => jsonDecode(body)),
        );

        final decoded = jsonDecode(body) as Map<String, dynamic>;
        final rows = (decoded['data'] as List).cast<Map>();
        final cfg = _configFor(kind);

        _report(
          '[$kind] parseModelListMetadata x$_rowCount',
          await _measureMicros(_samples, () {
            for (final row in rows) {
              parseModelListMetadata(row);
            }
          }),
        );

        // The fetch path resolves every row, so the real cost is x450.
        _report(
          '[$kind] ModelSpecResolver.spec x$_rowCount (cold memo)',
          await _measureMicros(_samples, () {
            ModelSpecResolver.instance.invalidate();
            for (final row in rows) {
              ModelSpecResolver.instance.spec(
                cfg,
                row['id'] as String,
                displayName: row['id'] as String,
              );
            }
          }),
        );

        final specs = <ModelSpec>[
          for (final row in rows)
            ModelSpecResolver.instance.spec(cfg, row['id'] as String),
        ];
        _report(
          '[$kind] ModelGrouping.groupFor x$_rowCount',
          await _measureMicros(_samples, () {
            for (final spec in specs) {
              ModelGrouping.groupFor(
                spec,
                embeddingsLabel: 'Embeddings',
                otherLabel: 'Other',
              );
            }
          }),
        );
      },
    );
  }

  for (final kind in ['openrouter', 'kilo-rich']) {
    test(
      '$kind: listModels over loopback (decode + metadata + resolve)',
      () async {
        final body = _body(kind);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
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

        final host = 'http://${server.address.address}:${server.port}';
        final cfg = _configFor(
          kind,
          kind == 'openrouter' ? '$host/v1' : '$host/api/gateway/v1',
        );
        _report(
          '[$kind] ProviderManager.listModels x$_rowCount (loopback; resolver '
          'memo warm after the first call)',
          await _measureMicros(_samples, () => ProviderManager.listModels(cfg)),
        );
      },
    );
  }

  testWidgets('initial build: eager children vs ListView.builder', (
    tester,
  ) async {
    final ids = [for (var i = 0; i < _rowCount; i++) 'vendor/model-$i'];
    var eagerBuilt = 0;
    var lazyBuilt = 0;
    var lazyBuilderCalls = 0;

    Widget frame(Widget list) => MaterialApp(
      home: Dialog(child: SizedBox(width: 600, height: 600, child: list)),
    );

    Widget eagerList() => ListView(
      children: [for (final id in ids) _CountedRow(id, () => eagerBuilt++)],
    );

    Widget lazyList() => ListView.builder(
      itemCount: ids.length,
      itemBuilder: (context, index) {
        lazyBuilderCalls++;
        return _CountedRow(ids[index], () => lazyBuilt++);
      },
    );

    Future<void> pumpList(Widget list) async {
      await tester.pumpWidget(frame(list));
      await tester.pump();
    }

    // Warm up fonts, shaders and layout caches before timing.
    for (var i = 0; i < 3; i++) {
      eagerBuilt = 0;
      lazyBuilt = 0;
      await pumpList(eagerList());
      await pumpList(lazyList());
    }

    final eagerSamples = <int>[];
    final lazySamples = <int>[];
    for (var i = 0; i < 5; i++) {
      eagerBuilt = 0;
      final eagerWatch = Stopwatch()..start();
      await pumpList(eagerList());
      eagerWatch.stop();
      eagerSamples.add(eagerWatch.elapsedMicroseconds);

      lazyBuilt = 0;
      lazyBuilderCalls = 0;
      final lazyWatch = Stopwatch()..start();
      await pumpList(lazyList());
      lazyWatch.stop();
      lazySamples.add(lazyWatch.elapsedMicroseconds);
    }

    final eagerStats = _medianP95(eagerSamples);
    final lazyStats = _medianP95(lazySamples);
    debugPrint(
      'initial build for $_rowCount rows in a 600x600 dialog:\n'
      '  eager ListView(children:) -> $eagerBuilt row instances, '
      'median ${(eagerStats[0] / 1000).toStringAsFixed(2)} ms, '
      'p95 ${(eagerStats[1] / 1000).toStringAsFixed(2)} ms\n'
      '  ListView.builder         -> $lazyBuilt row instances '
      '($lazyBuilderCalls itemBuilder calls), '
      'median ${(lazyStats[0] / 1000).toStringAsFixed(2)} ms, '
      'p95 ${(lazyStats[1] / 1000).toStringAsFixed(2)} ms',
    );
    // The eager list constructs every row widget; the builder only the rows
    // inside the viewport.
    expect(eagerBuilt, _rowCount);
    expect(lazyBuilt, lessThan(_rowCount ~/ 4));
  });
}
