/// Rewrites line-leading Unicode bullets into Markdown unordered-list markers
/// for document/file preview only. Fenced code is left byte-for-byte alone.
String unicodeBulletsToMarkdown(String source) {
  if (!source.contains('•') && !source.contains('◦') && !source.contains('‣')) {
    return source;
  }

  final bullet = RegExp(r'^( {0,3})[•◦‣](?=[ \t]+)');
  final fence = RegExp(
    '^([ ]{0,3})(?:(?<backtick>`{3,})(?<backtickInfo>[^`]*)|'
    r'(?<tilde>~{3,})(?<tildeInfo>.*))$',
  );
  String? openingFence;
  final out = <String>[];

  for (var line in source.split('\n')) {
    final scanLine =
        line.endsWith('\r') ? line.substring(0, line.length - 1) : line;
    final match = fence.firstMatch(scanLine);
    final marker = match?.namedGroup('backtick') ?? match?.namedGroup('tilde');
    final info = (match?.namedGroup('backtickInfo') ??
            match?.namedGroup('tildeInfo') ??
            '')
        .trim();
    if (openingFence == null) {
      if (marker != null) {
        openingFence = marker;
      } else {
        line = line.replaceFirstMapped(bullet, (m) => '${m.group(1)}-');
      }
    } else if (marker != null &&
        marker.startsWith(openingFence) &&
        info.isEmpty) {
      openingFence = null;
    }
    out.add(line);
  }
  return out.join('\n');
}
