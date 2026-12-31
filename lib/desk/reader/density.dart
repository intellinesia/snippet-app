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
