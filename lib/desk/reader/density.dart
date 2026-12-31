import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../chat/chat_faces.dart';

/// How much room the desktop chat gives to work around the messages.
///
/// TOOLS=now draws the roomy look from before, TOOLS=compact the first
/// compact step, and the default is tight: the chat gets the most space.
const String _tools = String.fromEnvironment('TOOLS');

/// Tool calls fold to one small line per run.
const bool kCompactTools = _tools != 'now';

/// Messages, gaps, asks and the column take back the space they waste.
const bool kTightChat = _tools != 'now' && _tools != 'compact';

/// The transcript's grid, from its left edge: every icon, face and dot is
/// centred on [kGridIcon]; every name, message, step, notice, ask and box
/// starts on [kGridText]. Everything ends on the right edge.
const double kGridIcon = 21;
const double kGridText = 52;

/// A 16 box for a row's icon, centred on [kGridIcon], then the gap to text.
const double kGridIconLeft = kGridIcon - 8;
const double kGridIconGap = kGridText - kGridIconLeft - 16;

/// Drawing only (TOOLS=smallest): a finished run takes no height; its line
/// sits at the right of the message before it.
const bool kSmallestTools = _tools == 'smallest';

/// A finished run sits at the right of the message it led to, and a
/// session's own agent shows no face or name. TOOLS=tight draws the step
/// before it.
const bool kStepsRight = kTightChat && _tools != 'tight' && _tools != 'smallest';

/// Between a small icon and the words it leads, wherever a line in the
/// transcript starts with one: lane notes, model switches, the live line.
const double kInlineIconGap = 8;

/// An agent's line of text never runs wider, so it stays readable.
const double kAgentLineWidth = kTightChat ? 700 : 640;

/// At the right of a chat with bubbles: room for a message's round icons
/// and their count, and for a line's time, beside the agent's rows.
const double kMarksGutter = 100;

/// The transcript's frame on desktop, the same in sessions, chats with
/// one agent, groups and channels: its side margins, the room above the
/// first row, and the room under the last one before the message box.
const double kTranscriptSide = 24;
const double kTranscriptTop = 26;
const double kTranscriptEnd = 14;

/// Where things sit across the transcript. A chat that shows faces keeps a
/// column for them at the left; a session or a chat with one agent has no
/// faces, so its messages start at the edge, under the message box's edge.
class TranscriptGrid {
  const TranscriptGrid._({
    required this.bubbleLeft,
    required this.text,
    required this.iconLeft,
    required this.card,
  });

  // In every grid a line's words start where a message's words do, and its
  // icon sits just before them, in the margin: one text edge for every row.

  /// With faces: the old column, and icons just before the words.
  static const faces = TranscriptGrid._(
      bubbleLeft: kGridText - 12,
      text: kGridText,
      iconLeft: kGridText - kInlineIconGap - 16,
      card: kGridText);

  /// No faces: a bubble starts at the edge, its words 12 in; an icon hangs
  /// just before those words, over the bubble's edge.
  static const flat = TranscriptGrid._(
      bubbleLeft: 0, text: 12, iconLeft: 12 - kInlineIconGap - 16, card: 0);

  /// A session: the agent writes plain text with no bubble, so its words
  /// start at the edge and a line's icon hangs in the margin before them.
  static const plain = TranscriptGrid._(
      bubbleLeft: 0, text: 0, iconLeft: -kInlineIconGap - 16, card: 0);

  /// Where a bubble's fill starts.
  final double bubbleLeft;

  /// Where a message's words start, and anything with no icon of its own.
  final double text;

  /// Where a card, a file or a picture starts.
  final double card;

  /// Where a line's 16 wide icon box starts.
  final double iconLeft;

  /// Between that icon box and its words.
  double get iconGap => kInlineIconGap;

  /// Where the words after an icon start, and what hangs under them.
  double get afterIcon => iconLeft + 16 + kInlineIconGap;

  /// The centre of a line's icon.
  double get icon => iconLeft + 8;

  /// Where an agent's rows end in a row [width] wide: its bubbles, notes,
  /// asks and lanes. A chat with bubbles keeps [kMarksGutter] at the right
  /// for the round icons and times; a session's plain text runs to the edge,
  /// its icons beside its last line.
  double right(double width) => identical(this, plain)
      ? width
      : math.max(0, math.min(bubbleLeft + kAgentLineWidth, width - kMarksGutter));

  static TranscriptGrid of(BuildContext context) =>
      !kTightChat || ChatFaces.of(context)
          ? faces
          : ChatFaces.plainOf(context)
              ? plain
              : flat;
}

/// The transcript's three gaps, between the visible edges of two rows, the
/// same in sessions, chats with one agent, groups and channels.
///
/// Small: between quiet lines, such as lanes, files changed, a model switch
/// and the live line, and between two bubbles of one speaker, whose own
/// edges already part them.
const double kGapSmall = 4;

/// Medium: between separate messages written without a bubble, and between
/// a message and the quiet lines around it. Well above a message's own line
/// spacing, so two messages never read as one paragraph.
const double kGapMedium = 12;

/// Large: where the speaker changes between you and an agent.
const double kGapLarge = 24;

/// What a transcript row is, for the gap above it.
enum RowKind {
  /// Your message.
  you,

  /// An agent's message.
  said,

  /// A quiet line: a step, a note, a lane, a change of model.
  quiet,

  /// A card, a picture, a file or a question: it sits like a message.
  block,

  /// The day.
  day,
}

/// The gap above a row of [kind] that follows one of [before].
/// On the phone a quiet line's tap area runs this far above and below its
/// words, into the gaps around it, so the gap above it gives that much back.
const double kQuietTapPad = 4;

/// On the phone, how much room a row keeps inside itself above and below
/// what you see: a quiet line's tap area, or the space a message keeps
/// around its words. The gap above a row gives that much back, so the three
/// gaps hold between what you see.
double phoneEdge(RowKind? kind) => switch (kind) {
      RowKind.quiet => kQuietTapPad,
      RowKind.you || RowKind.said => 4,
      _ => 0,
    };

/// How tall a quiet line is on the phone: its 20 point words and the tap
/// area around them.
const double kQuietPhoneRow = 20 + 2 * kQuietTapPad;

/// Something that sits in the middle of a chat on its own, such as a
/// picture, a stack of previews with its arrows, a video or an artifact's
/// preview. The rows around it keep at least [kCentredGap] from it.
abstract interface class CentredPiece {}

/// The clear room above and below a [CentredPiece]: the gap between
/// separate messages, so it never reads as part of the bubble beside it.
const double kCentredGap = kGapMedium;

/// The gap above a chat row, widened to [kCentredGap] where the row or the
/// one above it is a [CentredPiece]. A gap that is already wider stays, so
/// the room is never doubled at the start or end of a message.
double gapAroundCentred(double gap, {required Object? row, Object? above}) =>
    row is CentredPiece || above is CentredPiece
        ? math.max(gap, kCentredGap)
        : gap;

double rowGap(RowKind? before, RowKind kind) {
  if (before == null) return 0;
  if (before == RowKind.day || kind == RowKind.day) return kGapMedium;
  if ((before == RowKind.you) != (kind == RowKind.you)) return kGapLarge;
  if (before == RowKind.quiet && kind == RowKind.quiet) return kGapSmall;
  return kGapMedium;
}

/// Like [Padding], but its left may be negative: the child then hangs out
/// past its own left edge, so a line's icon can sit in the margin before the
/// transcript's text edge while its words start on it.
class GridPad extends SingleChildRenderObjectWidget {
  const GridPad({super.key, required this.padding, super.child});
  final EdgeInsets padding;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGridPad(padding);

  @override
  void updateRenderObject(BuildContext context, _RenderGridPad r) =>
      r.padding = padding;
}

class _RenderGridPad extends RenderProxyBox {
  _RenderGridPad(this._padding);
  EdgeInsets _padding;
  set padding(EdgeInsets v) {
    if (v == _padding) return;
    _padding = v;
    markNeedsLayout();
  }

  Offset get _at => Offset(_padding.left, _padding.top);

  @override
  void performLayout() {
    final c = constraints;
    final h = _padding.horizontal, v = _padding.vertical;
    final kid = child;
    if (kid == null) {
      size = c.constrain(Size(math.max(0, h), math.max(0, v)));
      return;
    }
    kid.layout(
        BoxConstraints(
          minWidth: math.max(0, c.minWidth - h),
          maxWidth: c.hasBoundedWidth ? math.max(0, c.maxWidth - h) : double.infinity,
          minHeight: math.max(0, c.minHeight - v),
          maxHeight: c.hasBoundedHeight ? math.max(0, c.maxHeight - v) : double.infinity,
        ),
        parentUsesSize: true);
    size = c.constrain(Size(math.max(0, kid.size.width + h),
        math.max(0, kid.size.height + v)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child != null) context.paintChild(child!, offset + _at);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translate(_at.dx, _at.dy);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final kid = child;
    if (kid == null) return false;
    return result.addWithPaintOffset(
        offset: _at,
        position: position,
        hitTest: (r, p) => kid.hitTest(r, position: p));
  }

  @override
  Size computeDryLayout(BoxConstraints c) {
    final h = _padding.horizontal, v = _padding.vertical;
    final kid = child;
    if (kid == null) return c.constrain(Size(math.max(0, h), math.max(0, v)));
    final s = kid.getDryLayout(BoxConstraints(
      maxWidth: c.hasBoundedWidth ? math.max(0, c.maxWidth - h) : double.infinity,
      maxHeight: c.hasBoundedHeight ? math.max(0, c.maxHeight - v) : double.infinity,
    ));
    return c.constrain(Size(math.max(0, s.width + h), math.max(0, s.height + v)));
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      math.max(0, (child?.getMinIntrinsicWidth(height) ?? 0) + _padding.horizontal);
  @override
  double computeMaxIntrinsicWidth(double height) =>
      math.max(0, (child?.getMaxIntrinsicWidth(height) ?? 0) + _padding.horizontal);
  @override
  double computeMinIntrinsicHeight(double width) =>
      (child?.getMinIntrinsicHeight(width) ?? 0) + _padding.vertical;
  @override
  double computeMaxIntrinsicHeight(double width) =>
      (child?.getMaxIntrinsicHeight(width) ?? 0) + _padding.vertical;
}

/// An agent's row that is not a bubble (a note, an ask, a lane, a file)
/// ends on the same right edge as the agent's bubbles: [TranscriptGrid.right].
class AgentEdge extends StatelessWidget {
  const AgentEdge({super.key, required this.child});
  final Widget child;

  /// Where an agent's rows end in a row [width] wide, here.
  static double rightOf(BuildContext context, double width) =>
      context.dependOnInheritedWidgetOfExactType<_AgentEdged>() != null
          ? width
          : TranscriptGrid.of(context).right(width);

  @override
  Widget build(BuildContext context) {
    if (context.dependOnInheritedWidgetOfExactType<_AgentEdged>() != null) {
      return child;
    }
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final cut = w.isFinite ? w - TranscriptGrid.of(context).right(w) : 0.0;
      return Padding(
          padding: EdgeInsets.only(right: math.max(0, cut)),
          child: _AgentEdged(child: child));
    });
  }
}

class _AgentEdged extends InheritedWidget {
  const _AgentEdged({required super.child});
  @override
  bool updateShouldNotify(_AgentEdged old) => false;
}
