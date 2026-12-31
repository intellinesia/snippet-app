import 'package:flutter/material.dart';

import 'platform.dart' show kMacOS;
import 'glass_setting.dart';
import 'theme.dart';

/// Desktop graphite shell tokens, on top of the palette in [AppColors].
/// Widgets take colours from here or from the palette, never a literal.
abstract final class Desk {
  static bool get light => currentTheme.bg.computeLuminance() > 0.18;
  static Color _c(int dark, int lit) =>
      Color(light ? lit : (_deep ? _deeper(dark) : dark));

  /// The dark theme is the darker cool set: its greys sit close to the
  /// background and part by small steps of depth rather than grey fills.
  static const bool _deep = true;

  /// A mid grey pulled down close to the background, with a slight cool cast.
  /// Text and other bright colours are left as they are.
  static int _deeper(int argb) {
    final r = (argb >> 16) & 0xFF, g = (argb >> 8) & 0xFF, b = argb & 0xFF;
    final hi = [r, g, b].reduce((x, y) => x > y ? x : y);
    final lo = [r, g, b].reduce((x, y) => x < y ? x : y);
    if (hi > 0x60 || hi - lo > 14) return argb;
    int v(int c) => (0x0E + (c - 0x16) * 0.45).round().clamp(0x09, 0x40);
    const cast = [-1, 0, 3];
    int ch(int c, int k) => (v(c) + cast[k]).clamp(0, 255);
    return (argb & 0xFF000000) | (ch(r, 0) << 16) | (ch(g, 1) << 8) | ch(b, 2);
  }

  static Color get listText => _c(0xFFF2F2F3, 0xFF1C1D1E);

  /// The edge between a page and the panel beside it: the same line as the
  /// reader's own edge against the list, so both sides read alike.
  static Color get panelEdge => readerRing;

  /// The Mac window shows the blurred desktop behind the app.
  static bool get glass => kMacOS;

  /// How strongly each surface's own colour lies over the Mac's blurred
  /// desktop: lower lets more desktop colour through. One value per surface
  /// and theme; [glassStrength] scales all of them at once.
  ///
  /// The picks keep the ground's labels and the cards' body text at 4.5 to 1
  /// or better even over a plain white (dark theme) or black (light theme)
  /// desktop, before the blur softens it.
  static double get groundTint => _tint(light ? 0.74 : (_deep ? 0.84 : 0.78));
  /// The cards lie over the ground, so their own tint is what tops the
  /// ground up to [cardCover]: how much of the desktop they hide in all.
  static double get cardTint => 1 - (1 - cardCover) / (1 - groundTint);
  static double get cardCover => _tint(light ? 0.94 : (_deep ? 0.95 : 0.92));

  /// Try strengths without rebuilding: start the app from Terminal with
  /// SNIPPET_GLASS=lighter, SNIPPET_GLASS=darker, or a number such as
  /// SNIPPET_GLASS=0.9 that scales every tint.
  static final double glassStrength = () {
    final v = glassSetting.trim().toLowerCase();
    // One step either side of the default, picked on a Mac.
    if (v == 'lighter') return 0.92;
    if (v == 'darker') return 1.06;
    return double.tryParse(v) ?? 1.0;
  }();

  static double _tint(double a) => (a * glassStrength).clamp(0.2, 0.97);

  /// See-through fills for anything on the Mac's glass (a light wash in
  /// dark, a dark one in light), so a button or field takes on the glass's
  /// colour instead of sitting on it as a patch. Off the glass, [solid].
  static Color wash(double dark, double lightAlpha, Color solid) => glass
      ? (light
          ? Color.fromRGBO(0, 0, 0, lightAlpha)
          : Color.fromRGBO(255, 255, 255, _deep ? dark * 0.55 : dark))
      : solid;

  /// The composer's slight edge: a see-through hairline, light in dark and
  /// dark in light, so it shows on any glass without reading as an outline.
  static Color get composerEdge => light
      ? const Color.fromRGBO(0, 0, 0, 0.10)
      : const Color.fromRGBO(255, 255, 255, 0.09);

  /// A raised control at rest, and under the pointer or pressed.
  static Color get raisedFill => wash(0.09, 0.06, AppColors.surface2);
  static Color get raisedHover => wash(0.14, 0.10, AppColors.surface3);

  /// The window's ground: on a Mac a tint over the blurred desktop, so the
  /// sidebar and the space around the cards read as glass.
  static Color get ground => glass
      ? AppColors.windowChrome.withValues(alpha: groundTint)
      : AppColors.windowChrome;

  /// The chat's card and the side panel's: glass on a Mac, solid elsewhere.
  static Color get paneFill => glass
      ? AppColors.surface1.withValues(alpha: cardTint)
      : AppColors.surface1;

  /// Rail, search and filter text.
  // On the glass a touch stronger, so it reads over a bright desktop too.
  static Color get railText =>
      glass ? _c(0xFFC6C7C9, 0xFF37383A) : _c(0xFFB8B9BB, 0xFF555658);

  /// Title of a row that is working or needs the user.
  static Color get listTitleStrong => _c(0xFFF2F2F3, 0xFF171718);

  /// Any other row's title.
  static Color get listTitle => _c(0xFFDCDDDF, 0xFF2C2D2F);

  /// The agent strip on the window's left.
  static Color get stripFill => _c(0xFF0D0E0F, 0xFFDFE0E2);

  /// The rail's glass: a touch of light at its top, and a faint light for
  /// its edge in place of a line.
  static Color get stripGlassTop => _c(0xDB17181A, 0xDBE9EAEC);
  static Color get stripGlassEdge => _c(0x12FFFFFF, 0x0F000000);
  static Color get stripEdge => _c(0xFF2E2F31, 0xFFCBCCCF);

  /// Line between the groups and the agents.
  static Color get stripLine => _c(0xFF2E2F31, 0xFFC9CACD);
  static Color get stripName => _c(0xFFA3A4A7, 0xFF56575A);
  static Color get stripNameWorking => _c(0xFFF2F2F3, 0xFF171718);
  static Color get stripSelected => _c(0xFF37383B, 0xFFFFFFFF);
  static Color get stripHover => _c(0xFF1F2022, 0xFFD3D4D7);
  static Color get stripTool => _c(0xFFB8B9BB, 0xFF505153);
  static Color get tipFill => _c(0xFF37383B, 0xFFFFFFFF);
  static Color get tipSecond => _c(0xFFD3D4D6, 0xFF505153);
  static Color get tipEdge => _c(0xFF4A4B4F, 0xFFD0D0D2);

  /// List second line and section label.
  static Color get secondText =>
      glass ? _c(0xFFBCBDC0, 0xFF3D3E40) : _c(0xFFABACAF, 0xFF5E5F61);

  /// Selected face or filter fill.
  static Color get selectedFill => _c(0xFF37383B, 0xFFD6D7D9);

  /// Text on any selected fill.
  static Color get onSelected => _c(0xFFFEFEFE, 0xFF171718);
  static Color get hoverFill => wash(0.07, 0.05, _c(0xFF232325, 0xFFE2E2E4));
  static Color get focusRing => _c(0xFF9A9BA0, 0xFF707076);

  /// A button's corners, from its height: one setting for every desktop
  /// button, so a small one and a large one look related. A bit round, never
  /// a pill: 11 at 28, 13 at 32, 14 at 34.
  static double buttonRadius(double height) =>
      (height * 0.40).roundToDouble();

  /// A tab or filter pill's corners: fully round, so the pills that pick a
  /// view read apart from the buttons that do something.
  static double pillRadius(double height) => height / 2;

  /// Keyboard focus: a soft fill, as hover's but a step stronger, so it shows
  /// over a button's own fill too. Nothing outlines a focused thing.
  static Color get focusFill =>
      AppColors.fg1.withValues(alpha: light ? 0.075 : 0.10);
  static Color get canvasGrid => _c(0xFF1C1D1E, 0xFFE3E4E4);
  static Color get mapFrame => _c(0xFF4A4B4F, 0xFFB9BABD);
  static Color get badgeIcon => _c(0xFFE1E2E4, 0xFF1D1D21);
  static Color get searchFill => wash(0.07, 0.05, _c(0xFF222324, 0xFFDFE0E1));
  static Color get sectionLine => _c(0xFF313234, 0xFFD7D8DA);

  /// Selected row and hover button fill.
  static Color get rowSelected => _c(0xFF434448, 0xFFFFFFFF);

  /// Selected row top highlight.
  static Color get rowSelectedEdge => _c(0xFF54565A, 0xFFFFFFFF);
  static Color get rowSelectedSecond => _c(0xFFD3D4D6, 0xFF505153);

  /// Working text and icon, and links.
  static Color get working => _c(0xFFE4E4E8, 0xFF1D1D21);
  static Color get uploadTrack => _c(0xFF434448, 0xFFD0D0D2);
  static Color get uploadFill => _c(0xFFF2F2F3, 0xFF1D1D21);
  /// Lines added read green and lines taken out red, everywhere: the
  /// theme's own diff colours, which clear 4.5:1 on every surface.
  static Color get linesAdded => AppColors.diffAddFg;
  static Color get linesRemoved => AppColors.diffDelFg;
  static Color get readerRing => _c(0xFF2E2F30, 0xFFD0D0D2);

  /// Reader header text beside the title.
  static Color get readerHeaderText => _c(0xFFB0B1B3, 0xFF626264);

  /// Times and placeholders.
  static Color get time =>
      glass ? _c(0xFFB9BABC, 0xFF404143) : _c(0xFFADAEB0, 0xFF636365);
  static Color get readerIcon => _c(0xFFC3C4C6, 0xFF474849);
  static Color get messageBody => _c(0xFFE3E4E5, 0xFF242526);
  static Color get yourFill => _c(0xFF2F3032, 0xFFF3F3F4);

  /// Your message's bubble in a chat. One value, so the tint is easy to change.
  static Color get yourBubble => _deep && !light
      ? const Color(0xFF1E2A3F)
      : _c(0xFF2C3950, 0xFFE1E9F7);

  /// An agent's message bubble in a chat.
  static Color get agentBubble => _c(0xFF2A2B2E, 0xFFF1F2F4);

  /// An ask that waits on you, a step or a question, sits on this fill.
  static Color get askFill => wash(0.07, 0.05, _c(0xFF2B2C30, 0xFFECEDF0));

  /// Work, notes and finished cards sit quieter than an ask.
  static Color get quietFill => wash(0.04, 0.03, _c(0xFF232326, 0xFFF6F6F7));

  /// An answer you can tap, set apart from the fill it sits on.
  static Color get choiceFill => wash(0.10, 0.06, _c(0xFF3A3B40, 0xFFE9EAEE));
  static Color get yourEdge => _c(0xFF3C3D3F, 0xFFE9E9EA);
  static Color get factsLine => _c(0xFF353638, 0xFFE6E7E7);

  /// A message card under the pointer, or open.
  static Color get cardFill => wash(0.06, 0.04, _c(0xFF2A2A2C, 0xFFF3F3F4));
  static Color get linkUnderline => _c(0xFF717377, 0xFFB8BABE);

  /// Primary button top highlight.
  static Color get primaryEdge => _c(0xFFFFFFFF, 0xFF44444B);

  /// Secondary button fill.
  static Color get fieldFill => wash(0.06, 0.04, _c(0xFF1F1F21, 0xFFF3F3F4));
  static Color get secondaryFill =>
      wash(0.11, 0.07, _c(0xFF37383B, 0xFFE9E9EB));

  /// Selected tab in a side panel or the reader.
  static Color get tabSelected => _c(0xFF37383B, 0xFFE2E2E4);

  static Color get switchOutline => _c(0xFF77797D, 0xFF85878B);

  /// The edge of a grey button. Buttons are flat everywhere now: the fill
  /// alone sets them apart, so this draws nothing. Kept so a call site reads
  /// as "a grey button's edge" and can take one back in a single place.
  static BorderSide get buttonEdge => BorderSide.none;
  static BoxDecoration? buttonOutline(double radius, [bool on = true]) => null;

  /// Amber means something needs the user. Use it nowhere else.
  static Color get amber => _c(0xFFFFC55C, 0xFFFFC55C);
  static Color get amberInk => _c(0xFF2A1B00, 0xFF2A1B00);
  static Color get needsCard => _c(0xFF3A2B14, 0xFFFFF0CF);
  static Color get needsEdge => _c(0xFF574322, 0xFFFFF9EA);

  static Color get needsLabel => _c(0xFFFFD283, 0xFF754700);
  static Color get denyFill => _c(0xFF5E4A28, 0xFFF0DBAC);
  static Color get denyText => _c(0xFFFEFEFE, 0xFF171718);

  static List<BoxShadow> get rowSelectedShadow => [
        BoxShadow(
          color: light ? const Color(0x2E000000) : const Color(0xFF2E2F30),
          offset: const Offset(0, 1),
          blurRadius: light ? 3 : 2,
        ),
      ];

  static List<BoxShadow> get readerShadow => [
        BoxShadow(
          color: light ? const Color(0x21000000) : const Color(0x73000000),
          offset: const Offset(0, 10),
          blurRadius: 28,
        ),
      ];

  /// Behind and under search.
  static const paletteScrim = Color(0x55000000);
  static const paletteShadow = [
    BoxShadow(color: Color(0x33000000), offset: Offset(0, 16), blurRadius: 42),
  ];

  static const toastShadow = [
    BoxShadow(color: Color(0x33000000), offset: Offset(0, 10), blurRadius: 24),
  ];

  static List<BoxShadow> get composerShadow => const [
        BoxShadow(
            color: Color(0x0F000000), offset: Offset(0, 1), blurRadius: 2),
        BoxShadow(
            color: Color(0x14000000), offset: Offset(0, 8), blurRadius: 22),
      ];
}


/// Fades a fill by [t] of its own opacity. A see-through wash stays
/// see-through: setting its alpha outright would turn a 7% wash solid.
extension DeskAlpha on Color {
  Color fade(double t) => withValues(alpha: a * t);
}
