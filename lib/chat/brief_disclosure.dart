import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform.dart';
import '../theme.dart';
import '../transcript_card.dart';
import '../widgets.dart';
import 'inline_refs.dart' show refBuilders, refInlineSyntaxes;

/// Presentation only: short notes stay inline; a long brief shows its opening
/// lines fading into the card over a small chevron. A tap on the brief opens
/// or closes it, a long press copies the source body.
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
    HapticFeedback.mediumImpact();
    try {
      await Clipboard.setData(ClipboardData(text: widget.body));
      if (mounted) toast(context, 'Brief copied');
    } catch (_) {
      if (mounted) toast(context, 'Could not copy the brief', danger: true);
    }
  }

  void _toggle() {
    tapHaptic();
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.body;
    if (!BriefDisclosure.isLong(raw)) return CardMarkdownBody(body: raw);
    final sections = _legacySections(raw);
    final excerpt = _openingExcerpt(sections?.first.$2 ?? raw);
    final full = CardMarkdownBody(
      body: sections == null
          ? raw
          : sections.map((part) => '**${part.$1}:** ${part.$2}').join('\n\n'),
      blockSpacing: 10,
      preserveLineBreaks: true,
      // The brief itself is the control: a tap closes it again.
      selectable: false,
    );
    final style = TranscriptCard.bodyStyle;
    final ink = AppColors.fg3;
    // Closed: the opening lines fade into the card over a small chevron,
    // so the card shows there is more without a button.
    final Widget closed = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.white, Colors.white, Colors.transparent],
            stops: [0, 0.45, 1],
          ).createShader(r),
          child: Text(excerpt,
              maxLines: 4, overflow: TextOverflow.clip, style: style),
        ),
        Center(child: AppIcon('chevron-down', size: 16, color: ink)),
      ],
    );
    final Widget open = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        full,
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Center(child: AppIcon('chevron-up', size: 16, color: ink)),
        ),
      ],
    );
    final reduced = reduceMotion(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Semantics(
          button: true,
          expanded: _expanded,
          label: 'Brief',
          hint: _expanded ? 'Tap to close' : 'Tap to read the full brief',
          onLongPressHint: 'Copy the brief',
          onLongPress: _copy,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            onLongPress: _copy,
            // Desktop: a right click copies, since a mouse rarely long-presses.
            onSecondaryTap: _copy,
            child: AnimatedSize(
              duration: reduced ? Duration.zero : Motion.base,
              reverseDuration: reduced ? Duration.zero : Motion.close,
              curve: Motion.enter,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: reduced ? Duration.zero : Motion.fast,
                switchInCurve: Motion.enter,
                switchOutCurve: Curves.easeOut,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topLeft,
                  children: [...previous, if (current != null) current],
                ),
                child: KeyedSubtree(
                  key: ValueKey(_expanded),
                  child: _expanded ? open : closed,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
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
          border: Border.all(color: AppColors.border, width: 0.8),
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
