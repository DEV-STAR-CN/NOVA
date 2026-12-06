import '../../network/provider_http_exception.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../custom_request_merger.dart';
import '../../../models/model_spec.dart';
import '../../../models/token_usage.dart';
import '../../../providers/settings_provider.dart';
import '../../../utils/multimodal_input_utils.dart';
import '../../../../utils/app_directories.dart';
import '../../../../utils/kelivo_file_uri.dart';
import '../../../../utils/sandbox_path_resolver.dart';
import '../../../models/image_context.dart';
import '../../endpoint_latency_service.dart'
    show imageEditUrl, imageGenerationUrl;
import '../../image_gen/image_gen_params.dart';
import '../../model_spec/model_spec_resolver.dart';
import '../chat_api_helpers.dart';
import '../request_image_context.dart';
import '../retry_policy.dart' show httpStatusFromError;
import '../stream/stream_chunk.dart';
import '../stream/stream_chunk_emit.dart';
import '../stream/stream_chunk_ids.dart';

bool shouldUseOpenAIImagesApi(ProviderConfig config, String modelId) {
  return ModelSpecResolver.instance.spec(config, modelId).type ==
      ModelType.image;
}

bool _supportsOpenAIImageEdits(ProviderConfig config, String modelId) {
  return ModelSpecResolver.instance
      .spec(config, modelId)
      .input
      .contains(Modality.image);
}

Stream<StreamChunk> sendOpenAIImagesStream(
  http.Client client,
  ProviderConfig config,
  String modelId,
  List<Map<String, dynamic>> messages, {
  List<String>? userImagePaths,
  RequestImageContext? imageContext,
  bool skipImageParsing = false,
  Map<String, String>? extraHeaders,
  Map<String, dynamic>? extraBody,
}) async* {
  final input = await _openAIImagesInput(
    messages,
    userImagePaths,
    allowRemoteImages: imageContext?.allowsRemoteUserImages ?? true,
    skipImageParsing: skipImageParsing,
    validateRemoteImages: imageContext == null,
  );
  final imageRefs = await _projectImageReferences(input, imageContext);
  // Nova: parameters picked in the image panel plus the enabled user-defined
  // ones (see image_gen_params.dart).
  final params = ImageGenParams.requestValues(config, modelId);
  final outputMime = _openAIImagesOutputMime(
    config,
    modelId,
    extraBody,
    picked: params['output_format']?.toString(),
  );
  final upstreamModelId = apiModelId(config, modelId);
  if (imageRefs.isNotEmpty && !_supportsOpenAIImageEdits(config, modelId)) {
    throw UnsupportedError(
      'OpenAI Images API model $upstreamModelId does not support image edits with input images.',
    );
  }
  final maxRefs = ImageGenParams.maxReferences(config, modelId);
  if (maxRefs != null && imageRefs.length > maxRefs) {
    throw ArgumentError(
      'Too many reference images: ${imageRefs.length} '
      '($upstreamModelId accepts at most $maxRefs).',
    );
  }
  Future<Map<String, dynamic>> send(
    Map<String, Object> fields,
    List<ImageRef> refs,
  ) => refs.isEmpty
      ? _sendOpenAIImageGeneration(
          client,
          config,
          modelId,
          input.prompt,
          fields: fields,
          extraHeaders: extraHeaders,
          extraBody: extraBody,
        )
      : _sendOpenAIImageEdit(
          client,
          config,
          modelId,
          input.prompt,
          refs,
          fields: fields,
          extraHeaders: extraHeaders,
          extraBody: extraBody,
        );
  final Map<String, dynamic> response;
  if (ImageGenParams.targetFor(config, modelId) ==
      ImageParamTarget.openRouter) {
    response = await _sendOpenRouterImages(
      client,
      config,
      modelId,
      input.prompt,
      imageRefs,
      fields: params,
      extraHeaders: extraHeaders,
      extraBody: extraBody,
    );
  } else {
    // Relays: ratio and resolution go as one `size` first; a relay that
    // refuses it gets them under their own names, and that is remembered.
    // A value the user typed themselves is never retried in another shape:
    // its refusal is what they need to see.
    // A selected preset stays raw even when its text equals a built-in tier;
    // only the model's own tier choices are converted to WxH.
    final pickedResolution = params['resolution']?.toString();
    final resolutionIsPreset =
        pickedResolution != null &&
        ImageGenParams.resolutionPresetsFor(
          config,
          modelId,
        ).contains(pickedResolution);
    final format = ImageGenParams.sizeFormatFor(config, modelId);
    final fields = ImageGenParams.openAIImagesFields(
      params,
      format,
      resolutionIsPreset: resolutionIsPreset,
    );
    Map<String, dynamic>? sized;
    try {
      sized = await send(fields, imageRefs);
    } on HttpException catch (e) {
      final status = httpStatusFromError(e);
      final retryable =
          format == ImageSizeFormat.size &&
          fields.containsKey('size') &&
          ImageGenParams.formatMatters(params) &&
          !ImageGenParams.hasUserDefinedValues(config, modelId) &&
          (status == 400 || status == 422);
      if (!retryable) rethrow;
    }
    if (sized != null) {
      response = sized;
    } else {
      final refs = imageContext != null && imageRefs.isNotEmpty
          ? await _projectImageReferences(input, imageContext)
          : imageRefs;
      // Do not resend cached pixels after revocation or silently change an
      // edit into a generation (or an edit with fewer references).
      if (refs.length != imageRefs.length ||
          refs.indexed.any((entry) => entry.$2.src != imageRefs[entry.$1].src)) {
        throw StateError('A reference image changed or is no longer available.');
      }
      response = await send(
        ImageGenParams.openAIImagesFields(
          params,
          ImageSizeFormat.raw,
          resolutionIsPreset: resolutionIsPreset,
        ),
        refs,
      );
      ImageGenParams.learnSizeFormat(config, modelId, ImageSizeFormat.raw);
    }
  }
  final images = await _openAIImagesFromResponse(
    response,
    outputMime: outputMime,
  );
  final usage = _openAIImagesUsage(response);
  final ids = StreamChunkIds('finish');
  yield* emitImages(images, ids: ids);
  yield* emitFinish(
    ids: ids,
    usage: usage,
    totalTokens: usage?.totalTokens ?? 0,
  );
}

Future<Map<String, dynamic>> _sendOpenAIImageGeneration(
  http.Client client,
  ProviderConfig config,
  String modelId,
  String prompt, {
  Map<String, Object> fields = const {},
  Map<String, String>? extraHeaders,
  Map<String, dynamic>? extraBody,
}) async {
  final body = <String, dynamic>{
    'model': apiModelId(config, modelId),
    'prompt': prompt,
    ...fields,
  };
  _applyOpenAIImagesExtraBody(body, config, modelId, extraBody);
  final response = await client.post(
    // Nova: image endpoint of the provider, or OpenRouter's image API.
    Uri.parse(imageGenerationUrl(config)),
    headers: _openAIImagesJsonHeaders(
      config,
      modelId,
      extraHeaders: extraHeaders,
    ),
    body: jsonEncode(body),
  );
  return _decodeOpenAIImagesResponse(response);
}

Future<Map<String, dynamic>> _sendOpenAIImageEdit(
  http.Client client,
  ProviderConfig config,
  String modelId,
  String prompt,
  List<ImageRef> imageRefs, {
  Map<String, Object> fields = const {},
  Map<String, String>? extraHeaders,
  Map<String, dynamic>? extraBody,
}) async {
  final allRemote = imageRefs.every((ref) => ref.kind == 'url');
  if (allRemote) {
    final body = <String, dynamic>{
      'model': apiModelId(config, modelId),
      'prompt': prompt,
      ...fields,
      'images': [
        for (final ref in imageRefs) {'image_url': ref.src},
      ],
    };
    _applyOpenAIImagesExtraBody(body, config, modelId, extraBody);
    final response = await client.post(
      Uri.parse(imageEditUrl(config)),
      headers: _openAIImagesJsonHeaders(
        config,
        modelId,
        extraHeaders: extraHeaders,
      ),
      body: jsonEncode(body),
    );
    return _decodeOpenAIImagesResponse(response);
  }

  if (imageRefs.any((ref) => ref.kind == 'url')) {
    throw const FormatException(
      'OpenAI image edits cannot mix remote image URLs with local image files.',
    );
  }

  final request = http.MultipartRequest(
    'POST',
    Uri.parse(imageEditUrl(config)),
  );
  request.headers.addAll(
    _openAIImagesMultipartHeaders(config, modelId, extraHeaders: extraHeaders),
  );
  request.fields['model'] = apiModelId(config, modelId);
  request.fields['prompt'] = prompt;
  final body = <String, dynamic>{...fields};
  _applyOpenAIImagesExtraBody(body, config, modelId, extraBody);
  for (final entry in body.entries) {
    if (entry.value == null) continue;
    request.fields[entry.key] = entry.value.toString();
  }
  for (final ref in imageRefs) {
    final file = await _tryOpenAIImageMultipartFile(ref);
    if (file != null) request.files.add(file);
  }
  final streamed = await client.send(request);
  final response = await http.Response.fromStream(streamed);
  return _decodeOpenAIImagesResponse(response);
}

/// Nova: OpenRouter's image API takes generation and edits on one endpoint;
/// reference images go in `input_references` as URLs or data URLs.
Future<Map<String, dynamic>> _sendOpenRouterImages(
  http.Client client,
  ProviderConfig config,
  String modelId,
  String prompt,
  List<ImageRef> imageRefs, {
  required Map<String, Object> fields,
  Map<String, String>? extraHeaders,
  Map<String, dynamic>? extraBody,
}) async {
  final references = <Map<String, dynamic>>[];
  for (final ref in imageRefs) {
    final url = ref.kind == 'path'
        ? await tryEncodeBase64DataUrl(ref.src, explicitMime: ref.mime)
        : ref.src;
    if (url == null || url.trim().isEmpty) continue;
    references.add({
      'type': 'image_url',
      'image_url': {'url': url},
    });
  }
  final body = <String, dynamic>{
    'model': apiModelId(config, modelId),
    'prompt': prompt,
    ...fields,
    if (references.isNotEmpty) 'input_references': references,
  };
  _applyOpenAIImagesExtraBody(body, config, modelId, extraBody);
  final response = await client.post(
    Uri.parse(imageGenerationUrl(config)),
    headers: _openAIImagesJsonHeaders(
      config,
      modelId,
      extraHeaders: extraHeaders,
    ),
    body: jsonEncode(body),
  );
  return _decodeOpenAIImagesResponse(response);
}

Future<String> _lastOpenAIImagePrompt(
  List<Map<String, dynamic>> messages,
  int userIndex, {
  required bool skipImageParsing,
  required bool allowRemoteImages,
  required bool validateRemoteImages,
}) async {
  final hasOwners = messages.any((m) => m.containsKey(imageContextOwnerKey));
  for (int i = userIndex; i >= 0; i--) {
    if (!isUserInputMessage(messages[i], hasOwners: hasOwners)) continue;
    final content = messages[i]['content'];
    if (content is List) {
      final buffer = StringBuffer();
      for (final part in content) {
        if (part is! Map) continue;
        final type = (part['type'] ?? '').toString();
        if (type == 'text' || type == 'input_text') {
          final text = (part['text'] ?? part['content'] ?? '').toString();
          if (text.trim().isNotEmpty) {
            if (buffer.isNotEmpty) buffer.writeln();
            buffer.write(text.trim());
          }
        }
      }
      final prompt = buffer.toString().trim();
      if (prompt.isNotEmpty) return prompt;
      continue;
    }
    final parsed = await parseTextAndImages(
      (content ?? '').toString(),
      literalText: internalLiteralText(messages[i]),
      allowRemoteImages: allowRemoteImages,
      allowLocalImages: true,
      keepRemoteMarkdownText: !allowRemoteImages,
      skipImageParsing: skipImageParsing,
      imageReferences: internalImageReferences(messages[i]),
      validateRemoteImages: validateRemoteImages,
    );
    final prompt = parsed.text.trim();
    if (prompt.isNotEmpty) return prompt;
  }
  return '';
}

Future<_OpenAIImagesInput> _openAIImagesInput(
  List<Map<String, dynamic>> messages,
  List<String>? userImagePaths, {
  required bool allowRemoteImages,
  required bool skipImageParsing,
  required bool validateRemoteImages,
}) async {
  final userIndex = lastUserInputIndex(messages);
  final prompt = await _lastOpenAIImagePrompt(
    messages,
    userIndex,
    skipImageParsing: skipImageParsing,
    allowRemoteImages: allowRemoteImages,
    validateRemoteImages: validateRemoteImages,
  );
  if (userIndex < 0) return _OpenAIImagesInput(prompt: prompt);
  final user = messages[userIndex];
  _OpenAIImagesInput forMessage(
    Map<String, dynamic> message,
    List<ImageRef> refs,
  ) => _OpenAIImagesInput(
    prompt: prompt,
    imageRefs: refs,
    owner: message[imageContextOwnerKey]?.toString(),
    source: message['role'] == 'assistant'
        ? ContextImageSource.assistant
        : ContextImageSource.user,
  );

  // Structured attachment metadata is authoritative, including when it has
  // no image entries. Do not fall back to a second copy in the composer paths.
  final media = parseInternalMediaRefs(user[multimodalInternalMediaPathsKey]);
  if (media.isNotEmpty) return forMessage(user, _imageMediaRefs(media));
  final paths = [
    for (final path in userImagePaths ?? const <String>[])
      if (path.trim().isNotEmpty) _imageRefFromSource(path.trim()),
  ];
  if (paths.isNotEmpty) return forMessage(user, paths);

  final userRefs = await _messageImageRefs(
    user,
    skipImageParsing: skipImageParsing,
    allowRemoteImages: allowRemoteImages,
    validateRemoteImages: validateRemoteImages,
  );
  if (userRefs.isNotEmpty) return forMessage(user, userRefs);

  for (var i = userIndex - 1; i >= 0; i--) {
    final message = messages[i];
    if (message['role'] != 'assistant') continue;
    final structured = _imageMediaRefs(
      parseInternalMediaRefs(message[multimodalInternalMediaPathsKey]),
    );
    final refs = structured.isNotEmpty
        ? structured
        : await _messageImageRefs(
            message,
            skipImageParsing: skipImageParsing,
            allowRemoteImages: allowRemoteImages,
            validateRemoteImages: false,
          );
    if (refs.isNotEmpty) return forMessage(message, [refs.last]);
  }
  return _OpenAIImagesInput(prompt: prompt);
}

List<ImageRef> _imageMediaRefs(List<InternalMediaRef> media) => [
  for (final ref in media)
    if (isImageMime(mimeForInternalMediaRef(ref)))
      _imageRefFromSource(ref.uri, mime: ref.mime),
];

Future<List<ImageRef>> _messageImageRefs(
  Map<String, dynamic> message, {
  required bool skipImageParsing,
  required bool allowRemoteImages,
  bool validateRemoteImages = true,
}) async {
  final content = message['content'];
  if (content is List) return _extractOpenAIImageRefs(content);
  return (await parseTextAndImages(
    (content ?? '').toString(),
    literalText: internalLiteralText(message),
    allowRemoteImages: allowRemoteImages,
    allowLocalImages: true,
    keepRemoteMarkdownText: false,
    skipImageParsing: skipImageParsing,
    imageReferences: internalImageReferences(message),
    validateRemoteImages: validateRemoteImages,
  )).images;
}

Future<List<ImageRef>> _projectImageReferences(
  _OpenAIImagesInput input,
  RequestImageContext? context,
) async {
  if (context == null) {
    // Legacy callers can still supply ordinary attachments, but cannot resolve
    // a chat handle or claim ownership of a managed Creation original.
    return [
      for (final ref in input.imageRefs)
        if (RequestImageContext.referenceHandle(ref.src) == null &&
            (ref.kind != 'path' || !_isCreationPath(ref.src)))
          ref,
    ];
  }
  // Match the existing projection's last registered occurrence per handle.
  final byHandle = {for (final image in context.images) image.handle: image};
  final owned = byHandle.values.where(
    (image) =>
        image.identity.messageId == input.owner && image.source == input.source,
  );
  final refs = <String>[];
  for (final ref in input.imageRefs) {
    final handle = RequestImageContext.referenceHandle(ref.src);
    final normalized = handle == null
        ? SandboxPathResolver.dedupeKey(ref.src)
        : null;
    final occurrence = owned.where((image) {
      return handle == null
          ? SandboxPathResolver.dedupeKey(image.uri) == normalized
          : image.handle == handle;
    }).lastOrNull;
    if (occurrence == null) continue;
    if ((_isCreationPath(occurrence.uri) &&
            (occurrence.creationUri == null ||
                context.ownsCreationImage == null)) ||
        (!context.allowsRemoteUserImages &&
            RequestImageContext.isRemoteHttpUrl(occurrence.uri))) {
      continue;
    }
    // Never send or reinterpret a rejected handle as a file path. Reuse the
    // chat projection for exclusions, history retention, budgets and managed
    // Creation ownership checks. Only the adapter's selected inputs enter it.
    refs.add(occurrence.reference);
  }
  final projected = await context.project({
    'messages': [
      {
        'role': 'user',
        'content': [
          for (final ref in refs)
            {
              'type': 'image_url',
              'image_url': {'url': ref},
            },
        ],
      },
    ],
  });
  final content = (projected['messages'] as List).single['content'] as List;
  return [
    for (final part in content.whereType<Map>())
      if (RequestImageContext.userImageUrl(part) case final url?)
        if (RequestImageContext.referenceHandle(url) == null &&
            (url.startsWith('data:image/') ||
                (context.allowsRemoteUserImages &&
                    RequestImageContext.isRemoteHttpUrl(url))))
          _imageRefFromSource(url),
  ];
}

bool _isCreationPath(String source) =>
    KelivoFileUri.decodeToSegments(
      SandboxPathResolver.canonicalize(source),
    )?.firstOrNull == 'generations';

List<ImageRef> _extractOpenAIImageRefs(List<dynamic> content) {
  final refs = <ImageRef>[];
  for (final part in content) {
    if (part is! Map) continue;
    final type = (part['type'] ?? '').toString();
    if (type == 'image_url') {
      _addOpenAIStructuredImageRefs(refs, part['image_url']);
    } else if (type == 'input_image' || type == 'image') {
      _addOpenAIStructuredImageRefs(refs, part['image_url']);
      _addOpenAIStructuredImageRefs(refs, part['input_image']);
    }
  }
  return refs;
}

void _addOpenAIStructuredImageRefs(List<ImageRef> refs, dynamic value) {
  if (value == null) return;
  if (value is List) {
    for (final item in value) {
      _addOpenAIStructuredImageRefs(refs, item);
    }
    return;
  }
  if (value is Map) {
    _addOpenAIStructuredImageRefs(refs, value['url'] ?? value['image_url']);
    final data = value['data'];
    if (data != null) {
      final type = (value['type'] ?? '').toString().trim().toLowerCase();
      final mime = (value['mime_type'] ?? value['media_type'] ?? 'image/png')
          .toString()
          .trim();
      _addOpenAIStructuredImageData(
        refs,
        data,
        isBase64: type == 'base64',
        mime: mime.isEmpty ? 'image/png' : mime,
      );
    }
    return;
  }
  final source = value.toString().trim();
  if (source.isNotEmpty) refs.add(_imageRefFromSource(source));
}

void _addOpenAIStructuredImageData(
  List<ImageRef> refs,
  dynamic data, {
  required bool isBase64,
  required String mime,
}) {
  if (data is List) {
    for (final item in data) {
      _addOpenAIStructuredImageData(refs, item, isBase64: isBase64, mime: mime);
    }
    return;
  }
  var source = data.toString().trim();
  if (source.isEmpty) return;
  if (isBase64 && !source.startsWith('data:')) {
    source = 'data:$mime;base64,$source';
  }
  refs.add(_imageRefFromSource(source));
}

ImageRef _imageRefFromSource(String source, {String? mime}) {
  if (source.startsWith('data:')) {
    return ImageRef('data', source, mime: mime);
  }
  if (source.startsWith('http://') || source.startsWith('https://')) {
    return ImageRef('url', source, mime: mime);
  }
  return ImageRef('path', source, mime: mime);
}

Future<http.MultipartFile?> _tryOpenAIImageMultipartFile(ImageRef ref) async {
  if (ref.kind == 'data') {
    final mime = (ref.mime != null && ref.mime!.trim().isNotEmpty)
        ? ref.mime!.trim()
        : mimeFromDataUrl(ref.src);
    final commaIndex = ref.src.indexOf(',');
    final payload = commaIndex >= 0
        ? ref.src.substring(commaIndex + 1)
        : ref.src;
    return http.MultipartFile.fromBytes(
      'image[]',
      base64Decode(payload.replaceAll(RegExp(r'\s'), '')),
      filename: 'image.${AppDirectories.extFromMime(mime)}',
      contentType: _openAIImageMediaType(mime),
    );
  }
  try {
    final fixed = SandboxPathResolver.resolveForIo(ref.src);
    if (fixed == null) return null;
    final file = File(fixed);
    if (!await file.exists()) return null;
    final mime = (ref.mime != null && ref.mime!.trim().isNotEmpty)
        ? ref.mime!.trim()
        : mimeFromPath(fixed);
    return await http.MultipartFile.fromPath(
      'image[]',
      fixed,
      contentType: _openAIImageMediaType(mime),
    );
  } catch (_) {
    return null;
  }
}

MediaType _openAIImageMediaType(String mime) {
  final normalized = mime.trim().toLowerCase();
  if (normalized == 'image/jpeg' ||
      normalized == 'image/png' ||
      normalized == 'image/webp') {
    return MediaType.parse(normalized);
  }
  throw FormatException(
    'OpenAI image edits only support image/jpeg, image/png, and image/webp; got $mime.',
  );
}

Map<String, String> _openAIImagesJsonHeaders(
  ProviderConfig config,
  String modelId, {
  Map<String, String>? extraHeaders,
}) {
  return customHeaders(
    config,
    modelId,
    baseHeaders: <String, String>{
      'Authorization': 'Bearer ${apiKeyForRequest(config, modelId)}',
      'Content-Type': 'application/json',
    },
    assistantHeaders: extraHeaders,
  );
}

Map<String, String> _openAIImagesMultipartHeaders(
  ProviderConfig config,
  String modelId, {
  Map<String, String>? extraHeaders,
}) {
  final headers = customHeaders(
    config,
    modelId,
    baseHeaders: <String, String>{
      'Authorization': 'Bearer ${apiKeyForRequest(config, modelId)}',
    },
    assistantHeaders: extraHeaders,
  );
  headers.removeWhere((key, _) => key.toLowerCase() == 'content-type');
  return headers;
}

void _applyOpenAIImagesExtraBody(
  Map<String, dynamic> body,
  ProviderConfig config,
  String modelId,
  Map<String, dynamic>? extraBody,
) {
  final custom = customBody(config, modelId, assistantBody: extraBody);
  CustomRequestMerger.applyBody(body, custom);
}

String _openAIImagesOutputMime(
  ProviderConfig config,
  String modelId,
  Map<String, dynamic>? extraBody, {
  String? picked,
}) {
  final body = <String, dynamic>{if (picked != null) 'output_format': picked};
  _applyOpenAIImagesExtraBody(body, config, modelId, extraBody);
  final format = (body['output_format'] ?? '').toString().trim().toLowerCase();
  switch (format) {
    case '':
    case 'png':
      return 'image/png';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'webp':
      return 'image/webp';
    default:
      throw FormatException(
        'OpenAI Images API output_format must be png, jpeg, or webp; got $format.',
      );
  }
}

Map<String, dynamic> _decodeOpenAIImagesResponse(http.Response response) {
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw ProviderHttpException(response, response.body);
  }
  final decoded = jsonDecode(response.body);
  if (decoded is! Map) {
    throw const FormatException(
      'OpenAI Images API returned a non-object body.',
    );
  }
  return decoded.cast<String, dynamic>();
}

Future<List<({String uri, String mimeType})>> _openAIImagesFromResponse(
  Map<String, dynamic> response, {
  required String outputMime,
}) async {
  final data = response['data'];
  if (data is! List || data.isEmpty) {
    return const <({String uri, String mimeType})>[];
  }
  final images = <({String uri, String mimeType})>[];
  for (final item in data) {
    if (item is! Map) continue;
    final url = (item['url'] ?? '').toString().trim();
    if (url.isNotEmpty) {
      images.add((uri: url, mimeType: mimeTypeFromImageUri(url) ?? outputMime));
      continue;
    }
    final b64 = (item['b64_json'] ?? '').toString().trim();
    if (b64.isEmpty) continue;
    // Nova: OpenRouter says what it returned in `media_type`.
    final reported = (item['media_type'] ?? '').toString().trim();
    final mime = reported.startsWith('image/') ? reported : outputMime;
    final path = await AppDirectories.saveBase64Image(mime, b64);
    if (path == null || path.isEmpty) {
      throw const FileSystemException(
        'Failed to save OpenAI Images API base64 image.',
      );
    }
    final uri = SandboxPathResolver.canonicalize(path);
    images.add((uri: uri, mimeType: mime));
  }
  return images;
}

TokenUsage? _openAIImagesUsage(Map<String, dynamic> response) {
  final usage = response['usage'];
  if (usage is! Map) return null;
  final input =
      (usage['input_tokens'] ?? usage['prompt_tokens'] ?? 0) as int? ?? 0;
  final output =
      (usage['output_tokens'] ?? usage['completion_tokens'] ?? 0) as int? ?? 0;
  return TokenUsage(
    promptTokens: input,
    completionTokens: output,
    totalTokens: input + output,
  );
}

class _OpenAIImagesInput {
  const _OpenAIImagesInput({
    required this.prompt,
    this.imageRefs = const [],
    this.owner,
    this.source = ContextImageSource.user,
  });

  final String prompt;
  final List<ImageRef> imageRefs;
  final String? owner;
  final ContextImageSource source;
}
