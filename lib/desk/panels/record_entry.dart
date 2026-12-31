import 'package:flutter/material.dart';

import '../../desk_tokens.dart';
import '../../theme.dart';
import '../desk_press.dart';
import 'panel_parts.dart';

/// One entry of an Inbox or Board: what it is and when, then its text in full.
class DeskRecordEntry extends StatelessWidget {
  const DeskRecordEntry({
    super.key,
    required this.kind,
    required this.time,
    required this.text,
    required this.onTap,
    this.title,
    this.note,
    this.tag,
    this.tagDanger = false,
    this.unread = false,
  });

  final String kind;
  final String time;
  final String text;
  final String? title;

  /// A quiet last line: the folder, or that a report is still owed.
  final String? note;
  final String? tag;
  final bool tagDanger;
  final bool unread;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final strong = panelNote(color: AppColors.fg1, weight: W.label);
    final body = Padding(
      padding:
          const EdgeInsets.symmetric(horizontal: kPanelBleed, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            if (unread) ...[
              Semantics(
                label: 'New',
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                      color: AppColors.accent, shape: BoxShape.circle),
                ),
              ),
              const SizedBox(width: 7),
            ],
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: kind, style: strong),
                  if (tag != null)
                    TextSpan(
                        text: '  $tag',
                        style: panelNote(
                            color: tagDanger ? AppColors.danger : null)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 10),
            Text(time, style: panelNote()),
          ]),
          const SizedBox(height: 3),
          if ((title ?? '').isNotEmpty)
            Text(title!, style: panelInk(14, 21, weight: W.label)),
          if (text.isNotEmpty)
            Text(text, style: panelInk(14, 21, color: Desk.messageBody)),
          if ((note ?? '').isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(note!, style: panelNote()),
          ],
        ],
      ),
    );
    if (onTap == null) return body;
    return DeskPress(
      onTap: onTap!,
      builder: (context, state) =>
          DeskPanelFill(hover: state.hover, focus: state.focus, child: body),
    );
  }
}

/// The line between two entries.
class DeskRecordDivider extends StatelessWidget {
  const DeskRecordDivider({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: kPanelBleed),
        child: Container(height: 1, color: AppColors.border),
      );
}
