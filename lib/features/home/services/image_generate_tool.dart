// Nova: the image_generate local tool. The agent draws with the models in
// Settings → Image services (image_gen_service_config.dart).
//
// Two steps: `search_model` returns what a model accepts, then
// `generate_model` + `prompt` (+ `params`, `reference_images`) generates.
// Requests go through ChatApiService with a provider config built from the
// service, so relays get the size fallback and OpenRouter gets
// input_references like chat image models do.
import 'dart:convert';

import '../../../core/providers/settings_provider.dart';
import '../../../core/services/api/chat_api_service.dart';
import '../../../core/services/api/retry_policy.dart' show httpStatusFromError;
import '../../../core/services/api/stream/stream_chunk.dart';
import '../../../core/services/image_gen/image_gen_params.dart';
import '../../../core/services/image_gen/image_gen_service_config.dart';
import '../../../core/services/model_catalog/openrouter_image_catalog.dart'
    show ImageParamSpec;
import '../../../core/services/network/provider_failure_text.dart';
import '../../../core/services/network/provider_http_client.dart';
import '../../../utils/app_directories.dart';
import '../../../utils/sandbox_path_resolver.dart';

/// One finished generation, kept for the image history (studio, step 4).
class ImageGenerateResult {
  const ImageGenerateResult({
    required this.service,
    required this.prompt,
    required this.params,
    required this.images,
    required this.startedAt,
    required this.duration,
  });

  final ImageGenServiceConfig service;
  final String prompt;
  final Map<String, Object> params;

  /// Local paths, or remote URLs that could not be downloaded.
  final List<String> images;
  final DateTime startedAt;
  final Duration duration;
}

abstract final class ImageGenerateTool {
  static const String name = 'image_generate';

  /// Most reference images one call may pass when the model's own limit is
  /// unknown.
  static const int defaultMaxReferences = 4;

  /// Largest remote result downloaded into the app (bytes).
  static const int maxDownloadBytes = 40 * 1024 * 1024;

  /// Called after each successful generation. Set by the image history once
  /// it exists; unset means results are only shown in the chat.
  static void Function(ImageGenerateResult result)? onGenerated;

  static const String description = '''
Generate images with the image models the user set up in Settings → Image services.

Two steps:
1. Call with `search_model` (a model from the Available list) to get the parameters it accepts and how many reference images it takes.
2. Call with `generate_model`, `prompt` and, optionally, `params` (values from step 1) and `reference_images` (http(s) image URLs) to generate.

Name a model by its name before the colon, or by the provider/model after it. Write the prompt in detail: subject, style, composition, lighting. The images are shown to the user automatically; do not repeat them in your reply. Generated images are saved locally and shown to the user; they are not sent to you automatically. When the context_recall tool is available, call it with the image_id from the result to view a generated image.''';

  static Map<String, dynamic> get definition => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': {
        'type': 'object',
        'properties': {
          'search_model': {
            'type': 'string',
            'description':
                'Model to look up (step 1). Returns its parameters; generates nothing.',
          },
          'generate_model': {
            'type': 'string',
            'description': 'Model to generate with (step 2).',
          },
          'prompt': {
            'type': 'string',
            'description': 'What to draw. Required with generate_model.',
          },
          'params': {
            'type': 'object',
            'description':
                'Parameter values from search_model, e.g. {"aspect_ratio": "16:9"}. Omit to use the defaults.',
          },
          'reference_images': {
            'type': 'array',
            'items': {'type': 'string'},
            'description':
                'http(s) URLs of reference images, if the model takes them.',
          },
        },
      },
    },
  };

  /// The services the agent may use: enabled ones with a usable address.
  static List<ImageGenServiceConfig> usable(
    List<ImageGenServiceConfig> services,
  ) => [
    for (final s in services)
      if (s.enabled && s.model.trim().isNotEmpty && s.url.trim().isNotEmpty) s,
  ];

  /// `Available list: "a:p/m", "b:q/n"` for [services].
  static String availableList(List<ImageGenServiceConfig> services) =>
      'Available list: ${usable(services).map((s) => '"${s.listLabel}"').join(', ')}';

  /// [defs] with the Available list appended to image_generate's description
  /// (after the user's own description, so editing it never loses the
  /// list), or with image_generate removed when no service is usable.
  /// Returns [defs] itself when it has no image_generate.
  static List<Map<String, dynamic>> withAvailableList(
    List<Map<String, dynamic>> defs,
    List<ImageGenServiceConfig> services,
  ) {
    final index = defs.indexWhere((d) => _nameOf(d) == name);
    if (index < 0) return defs;
    final out = List<Map<String, dynamic>>.from(defs);
    if (usable(services).isEmpty) {
      out.removeAt(index);
      return out;
    }
    final def = Map<String, dynamic>.from(defs[index]);
    final function = Map<String, dynamic>.from(def['function'] as Map);
    final desc = (function['description'] ?? '').toString().trimRight();
    function['description'] = '$desc\n\n${availableList(services)}';
    def['function'] = function;
    out[index] = def;
    return out;
  }

  static String? _nameOf(Map<String, dynamic> def) {
    final function = def['function'];
    return function is Map ? function['name'] as String? : null;
  }

  /// True when [args] asks to generate (the step that may need approval).
  static bool isGenerateCall(Map<String, dynamic> args) =>
      '${args['generate_model'] ?? ''}'.trim().isNotEmpty;

  /// The service [query] names, or null.
  static ImageGenServiceConfig? find(
    List<ImageGenServiceConfig> services,
    String query,
  ) {
    for (final s in usable(services)) {
      if (s.matches(query)) return s;
    }
    return null;
  }

  /// A provider config that sends [service]'s requests: its address as the
  /// image endpoint, its model typed as an image model, and the parameters
  /// stored on the model. [params] (this call's arguments) win over them.
  static ProviderConfig providerConfigFor(
    ImageGenServiceConfig service, {
    Map<String, Object> params = const {},
  }) => ImageGenParams.configForService(service, extraValues: params);

  /// Runs one tool call and returns the text handed back to the model.
  /// Results with images end with one `![](path)` line per image, which the
  /// chat shows as thumbnails on the tool card.
  static Future<String> handle(
    Map<String, dynamic> args,
    List<ImageGenServiceConfig> services, {
    Stream<StreamChunk> Function(
      ProviderConfig config,
      String modelId,
      String prompt,
      List<String> references,
    )?
    send,
  }) async {
    final search = '${args['search_model'] ?? ''}'.trim();
    final generate = '${args['generate_model'] ?? ''}'.trim();
    if (search.isEmpty && generate.isEmpty) {
      return _error(
        'missing_model',
        'Pass search_model to look a model up, or generate_model with a prompt to generate.',
        services,
      );
    }
    final query = generate.isNotEmpty ? generate : search;
    final service = find(services, query);
    if (service == null) {
      return _error(
        'unknown_model',
        'No image model named "$query".',
        services,
      );
    }
    final probe = providerConfigFor(service);
    final model = service.model.trim();
    final specs = ImageGenParams.specsFor(probe, model);
    final customParams = ImageGenParams.customParamsFor(probe, model);
    final presets = ImageGenParams.resolutionPresetsFor(probe, model);
    final maxRefs = ImageGenParams.maxReferences(probe, model);

    if (generate.isEmpty) {
      return jsonEncode({
        'model': service.listLabel,
        'parameters': {
          for (final e in specs.entries) e.key: _specJson(e.value),
        },
        'max_reference_images': maxRefs,
        'resolution_presets': presets,
        if (customParams.isNotEmpty)
          'custom_parameters': {
            for (final param in customParams)
              if (param.key.trim().isNotEmpty) param.key.trim(): param.value,
          },
        if (specs.isEmpty && customParams.isEmpty && presets.isEmpty)
          'note':
              'This model\'s parameters are unknown; generate without params.',
      });
    }

    final prompt = '${args['prompt'] ?? ''}'.trim();
    if (prompt.isEmpty) {
      return _error(
        'missing_prompt',
        'prompt is required with generate_model.',
        services,
      );
    }

    // Parameters the model itself takes, plus the user-defined ones; the
    // latter accept any JSON scalar (a value the provider may still refuse).
    final customKeys = {
      for (final param in customParams)
        if (param.enabled && param.key.trim().isNotEmpty) param.key.trim(),
    };
    final params = <String, Object>{};
    final rawParams = args['params'];
    if (rawParams != null && rawParams is! Map) {
      return _error('invalid_params', 'params must be an object.', services);
    }
    if (rawParams is Map) {
      for (final e in rawParams.entries) {
        final key = '${e.key}';
        final spec = specs[key];
        if (spec == null && !customKeys.contains(key)) {
          return _error(
            'invalid_params',
            specs.isEmpty && customKeys.isEmpty
                ? 'This model takes no known parameters; omit params.'
                : 'Unknown parameter "$key". Accepted: '
                      '${[...specs.keys, ...customKeys].join(', ')}.',
            services,
          );
        }
        if (spec == null) {
          final value = e.value;
          if (value is Map || value is List) {
            return _error(
              'invalid_params',
              'Parameter "$key" must be a string, number or boolean.',
              services,
            );
          }
          if (value != null) params[key] = value as Object;
          continue;
        }
        final value = ImageGenParams.validValue(spec, e.value);
        if (value == null) {
          return _error(
            'invalid_params',
            'Invalid value ${jsonEncode(e.value)} for "$key". Accepted: ${jsonEncode(_specJson(spec))}.',
            services,
          );
        }
        params[key] = value;
      }
    }

    final references = <String>[];
    final rawRefs = args['reference_images'];
    if (rawRefs != null && rawRefs is! List) {
      return _error(
        'invalid_reference_images',
        'reference_images must be a list of URLs.',
        services,
      );
    }
    if (rawRefs is List) {
      for (final r in rawRefs) {
        final url = '$r'.trim();
        final uri = Uri.tryParse(url);
        // Only remote images: a path from the model must not make the app
        // read and upload a local file.
        if (uri == null ||
            !(uri.scheme == 'http' || uri.scheme == 'https') ||
            uri.host.isEmpty) {
          return _error(
            'invalid_reference_images',
            'Reference images must be http(s) URLs; got "$url".',
            services,
          );
        }
        references.add(url);
      }
    }
    final refLimit = maxRefs ?? defaultMaxReferences;
    if (references.length > refLimit) {
      return _error(
        'too_many_reference_images',
        'This model takes at most $refLimit reference images.',
        services,
      );
    }

    final config = providerConfigFor(service, params: params);
    final startedAt = DateTime.now();
    final watch = Stopwatch()..start();
    final List<StreamChunk> chunks;
    try {
      chunks = await (send ?? _send)(
        config,
        model,
        prompt,
        references,
      ).toList();
    } catch (e) {
      // The provider's own message and status reach the user; a credential it
      // echoes back is redacted first.
      return _error(
        'upstream_error',
        providerFailureText(e, apiKey: service.apiKey),
        services,
        status: httpStatusFromError(e),
      );
    }
    final remote = [
      for (final c in chunks)
        if (c is ImageSnapshot && c.data.trim().isNotEmpty) c.data.trim(),
    ];
    if (remote.isEmpty) {
      final text = chunks.whereType<TextDelta>().map((c) => c.text).join();
      return _error(
        'no_image',
        text.trim().isEmpty
            ? 'The model returned no image.'
            : 'The model returned no image: ${text.trim()}',
        services,
      );
    }
    final images = [for (final uri in remote) await _keepLocally(config, uri)];
    watch.stop();

    onGenerated?.call(
      ImageGenerateResult(
        service: service,
        prompt: prompt,
        params: params,
        images: images,
        startedAt: startedAt,
        duration: watch.elapsed,
      ),
    );
    final summary = jsonEncode({
      'status': 'ok',
      'model': service.listLabel,
      'images': images.length,
      if (params.isNotEmpty) 'params': params,
      'duration_ms': watch.elapsedMilliseconds,
      'note': 'The images are shown to the user.',
    });
    return [summary, '', for (final p in images) '![]($p)'].join('\n');
  }

  static Stream<StreamChunk> _send(
    ProviderConfig config,
    String modelId,
    String prompt,
    List<String> references,
  ) => ChatApiService.sendMessageStream(
    config: config,
    modelId: modelId,
    messages: [
      {'role': 'user', 'content': prompt},
    ],
    userImagePaths: references.isEmpty ? null : references,
    allowImagesApiRouting: true,
    stream: false,
  );

  /// Downloads a remote result so it outlives the provider's link (often
  /// valid for an hour). Keeps [uri] when it is local already or the
  /// download fails.
  static Future<String> _keepLocally(ProviderConfig config, String uri) async {
    final parsed = Uri.tryParse(uri);
    if (parsed == null ||
        !(parsed.scheme == 'http' || parsed.scheme == 'https')) {
      return uri;
    }
    final client = providerHttpClient(config);
    try {
      final res = await client.get(parsed);
      final mime = (res.headers['content-type'] ?? '').split(';').first.trim();
      if (res.statusCode != 200 ||
          !mime.startsWith('image/') ||
          res.bodyBytes.isEmpty ||
          res.bodyBytes.length > maxDownloadBytes) {
        return uri;
      }
      final path = await AppDirectories.saveBase64Image(
        mime,
        base64Encode(res.bodyBytes),
        prefix: 'gen',
      );
      return path == null ? uri : SandboxPathResolver.canonicalize(path);
    } on Exception {
      return uri;
    } finally {
      client.close();
    }
  }

  static Map<String, Object?> _specJson(ImageParamSpec spec) => {
    'type': spec.type,
    if (spec.values.isNotEmpty) 'values': spec.values,
    if (spec.min != null) 'min': spec.min,
    if (spec.max != null) 'max': spec.max,
  };

  static String _error(
    String code,
    String message,
    List<ImageGenServiceConfig> services, {
    int? status,
  }) => jsonEncode({
    'type': 'tool_error',
    'error': code,
    'message': message,
    if (status != null) 'status': status,
    'tool': name,
    'available': [for (final s in usable(services)) s.listLabel],
  });
}
