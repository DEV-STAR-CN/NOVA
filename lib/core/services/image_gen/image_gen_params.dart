// Nova: image generation parameters (aspect ratio, resolution, quality, ...).
//
// Which parameters a model takes comes from OpenRouter's image model list
// (see openrouter_image_catalog.dart) or, elsewhere, from a small built-in
// table. The values the user picked are stored per provider and model in
// ProviderConfig.modelOverrides[modelId], so they travel with backups, and
// every request path (chat now, the image studio later) reads them from the
// config it is given. Only picked values are sent; the model's custom body
// rows are applied afterwards and win over them.
//
// Next to the picked values a model may carry user-defined parameters
// (imageCustomParams, sent when enabled) and resolution presets
// (resolutionPresets, offered in the panel and sent as the protocol's own
// field, unchanged). Both are shared with Settings → Image services through
// ImageGenModelConfig, so the chat panel and the image tool behave the same.
import 'dart:math' as math;

import '../../models/image_param_definition.dart';
import '../../models/image_param_keys.dart';
import '../../models/model_spec.dart';
import '../../models/provider_endpoint.dart';
import '../../providers/settings_provider.dart';
import '../api/chat_api_helpers.dart' show apiModelId;
import '../endpoint_latency_service.dart' show isOpenRouterConfig;
import '../model_catalog/openrouter_image_catalog.dart';
import '../model_override_payload_parser.dart';
import '../model_spec/model_spec_resolver.dart';
import 'image_gen_provider_config.dart';
import 'image_gen_service_config.dart';

/// How ratio and resolution are sent to an OpenAI-style relay.
enum ImageSizeFormat {
  /// Converted to `size: "WxH"` (what OpenAI's own API takes).
  size,

  /// `aspect_ratio` / `resolution` as they are.
  raw,
}

/// The request shape a model's image parameters go into.
enum ImageParamTarget {
  /// OpenRouter's `/api/v1/images`: fields as they are.
  openRouter,

  /// An OpenAI-style `/images/generations` relay.
  openAIImages,

  /// Gemini's `generationConfig.imageConfig`.
  gemini,
}

class ImageGenParams {
  ImageGenParams._();

  /// Override key holding the picked values (`{name: value}`).
  static const String overrideKey = ImageParamKeys.params;

  /// Override key holding the [ImageSizeFormat] a relay accepted.
  static const String sizeFormatKey = ImageParamKeys.sizeFormat;

  /// Parameters that limit the request rather than being picked.
  static const String referencesKey = ImageParamKeys.references;

  /// Override key holding the user-defined parameters.
  static const String customParamsKey = ImageParamKeys.customParams;

  /// Override key holding the resolution presets.
  static const String resolutionPresetsKey = ImageParamKeys.presets;

  /// Override key holding the raw custom body rows.
  static const String bodyKey = ImageParamKeys.body;

  /// Field names the request builders generate themselves. A user-defined
  /// parameter may not use them: it would collide with a generated value.
  static const Set<String> reservedCustomKeys = {
    // OpenAI Images / OpenRouter body.
    'model',
    'prompt',
    'size',
    'aspect_ratio',
    'resolution',
    'quality',
    'background',
    'n',
    'output_compression',
    'output_format',
    'images',
    'input_references',
    // Gemini generateContent body and generationConfig.
    'contents',
    'systemInstruction',
    'tools',
    'toolConfig',
    'generationConfig',
    'responseModalities',
    'imageConfig',
    'aspectRatio',
    'imageSize',
    'maxOutputTokens',
    'temperature',
    'topP',
  };

  /// Saves a learned [ImageSizeFormat]. Set by SettingsProvider at startup;
  /// without it the choice is only kept until the app closes.
  static void Function(String providerKey, String modelId, ImageSizeFormat f)?
  persistSizeFormat;

  static final Map<String, ImageSizeFormat> _learned = {};

  /// Where [modelId]'s parameters go, or null when it is not an image model
  /// that takes parameters.
  static ImageParamTarget? targetFor(ProviderConfig cfg, String modelId) {
    final spec = ModelSpecResolver.instance.spec(cfg, modelId);
    final kind = ProviderConfig.classify(
      cfg.id,
      explicitType: cfg.providerType,
    );
    if (kind == ProviderKind.google) {
      return spec.output.contains(Modality.image)
          ? ImageParamTarget.gemini
          : null;
    }
    if (spec.type != ModelType.image) return null;
    return isOpenRouterConfig(cfg)
        ? ImageParamTarget.openRouter
        : ImageParamTarget.openAIImages;
  }

  /// Every parameter [modelId] takes, [referencesKey] included. Empty when
  /// it is unknown (only custom body rows apply then).
  static Map<String, ImageParamSpec> allSpecsFor(
    ProviderConfig cfg,
    String modelId,
  ) {
    final target = targetFor(cfg, modelId);
    if (target == null) return const {};
    if (target == ImageParamTarget.openRouter) {
      return OpenRouterImageCatalog.instance.find(cfg, modelId)?.parameters ??
          const {};
    }
    return builtInSpecs(apiModelId(cfg, modelId), gemini: target.isGemini);
  }

  /// The model's own controls, without the resolution presets.
  static Map<String, ImageParamSpec> controlSpecsFor(
    ProviderConfig cfg,
    String modelId,
  ) => {
    for (final e in allSpecsFor(cfg, modelId).entries)
      if (e.key != referencesKey && _controlTypes.contains(e.value.type))
        e.key: e.value,
  };

  /// The parameters the user can pick for [modelId] (the panel's controls).
  /// Resolution presets add their values to the resolution control, and give
  /// the control itself to models whose parameters are otherwise unknown.
  static Map<String, ImageParamSpec> specsFor(
    ProviderConfig cfg,
    String modelId,
  ) {
    final out = Map<String, ImageParamSpec>.of(controlSpecsFor(cfg, modelId));
    final presets = resolutionPresetsFor(cfg, modelId);
    final values = <String>[...?out['resolution']?.values];
    for (final preset in presets) {
      if (!values.contains(preset)) values.add(preset);
    }
    if (out['resolution'] == null) {
      // A resolution stored before the model's parameters were known still
      // applies: it is read back, not guessed.
      final stored = ModelOverridePayloadParser.modelOverride(
        cfg.modelOverrides,
        modelId,
      )[overrideKey];
      final resolution = stored is Map
          ? stored['resolution']?.toString()
          : null;
      if (resolution != null &&
          resolution.trim().isNotEmpty &&
          !values.contains(resolution)) {
        values.add(resolution);
      }
    }
    if (values.isNotEmpty) {
      out['resolution'] = ImageParamSpec(type: 'enum', values: values);
    }
    return out;
  }

  /// Most reference images [modelId] accepts, or null when unknown.
  static int? maxReferences(ProviderConfig cfg, String modelId) =>
      allSpecsFor(cfg, modelId)[referencesKey]?.max?.toInt();

  /// The stored values for [modelId] that its parameters still accept.
  /// Hand-edited or outdated values are dropped, not sent.
  static Map<String, Object> valuesFor(ProviderConfig cfg, String modelId) {
    final raw = ModelOverridePayloadParser.modelOverride(
      cfg.modelOverrides,
      modelId,
    )[overrideKey];
    if (raw is! Map) return const {};
    final specs = specsFor(cfg, modelId);
    return {
      for (final e in raw.entries)
        if (specs[e.key.toString()] case final spec?)
          if (validValue(spec, e.value) case final v?) e.key.toString(): v,
    };
  }

  /// The user-defined parameters stored for [modelId], enabled or not.
  static List<ImageCustomParam> customParamsFor(
    ProviderConfig cfg,
    String modelId,
  ) => ImageCustomParam.listFromJson(
    ModelOverridePayloadParser.modelOverride(
      cfg.modelOverrides,
      modelId,
    )[customParamsKey],
  );

  /// The resolution values the user added for [modelId], in order.
  static List<String> resolutionPresetsFor(ProviderConfig cfg, String modelId) {
    final raw = ModelOverridePayloadParser.modelOverride(
      cfg.modelOverrides,
      modelId,
    )[resolutionPresetsKey];
    if (raw is! List) return const [];
    return cleanResolutionPresets([
      for (final entry in raw)
        if (entry is String) entry,
    ]);
  }

  /// The raw custom body rows stored for [modelId].
  static List<Map<String, String>> bodyRowsFor(
    ProviderConfig cfg,
    String modelId,
  ) {
    final raw = ModelOverridePayloadParser.modelOverride(
      cfg.modelOverrides,
      modelId,
    )[bodyKey];
    if (raw is! List) return const [];
    return [
      for (final row in raw)
        if (row is Map)
          {
            'key': '${row['key'] ?? row['name'] ?? ''}',
            'value': '${row['value'] ?? ''}',
          },
    ];
  }

  /// Everything the panel shows for [modelId].
  static ImageParamsDraft draftFor(ProviderConfig cfg, String modelId) =>
      ImageParamsDraft(
        values: valuesFor(cfg, modelId),
        customParams: customParamsFor(cfg, modelId),
        presets: resolutionPresetsFor(cfg, modelId),
      );

  /// [values] plus the enabled user-defined parameters: what a request sends.
  static Map<String, Object> requestValues(ProviderConfig cfg, String modelId) {
    final out = Map<String, Object>.of(valuesFor(cfg, modelId));
    for (final param in customParamsFor(cfg, modelId)) {
      final key = param.key.trim();
      final value = param.sendValue;
      if (key.isEmpty || value == null) continue;
      if (reservedCustomKeys.contains(key)) continue;
      out[key] = value;
    }
    return out;
  }

  /// True when [modelId]'s request carries a value the user typed themselves
  /// (an enabled custom parameter, or a resolution outside the model's own
  /// values). Such a refusal must be reported, never silently retried.
  static bool hasUserDefinedValues(ProviderConfig cfg, String modelId) {
    if (customParamsFor(
      cfg,
      modelId,
    ).any((p) => p.enabled && p.key.trim().isNotEmpty && p.value != null)) {
      return true;
    }
    final resolution = valuesFor(cfg, modelId)['resolution']?.toString();
    if (resolution == null) return false;
    // A preset, or a value read back from older storage, is the user's own:
    // the model's native list does not contain it.
    if (resolutionPresetsFor(cfg, modelId).contains(resolution)) return true;
    final native = controlSpecsFor(cfg, modelId)['resolution'];
    return native == null || !native.values.contains(resolution);
  }

  /// [value] in the form [spec] takes, or null when it does not fit.
  static Object? validValue(ImageParamSpec spec, Object? value) {
    switch (spec.type) {
      case 'enum':
        final s = value?.toString();
        return s != null && spec.values.contains(s) ? s : null;
      case 'range':
        final n = value is num ? value : num.tryParse('${value ?? ''}');
        if (n == null || !n.isFinite) return null;
        if (spec.min != null && n < spec.min!) return null;
        if (spec.max != null && n > spec.max!) return null;
        return n == n.roundToDouble() ? n.toInt() : n;
      case 'boolean':
        return value is bool ? value : null;
    }
    return null;
  }

  /// [cfg] with [values] stored for [modelId] (an empty map clears them).
  /// Other override keys are kept.
  static ProviderConfig withValues(
    ProviderConfig cfg,
    String modelId,
    Map<String, Object> values,
  ) => _withOverride(cfg, modelId, overrideKey, values.isEmpty ? null : values);

  /// [cfg] with the panel's whole draft stored for [modelId]; the other
  /// override keys (custom body, type, ...) are kept.
  static ProviderConfig applyDraft(
    ProviderConfig cfg,
    String modelId,
    ImageParamsDraft draft,
  ) => _withOverrides(cfg, modelId, {
    overrideKey: draft.values.isEmpty ? null : draft.values,
    customParamsKey: draft.customParams.isEmpty
        ? null
        : ImageCustomParam.listToJson(draft.customParams),
    resolutionPresetsKey: draft.presets.isEmpty
        ? null
        : cleanResolutionPresets(draft.presets),
  });

  /// [cfg] with [rows] as the model's raw custom body (empty clears them).
  static ProviderConfig withBodyRows(
    ProviderConfig cfg,
    String modelId,
    List<Map<String, String>> rows,
  ) => _withOverride(cfg, modelId, bodyKey, rows.isEmpty ? null : rows);

  static ProviderConfig _withOverride(
    ProviderConfig cfg,
    String modelId,
    String key,
    Object? value,
  ) => _withOverrides(cfg, modelId, {key: value});

  static ProviderConfig _withOverrides(
    ProviderConfig cfg,
    String modelId,
    Map<String, Object?> changes,
  ) {
    final overrides = Map<String, dynamic>.from(cfg.modelOverrides);
    final ov = Map<String, dynamic>.from(
      ModelOverridePayloadParser.modelOverride(overrides, modelId),
    );
    for (final entry in changes.entries) {
      if (entry.value == null) {
        ov.remove(entry.key);
      } else {
        ov[entry.key] = entry.value;
      }
    }
    if (ov.isEmpty) {
      overrides.remove(modelId);
    } else {
      overrides[modelId] = ov;
    }
    return cfg.copyWith(modelOverrides: overrides);
  }

  /// The format to try first for an OpenAI-style relay.
  static ImageSizeFormat sizeFormatFor(ProviderConfig cfg, String modelId) {
    final learned = _learned[_learnKey(cfg.id, modelId)];
    if (learned != null) return learned;
    final stored = ModelOverridePayloadParser.modelOverride(
      cfg.modelOverrides,
      modelId,
    )[sizeFormatKey];
    return stored == ImageSizeFormat.raw.name
        ? ImageSizeFormat.raw
        : ImageSizeFormat.size;
  }

  /// Remembers that the relay accepted [format] for [modelId].
  static void learnSizeFormat(
    ProviderConfig cfg,
    String modelId,
    ImageSizeFormat format,
  ) {
    if (sizeFormatFor(cfg, modelId) == format) return;
    _learned[_learnKey(cfg.id, modelId)] = format;
    persistSizeFormat?.call(cfg.id, modelId, format);
  }

  /// [cfg] with [format] stored for [modelId] (see [persistSizeFormat]).
  static ProviderConfig withSizeFormat(
    ProviderConfig cfg,
    String modelId,
    ImageSizeFormat format,
  ) => _withOverride(
    cfg,
    modelId,
    sizeFormatKey,
    format == ImageSizeFormat.size ? null : format.name,
  );

  static String _learnKey(String providerKey, String modelId) =>
      '$providerKey::$modelId';

  // ---------------------------------------------------------------------
  // Request fields

  /// Fields for an OpenAI-style images body. The field depends on the format
  /// the relay actually takes, never on the value's shape: with
  /// [ImageSizeFormat.size] a built-in tier becomes `WxH` through [sizeFor],
  /// and a value the user typed themselves is sent as `size` exactly as
  /// typed. [resolutionIsPreset] marks a selected preset: it stays raw even
  /// when its text happens to equal a built-in tier. With
  /// [ImageSizeFormat.raw] everything is sent under its own name.
  static Map<String, Object> openAIImagesFields(
    Map<String, Object> values,
    ImageSizeFormat format, {
    bool resolutionIsPreset = false,
  }) {
    if (format == ImageSizeFormat.raw) return Map.of(values);
    final out = Map<String, Object>.of(values)
      ..remove('aspect_ratio')
      ..remove('resolution');
    final ratio = values['aspect_ratio']?.toString();
    final resolution = values['resolution']?.toString();
    final String? size;
    if (resolution == null) {
      size = sizeFor(ratio, null);
    } else if (resolutionIsPreset || !_isKnownTier(resolution)) {
      // The user's own value: sent as typed, never converted.
      size = resolution;
    } else {
      size = sizeFor(ratio, resolution);
    }
    if (size != null && size.trim().isNotEmpty) out['size'] = size;
    return out;
  }

  /// True when [values] would be sent differently by the two formats, i.e.
  /// trying the other one after a refusal can help.
  static bool formatMatters(Map<String, Object> values) =>
      values.containsKey('aspect_ratio') || values.containsKey('resolution');

  /// `generationConfig.imageConfig` for Gemini, or null when nothing was
  /// picked.
  static Map<String, Object>? geminiImageConfig(Map<String, Object> values) {
    final ratio = values['aspect_ratio']?.toString();
    final res = values['resolution']?.toString();
    final config = <String, Object>{
      if (ratio != null && ratio != 'auto') 'aspectRatio': ratio,
      if (res != null) 'imageSize': res,
    };
    return config.isEmpty ? null : config;
  }

  /// The user-defined parameters of a Gemini request: `generationConfig`
  /// siblings, sent as typed. Ratio and resolution are mapped to
  /// `imageConfig` instead, and generated keys never reach here.
  static Map<String, Object> geminiExtraConfig(Map<String, Object> values) => {
    for (final entry in values.entries)
      if (entry.key != 'aspect_ratio' &&
          entry.key != 'resolution' &&
          !reservedCustomKeys.contains(entry.key))
        entry.key: entry.value,
  };

  /// `WxH` for a ratio and a resolution tier, both optional; null when
  /// neither is given. "auto" stays "auto". Without a tier the short edge is
  /// 1024 (so 1:1, 3:2 and 2:3 give OpenAI's own sizes); with one, the long
  /// edge is the tier. Edges are multiples of 16.
  static String? sizeFor(String? ratio, String? resolution) {
    if (ratio == null && resolution == null) return null;
    if (ratio == 'auto' && resolution == null) return 'auto';
    final (w, h) = _ratio(ratio == 'auto' ? null : ratio) ?? (1, 1);
    final tier = resolution == null ? null : _tierPx[resolution];
    if (resolution != null && tier == null) return null;
    double width, height;
    if (tier == null) {
      final short = 1024 / math.min(w, h);
      width = w * short;
      height = h * short;
    } else {
      final long = tier / math.max(w, h);
      width = w * long;
      height = h * long;
    }
    return '${_round16(width)}x${_round16(height)}';
  }

  static bool _isKnownTier(String resolution) =>
      _tierPx.containsKey(resolution);

  static (double, double)? _ratio(String? ratio) {
    final parts = ratio?.split(':');
    if (parts == null || parts.length != 2) return null;
    final w = double.tryParse(parts[0]);
    final h = double.tryParse(parts[1]);
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return (w, h);
  }

  static int _round16(double v) => math.max(16, (v / 16).round() * 16);

  static const Map<String, int> _tierPx = {
    '512': 512,
    '768': 768,
    '1K': 1024,
    '1.5K': 1536,
    '2K': 2048,
    '4K': 4096,
  };

  static const Set<String> _controlTypes = {'enum', 'range', 'boolean'};

  // ---------------------------------------------------------------------
  // Image services

  /// A provider config that sends [service]'s requests, built from the
  /// model's own parameters. [extraValues] (an agent's call parameters) win
  /// over the stored ones.
  static ProviderConfig configForService(
    ImageGenServiceConfig service, {
    Map<String, Object> extraValues = const {},
  }) {
    final split = service.splitUrl;
    final model = service.model.trim();
    final overrides = service.toOverrides();
    if (extraValues.isNotEmpty) {
      final stored = overrides[overrideKey];
      overrides[overrideKey] = <String, Object>{
        if (stored is Map)
          for (final entry in stored.entries) entry.key.toString(): entry.value,
        ...extraValues,
      };
    }
    return ProviderConfig(
      id: imageServiceProviderKey(service.id),
      enabled: true,
      name: service.providerName,
      apiKey: service.apiKey,
      baseUrl: split.base,
      providerType: ProviderKind.openai,
      extraEndpoints: [
        ProviderEndpoint(
          id: 'image',
          url: split.base,
          isImage: true,
          imagePath: split.imagePath,
        ),
      ],
      // Its provider picked the request shape; auto keeps the address guess.
      imageProtocol: switch (service.protocol) {
        ImageGenProtocol.auto => null,
        ImageGenProtocol.openai => 'openai',
        ImageGenProtocol.openRouter => 'openRouter',
      },
      modelOverrides: {model: overrides},
    );
  }

  // ---------------------------------------------------------------------
  // Built-in table (models OpenRouter does not describe for us)

  /// Parameters of models we know by name. [modelId] is the upstream id;
  /// a vendor prefix (`openai/...`) is ignored.
  static Map<String, ImageParamSpec> builtInSpecs(
    String modelId, {
    bool gemini = false,
  }) {
    var id = modelId.trim().toLowerCase();
    final slash = id.lastIndexOf('/');
    if (slash >= 0) id = id.substring(slash + 1);
    if (id.startsWith('gpt-image-2.5')) return _gptImage25;
    if (id.startsWith('gpt-image-2')) return _gptImage2;
    if (id.contains('nano-banana')) return _nanoBanana;
    if (id.contains('mai-image')) return _maiImage;
    // Gemini image models we do not know by name get the classic ratios, but
    // no resolution tiers: the values a model takes are not ours to guess.
    if (gemini) return id.contains('2.5') ? _gemini25Image : _geminiImageRatios;
    return const {};
  }

  static const _ratiosGpt = [
    '1:1',
    '3:2',
    '2:3',
    '4:3',
    '3:4',
    '16:9',
    '9:16',
    '21:9',
    'auto',
  ];

  static const Map<String, ImageParamSpec> _gptImage25 = {
    'aspect_ratio': ImageParamSpec(type: 'enum', values: _ratiosGpt),
    'quality': ImageParamSpec(
      type: 'enum',
      values: ['auto', 'low', 'medium', 'high', 'xhigh', 'max'],
    ),
    'background': ImageParamSpec(
      type: 'enum',
      values: ['auto', 'transparent', 'opaque'],
    ),
    'n': ImageParamSpec(type: 'range', min: 1, max: 10),
    'output_compression': ImageParamSpec(type: 'range', min: 0, max: 100),
    referencesKey: ImageParamSpec(type: 'range', min: 0, max: 16),
  };

  static const Map<String, ImageParamSpec> _gptImage2 = {
    'aspect_ratio': ImageParamSpec(type: 'enum', values: _ratiosGpt),
    'quality': ImageParamSpec(
      type: 'enum',
      values: ['auto', 'low', 'medium', 'high'],
    ),
    'background': ImageParamSpec(type: 'enum', values: ['auto', 'opaque']),
    'n': ImageParamSpec(type: 'range', min: 1, max: 10),
    'output_compression': ImageParamSpec(type: 'range', min: 0, max: 100),
    referencesKey: ImageParamSpec(type: 'range', min: 0, max: 16),
  };

  static const _ratiosGemini = [
    '1:1',
    '1:4',
    '1:8',
    '2:3',
    '3:2',
    '3:4',
    '4:1',
    '4:3',
    '4:5',
    '5:4',
    '8:1',
    '9:16',
    '16:9',
    '21:9',
  ];

  static const Map<String, ImageParamSpec> _nanoBanana = {
    'resolution': ImageParamSpec(type: 'enum', values: ['1K', '2K', '4K']),
    'aspect_ratio': ImageParamSpec(type: 'enum', values: _ratiosGemini),
    referencesKey: ImageParamSpec(type: 'range', min: 0, max: 14),
  };

  // Older Gemini image models: no resolution, the classic ratios.
  static const Map<String, ImageParamSpec> _gemini25Image = {
    'aspect_ratio': ImageParamSpec(
      type: 'enum',
      values: [
        '1:1',
        '2:3',
        '3:2',
        '3:4',
        '4:3',
        '4:5',
        '5:4',
        '9:16',
        '16:9',
        '21:9',
      ],
    ),
  };

  // Gemini image models we do not know: ratios only, no resolution tiers.
  static const Map<String, ImageParamSpec> _geminiImageRatios = {
    'aspect_ratio': ImageParamSpec(type: 'enum', values: _ratiosGemini),
  };

  static const Map<String, ImageParamSpec> _maiImage = {
    'aspect_ratio': ImageParamSpec(
      type: 'enum',
      values: ['1:1', '4:3', '3:4', '16:9', '9:16', '3:2', '2:3', 'auto'],
    ),
    referencesKey: ImageParamSpec(type: 'range', min: 0, max: 5),
  };
}

extension on ImageParamTarget {
  bool get isGemini => this == ImageParamTarget.gemini;
}

/// The model overrides an image service's model sends.
extension ImageGenServiceOverrides on ImageGenServiceConfig {
  Map<String, dynamic> toOverrides() => {
    'type': 'image',
    'input': const ['text', 'image'],
    'output': const ['image'],
    if (params.isNotEmpty)
      ImageParamKeys.params: Map<String, Object>.of(params),
    if (customParams.isNotEmpty)
      ImageParamKeys.customParams: ImageCustomParam.listToJson(customParams),
    if (resolutionPresets.isNotEmpty)
      ImageParamKeys.presets: cleanResolutionPresets(resolutionPresets),
    if (body.isNotEmpty)
      ImageParamKeys.body: [
        for (final row in body) Map<String, String>.of(row),
      ],
    if (sizeFormat != null) ImageParamKeys.sizeFormat: sizeFormat,
  };
}
