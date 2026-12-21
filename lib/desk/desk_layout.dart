import 'dart:math' as math;

const double kDeskRailWidth = 96;
const double kDeskRailWidthLarge = 128;
const double kDeskListWidth = 400;
const double kDeskListMinWidth = 300;
const double kDeskListMaxWidth = 480;
const double kDeskReaderMinWidth = 520;

/// Under this width the list hides and opens over the reader.
const double kDeskNarrow = 924;

/// From this width up the list keeps the width the user gave it.
const double kDeskWide = 1240;

/// Ground between the list and the reader, and around the reader.
const double kDeskReaderGap = 4;
const double kDeskReaderInset = 8;

const String kDeskListWidthPref = 'desk_list_width';

/// The rail grows with text, so names keep wrapping instead of clipping.
double deskRailWidth(double textScale) =>
    (kDeskRailWidth + (kDeskRailWidthLarge - kDeskRailWidth) * (textScale - 1))
        .clamp(kDeskRailWidth, kDeskRailWidthLarge);

double _shrink(double window) =>
    ((window - kDeskNarrow) / (kDeskWide - kDeskNarrow)).clamp(0.0, 1.0);

/// The list's width in a window that docks it: the user's width when wide,
/// easing down to the minimum so the reader keeps its own.
double deskListWidth(double window, double? chosen,
    {double rail = kDeskRailWidth}) {
  final want =
      (chosen ?? kDeskListWidth).clamp(kDeskListMinWidth, kDeskListMaxWidth);
  final eased =
      kDeskListMinWidth + (want - kDeskListMinWidth) * _shrink(window);
  final room =
      window - rail - kDeskReaderGap - kDeskReaderInset - kDeskReaderMinWidth;
  return math.max(kDeskListMinWidth, math.min(eased, room)).roundToDouble();
}

/// The width to save so that [deskListWidth] gives [shown] in this window.
double deskListChoice(double window, double shown) {
  final t = _shrink(window);
  if (t <= 0) return kDeskListWidth;
  return (kDeskListMinWidth + (shown - kDeskListMinWidth) / t)
      .clamp(kDeskListMinWidth, kDeskListMaxWidth);
}

bool deskNarrow(double window) => window < kDeskNarrow;
