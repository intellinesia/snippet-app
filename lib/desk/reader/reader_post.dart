import 'package:flutter/material.dart';

import '../../desk_tokens.dart';
import '../../mochi.dart';
import '../../theme.dart';
import '../../widgets.dart';
import 'reader_markdown.dart' show readerStrong;

/// Where a message's text starts, right of the 32px face.
const double kReaderIndent = 46;

/// Between one message and the next.
const double kReaderGap = 26;

/// One message in the desktop reader: face, author and time, then the body.
/// The user's own sits in a box on the same column; an agent's has none.
class ReaderPost extends StatelessWidget {
  const ReaderPost({
    super.key,
    required this.name,
    required this.child,
    this.agentId,
    this.time,
    this.note,
    this.quote,
    this.found = false,
  });

  /// Null for the user's own message.
  final String? agentId;
  final String name;
  final String? time;

  /// After the time: "lead", or "Sending".
  final String? note;
  final Widget? quote;
  final Widget child;

  /// The search match on show.
  final bool found;

  @override
  Widget build(BuildContext context) {
    final id = agentId;
    final quiet = sans(13, height: 20 / 13, color: Desk.time);
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Row(children: [
            Flexible(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: readerStrong(14, height: 20 / 14)),
            ),
            if (time != null) ...[
              const SizedBox(width: 8),
              Text(time!, style: quiet),
            ],
            if (note != null) ...[
              const SizedBox(width: 8),
              Text(note!, style: quiet),
            ],
          ]),
        ),
        // The quote's own height holds the gap around its line.
        quote ?? const SizedBox(height: 4),
        child,
      ],
    );
    if (id == null) {
      return Padding(
        padding: const EdgeInsets.only(left: kReaderIndent),
        child: SizedBox(
          width: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Desk.yourFill,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: found ? Desk.focusRing : Desk.yourEdge),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 13, 18, 15),
              child: content,
            ),
          ),
        ),
      );
    }
    final post = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AgentMochi(id, size: 32, tile: false),
        const SizedBox(width: kReaderIndent - 32),
        Expanded(child: content),
      ],
    );
    if (!found) return post;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        left: -10,
        top: -10,
        right: -10,
        bottom: -10,
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(14)),
        ),
      ),
      post,
    ]);
  }
}

/// The message being answered, as one quiet line above the reply.
class ReaderQuote extends StatelessWidget {
  const ReaderQuote({super.key, required this.text, this.author, this.onTap});

  final String text;
  final String? author;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final line = author == null ? text : '$author: $text';
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 28),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon('reply', size: 14, color: Desk.time),
        const SizedBox(width: 6),
        Flexible(
          child: Text(line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(13.5, height: 20 / 13.5, color: Desk.time)),
        ),
      ]),
    );
    return Semantics(
      button: onTap != null,
      label: 'In reply to $line',
      excludeSemantics: true,
      child: onTap == null
          ? row
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                  behavior: HitTestBehavior.opaque, onTap: onTap, child: row),
            ),
    );
  }
}
