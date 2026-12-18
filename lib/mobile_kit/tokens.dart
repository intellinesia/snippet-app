// The phone design language: one set of parts every mobile panel builds on.
// iPhone puts translucent glass on the control layer only (tab bar, header
// buttons, composer, sheets); Android uses Material 3 Expressive tonal
// surfaces. Content sits on flat surfaces without outlines, and amber means
// only "needs you". Desktop never imports lib/mobile_kit.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

// Dev only: the Linux phone build with the Android look, for screen audits.
const _forceAndroid = bool.fromEnvironment('SNIPPET_FORCE_ANDROID');

/// True when phone parts should take their Material 3 Expressive form.
bool get kAndroidLook =>
    _forceAndroid ||
    (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

/// Fixed measurements from the approved board, in logical pixels.
class MK {
  static const double gutter = 20;
  static const double rowMin = 60;
  static const double rowAvatar = 40;
  static const double glassButton = 44;
  static const double pill = 40;
  static const double tabBar = 62;

  /// Docked tab band above the gesture inset; every cell is a 56 target.
  static const double tabBand = 56;
  static const double fab = 62;
  static const double androidFab = 56;
  static const double androidNav = 80;
  static const double cardRadius = 24;
  static const double groupRadius = 22;

  // Android spacing, named from the cross-app QA contract (2026-12-10, M1).
  static const double edge = 16;
  static const double rowPad = 16;
  static const double rail = 40;
  static const double railGap = 16;
  static const double gap = 8;
  static const double rowTwoLine = 68;
  static const double rowSimple = 56;

  /// The filter row under a large title, the same on every tab (board).
  static EdgeInsets get filterPad => kAndroidLook
      ? const EdgeInsets.fromLTRB(16, 6, 16, 0)
      : const EdgeInsets.fromLTRB(20, 10, 20, 0);

  /// Height of the full-width primary buttons.
  static double get bigButton => kAndroidLook ? 56 : 50;

  /// Filter chip face: 32 high, radius 16, 13 label (boss-confirmed).
  static const double chipH = 32;
  static const double chipRadius = 16;
  static const double chipLabel = 13;

  /// Vertical hit margin around a filter segment's 32 face: the tap target
  /// stays 44 (48 on Android).
  static double get filterHitV => kAndroidLook ? 8 : 6;

  /// Space a scroll view leaves under its last row. The docked tab band
  /// takes its own height out of the body, so only the inset and air remain.
  static double bottomClearance(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + 12;

  /// Text and icons on the light primary fill.
  static Color get onPrimary => AppColors.bg;

  static Color get hairline => AppColors.fg1.withValues(alpha: 0.07);

  /// Selected tab inside the iPhone glass bar.
  static const Color selectedTab = Color(0x6B000000);

  /// True on a light theme, where glass and sheets take a light material.
  static bool get light => AppColors.bg.computeLuminance() > 0.5;

  /// iPhone glass fill: dark smoke on dark themes, frosted white on light
  /// ones, so theme ink stays readable on it.
  static Color get glassFill =>
      light ? const Color(0xC7FBFBF8) : const Color(0x85343431);

  /// iPhone floating sheet material, theme-aware like [glassFill].
  static Color get sheetFill =>
      light ? const Color(0xEBF6F6F3) : const Color(0xB830302D);

  /// Lift under glass controls; lighter on light themes.
  static Color get glassShadow =>
      light ? const Color(0x24000000) : const Color(0x59000000);

  /// Android tonal indicator.
  static Color get tonal =>
      Color.lerp(AppColors.surface3, AppColors.fg1, 0.06)!;

  static Color get amber => AppColors.run;
}

/// Large page title: 32 semibold on iPhone, 34 on Android, tracked -2%.
TextStyle mkLargeTitle() {
  final size = kAndroidLook ? 34.0 : 32.0;
  return display(size, weight: FontWeight.w600, color: AppColors.fg1)
      .copyWith(letterSpacing: -0.02 * size);
}

/// Compact tab header title: 20 semibold, the same row as the right-side
/// controls (quiet mobile L1; was the 32 large title).
TextStyle mkCompactTitle({Color? color}) => TextStyle(
      fontFamily: kSansFamily,
      fontSize: 20,
      fontWeight: FontWeight.w600,
      height: 26 / 20,
      letterSpacing: -0.02 * 20,
      color: color ?? AppColors.fg1,
    );

/// Quiet type scale (spec L1): labels 17/500 on 24, values 15/400 on 22,
/// section heads 14/400 on 20, meta 13/400 on 18, timestamps 12/400 on 16.
/// Raw weights: the phone 400 cap in [weightFor] does not apply to the
/// scale's medium labels.
TextStyle mkGroupLabel({Color? color}) => TextStyle(
      fontFamily: kSansFamily,
      fontSize: 17,
      fontWeight: FontWeight.w500,
      height: 24 / 17,
      color: color ?? AppColors.fg1,
    );

/// Right-edge values in a group row: 15 on a 22 line, third ink.
TextStyle mkGroupValue({Color? color}) => TextStyle(
      fontFamily: kSansFamily,
      fontSize: 15,
      fontWeight: FontWeight.w400,
      height: 22 / 15,
      color: color ?? AppColors.fg3,
    );

/// Group and section heads: 14 on a 20 line, third ink.
TextStyle mkSectionHead({Color? color}) => TextStyle(
      fontFamily: kSansFamily,
      fontSize: 14,
      fontWeight: FontWeight.w400,
      height: 20 / 14,
      color: color ?? AppColors.fg3,
    );

/// Row title, 15.5 medium.
TextStyle mkRowTitle({Color? color}) =>
    sans(15.5, weight: W.label, height: 1.4, color: color ?? AppColors.fg1);

/// Row meta line: 13 on an 18 line, third ink.
TextStyle mkRowSub({Color? color}) =>
    sans(13, height: 18 / 13, color: color ?? AppColors.fg3);

/// Branches, paths and commands under a row: Geist Mono 12.
TextStyle mkMonoSub({Color? color}) =>
    mono(12, height: 1.4, color: color ?? AppColors.fg3);

/// Timestamps on the right of a row: 12 on a 16 line.
TextStyle mkTime() =>
    sans(12, height: 16 / 12, color: AppColors.fg3, tabular: true);

/// Asks and questions read as prose: the UI face at 18.5.
TextStyle mkAskProse({double size = 18.5}) => TextStyle(
      fontFamily: kSansFamily,
      fontSize: size,
      fontWeight: weightFor(FontWeight.w500),
      height: 1.38,
      letterSpacing: -0.01 * size,
      color: AppColors.fg1,
    );

/// Marks content that sits on the one rounded index sheet ([MkIndexSheet]).
class MkSheetScope extends InheritedWidget {
  const MkSheetScope({super.key, required super.child});
  @override
  bool updateShouldNotify(MkSheetScope oldWidget) => false;
}

/// The fill for grouped row tiles. On the page ground they are surface1;
/// on the index sheet (itself surface1) they step up to surface2, so the
/// tiles and the 2pt seams between them still show.
Color mkTileFill(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<MkSheetScope>() != null
        ? AppColors.surface2
        : AppColors.surface1;
