import 'dart:math' as math;

const double kDeskRailWidth = 44;
const double kDeskRailWidthLarge = 80;

/// Right edge of the Mac window buttons. The strip is narrower than they are,
/// so whatever sits beside them at the top keeps clear of this.
const double kMacLightsRight = 63;

/// Room kept between the window buttons and whatever sits beside them.
const double kMacLightsGap = 12;

/// On a Mac the window buttons sit in a header row along the top, level with
/// the list's search; the face strip starts under it, not at the window top.
const double kDeskHeaderHeight = 48;

/// Extra left inset the list's top row needs to clear the window buttons.
double deskListLightsClear(double rail, {double left = 16}) =>
    math.max(0, kMacLightsRight + kMacLightsGap - rail - left).toDouble();

/// The reader's top when no list stands between it and the window buttons.
const double kDeskReaderUnderLights = kDeskHeaderHeight;

/// The window buttons' centre line on a Mac: the middle of the header row,
/// where the list's name, New and the reader's tabs sit. The window keeps a
/// title bar twice this tall (MacOSSystem.syncTitlebarHeight), and the
/// buttons centre in it.
const double kMacLightsCentre = kDeskReaderInset + kDeskLiftedRow / 2;

/// Height of the reader's top row when it sits beside the window buttons. The
/// card starts under it, level with the face strip's top.
const double kDeskLiftedRow = 44;
const double kDeskListWidth = 412;
const double kDeskListMinWidth = 312;
const double kDeskListMaxWidth = 492;
const double kDeskReaderMinWidth = 520;

/// Under this width the list hides and opens over the reader. Large text needs
/// more; see [deskNarrow].
const double kDeskNarrow =
    kDeskRailWidth + kDeskListMinWidth + kDeskReaderMinWidth + kDeskReaderInset;

/// From this width up the list keeps the width the user gave it.
const double kDeskWide = 1240;

/// Ground between the list and the reader, between the strip and a reader with
/// no list beside it, and around the reader.
const double kDeskReaderGap = 0;
const double kDeskStripGap = 4;
const double kDeskReaderInset = 8;

/// Above the search in every list, and between the Mac window buttons and the
/// strip's first face.
const double kDeskTopInset = 12;

const String kDeskListWidthPref = 'desk_list_width_v2';

/// Widths saved here are from before the list gained [kDeskListGrew].
const String kDeskListWidthOldPref = 'desk_list_width';
const double kDeskListGrew = 12;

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

/// Whether the strip, the narrowest list and the narrowest reader do not all
/// fit side by side.
bool deskNarrow(double window, {double textScale = 1}) =>
    window <
    deskRailWidth(textScale) +
        kDeskListMinWidth +
        kDeskReaderGap +
        kDeskReaderMinWidth +
        kDeskReaderInset;
