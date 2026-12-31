import 'package:flutter/material.dart';

import '../platform.dart';
import '../theme.dart';
import '../transcript_card.dart';
import '../widgets.dart';
import 'inline_refs.dart' show refBuilders, refInlineSyntaxes;

/// Whether a brief needs more than the few lines a quiet row can carry.
bool isLongBrief(String body) {
  final text = body.trim();
  return text.length > 240 ||
      text.split('\n').where((line) => line.trim().isNotEmpty).length > 4;
}

/// A brief in full, with an older one-line brief split at its labels.
class BriefBody extends StatelessWidget {
  const BriefBody({super.key, required this.body, this.style});
  final String body;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => CardMarkdownBody(
        body: _legacySections(body)
                ?.map((part) => '**${part.$1}:** ${part.$2}')
                .join('\n\n') ??
            body,
        blockSpacing: 10,
        preserveLineBreaks: true,
        style: style,
      );
}

/// A small, quiet pill button for expanding or copying inside a card: a soft
/// fill, a 14 icon and a short label. On the phone the tap area stays 48 tall
/// while the pill itself is 32.
class QuietPillButton extends StatelessWidget {
  const QuietPillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.wrapLabel = false,
  });
  final String label;
  final String? icon;
  final VoidCallback onTap;

  /// Let a pill with a dynamic label grow at larger accessibility sizes.
  final bool wrapLabel;

  @override
  Widget build(BuildContext context) {
    final pillHeight = kMobile ? 32.0 : 26.0;
    final title = Text(label,
        style: sans(kMobile ? 13 : 12,
            height: 1.2, weight: FontWeight.w400, color: AppColors.fg1));
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.fg1,
        minimumSize: Size(0, kMobile ? 48 : 30),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        overlayColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
      ),
      child: Container(
        height: wrapLabel ? null : pillHeight,
        constraints: wrapLabel ? BoxConstraints(minHeight: pillHeight) : null,
        padding: EdgeInsets.symmetric(vertical: wrapLabel ? 3 : 0)
            .add(EdgeInsets.only(left: icon == null ? 12 : 9, right: 12)),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(999),
          // Desktop: the fill alone, like the other quiet controls in a chat.
          border: kMobile
              ? Border.all(color: AppColors.border, width: 0.8)
              : null,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            AppIcon(icon!, size: 14, color: AppColors.fg2),
            const SizedBox(width: 6),
          ],
          if (wrapLabel) Flexible(child: title) else title,
        ]),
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

class CardMarkdownBody extends StatelessWidget {
  final String body;
  final bool selectable;
  final double blockSpacing;
  final bool preserveLineBreaks;
  final TextStyle? style;
  const CardMarkdownBody({
    super.key,
    required this.body,
    this.selectable = true,
    this.blockSpacing = 4,
    this.preserveLineBreaks = false,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final body = this.body.trim();
    final text = style ?? TranscriptCard.bodyStyle;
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
