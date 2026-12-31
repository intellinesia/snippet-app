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
const bool kStepsRight =
    kTightChat && _tools != 'tight' && _tools != 'smallest';
