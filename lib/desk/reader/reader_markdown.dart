import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../chat/open_cards.dart' show InBubble;
import '../../desk_tokens.dart';
import '../../markdown_widgets.dart' show PreBlockBuilder;
import '../../theme.dart';

/// [sans] stops at 500; the approved reader sets its titles and names in 600.
TextStyle readerStrong(double size, {double? height, double? spacing}) =>
    sans(size, height: height, spacing: spacing, color: AppColors.fg1)
        .copyWith(fontWeight: FontWeight.w600);

/// Reading text on desktop: 15.5 on a 25 line, or 15 on 22 in a [bubble].
TextStyle readerBody(
    {Color? color, FontWeight? weight, bool bubble = false}) {
  final size = bubble ? 15.0 : 15.5;
  return sans(size,
      height: (bubble ? 22 : 25) / size,
      spacing: -0.006 * size,
      weight: weight,
      color: color ?? Desk.messageBody);
}

const double _itemGap = 5;
const double _blockGap = 16;

/// Desktop chat and report prose, over [base] for tables and rules.
MarkdownStyleSheet readerMarkdown(MarkdownStyleSheet base,
    {bool bubble = false}) {
  final p = readerBody(bubble: bubble);
  final size = p.fontSize!;
  TextStyle head(double size) =>
      readerStrong(size, height: 1.35, spacing: -0.012 * size);
  return base.copyWith(
    p: p,
    pPadding: EdgeInsets.zero,
    strong: p.copyWith(fontWeight: FontWeight.w600, color: AppColors.fg1),
    em: p.copyWith(fontStyle: FontStyle.italic),
    a: p.copyWith(
        color: Desk.working,
        decoration: TextDecoration.underline,
        decorationColor: Desk.linkUnderline),
    code: mono(size * 0.92,
        height: p.height! / 0.92,
        spacing: -0.02 * size * 0.92,
        color: Desk.messageBody),
    h1: head(20),
    h2: head(18),
    h3: head(16),
    h4: head(size),
    h1Padding: EdgeInsets.zero,
    h2Padding: EdgeInsets.zero,
    h3Padding: EdgeInsets.zero,
    h4Padding: EdgeInsets.zero,
    listIndent: 20,
    listBulletPadding: EdgeInsets.zero,
    listBullet: p,
    blockSpacing: _itemGap,
    blockquote: p.copyWith(color: Desk.time),
    blockquotePadding: const EdgeInsets.fromLTRB(12, 0, 0, 0),
    blockquoteDecoration: BoxDecoration(
        // The plain border colour vanishes on your bubble's fill.
        border: Border(
            left: BorderSide(
                color: bubble ? Desk.linkUnderline : AppColors.border2,
                width: 2))),
    tableHead: sans(13.5, weight: FontWeight.w500, color: Desk.time),
    tableBody: sans(14, height: 20 / 14, color: Desk.messageBody),
    tableBorder: TableBorder(
        horizontalInside: BorderSide(color: Desk.factsLine),
        bottom: BorderSide(color: Desk.factsLine)),
    tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    tableHeadCellsPadding:
        const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    tableHeadCellsDecoration: const BoxDecoration(),
    tableCellsDecoration: const BoxDecoration(),
  );
}

/// The 5px dot of a list, or its number, on the first line of the item.
Widget readerBullet(MarkdownBulletParameters b) => Builder(
    builder: (context) => _bullet(b, readerBody(bubble: InBubble.of(context))));

Widget _bullet(MarkdownBulletParameters b, TextStyle style) =>
    b.style == BulletStyle.unorderedList
        ? Text.rich(
            TextSpan(children: [
              // Gives the dot's line the text's own baseline.
              const TextSpan(text: '\u200b'),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Container(
                  width: 5,
                  height: 5,
                  margin: const EdgeInsets.only(left: 3),
                  decoration: BoxDecoration(
                      color: Desk.messageBody, shape: BoxShape.circle),
                ),
              ),
            ]),
            style: style)
        : Text('${b.index + 1}.', style: style);

/// The markdown package has one gap for list items and blocks alike. This
/// keeps 5 between items and brings blocks to 16 apart. Use one per build.
class ReaderGaps {
  ReaderGaps({this.blocks = _blockGap}) {
    paddings = {
      for (final t in const [
        'p',
        'ul',
        'ol',
        'hr',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
      ])
        t: _TagGap(this),
      // The parser spaces these two itself; they only count as blocks here.
      for (final t in const ['blockquote', 'table']) t: _TagGap(this, 0),
    };
    pre = _GapPre(this);
  }

  /// The gap between top-level blocks.
  final double blocks;

  late final Map<String, MarkdownPaddingBuilder> paddings;
  late final PreBlockBuilder pre;

  final Set<md.Element> _inside = Set.identity();
  (String, String)? _first;

  /// The space to add above a top-level block; null for anything inside one.
  double? _above(md.Element e) {
    if (_inside.contains(e)) return null;
    void mark(md.Element x) {
      for (final c in x.children ?? const <md.Node>[]) {
        if (c is md.Element) {
          _inside.add(c);
          mark(c);
        }
      }
    }

    mark(e);
    // The same builder can parse twice, so the first block is known by its text.
    final me = (e.tag, e.textContent);
    _first ??= me;
    return _first == me ? 0 : blocks - _itemGap;
  }
}

class _TagGap extends MarkdownPaddingBuilder {
  _TagGap(this.gaps, [this.scale = 1]);
  final ReaderGaps gaps;
  final double scale;
  double _top = 0;

  @override
  void visitElementBefore(md.Element element) {
    final above = gaps._above(element);
    if (above != null) _top = above * scale;
  }

  // The package asks for every line inside the block; only the first moves.
  @override
  EdgeInsets getPadding() {
    final top = _top;
    _top = 0;
    return EdgeInsets.only(top: top);
  }
}

class _GapPre extends PreBlockBuilder {
  _GapPre(this.gaps);
  final ReaderGaps gaps;
  double _top = 0;

  @override
  void visitElementBefore(md.Element element) =>
      _top = gaps._above(element) ?? 0;

  @override
  Widget? visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    final block = super.visitElementAfterWithContext(
        context, element, preferredStyle, parentStyle);
    return block == null || _top == 0
        ? block
        : Padding(padding: EdgeInsets.only(top: _top), child: block);
  }
}
