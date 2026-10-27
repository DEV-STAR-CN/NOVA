// Nova: image generation parameters (aspect ratio, resolution, quality, ...).
//
// Which parameters a model takes comes from OpenRouter's image model list
// (see openrouter_image_catalog.dart) or, elsewhere, from a small built-in
// table. The values the user picked are stored per provider and model in
// ProviderConfig.modelOverrides[modelId][overrideKey], so they travel with
// backups, and every request path (chat now, the image studio later) reads
// them from the config it is given. Only picked values are sent; the
// model's custom body rows are applied afterwards and win over them.
import 'dart:math' as math;

import '../../models/model_spec.dart';
import '../../providers/settings_provider.dart';
import '../api/chat_api_helpers.dart' show apiModelId;
import '../endpoint_latency_service.dart' show isOpenRouterConfig;
import '../model_catalog/openrouter_image_catalog.dart';
import '../model_override_payload_parser.dart';
import '../model_spec/model_spec_resolver.dart';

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
  static const String overrideKey = 'imageParams';

  /// Override key holding the [ImageSizeFormat] a relay accepted.
  static const String sizeFormatKey = 'imageSizeFormat';

  /// Parameters that limit the request rather than being picked.
  static const String referencesKey = 'input_references';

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

  /// The parameters the user can pick for [modelId] (the panel's controls).
  static Map<String, ImageParamSpec> specsFor(
    ProviderConfig cfg,
    String modelId,
  ) => {
    for (final e in allSpecsFor(cfg, modelId).entries)
      if (e.key != referencesKey && _controlTypes.contains(e.value.type))
        e.key: e.value,
  };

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
  ) {
    final overrides = Map<String, dynamic>.from(cfg.modelOverrides);
    final ov = Map<String, dynamic>.from(
      ModelOverridePayloadParser.modelOverride(overrides, modelId),
    );
    if (values.isEmpty) {
      ov.remove(overrideKey);
    } else {
      ov[overrideKey] = Map<String, Object>.from(values);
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
  ) {
    final overrides = Map<String, dynamic>.from(cfg.modelOverrides);
    final ov = Map<String, dynamic>.from(
      ModelOverridePayloadParser.modelOverride(overrides, modelId),
    );
    if (format == ImageSizeFormat.size) {
      ov.remove(sizeFormatKey);
    } else {
      ov[sizeFormatKey] = format.name;
    }
    if (ov.isEmpty) {
      overrides.remove(modelId);
    } else {
      overrides[modelId] = ov;
    }
    return cfg.copyWith(modelOverrides: overrides);
  }

  static String _learnKey(String providerKey, String modelId) =>
      '$providerKey::$modelId';

  // ---------------------------------------------------------------------
  // Request fields

  /// Fields for an OpenAI-style images body. With [ImageSizeFormat.size],
  /// `aspect_ratio` and `resolution` become one `size`; everything else is
  /// sent under its own name.
  static Map<String, Object> openAIImagesFields(
    Map<String, Object> values,
    ImageSizeFormat format,
  ) {
    if (format == ImageSizeFormat.raw) return Map.of(values);
    final out = Map<String, Object>.of(values)
      ..remove('aspect_ratio')
      ..remove('resolution');
    final size = sizeFor(
      values['aspect_ratio']?.toString(),
      values['resolution']?.toString(),
    );
    if (size != null) out['size'] = size;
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
    if (gemini) return id.contains('2.5') ? _gemini25Image : _nanoBanana;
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

  static const Map<String, ImageParamSpec> _nanoBanana = {
    'resolution': ImageParamSpec(type: 'enum', values: ['1K', '2K', '4K']),
    'aspect_ratio': ImageParamSpec(
      type: 'enum',
      values: [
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
      ],
    ),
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
