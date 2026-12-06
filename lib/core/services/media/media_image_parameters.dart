// Nova: the values picked in the image parameter panel, for the Creation
// adapters.
//
// The panel stores per-model values in ProviderConfig.modelOverrides (see
// image_gen_params.dart), and every request shape reads them there. The
// Creation pipeline (media adapters) has its own request builders, so each
// affected adapter takes the request values from here and sends them in its
// own wire shape: one `size` for OpenAI-style relays, `generationConfig` for
// Gemini, plain field names for OpenRouter's image API. The custom body rows
// keep their existing precedence: MediaContext.body applies them after the
// generated fields, so a row overrides whatever the panel produced.
//
// Adapters of other protocols (fal, DashScope, ...) are deliberately
// untouched: their creation controls already own those fields.
import '../../providers/settings_provider.dart';
import '../image_gen/image_gen_params.dart';

/// The image panel's request values for one provider and model.
class MediaImageParameters {
  const MediaImageParameters(
    this.target,
    this.values,
    this.sizeFormat, {
    this.resolutionPresets = const [],
  });

  /// Where this model's parameters go.
  final ImageParamTarget target;

  /// Picked values plus the enabled user-defined parameters.
  final Map<String, Object> values;

  /// The field shape OpenAI-style relays of this model take.
  final ImageSizeFormat sizeFormat;

  /// Resolution values the user added for this model; a selected one is sent
  /// as typed instead of being converted to `WxH`.
  final List<String> resolutionPresets;

  /// How many images the panel asks for, or null when it does not say.
  /// Count is a request field (MediaRequest.count), not a body field.
  int? get count => switch (values[_countKey]) {
    final int n => n,
    _ => null,
  };

  /// The panel's values for [modelId], or null when nothing is set or the
  /// model takes no parameters.
  static MediaImageParameters? resolve(
    ProviderConfig provider,
    String modelId,
  ) {
    final target = ImageGenParams.targetFor(provider, modelId);
    if (target == null) return null;
    final values = ImageGenParams.requestValues(provider, modelId);
    if (values.isEmpty) return null;
    return MediaImageParameters(
      target,
      values,
      ImageGenParams.sizeFormatFor(provider, modelId),
      resolutionPresets: ImageGenParams.resolutionPresetsFor(provider, modelId),
    );
  }

  /// OpenAI Images body fields: ratio and resolution become one `size` when
  /// the relay takes that shape, a selected preset stays as typed, and every
  /// other value keeps its own name.
  Map<String, Object> openAiFields() => ImageGenParams.openAIImagesFields(
    values,
    sizeFormat,
    resolutionIsPreset: resolutionPresets.contains(
      values[_resolutionKey]?.toString(),
    ),
  )..remove(_countKey);

  /// OpenRouter's image API field names, as they are.
  Map<String, Object> rawFields() =>
      Map<String, Object>.of(values)..remove(_countKey);

  /// `generationConfig.imageConfig` for Gemini, or null when no ratio or
  /// resolution is picked.
  Map<String, Object>? geminiImageConfig() =>
      ImageGenParams.geminiImageConfig(values);

  /// The user-defined parameters as `generationConfig` siblings; ratio and
  /// resolution go into [geminiImageConfig] instead.
  Map<String, Object> geminiExtraConfig() =>
      ImageGenParams.geminiExtraConfig(values);

  static const _countKey = 'n';
  static const _resolutionKey = 'resolution';
}
