import 'package:flutter/material.dart';

import '../../desk_tokens.dart';
import '../../theme.dart';
import 'reader_bubble.dart' show ReaderSpeaker;
import 'reader_markdown.dart' show readerStrong;

/// How far your own words and the quiet lines sit in.
const double kReaderIndent = 46;

/// Between one message and the next.
const double kReaderGap = 26;

/// One open comment on a task: author and time, then the body. The user's own
/// sits in a box; an agent's has its face and none.
class ReaderPost extends StatelessWidget {
  const ReaderPost({
    super.key,
    required this.name,
    required this.child,
    this.agentId,
    this.time,
    this.note,
    this.found = false,
  });

  /// Null for the user's own message.
  final String? agentId;
  final String name;
  final String? time;

  /// After the time: "lead", or "Sending".
  final String? note;
  final Widget child;

  /// The search match on show.
  final bool found;

  @override
  Widget build(BuildContext context) {
    final id = agentId;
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(header: true, child: _yours()),
                  const SizedBox(height: 4),
                  child,
                ],
              ),
            ),
          ),
        ),
      );
    }
    final post = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
            header: true,
            child: ReaderSpeaker(
                id: id, name: name, notes: [time ?? '', note ?? ''])),
        child,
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

  Widget _yours() {
    final quiet = sans(13, height: 20 / 13, color: Desk.time);
    return Row(children: [
      Flexible(
        child: Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: readerStrong(14, height: 20 / 14)),
      ),
      for (final note in [time, this.note])
        if (note != null) ...[
          const SizedBox(width: 8),
          Text(note, style: quiet),
        ],
    ]);
  }
}
