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

  /// With faces: the old column, and icons just before the words.
  static const faces = TranscriptGrid._(
      bubbleLeft: kGridText - 12,
      text: kGridText,
      iconLeft: kGridText - kInlineIconGap - 16,
      card: kGridText);

  /// No faces: a bubble starts at the edge, its words 12 in; an icon starts
  /// where those words do.
  static const flat =
      TranscriptGrid._(bubbleLeft: 0, text: 12, iconLeft: 12, card: 0);

  /// A session: the agent writes plain text with no bubble, so its words,
  /// and every line's icon, start at the edge.
  static const plain =
      TranscriptGrid._(bubbleLeft: 0, text: 0, iconLeft: 0, card: 0);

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

double rowGap(RowKind? before, RowKind kind) {
  if (before == null) return 0;
  if (before == RowKind.day || kind == RowKind.day) return kGapMedium;
  if ((before == RowKind.you) != (kind == RowKind.you)) return kGapLarge;
  if (before == RowKind.quiet && kind == RowKind.quiet) return kGapSmall;
  return kGapMedium;
}
