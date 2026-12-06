// Nova: override keys of the per-model image parameters.
//
// They live in a dependency-free file so both ProviderConfig
// (core/providers/settings_provider.dart) and the image parameter code
// (core/services/image_gen/) can name them without an import cycle. The
// values are part of ProviderConfig.modelOverrides[modelId] and therefore
// travel with backups.
abstract final class ImageParamKeys {
  /// Picked parameter values (`{name: value}`).
  static const String params = 'imageParams';

  /// User-defined parameters (`[{key, value, enabled}]`).
  static const String customParams = 'imageCustomParams';

  /// User-defined resolution values offered for the model.
  static const String presets = 'resolutionPresets';

  /// The ImageSizeFormat an OpenAI-style relay accepted.
  static const String sizeFormat = 'imageSizeFormat';

  /// The model's limit on reference images.
  static const String references = 'input_references';

  /// Raw request-body rows, applied last.
  static const String body = 'body';

  /// Marks an image service model whose parameters were edited here, so an
  /// empty set is the user's choice and the old provider storage is not read.
  static const String paramsOwned = 'paramsOwned';
}
