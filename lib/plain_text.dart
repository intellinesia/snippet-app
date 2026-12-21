final _fenceRe = RegExp(r' {0,3}(`{3,}|~{3,})');
final _windowsPath =
    RegExp(r'''(?<![A-Za-z0-9_])(?:[A-Za-z]:\\|\\\\[^\s\\]+\\|\.{1,2}\\)[^\s"'\x60<>]*''');

/// Display-only repair for legacy bodies that stored the two characters `\n`
/// instead of a newline. Code fences and inline code spans stay verbatim, and
/// an escaped backslash (`\\n`) is left alone.
String normalizeLiteralNewlines(String text) {
  if (!text.contains(r'\n')) return text;
  final out = StringBuffer();
  final len = text.length;
  String? fence;
  var lineStart = true;
  var i = 0;
  while (i < len) {
    if (lineStart) {
      lineStart = false;
      final m = _fenceRe.matchAsPrefix(text, i);
      if (m != null) {
        final run = m[1]!;
        final opens = fence == null &&
            (run[0] != '`' || !_restOfLine(text, m.end).contains('`'));
        final closes =
            fence != null && run[0] == fence[0] && run.length >= fence.length;
        if (opens || closes) {
          fence = opens ? run : null;
          out.write(text.substring(i, m.end));
          i = m.end;
          continue;
        }
      }
    }
    final c = text[i];
    if (c == '\n') {
      out.write(c);
      i++;
      lineStart = true;
      continue;
    }
    if (fence != null) {
      out.write(c);
      i++;
      continue;
    }
    // A Windows separator does not encode a newline (e.g. C:\new\notes).
    // Quoted paths can contain spaces. Don't reinterpret their contents.
    final quote = c == '"' || c == "'";
    final path = _windowsPath.matchAsPrefix(text, quote ? i + 1 : i);
    if (path != null) {
      var end = path.end;
      if (quote) {
        final close = text.indexOf(c, end);
        final newline = text.indexOf('\n', end);
        if (close >= 0 && (newline < 0 || close < newline)) end = close + 1;
      }
      out.write(text.substring(i, end));
      i = end;
      continue;
    }
    if (c == '`') {
      final n = _runLength(text, i, '`');
      final close = _closingTicks(text, i + n, n);
      final end = close < 0 ? i + n : close + n;
      out.write(text.substring(i, end));
      i = end;
      continue;
    }
    if (c == '\\' && i + 1 < len) {
      final next = text[i + 1];
      if (next == 'n') {
        out.write('\n');
        i += 2;
        lineStart = true;
        continue;
      }
      if (next == 'r' && text.startsWith(r'\n', i + 2)) {
        out.write('\n');
        i += 4;
        lineStart = true;
        continue;
      }
      out
        ..write(c)
        ..write(next);
      i += 2;
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

// Stored line, so a span like ```a\nb``` reads as inline code, not a fence.
String _restOfLine(String text, int from) {
  final end = text.indexOf('\n', from);
  return text.substring(from, end < 0 ? text.length : end);
}

int _runLength(String text, int at, String ch) {
  var j = at;
  while (j < text.length && text[j] == ch) {
    j++;
  }
  return j - at;
}

/// Start of the backtick run of exactly [n] that closes a code span, searched
/// up to the end of the paragraph; -1 when the span never closes.
int _closingTicks(String text, int from, int n) {
  var limit = text.indexOf('\n\n', from);
  if (limit < 0) limit = text.length;
  var j = from;
  while (j < limit) {
    if (text[j] == '`') {
      final run = _runLength(text, j, '`');
      if (run == n) return j;
      j += run;
    } else {
      j++;
    }
  }
  return -1;
}

/// Inline Markdown reduced to plain text, for surfaces that cannot render it
/// (the notch, one-line banners).
String plainInline(String text) {
  var t = normalizeLiteralNewlines(text);
  t = t.replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1] ?? '');
  t = t.replaceAllMapped(RegExp(r'`+([^`]*)`+'), (m) => m[1] ?? '');
  t = t.replaceAllMapped(RegExp(r'(\*\*|__)(.+?)\1'), (m) => m[2] ?? '');
  t = t.replaceAllMapped(
      RegExp(r'(?<![\w*])\*([^*\n]+)\*(?![\w*])'), (m) => m[1] ?? '');
  t = t.replaceAllMapped(
      RegExp(r'(?<![\w_])_([^_\n]+)_(?![\w_])'), (m) => m[1] ?? '');
  t = t.replaceAll(RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^\s*[-*]\s+', multiLine: true), '• ');
  return t.replaceAll('**', '').trim();
}
