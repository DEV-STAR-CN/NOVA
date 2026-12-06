import '../../../models/media_creation.dart';
import '../../../providers/settings_provider.dart';
import '../../api/chat_api_helpers.dart';
import '../../api/stream/stream_chunk.dart' show mimeTypeFromImageUri;
import '../gemini_media_models.dart';
import '../media_adapter.dart';
import '../media_image_parameters.dart';
import '../media_request.dart';
import '../openrouter_media_catalog.dart';
import 'gemini_images.dart';
import 'native_image_size.dart';
import 'openai_images.dart';
import 'openai_videos.dart';

class OpenRouterMediaAdapter implements MediaAdapter {
  const OpenRouterMediaAdapter(this.mode, this.model);
  final MediaMode mode;
  final OpenRouterMediaModel? model;

  /// Body fields that pick the image dimensions.
  static const _sizingKeys = {'size', 'aspect_ratio', 'resolution'};

  OpenRouterMediaModel? _knownImageModel(ProviderConfig provider, String id) =>
      mode == MediaMode.image
      ? OpenRouterMediaModel.knownGptImage26(provider.baseUrl, id)
      : null;

  @override
  MediaCapabilities capabilities(ProviderConfig provider, String modelId) {
    final id = apiModelId(provider, modelId);
    if (_knownImageModel(provider, id) case final known?
        when model?.imageResolutions.isNotEmpty != true) {
      return (model ?? known).creationCapabilities(
        pixelSizePresets: OpenAiImagesAdapter.sizePresets,
      );
    }
    if (model != null) return model!.capabilities;
    if (mode == MediaMode.image && isGeminiImageModel(id)) {
      final native = const GeminiImagesAdapter().capabilities(
        provider,
        modelId,
      );
      return MediaCapabilities(
        aspectRatios: native.aspectRatios,
        maxReferenceImages: native.maxReferenceImages,
      );
    }
    return const MediaCapabilities(aspectRatios: ['auto']);
  }

  @override
  Stream<MediaEvent> generate(
    MediaContext context,
    MediaRequest request,
  ) async* {
    final video = mode == MediaMode.video;
    final id = apiModelId(context.provider, request.modelId);
    final known = _knownImageModel(context.provider, id);
    final pixelSizing =
        known != null && model?.imageResolutions.isNotEmpty != true;
    final params = request.parameters;
    final headers = context.headers(request.modelId);
    // The image panel's values are sent under OpenRouter's own field names
    // whatever shape the panel stored them for: an explicit protocol override
    // decides which adapter runs (see media_image_parameters.dart). They are
    // the model defaults, so a control set for this call overrides them below.
    final panel = video
        ? null
        : MediaImageParameters.resolve(context.provider, request.modelId);
    final panelFields = Map<String, Object>.of(
      panel?.rawFields() ?? const <String, Object>{},
    );
    // Pixel-sized models build their sizing group from the creation controls
    // below; a panel value there would make that group look already decided.
    final creationSizing =
        params['size'] != null ||
        (request.aspectRatio != 'auto' && !context.fromChat);
    if (creationSizing) {
      panelFields.removeWhere((key, _) => _sizingKeys.contains(key));
    }
    final body = context.body(request, {
      'model': id,
      'prompt': request.prompt,
      ...panelFields,
      if (!pixelSizing && request.aspectRatio != 'auto')
        'aspect_ratio': request.aspectRatio,
      if (params['seed'] case final int seed) 'seed': seed,
      if (video) ...{
        if (request.durationSec case final value?) 'duration': value,
        if (request.resolution case final value?) 'resolution': value,
        if (params['generate_audio'] case final bool value)
          'generate_audio': value,
      } else ...{
        'response_format': 'url',
        if (request.count > 1) 'n': request.count,
        if (params['size'] case final String size when !pixelSizing)
          'resolution': size,
        if (params['quality'] case final String quality) 'quality': quality,
        if (params['format'] case final String format) 'output_format': format,
        if (params['background'] case final String background)
          'background': background,
      },
      if (request.inputImages.isNotEmpty)
        (video ? 'frame_images' : 'input_references'): [
          for (final image in request.inputImages)
            {
              'type': 'image_url',
              'image_url': {'url': await mediaReferenceDataUri(image)},
              if (video)
                'frame_type': image.role == MediaReferenceRole.lastFrame
                    ? 'last_frame'
                    : 'first_frame',
            },
        ],
    });
    final format = switch (body['output_format']) {
      final String value => value.trim().toLowerCase(),
      _ => null,
    };
    // Custom JSON owns the sizing group if it sets any of these fields.
    if (pixelSizing &&
        !const ['size', 'aspect_ratio', 'resolution'].any(body.containsKey)) {
      final selected = params['size'];
      if (selected == null || selected == 'auto') {
        if (request.aspectRatio != 'auto') {
          body['aspect_ratio'] = request.aspectRatio;
        }
      } else {
        final userPreset =
            panel?.resolutionPresets.contains(selected.toString()) == true;
        final preset = userPreset
            ? null
            : OpenAiImagesAdapter.sizePresets[selected];
        final size = preset != null
            ? preset[request.aspectRatio]
            : selected.toString().trim();
        if (size == null || size.isEmpty) {
          throw MediaFailure(
            MediaFailureKind.parameters,
            'Invalid image size $selected for aspect ratio ${request.aspectRatio}',
          );
        }
        // OpenRouter /images accepts provider-specific pixel sizes.
        body['size'] = size;
      }
    }
    // Custom JSON takes precedence, including an explicitly set compression.
    final compression = video ? null : (model ?? known)?.outputCompression;
    if (compression != null &&
        !body.containsKey(compression.key) &&
        compression.outputFormats.contains(format == 'jpg' ? 'jpeg' : format) &&
        params[compression.storageKey] != null) {
      body[compression.key] = compression.parseDraft(
        params[compression.storageKey],
      );
    }
    final response = await context.jsonRequest(
      'POST',
      context.endpoint(video ? 'videos' : 'images'),
      headers: headers,
      body: body,
    );
    if (video) {
      yield* pollOpenAiVideo(context, request, response, headers);
    } else {
      final mime = format == 'gif' ? 'image/gif' : imageMime(format);
      yield MediaOutput(_parseImages(response, mime));
    }
  }

  static String? _rasterMime(Object? value) => switch (value) {
    final String mime => switch (mime.trim().toLowerCase()) {
      'image/jpg' || 'image/jpeg' => 'image/jpeg',
      'image/png' => 'image/png',
      'image/webp' => 'image/webp',
      'image/gif' => 'image/gif',
      _ => null,
    },
    _ => null,
  };

  static List<MediaResult> _parseImages(
    Map<String, dynamic> response,
    String fallbackMime,
  ) {
    final rows = response['data'];
    if (rows is! List) {
      return parseOpenAiMediaImages(response, mime: fallbackMime);
    }
    final results = <MediaResult>[];
    for (final row in rows.whereType<Map>()) {
      final inferred = switch (row['url']) {
        final String url => mimeTypeFromImageUri(url),
        _ => null,
      };
      final mime =
          _rasterMime(row['media_type']) ??
          _rasterMime(inferred) ??
          fallbackMime;
      try {
        results.addAll(
          parseOpenAiMediaImages({
            'data': [row],
          }, mime: mime),
        );
      } on MediaFailure catch (failure) {
        // The shared parser skips rows without an image in a batch.
        if (failure.kind != MediaFailureKind.invalidResponse) rethrow;
      }
    }
    return results.isEmpty
        ? parseOpenAiMediaImages(response, mime: fallbackMime)
        : results;
  }
}
