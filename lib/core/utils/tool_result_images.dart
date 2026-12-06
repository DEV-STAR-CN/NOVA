/// Standalone `![alt](path)` lines in a tool result are attachments, not text.
/// Shared by the model-visible builder and the timeline renderer so both agree
/// on exactly which lines are images.
library;

/// The local tool that returns generated image files as Markdown lines.
const String imageGenerateToolName = 'image_generate';

bool isGeneratedImageTool(String name) => name == imageGenerateToolName;

/// Whole-line `![alt](destination)`: the destination runs to the last `)`.
final RegExp _imageLine = RegExp(r'^!\[[^\]]*\]\((.+)\)$');

/// A line that holds nothing but an image reference.
String? standaloneImageDestination(String line) {
  final trimmed = line.trim();
  if (!trimmed.startsWith('![')) return null;
  final match = _imageLine.firstMatch(trimmed);
  if (match == null) return null;
  final destination = match.group(1)!.trim();
  if (destination.isEmpty || destination == 'generated') return null;
  return destination;
}

/// Splits [content] into its text without standalone image lines and the image
/// destinations in appearance order. Fenced code blocks stay untouched.
({String text, List<String> images}) splitStandaloneImages(String content) {
  final kept = <String>[];
  final images = <String>[];
  var fenced = false;
  for (final line in content.split('\n')) {
    if (line.trimLeft().startsWith('```')) {
      fenced = !fenced;
      kept.add(line);
      continue;
    }
    final destination = fenced ? null : standaloneImageDestination(line);
    if (destination != null) {
      images.add(destination);
      continue;
    }
    kept.add(line);
  }
  return (text: kept.join('\n').trim(), images: images);
}

/// Removes standalone image lines, leaving the rest of the text unchanged.
String stripStandaloneImages(String content) =>
    splitStandaloneImages(content).text;
