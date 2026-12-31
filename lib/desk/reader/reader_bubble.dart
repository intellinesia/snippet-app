import '../../chat/reply_focus.dart' show ReplyContextLine;
import '../../chat/chat_faces.dart';
import 'density.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../chat/open_cards.dart' show InBubble;
import '../../desk_tokens.dart';
import '../../mochi.dart';
import '../../theme.dart';
import '../desk_press.dart';
import '../desk_rail.dart' show deskFocusRing;
import 'reader_markdown.dart' show readerStrong;
import 'picture_stack.dart' show StackOffset;

/// Above a message: from another sender, and from the same one.
/// Between two speakers: a clear step more than inside one run.
const double kBubbleTurnGap = kGapLarge;
const double kBubbleRunGap = kGapSmall;

/// Between a message and the work beside it.
const double kBubbleWorkGap = kGapMedium;

/// An agent's bubble never gets wider, so its lines stay readable.
const double kAgentBubbleWidth = kAgentLineWidth;

/// Who wrote what follows, shown where the speaker changes.
class ReaderSpeaker extends StatelessWidget {
  const ReaderSpeaker(
      {super.key, required this.id, required this.name, this.notes = const []});
  final String id;
  final String name;

  /// Quiet facts after the name, such as when or where from.
  final List<String> notes;

  static const double _face = 20;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          AgentMochi(id, size: _face, tile: false),
          const SizedBox(width: 6),
          Flexible(
            child: Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: readerStrong(13, height: 20 / 13)),
          ),
          for (final note in notes)
            if (note.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(note, style: sans(12, height: 16 / 12, color: Desk.time)),
            ],
        ]),
      );
}

/// One chat message on desktop. Yours sits right on a stronger fill and an
/// agent's left. That says who wrote it, so only a group names its agents,
/// where the speaker changes.
class ReaderBubble extends StatelessWidget {
  const ReaderBubble({
    super.key,
    required this.name,
    required this.mine,
    required this.child,
    this.speakerId,
    this.note,
    this.sending = false,
    this.quote,
    this.footer,
    this.boxed = true,
    this.found = false,
    this.decorate,
    this.faceId,
    this.firstOfRun = true,
    this.time,
    this.bare = false,
    this.trailing,
    this.below,
    this.lastLine,
    this.wide = false,
  });

  /// A preview: the whole row, so it can centre on the chat column.
  final bool wide;

  /// For text with no bubble: how wide its last line runs at a width, so
  /// [trailing] can sit beside that line when it leaves room. Infinite when
  /// the message ends in a list, code or a table.
  final double Function(double width)? lastLine;

  /// The chat's own agent in a session: no face and no name, its column
  /// kept so the grid holds.
  final bool bare;

  /// At the right edge, level with the bubble's last line, or under it when
  /// the bubble leaves no room: the steps that led to this message.
  final Widget? trailing;

  /// Full width under the row, on the transcript's own grid: what
  /// [trailing] opens.
  final Widget? below;

  /// An agent's face, beside its bubble, so every agent message says who
  /// wrote it at a glance. Shown on the first message of a run; the rest
  /// keep its place.
  final String? faceId;

  /// The first of one speaker's messages in a row, which carries the face
  /// and the name.
  final bool firstOfRun;

  /// When it was written, after the name.
  final String? time;

  /// Room for the face beside an agent's bubble.
  // Tight: the face centres on the grid's icon line, the bubble's text
  // starts on its text line.
  static const double faceColumn = kTightChat ? kGridText - 12 : 38;

  /// The face column here: none where the chat shows no faces.
  static double faceColumnOf(BuildContext context) =>
      kTightChat ? TranscriptGrid.of(context).bubbleLeft : faceColumn;

  /// Who wrote it, for screen readers, and for the eye with [speakerId].
  final String name;
  final bool mine;

  /// Shows this agent's face and [name] above the bubble.
  final String? speakerId;

  /// Beside the bubble: where the message came from.
  final String? note;

  /// Still on its way, which is only worth saying once it takes a while.
  final bool sending;

  /// The message being answered, first inside the bubble.
  final Widget? quote;

  /// Under the bubble, such as reply choices.
  final Widget? footer;

  /// False for a card, which brings its own edge.
  final bool boxed;

  /// The search match on show.
  final bool found;
  final Widget child;

  /// Wraps the bubble with its note, so what hangs under it leaves the note
  /// level with the bubble.
  final Widget Function(Widget line)? decorate;

  Widget _withBelow(Widget row) => below == null
      ? row
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [row, below!],
        );

  @override
  Widget build(BuildContext context) {
    final speaker = speakerId;
    final about = note ?? '';
    final quiet = sans(12, height: 16 / 12, color: Desk.time);
    final answered = quote;
    // A reply's quote is one quiet line above the message, its line rising
    // from the face, or into the bubble's top, as on the phone.
    final asLine = answered is ReaderQuote;
    ReplyContextLine? replyLine({double? spineX, double? indent, double? reach}) {
      if (answered is! ReaderQuote) return null;
      final gone = answered.text == 'Original message deleted';
      return ReplyContextLine(
        text: answered.text,
        author: answered.author,
        deleted: gone,
        mine: mine,
        onTap: answered.onTap,
        spineX: spineX ?? (boxed ? 14 : 6),
        indent: indent,
        reach: reach ?? (boxed ? 9 : 3),
      );
    }

    final above = asLine ? replyLine() : null;
    final body = answered == null || asLine
        ? child
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [answered, const SizedBox(height: 6), child],
          );
    // Yours sits on a soft blue, an agent's on a quiet grey, so who wrote
    // what reads at a glance without an outline on either.
    final bubble = boxed
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: mine ? Desk.yourBubble : Desk.agentBubble,
              borderRadius: BorderRadius.circular(18),
              border: found ? Border.all(color: Desk.working, width: 2) : null,
            ),
            child: Padding(
              padding: kTightChat
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
                  : const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: InBubble(child: body),
            ),
          )
        : body;
    final beside = sending
        ? _Sending(style: quiet)
        : about.isEmpty || speaker != null || (faceId != null && !mine)
            ? null
            : Padding(
                padding: EdgeInsets.only(
                    left: mine ? 0 : 8, right: mine ? 8 : 0, bottom: 4),
                child: Text(about, style: quiet),
              );
    // How far this row's box starts in from the column: after a face.
    final inset = faceId != null && !mine ? faceColumnOf(context) : 0.0;
    Widget Function(BoxConstraints) line = (BoxConstraints box) => Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (mine && beside != null) beside,
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                    maxWidth: mine
                        ? box.maxWidth * .8
                        : kTightChat && !wide
                            // Ends on the agent's right edge, the round
                            // icons' strip beyond it.
                            ? math.max(
                                0.0,
                                math.min(
                                    kAgentBubbleWidth,
                                    AgentEdge.rightOf(
                                            context, box.maxWidth + inset) -
                                        inset))
                            : boxed
                                ? math.min(box.maxWidth, kAgentBubbleWidth)
                                : box.maxWidth),
                child: bubble,
              ),
            ),
            if (!mine && beside != null) beside,
          ],
        );
    final face = faceId;
    final side = trailing;
    if (side != null) {
      final plain = line;
      line = (box) =>
          _Beside(line: plain(box), trailing: side, lastLine: lastLine);
    }
    final first = firstOfRun && !bare;
    if (face != null && !mine) {
      final faceLeft = kTightChat ? kGridIcon - 14 : 0.0;
      final column = faceColumnOf(context);
      final faced = first && ChatFaces.of(context);
      // Over the face: the line rises from the face's centre and the words
      // start where the name does.
      final lineAbove = faced
          ? replyLine(
              spineX: faceLeft + 14,
              indent: kTightChat ? TranscriptGrid.of(context).text : column + 2,
              reach: 4 + 22 + 3)
          : replyLine(spineX: column + 14);
      final row =
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: faceColumnOf(context),
            child: first && ChatFaces.of(context)
                ? Padding(
                    // Centred on the bubble's first line.
                    padding: EdgeInsets.only(
                        top: 22, left: kTightChat ? kGridIcon - 14 : 0),
                    child: Align(
                        alignment: Alignment.topLeft,
                        child: AgentMochi(face, size: 28, tile: false)),
                  )
                : null,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: box.maxWidth),
                  if (first)
                    Padding(
                      // The name starts on the text edge, as the words do.
                      padding: kTightChat
                          ? EdgeInsets.only(
                              left: math.max(0.0,
                                  TranscriptGrid.of(context).text - column),
                              bottom: 2)
                          : const EdgeInsets.only(left: 2, bottom: 4),
                      child: Row(children: [
                        Flexible(
                          child: Text(name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: readerStrong(13, height: 18 / 13)),
                        ),
                        for (final n in [time ?? '', about])
                          if (n.isNotEmpty) ...[
                            const SizedBox(width: 7),
                            Text(n, style: quiet),
                          ],
                      ]),
                    ),
                  StackOffset(
                      left: column,
                      child: decorate?.call(line(box)) ?? line(box)),
                  if (footer != null)
                    Padding(
                        padding: const EdgeInsets.only(top: 8), child: footer),
                ],
              ),
            ),
          ),
        ]);
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: name,
        child: _withBelow(lineAbove == null
            ? row
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [lineAbove, row],
              )),
      );
    }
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
              ReaderSpeaker(id: speaker, name: name, notes: [about]),
            if (above != null)
              ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .8),
                  child: above),
            decorate?.call(line(box)) ?? line(box),
            if (footer != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: footer),
          ],
        ),
      ),
    );
  }
}

class _Sending extends StatefulWidget {
  const _Sending({required this.style});
  final TextStyle style;

  @override
  State<_Sending> createState() => _SendingState();
}

class _SendingState extends State<_Sending> {
  bool _late = false;
  late final Timer _wait;

  @override
  void initState() {
    super.initState();
    _wait =
        Timer(const Duration(seconds: 1), () => setState(() => _late = true));
  }

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _late
      ? Padding(
          padding: const EdgeInsets.only(right: 8, bottom: 4),
          child: Text('Sending', style: widget.style))
      : const SizedBox.shrink();
}

/// The message being answered: a rule, who wrote it and how it starts.
class ReaderQuote extends StatelessWidget {
  const ReaderQuote(
      {super.key,
      required this.text,
      this.author,
      this.onTap,
      this.standalone = false});

  final String text;
  final String? author;
  final VoidCallback? onTap;

  /// Drawn as its own quiet bubble above the answer, not inside it.
  final bool standalone;

  ReaderQuote standing() => ReaderQuote(
      key: key, text: text, author: author, onTap: onTap, standalone: true);

  Widget _standing(bool focus) => Container(
        key: const ValueKey('reader-quote-above'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.tint1.withValues(alpha: AppColors.tint1.a * 0.75),
          borderRadius: BorderRadius.circular(12),
        ),
        foregroundDecoration: deskFocusRing(focus, 12),
        child: Text(text,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: sans(13.5, height: 19 / 13.5, color: AppColors.fg3)),
      );

  @override
  Widget build(BuildContext context) {
    final name = author;
    Widget line(String text, TextStyle style) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    Widget block(bool focus) => Container(
          constraints:
              BoxConstraints(minHeight: onTap == null ? 0 : 28, maxWidth: 360),
          padding: const EdgeInsets.only(left: 10),
          decoration: BoxDecoration(
              border: Border(left: BorderSide(color: Desk.time, width: 2))),
          foregroundDecoration: deskFocusRing(focus, 4, outside: true),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (name != null) line(name, readerStrong(13, height: 18 / 13)),
              line(text, sans(13, height: 18 / 13, color: Desk.time)),
            ],
          ),
        );
    final spoken = 'In reply to ${name == null ? text : '$name: $text'}';
    final tap = onTap;
    final draw = standalone ? _standing : block;
    if (tap == null) {
      return Semantics(
          label: spoken, excludeSemantics: true, child: draw(false));
    }
    return Tooltip(
      message: 'Go to message',
      excludeFromSemantics: true,
      child: DeskPress(
        label: spoken,
        onTap: tap,
        builder: (_, state) => draw(state.focus),
      ),
    );
  }
}

/// A message's line with what sits at its right: beside its last line when
/// there is room, else just under it at the right, so the message never
/// wraps differently or sits under it.
class _Beside extends MultiChildRenderObjectWidget {
  _Beside({required Widget line, required Widget trailing, this.lastLine})
      : super(children: [line, trailing]);
  final double Function(double width)? lastLine;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBeside()..lastLine = lastLine;

  @override
  void updateRenderObject(BuildContext context, _RenderBeside r) {
    if (r.lastLine != lastLine) {
      r.lastLine = lastLine;
      r.markNeedsLayout();
    }
  }
}

class _BesideData extends ContainerBoxParentData<RenderBox> {}

class _RenderBeside extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BesideData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BesideData> {
  double Function(double width)? lastLine;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BesideData) child.parentData = _BesideData();
  }

  @override
  void performLayout() {
    final line = firstChild!, side = childAfter(line)!;
    final width = constraints.maxWidth;
    side.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
    final tail = lastLine;
    // A bubble gives way to the icons, so they always sit beside it, in one
    // place, and never add a row under it. Plain text runs to the edge.
    line.layout(
        tail == null
            ? BoxConstraints(
                maxWidth: math.max(0.0, width - 16 - side.size.width))
            : constraints.loosen(),
        parentUsesSize: true);
    final (:beside, :plain) = tail == null
        ? (beside: line.size.width + 16 + side.size.width <= width, plain: false)
        // Plain text: beside its last line when that line leaves room, as
        // on the phone; the rest of the text runs to the edge.
        : (beside: tail(line.size.width) + 16 + side.size.width <= width,
            plain: true);
    (line.parentData! as _BesideData).offset = Offset.zero;
    final sd = side.parentData! as _BesideData;
    if (beside && plain) {
      // Centred on the last line of text.
      final y = math.max(0.0, line.size.height - 12.5 - side.size.height / 2);
      sd.offset = Offset(width - side.size.width, y);
      size = constraints.constrain(Size(width, line.size.height));
    } else if (beside) {
      // Centred on the bubble's last line.
      final y = math.max(0.0, line.size.height - 16 - side.size.height / 2);
      sd.offset = Offset(width - side.size.width, y);
      size = constraints.constrain(Size(width, line.size.height));
    } else {
      // Under the bubble, with room above and below so the line never sits
      // squeezed between two bubbles.
      sd.offset = Offset(width - side.size.width, line.size.height + 6);
      size = constraints.constrain(
          Size(width, line.size.height + 6 + side.size.height + 4));
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
