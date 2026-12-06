import 'dart:io';

import '../../../core/models/provider_oauth.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/network/provider_failure_text.dart';
import '../../../l10n/app_localizations.dart';

final _unsupportedComplexity = RegExp(
  r"Complexity\s+'[^']+'\s+is not supported for this image model",
  caseSensitive: false,
);

/// The text an image generation failure is shown with: the provider's own
/// message and status, with any credential it echoes redacted.
String formatImageGenerationError(
  Object error, {
  required ProviderConfig config,
  required AppLocalizations l10n,
}) {
  final original = providerFailureText(error, apiKey: config.apiKey);
  if (config.oauthProvider != OAuthProvider.chatgpt ||
      error is! HttpException ||
      !_unsupportedComplexity.hasMatch(error.toString())) {
    return original;
  }
  return '$original\n\n${l10n.imageGenerationComplexityErrorHint}';
}
