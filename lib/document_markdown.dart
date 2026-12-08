/// Rewrites line-leading Unicode bullets into Markdown unordered-list markers
/// for document/file preview only. Fenced code is left byte-for-byte alone.
String unicodeBulletsToMarkdown(String source) {
  if (!source.contains('•') && !source.contains('◦') && !source.contains('‣')) {
    return source;
  }

  final bullet = RegExp(r'^(\s{0,3})[•◦‣](?=[ \t]+)');
  final fence = RegExp(r'^[ \t]*(`{3,}|~{3,})');
  String? fenceChar;
  var fenceLength = 0;
  final out = <String>[];

  for (var line in source.split('\n')) {
    final mark = fence.firstMatch(line)?.group(1);
    if (fenceChar == null) {
      if (mark != null) {
        fenceChar = mark[0];
        fenceLength = mark.length;
      } else {
        line = line.replaceFirstMapped(bullet, (m) => '${m.group(1)}-');
      }
    } else if (mark != null &&
        mark[0] == fenceChar &&
        mark.length >= fenceLength) {
      fenceChar = null;
    }
    out.add(line);
  }
  return out.join('\n');
}
