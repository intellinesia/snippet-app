import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'highlight.dart';
import 'platform.dart';
import 'theme.dart';

export 'chat/ask_kit.dart';

/// An approval's `title` as a question: `?` is added unless it already ends
/// in `?`, `.` or `!`. Null when the daemon sent none.
String? approvalTitle(Object? raw) {
  final t = '${raw ?? ''}'.trim();
  if (t.isEmpty) return null;
  return RegExp(r'[?.!]$').hasMatch(t) ? t : '$t?';
}

/// The label of the session allow-rule an approval offers, or null.
String? approvalRuleLabel(Object? raw) {
  if (raw is! Map) return null;
  final label = '${raw['label'] ?? ''}'.trim();
  return label.isEmpty ? null : label;
}

/// Why the agent asks, under an approval's headline; [meta] keeps the quiet
/// tool line when there is one.
class ApprovalReason extends StatelessWidget {
  const ApprovalReason(this.reason, {super.key, this.meta});

  final String reason;
  final String? meta;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(reason,
                style:
                    sans(kMobile ? 14 : 13, height: 1.4, color: AppColors.fg2)),
          ),
          if (meta != null && meta!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(meta!,
                  style: sans(kMobile ? 13 : 12,
                      height: 1.4, color: AppColors.fg3)),
            ),
        ],
      );
}

const _heredocLanguages = {
  'python': 'python',
  'python3': 'python',
  'node': 'javascript',
  'bash': 'bash',
  'sh': 'bash',
  'zsh': 'bash',
  'ruby': 'ruby',
  'perl': 'perl',
  'sqlite3': 'sql',
  'psql': 'sql',
};
final _heredoc = RegExp(r"""<<-?\s*['"]?(\w+)['"]?""");

/// Highlights a shell command, and a heredoc's body in the language it feeds.
TextSpan approvalCodeSpan(String code, {required bool shell}) {
  const size = 12.0;
  const height = 1.5;
  TextSpan part(String text, String language) => highlightedCodeSpan(text,
      language: language, fontSize: size, height: height);
  if (!shell) return part(code, '');
  // A one-line command reads best laid out by its steps, in two quiet tones.
  if (!code.trim().contains('\n')) {
    return calmShellSpan(code, size: size + 0.5, height: height + 0.1);
  }
  final lines = code.split('\n');
  final open = _heredoc.firstMatch(lines.first);
  final terminator = open == null ? -1 : lines.lastIndexOf(open[1]!);
  if (open == null || terminator < 1) return part(code, 'bash');
  final program = RegExp(r'[\w.-]+').firstMatch(lines.first)?[0] ?? '';
  final language = _heredocLanguages[program] ?? '';
  return TextSpan(style: codeMono(size, height: height), children: [
    part(lines.first, 'bash'),
    const TextSpan(text: '\n'),
    if (terminator > 1) ...[
      part(lines.sublist(1, terminator).join('\n'), language),
      const TextSpan(text: '\n'),
    ],
    part(lines.sublist(terminator).join('\n'), 'bash'),
  ]);
}

class ApprovalCode extends StatefulWidget {
  const ApprovalCode({
    super.key,
    required this.code,
    this.shell = true,
    this.collapsedLines = 6,
    this.selectable = true,
  });

  final String code;
  final bool shell;
  final int collapsedLines;
  final bool selectable;

  @override
  State<ApprovalCode> createState() => _ApprovalCodeState();
}

class _ApprovalCodeState extends State<ApprovalCode> {
  var _open = false;
  var _copied = false;

  Widget _link(String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.xs),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: S.s4, vertical: S.s4),
          child: Text(label,
              style: sans(12, weight: W.label, color: AppColors.fg3)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final span = approvalCodeSpan(widget.code, shell: widget.shell);
    final lineCount = '\n'.allMatches(widget.code).length + 1;
    return LayoutBuilder(builder: (context, box) {
      final painter = TextPainter(
        text: span,
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: box.maxWidth);
      final metrics = painter.computeLineMetrics();
      final lineHeight = metrics.isEmpty ? 18.0 : metrics.first.height;
      final limit = lineHeight * widget.collapsedLines;
      final overflows = painter.height > limit + 1;
      painter.dispose();
      final text =
          widget.selectable ? SelectableText.rich(span) : Text.rich(span);
      final code = ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: !overflows
                ? double.infinity
                : _open
                    ? lineHeight * 16
                    : limit),
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: text,
        ),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A tight composer must shrink the code, never push the buttons off.
          if (box.hasBoundedHeight) Flexible(child: code) else code,
          Padding(
            padding: EdgeInsets.only(top: S.s2),
            child: Transform.translate(
              offset: const Offset(-4, 0),
              child: Row(children: [
                if (overflows)
                  _link(
                      _open
                          ? 'Show less'
                          : lineCount > 1
                              ? 'Show all $lineCount lines'
                              : 'Show all',
                      () => setState(() => _open = !_open)),
                if (overflows) SizedBox(width: S.s8),
                _link(_copied ? 'Copied' : 'Copy', () {
                  Clipboard.setData(ClipboardData(text: widget.code));
                  setState(() => _copied = true);
                }),
              ]),
            ),
          ),
        ],
      );
    });
  }
}

final _setupWord = RegExp(r'^(?:cd|export|ulimit|source|set|pushd)$');
final _envWord = RegExp(r'^[A-Za-z_]\w*=');
final _redirect = RegExp(r'^(?:\d?>>?(?:&\d)?|<|\d?>&\d|&>)');
const _chainOps = {'&&', '||', '|', ';'};

/// Splits a one-line shell command into words and chain operators, keeping
/// quoted text whole. Null when the command is not one line.
List<String>? _shellWords(String code) {
  if (code.contains('\n')) return null;
  final out = <String>[];
  final b = StringBuffer();
  String? quote;
  void flush() {
    if (b.isNotEmpty) out.add(b.toString());
    b.clear();
  }

  for (var i = 0; i < code.length; i++) {
    final c = code[i];
    if (quote != null) {
      b.write(c);
      if (c == quote && (i == 0 || code[i - 1] != r'\')) quote = null;
      continue;
    }
    if (c == '"' || c == "'") {
      quote = c;
      b.write(c);
      continue;
    }
    if (c == ' ' || c == '\t') {
      flush();
      continue;
    }
    final two = i + 1 < code.length ? code.substring(i, i + 2) : '';
    if (two == '&&' || two == '||') {
      flush();
      out.add(two);
      i++;
      continue;
    }
    if ((c == '|' || c == ';') && !(b.toString().endsWith('>'))) {
      flush();
      out.add(c);
      continue;
    }
    b.write(c);
  }
  flush();
  return out;
}

/// A shell command laid out to be read before it is approved: each step of a
/// chain on its own line led by its operator, the program in full ink, its
/// arguments a step quieter, and setup (cd, env, redirects) quietest. Every
/// character of the command is still shown.
TextSpan calmShellSpan(String code, {double size = 12.5, double height = 1.6}) {
  final words = _shellWords(code.trim());
  final base = codeMono(size, height: height, color: AppColors.fg2);
  if (words == null || words.isEmpty) {
    return TextSpan(text: code, style: base.copyWith(color: AppColors.fg1));
  }
  final quiet = TextStyle(color: AppColors.fg3);
  final ink = TextStyle(color: AppColors.fg1, fontWeight: FontWeight.w500);
  final spans = <InlineSpan>[];
  var start = true;
  var setup = false;
  var gap = false;
  for (final w in words) {
    if (_chainOps.contains(w)) {
      spans.add(TextSpan(text: '\n$w ', style: quiet));
      start = true;
      gap = false;
      continue;
    }
    if (gap) spans.add(const TextSpan(text: ' '));
    gap = true;
    if (start && _envWord.hasMatch(w)) {
      spans.add(TextSpan(text: w, style: quiet));
      continue;
    }
    if (start) {
      setup = _setupWord.hasMatch(w);
      spans.add(TextSpan(text: w, style: setup ? quiet : ink));
      start = false;
      continue;
    }
    spans.add(TextSpan(
        text: w, style: setup || _redirect.hasMatch(w) ? quiet : null));
  }
  return TextSpan(style: base, children: spans);
}
