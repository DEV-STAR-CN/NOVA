import 'api_keys.dart';

/// Utilities for displaying and validating API key labels and multipliers.
class ApiKeyLabel {
  static String requestFormatLabel(KeyRequestFormat f) => switch (f) {
    KeyRequestFormat.openai => 'OpenAI',
    KeyRequestFormat.gemini => 'Gemini',
    KeyRequestFormat.anthropic => 'Anthropic',
  };

  /// Small badges shown after a key's name: price multiplier, and the
  /// request format when the key overrides the provider's.
  static List<String> badges(ApiKeyConfig k) => [
    if (k.multiplier != null) formatMultiplier(k.multiplier),
    if (k.requestFormat case final f?) requestFormatLabel(f),
  ];

  static const int maxNameLength = 10;

  /// Validate that a key name doesn't exceed the length limit.
  static bool isValidName(String? name) {
    if (name == null || name.isEmpty) return true;
    return name.length <= maxNameLength;
  }

  /// Parse multiplier from user input (0-10 range, nullable).
  static double? parseMultiplier(String? input) {
    if (input == null || input.trim().isEmpty) return null;
    final val = double.tryParse(input.trim());
    if (val == null || val < 0 || val > 10) return null;
    return val;
  }

  /// Format multiplier for display (e.g., "1.5×").
  static String formatMultiplier(double? multiplier) {
    if (multiplier == null) return '';
    // Drop trailing zeros
    final str = multiplier.toStringAsFixed(2);
    final clean = str.replaceAll(RegExp(r'\.?0+$'), '');
    return '$clean×';
  }

  /// Display name: alias if available, otherwise masked key.
  static String displayName(String? alias, String key) {
    if (alias != null && alias.trim().isNotEmpty) {
      return alias.trim();
    }
    return maskKey(key);
  }

  /// Mask a key for display (e.g., "sk-****1234").
  static String maskKey(String key) {
    if (key.isEmpty) return '';
    if (key.length <= 8) return '****';
    final prefix = key.substring(0, 4);
    final suffix = key.substring(key.length - 4);
    return '$prefix****$suffix';
  }
}
