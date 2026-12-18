import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform.dart';
import '../theme.dart';
import '../transcript_card.dart';
import '../widgets.dart';
import 'inline_refs.dart' show refBuilders, refInlineSyntaxes;

/// Presentation only: short notes stay inline, long briefs get a small
/// authored excerpt and a readable expansion. Clipboard uses the source body.
class BriefDisclosure extends StatefulWidget {
  const BriefDisclosure({super.key, required this.body});
  final String body;

  static bool isLong(String body) {
    final text = body.trim();
    return text.length > 240 ||
        text.split('\n').where((line) => line.trim().isNotEmpty).length > 4;
  }

  @override
  State<BriefDisclosure> createState() => _BriefDisclosureState();
}

class _BriefDisclosureState extends State<BriefDisclosure> {
  bool _expanded = false;

  @override
  void didUpdateWidget(BriefDisclosure oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.body != widget.body) _expanded = false;
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.body));
      if (mounted) toast(context, 'Brief copied');
    } catch (_) {
      if (mounted) toast(context, 'Could not copy the brief', danger: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.body;
    if (!BriefDisclosure.isLong(raw)) return CardMarkdownBody(body: raw);
    final sections = _legacySections(raw);
    final buttons = TextButton.styleFrom(
      foregroundColor: AppColors.fg1,
      minimumSize: Size(0, kMobile ? 48 : 32),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!_expanded)
              Text(
                _openingExcerpt(sections?.first.$2 ?? raw),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TranscriptCard.bodyStyle,
              ),
            Wrap(
              spacing: 8,
              children: [
                Semantics(
                  expanded: _expanded,
                  child: TextButton(
                    style: buttons,
                    onPressed: () => setState(() => _expanded = !_expanded),
                    child: Text(_expanded ? 'Show less' : 'Show full brief'),
                  ),
                ),
                if (_expanded)
                  TextButton(
                    style: buttons,
                    onPressed: _copy,
                    child: const Text('Copy brief'),
                  ),
              ],
            ),
            if (_expanded)
              CardMarkdownBody(
                body: sections == null
                    ? raw
                    : sections
                        .map((part) => '**${part.$1}:** ${part.$2}')
                        .join('\n\n'),
                blockSpacing: 10,
                preserveLineBreaks: true,
              ),
          ],
        ),
      ),
    );
  }
}

const _sectionNames = [
  'GOAL',
  'CONSTRAINTS',
  'KNOWN',
  'METHOD',
  'RULES',
  'DELIVERABLE',
];

final _sectionLabel = RegExp(
  r'(?:^|[ \t]+)(GOAL|CONSTRAINTS|ALREADY[ \t]+KNOWN|KNOWN|METHOD|RULES|DELIVERABLE):[ \t]+',
);

/// The old single-line brief used this exact heading sequence. Only lay it
/// out when all markers are present and unambiguous; don't reinterpret normal
/// Markdown, code, quotations containing a partial template, or arbitrary prose.
List<(String, String)>? _legacySections(String raw) {
  final body = raw.trim();
  if (!body.startsWith('GOAL:') || body.contains(RegExp(r'[\r\n]'))) {
    return null;
  }
  final code = RegExp(r'(`+)(.+?)\1').allMatches(body).toList();
  final tags = _sectionLabel.allMatches(body).where((tag) {
    return !code.any((span) => span.start < tag.end && tag.end <= span.end);
  }).toList();
  if (tags.length != _sectionNames.length) return null;
  final sections = <(String, String)>[];
  for (var i = 0; i < tags.length; i++) {
    final tag = tags[i];
    final label = tag.group(1)!;
    final expectedName = label.replaceFirst(RegExp(r'^ALREADY[ \t]+'), '');
    if (expectedName != _sectionNames[i]) return null;
    final end = i + 1 < tags.length ? tags[i + 1].start : body.length;
    final value = body.substring(tag.end, end).trim();
    if (value.isEmpty) return null;
    sections.add((label, value));
  }
  return sections;
}

String _openingExcerpt(String raw) {
  final opening = raw
      .trim()
      .split('\n')
      .first
      .replaceFirst(RegExp(r'^(?:#{1,6}|[-*+]|\d+\.)[ \t]+'), '')
      .trim();
  if (opening.startsWith('```') || opening.startsWith('~~~')) {
    return 'Open to read the full brief.';
  }
  if (opening.length <= 200) return opening;
  final clipped = String.fromCharCodes(opening.runes.take(200));
  final at = clipped.lastIndexOf(' ');
  return '${at > 120 ? clipped.substring(0, at) : clipped}…';
}

class CardMarkdownBody extends StatelessWidget {
  final String body;
  final bool selectable;
  final double blockSpacing;
  final bool preserveLineBreaks;
  const CardMarkdownBody({
    super.key,
    required this.body,
    this.selectable = true,
    this.blockSpacing = 4,
    this.preserveLineBreaks = false,
  });

  @override
  Widget build(BuildContext context) {
    final body = this.body.trim();
    final text = TranscriptCard.bodyStyle;
    final sheet = markdownStyle(context).copyWith(
      p: text,
      listBullet: text,
      strong: text.copyWith(
        color: AppColors.fg1,
        fontWeight: weightFor(W.strong),
      ),
      em: text.copyWith(fontStyle: FontStyle.italic),
      del: text.copyWith(
        decoration: TextDecoration.lineThrough,
        color: AppColors.fg3,
      ),
      a: text.copyWith(color: AppColors.accent),
      h1: text.copyWith(color: AppColors.fg1, fontWeight: weightFor(W.strong)),
      h2: text.copyWith(color: AppColors.fg1, fontWeight: weightFor(W.strong)),
      h3: text.copyWith(color: AppColors.fg1, fontWeight: weightFor(W.strong)),
      h4: text.copyWith(color: AppColors.fg1, fontWeight: weightFor(W.strong)),
      h1Padding: EdgeInsets.zero,
      h2Padding: EdgeInsets.zero,
      h3Padding: EdgeInsets.zero,
      pPadding: EdgeInsets.zero,
      blockSpacing: blockSpacing,
      listIndent: 16,
      listBulletPadding: EdgeInsets.only(right: S.s4),
      blockquote: text.copyWith(color: AppColors.fg2),
      blockquotePadding: const EdgeInsets.fromLTRB(12, 2, 0, 2),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(color: AppColors.border2, width: 2)),
      ),
    );
    return SizedBox(
      width: double.infinity,
      child: MarkdownBody(
        data: unwrapCodedLinks(body),
        selectable: selectable,
        softLineBreak: preserveLineBreaks,
        styleSheet: sheet,
        inlineSyntaxes: refInlineSyntaxes,
        builders: {'pre': PreBlockBuilder(), ...refBuilders},
        onTapLink: (_, href, __) => openMarkdownLink(href, context),
      ),
    );
  }
}
