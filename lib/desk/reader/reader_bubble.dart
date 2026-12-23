import 'package:flutter/material.dart';

import '../../chat/open_cards.dart' show InBubble;
import '../../desk_tokens.dart';
import '../../mochi.dart';
import '../../theme.dart';
import '../../widgets.dart';
import 'reader_markdown.dart' show readerStrong;

/// Above a message: from another sender, and from the same one.
const double kBubbleTurnGap = 16;
const double kBubbleRunGap = 6;

/// One chat message on desktop. Yours sits right and an agent's left; the side
/// says who wrote it, so only a group names its agents, where the speaker
/// changes.
class ReaderBubble extends StatelessWidget {
  const ReaderBubble({
    super.key,
    required this.name,
    required this.mine,
    required this.child,
    this.speakerId,
    this.time,
    this.note,
    this.quote,
    this.footer,
    this.boxed = true,
    this.found = false,
    this.decorate,
  });

  /// Who wrote it, for screen readers, and for the eye with [speakerId].
  final String name;
  final bool mine;

  /// Shows this agent's face and [name] above the bubble.
  final String? speakerId;
  final String? time;

  /// After the time: "Sending", or where the message came from.
  final String? note;
  final Widget? quote;

  /// Under the bubble, such as reply choices.
  final Widget? footer;

  /// False for a card, which brings its own edge.
  final bool boxed;

  /// The search match on show.
  final bool found;
  final Widget child;

  /// Wraps the bubble alone, so what is added sits on it and not on the row.
  final Widget Function(Widget bubble)? decorate;

  static const double _face = 20;

  @override
  Widget build(BuildContext context) {
    final speaker = speakerId;
    final about = [time, note].whereType<String>().join(', ');
    final quiet = sans(12, height: 16 / 12, color: Desk.time);
    Widget bubble = boxed
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: found ? Desk.working : Desk.switchOutline,
                  width: found ? 2 : 1),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: InBubble(child: child),
            ),
          )
        : child;
    bubble = decorate?.call(bubble) ?? bubble;
    final beside = about.isEmpty || speaker != null
        ? null
        : Padding(
            padding: EdgeInsets.only(
                left: mine ? 0 : 8, right: mine ? 8 : 0, bottom: 4),
            child: Text(about, style: quiet),
          );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: name,
      child: LayoutBuilder(
        builder: (context, box) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            // Keeps the column as wide as the row, so each side has an edge.
            SizedBox(width: box.maxWidth),
            if (speaker != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(children: [
                  AgentMochi(speaker, size: _face, tile: false),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: readerStrong(13, height: 20 / 13)),
                  ),
                  if (about.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(about, style: quiet),
                  ],
                ]),
              ),
            // Its 28 target holds 4 of the 6 below the line.
            if (quote != null)
              Padding(padding: const EdgeInsets.only(bottom: 2), child: quote),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (mine && beside != null) beside,
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                        maxWidth: mine ? box.maxWidth * .8 : box.maxWidth),
                    child: bubble,
                  ),
                ),
                if (!mine && beside != null) beside,
              ],
            ),
            if (footer != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: footer),
          ],
        ),
      ),
    );
  }
}

/// The message being answered, as one quiet line above the bubble.
class ReaderQuote extends StatelessWidget {
  const ReaderQuote({
    super.key,
    required this.text,
    this.author,
    this.showAuthor = false,
    this.onTap,
  });

  final String text;
  final String? author;

  /// In a group the line says whose message it was.
  final bool showAuthor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final spoken = author == null ? text : '$author: $text';
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 28, maxWidth: 260),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        // The set draws this arrow turning up, which reads as forward.
        Transform.flip(
            flipY: true,
            child:
                AppIcon('corner-down-right', size: 14, color: Desk.time)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(showAuthor ? spoken : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(13, height: 20 / 13, color: Desk.time)),
        ),
      ]),
    );
    return Semantics(
      button: onTap != null,
      label: 'In reply to $spoken',
      excludeSemantics: true,
      child: onTap == null
          ? row
          : Tooltip(
              message: 'Go to message',
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                    behavior: HitTestBehavior.opaque, onTap: onTap, child: row),
              ),
            ),
    );
  }
}
