import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

import '../../desk_tokens.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../reader/reader_markdown.dart';

/// A document in the reader's 704 column.
class ArtifactDocument extends StatelessWidget {
  const ArtifactDocument({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final gaps = ReaderGaps();
    final base = readerMarkdown(agentMarkdownStyle(context));
    final cell = sans(14.5, height: 20 / 14.5, color: Desk.messageBody);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 31, 24, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 704),
          child: SizedBox(
            width: double.infinity,
            child: SelectionArea(
              child: MarkdownBody(
                data: text,
                styleSheet: base.copyWith(
                  h1: readerStrong(28, height: 35 / 28, spacing: -0.028 * 28),
                  h2: readerStrong(15.5, height: 25 / 15.5),
                  h3: readerStrong(15.5, height: 25 / 15.5),
                  tableHead:
                      sans(13.5, height: 20 / 13.5, color: Desk.secondText),
                  tableHeadAlign: TextAlign.left,
                  tableBody: cell,
                  tableColumnWidth: const _ColumnByContent(),
                  tableCellsPadding: const EdgeInsets.fromLTRB(0, 10, 16, 10),
                  tableHeadCellsPadding:
                      const EdgeInsets.fromLTRB(0, 10, 16, 10),
                ),
                builders: {'pre': gaps.pre},
                paddingBuilders: {
                  for (final e in gaps.paddings.entries)
                    e.key: _DocumentGap(e.key, e.value),
                },
                bulletBuilder: readerBullet,
                onTapLink: (_, href, __) => openMarkdownLink(href, context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Documents set their blocks 12 apart, chat 16.
class _DocumentGap extends MarkdownPaddingBuilder {
  _DocumentGap(this.tag, this.chat);
  final String tag;
  final MarkdownPaddingBuilder chat;

  @override
  void visitElementBefore(md.Element element) =>
      chat.visitElementBefore(element);

  @override
  EdgeInsets getPadding() {
    final top = chat.getPadding().resolve(TextDirection.ltr).top;
    final gap = top > 4 ? top - 4 : 0.0;
    return switch (tag) {
      'h1' => EdgeInsets.only(top: gap, bottom: 7),
      'h2' => EdgeInsets.only(top: gap == 0 ? 0 : gap + 12, bottom: 1),
      _ => EdgeInsets.only(top: gap),
    };
  }
}

/// Fills the column, sharing it by how much each table column holds.
class _ColumnByContent extends TableColumnWidth {
  const _ColumnByContent();

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      0;

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      0;

  @override
  double flex(Iterable<RenderBox> cells) {
    var width = 0.0;
    for (final c in cells) {
      width = math.max(width, c.getMaxIntrinsicWidth(double.infinity));
    }
    // One long column must not starve the short ones.
    return width.clamp(64.0, 480.0);
  }
}
