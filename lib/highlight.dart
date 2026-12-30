import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/languages/all.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';

import 'theme.dart';

final Highlight _hl = Highlight()..registerLanguages(builtinAllLanguages);

/// One Dark's colours at a lightness that clears 4.5:1 on every light surface.
final _onLight = {
  const Color(0xffc678dd): const Color(0xffa426a2),
  const Color(0xffe06c75): const Color(0xffb8281b),
  const Color(0xff56b6c2): const Color(0xff016792),
  const Color(0xff98c379): const Color(0xff366c35),
  const Color(0xffd19a66): const Color(0xff825901),
  const Color(0xff61aeee): const Color(0xff1052e4),
  const Color(0xffe6c07b): const Color(0xff825901),
};

/// One Dark's red and purple are just under 4.5:1 on our raised dark surfaces.
final _onDark = {
  const Color(0xffe06c75): const Color(0xffe6858d),
  const Color(0xffc678dd): const Color(0xffcc85e0),
};

/// Syntax colours for the active theme; its own `syntax` entries win.
Map<String, TextStyle> resolveHighlightTheme() {
  final light = AppColors.bg.computeLuminance() > 0.18;
  final overrides = ThemeManager.instance.resolved.syntax;
  final merged = <String, TextStyle>{
    for (final e in atomOneDarkTheme.entries)
      e.key: e.value.copyWith(
          // Nothing in the app is heavier than 500, the package's bold too.
          fontWeight: e.value.fontWeight == null ||
                  e.value.fontWeight!.value <= FontWeight.w500.value
              ? e.value.fontWeight
              : FontWeight.w500,
          color: overrides[e.key] ??
              switch (e.key) {
                'root' => AppColors.fg1,
                // One Dark's comment grey is under 3:1 on our surfaces.
                'comment' || 'quote' => AppColors.fg3,
                _ => (light ? _onLight : _onDark)[e.value.color],
              }),
  };
  for (final e in overrides.entries) {
    merged.putIfAbsent(e.key, () => TextStyle(color: e.value));
  }
  return merged;
}

/// Highlight a fenced markdown block. [language] is the ``` tag (or empty).
TextSpan highlightedCodeSpan(String code,
    {String language = '', double fontSize = 13, double height = 1.55}) {
  final base = TextStyle(
    fontFamily: monoFamily,
    fontFamilyFallback: const ['Menlo', 'Consolas', 'monospace'],
    fontSize: fontSize,
    height: height,
    color: AppColors.fg1,
  );
  final lang = language.trim().toLowerCase();
  final mapped = _extToLang[lang] ?? lang;
  final mode = mapped.isEmpty ? null : builtinAllLanguages[mapped];
  if (mode == null) return TextSpan(text: code, style: base);
  try {
    final result = _hl.highlight(code: code, language: mapped);
    final renderer = TextSpanRenderer(base, resolveHighlightTheme());
    result.render(renderer);
    return renderer.span ?? TextSpan(text: code, style: base);
  } catch (_) {
    return TextSpan(text: code, style: base);
  }
}

/// Shared CodeEditor style — the app's code font (matches `mono` typography),
/// app colors, and syntax highlighting by file extension. Used by both the
/// editor and the read-only file viewer so they look identical.
CodeEditorStyle codeEditorStyle(String filename, {Color? background}) =>
    CodeEditorStyle(
      fontSize: 13,
      fontHeight: 1.5,
      fontFamily: monoFamily,
      fontFamilyFallback: const ['Menlo', 'Consolas', 'monospace'],
      textColor: AppColors.fg1,
      backgroundColor: background,
      codeTheme: highlightThemeFor(filename),
    );

/// Syntax-highlight theme for a file chosen by its extension, or null when the
/// language is unknown (callers then render plain text). Shared by the editor
/// and the read-only file viewer.
CodeHighlightTheme? highlightThemeFor(String filename) {
  final lower = filename.toLowerCase();
  final ext = lower.contains('.') ? lower.split('.').last : lower;
  final lang = _extToLang[ext];
  final mode = lang == null ? null : builtinAllLanguages[lang];
  if (mode == null) return null;
  return CodeHighlightTheme(
    languages: {lang!: CodeHighlightThemeMode(mode: mode)},
    theme: resolveHighlightTheme(),
  );
}

const Map<String, String> _extToLang = {
  'dart': 'dart',
  'js': 'javascript',
  'jsx': 'javascript',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'py': 'python',
  'rs': 'rust',
  'go': 'go',
  'java': 'java',
  'kt': 'kotlin',
  'swift': 'swift',
  'c': 'c',
  'h': 'c',
  'cpp': 'cpp',
  'cc': 'cpp',
  'cxx': 'cpp',
  'hpp': 'cpp',
  'cs': 'csharp',
  'rb': 'ruby',
  'php': 'php',
  'sh': 'bash',
  'bash': 'bash',
  'zsh': 'bash',
  'json': 'json',
  'yaml': 'yaml',
  'yml': 'yaml',
  'toml': 'ini',
  'ini': 'ini',
  'xml': 'xml',
  'html': 'xml',
  'htm': 'xml',
  'css': 'css',
  'scss': 'scss',
  'md': 'markdown',
  'markdown': 'markdown',
  'sql': 'sql',
};
