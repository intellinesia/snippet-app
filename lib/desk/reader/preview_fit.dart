/// A preview often holds only the start of a file. Ends it at its last
/// whole line, closes a code block left open, and drops a table row, a bold
/// run or a link cut off partway, so nothing falls back to its raw marks.
String previewMarkdown(String text, {required bool cutShort}) {
  var t = text.replaceAll('\r', '');
  if (cutShort) {
    final nl = t.lastIndexOf('\n');
    if (nl > 0) t = t.substring(0, nl);
  }
  final lines = t.split('\n');
  var fenced = false;
  for (final l in lines) {
    if (RegExp(r'^\s{0,3}(```|~~~)').hasMatch(l)) fenced = !fenced;
  }
  if (fenced) {
    lines.add('```');
  } else if (cutShort && lines.isNotEmpty) {
    // A last line with an odd number of ** or an open [ was cut inside
    // its marks: leave it out.
    final last = lines.last;
    final stars = '**'.allMatches(last).length;
    final open = '['.allMatches(last).length > ']('.allMatches(last).length;
    if (stars.isOdd || open || '`'.allMatches(last).length.isOdd) {
      lines.removeLast();
    }
  }
  return lines.join('\n');
}

/// Long table cells shortened, so a small table keeps its shape: the table
/// runs on past the tile's edge rather than wrapping every word.
String shortenTableCells(String md, {int max = 26}) {
  final cell = RegExp(r'^\s*\|.*\|\s*$');
  return md.split('\n').map((l) {
    if (!cell.hasMatch(l) || RegExp(r'^\s*\|?[\s:|-]+\|?\s*$').hasMatch(l)) {
      return l;
    }
    final parts = l.trim().split('|');
    return [
      for (final p in parts)
        p.trim().length > max ? ' ${p.trim().substring(0, max - 1)}\u2026 ' : p
    ].join('|');
  }).join('\n');
}
