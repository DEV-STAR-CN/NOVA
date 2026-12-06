// Nova: the text an image request failure is shown with.
//
// The provider's own message and HTTP status must reach the user (the panel
// and the image tool both show it), but a credential echoed in that message
// must not: the same redaction the request log uses is applied first, and the
// provider's key is replaced verbatim when it appears.
import '../logging/log_redactor.dart';

String providerFailureText(Object error, {String? apiKey}) {
  var text = error.toString();
  final key = apiKey?.trim() ?? '';
  if (key.isNotEmpty) text = text.replaceAll(key, '[redacted]');
  return LogRedactor.redactText(text);
}
