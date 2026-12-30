import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'desk_tokens.dart';
import 'macos_system.dart';
import 'mobile_kit/tokens.dart' show kAndroidLook;
import 'platform.dart';
export 'theme_models.dart';

// ---------------------------------------------------------------------------
// Theme presets — each one defines every color the app uses. Ported from the
// TUI's 13 presets (src/tui/theme.rs) plus mobile-specific surface/diff slots.
// ---------------------------------------------------------------------------

class ThemePreset {
  final String name;
  final String label;

  // Surfaces (darkest → lightest)
  final Color bg;
  final Color canvas;
  final Color floor;
  final Color surface1;
  final Color surface2;
  final Color surface3;

  // Foreground (brightest → faintest)
  final Color fg1;
  final Color fg2;
  final Color fg3;
  final Color fg4;

  // Borders
  final Color border;
  final Color border2;

  // Accent
  final Color accent;
  final Color accentHover;
  final Color accentFg;
  final Color accentBg;
  final Color accentLine;
  final Color accentRing;
  final Color accentFill;
  final Color accentFillHover;

  // Status
  final Color ok;
  final Color okBg;
  final Color run;
  final Color runBg;
  final Color danger;
  final Color dangerBg;

  // Diff
  final Color diffAddBg;
  final Color diffDelBg;
  final Color diffAddFg;
  final Color diffDelFg;
  final Color diffGutter;

  const ThemePreset({
    required this.name,
    required this.label,
    required this.bg,
    required this.canvas,
    required this.floor,
    required this.surface1,
    required this.surface2,
    required this.surface3,
    required this.fg1,
    required this.fg2,
    required this.fg3,
    required this.fg4,
    required this.border,
    required this.border2,
    required this.accent,
    required this.accentHover,
    required this.accentFg,
    required this.accentBg,
    required this.accentLine,
    required this.accentRing,
    required this.accentFill,
    required this.accentFillHover,
    required this.ok,
    required this.okBg,
    required this.run,
    required this.runBg,
    required this.danger,
    required this.dangerBg,
    required this.diffAddBg,
    required this.diffDelBg,
    required this.diffAddFg,
    required this.diffDelFg,
    required this.diffGutter,
  });

  factory ThemePreset.fromJson(
    Map<String, dynamic> json, {
    ThemePreset? fallback,
  }) {
    final fb = fallback ?? _quiet;
    final rawId = json['id'] as String?;
    final rawName = json['name'] as String?;
    final rawLabel = json['label'] as String?;
    final slug = (rawId != null && rawId.isNotEmpty)
        ? rawId
        : ((rawName != null && rawName.isNotEmpty) ? rawName : fb.name);
    final label = (rawId != null && rawId.isNotEmpty)
        ? ((rawName != null && rawName.isNotEmpty)
            ? rawName
            : (rawLabel ?? slug))
        : (rawLabel ?? rawName ?? slug);

    final rawColor = json['color'];
    final c = rawColor is Map ? rawColor.cast<String, dynamic>() : json;
    Color col(String key, Color def) => parseThemeColor(c[key]) ?? def;

    return ThemePreset(
      name: slug,
      label: label,
      bg: col('bg', fb.bg),
      canvas: col('canvas', fb.canvas),
      floor: col('floor', fb.floor),
      surface1: col('surface1', fb.surface1),
      surface2: col('surface2', fb.surface2),
      surface3: col('surface3', fb.surface3),
      fg1: col('fg1', fb.fg1),
      fg2: col('fg2', fb.fg2),
      fg3: col('fg3', fb.fg3),
      fg4: col('fg4', fb.fg4),
      border: col('border', fb.border),
      border2: col('border2', fb.border2),
      accent: col('accent', fb.accent),
      accentHover: col('accentHover', fb.accentHover),
      accentFg: col('accentFg', fb.accentFg),
      accentBg: col('accentBg', fb.accentBg),
      accentLine: col('accentLine', fb.accentLine),
      accentRing: col('accentRing', fb.accentRing),
      accentFill: col('accentFill', fb.accentFill),
      accentFillHover: col('accentFillHover', fb.accentFillHover),
      ok: col('ok', fb.ok),
      okBg: col('okBg', fb.okBg),
      run: col('run', fb.run),
      runBg: col('runBg', fb.runBg),
      danger: col('danger', fb.danger),
      dangerBg: col('dangerBg', fb.dangerBg),
      diffAddBg: col('diffAddBg', fb.diffAddBg),
      diffDelBg: col('diffDelBg', fb.diffDelBg),
      diffAddFg: col('diffAddFg', fb.diffAddFg),
      diffDelFg: col('diffDelFg', fb.diffDelFg),
      diffGutter: col('diffGutter', fb.diffGutter),
    );
  }

  Map<String, dynamic> toColorJson() => {
        'bg': formatThemeColor(bg),
        'canvas': formatThemeColor(canvas),
        'floor': formatThemeColor(floor),
        'surface1': formatThemeColor(surface1),
        'surface2': formatThemeColor(surface2),
        'surface3': formatThemeColor(surface3),
        'fg1': formatThemeColor(fg1),
        'fg2': formatThemeColor(fg2),
        'fg3': formatThemeColor(fg3),
        'fg4': formatThemeColor(fg4),
        'border': formatThemeColor(border),
        'border2': formatThemeColor(border2),
        'accent': formatThemeColor(accent),
        'accentHover': formatThemeColor(accentHover),
        'accentFg': formatThemeColor(accentFg),
        'accentBg': formatThemeColor(accentBg),
        'accentLine': formatThemeColor(accentLine),
        'accentRing': formatThemeColor(accentRing),
        'accentFill': formatThemeColor(accentFill),
        'accentFillHover': formatThemeColor(accentFillHover),
        'ok': formatThemeColor(ok),
        'okBg': formatThemeColor(okBg),
        'run': formatThemeColor(run),
        'runBg': formatThemeColor(runBg),
        'danger': formatThemeColor(danger),
        'dangerBg': formatThemeColor(dangerBg),
        'diffAddBg': formatThemeColor(diffAddBg),
        'diffDelBg': formatThemeColor(diffDelBg),
        'diffAddFg': formatThemeColor(diffAddFg),
        'diffDelFg': formatThemeColor(diffDelFg),
        'diffGutter': formatThemeColor(diffGutter),
      };

  ThemePreset withAccentOverride(AccentPreset? override) =>
      _withAccentOverride(this, override);
}

// Helper: build the palette. Surfaces follow a "surface ladder" — hierarchy
// comes from surface lift + hairlines, not drop shadows. Text follows a strict
// brightness ladder so fg1 > fg2 > fg3 > fg4 always holds.
ThemePreset _palette({
  required String name,
  required String label,
  required Color bg,
  Color? canvas,
  required Color surface1,
  required Color surface2,
  required Color surface3,
  required Color border,
  required Color border2,
  required Color accent,
  required Color accentFg,
  Color fg1 = const Color(0xFFFFFFFF),
  Color fg2 = const Color(0xFFDCDCDC),
  Color fg3 = const Color(0xFFABABAB),
  Color fg4 = const Color(0xFF7A7A7A),
  Color ok = const Color(0xFF34D399),
  Color run = const Color(0xFFF59E0B),
  Color danger = const Color(0xFFFF5C5C),
  Color? accentBg,
  Color? runBg,
  Color? diffAddFg,
  Color? diffDelFg,
  Color? diffAddBg,
  Color? diffDelBg,
}) {
  final hover = _lighten(accent, 0.06);
  return ThemePreset(
    name: name,
    label: label,
    bg: bg,
    canvas: canvas ?? bg,
    floor: bg,
    surface1: surface1,
    surface2: surface2,
    surface3: surface3,
    fg1: fg1,
    fg2: fg2,
    fg3: fg3,
    fg4: fg4,
    border: border,
    border2: border2,
    accent: accent,
    accentHover: hover,
    accentFg: accentFg,
    accentBg: accentBg ?? accent.withValues(alpha: 0.14),
    accentLine: accent.withValues(alpha: 0.38),
    accentRing: accent.withValues(alpha: 0.45),
    accentFill: accent,
    accentFillHover: hover,
    ok: ok,
    okBg: ok.withValues(alpha: 0.13),
    run: run,
    runBg: runBg ?? run.withValues(alpha: 0.13),
    danger: danger,
    dangerBg: danger.withValues(alpha: 0.13),
    diffAddBg: diffAddBg ?? ok.withValues(alpha: 0.10),
    diffDelBg: diffDelBg ?? danger.withValues(alpha: 0.10),
    diffAddFg: diffAddFg ?? const Color(0xFF6EE7B7),
    diffDelFg: diffDelFg ?? const Color(0xFFFF8A8A),
    diffGutter: border2,
  );
}

// Quiet: warm graphite and paper, one amber signal kept for "needs you".
// Surfaces separate by tone; hairlines only where structure needs them.
final _quiet = _palette(
  name: 'quiet',
  label: 'Quiet',
  bg: const Color(0xFF121211),
  surface1: const Color(0xFF191918),
  surface2: const Color(0xFF222220),
  surface3: const Color(0xFF2C2C2A),
  border: const Color(0xFF2A2A28),
  border2: const Color(0xFF3A3A37),
  accent: const Color(0xFFEDEDEA),
  accentFg: const Color(0xFF121211),
  fg1: const Color(0xFFEDEDEA),
  fg2: const Color(0xFFB5B5B0),
  // fg3/fg4 clear 4.5:1 on surface3 (4.99/4.81); warm tint kept.
  fg3: const Color(0xFF9B9B91),
  fg4: const Color(0xFF98988E),
  ok: const Color(0xFFB5B5B0),
  run: const Color(0xFFE9B44C),
  danger: const Color(0xFFF08A80),
  diffAddFg: const Color(0xFF9CC7AA),
  diffDelFg: const Color(0xFFE8A39C),
  diffAddBg: const Color(0xFF1C2620),
  diffDelBg: const Color(0xFF2A1D1C),
);

// Desktop graphite, dark and light. They keep the Quiet ids so saved choices
// and every Quiet rule still hold; phones keep the warm Quiet pair.
final _quietDeskNow = _palette(
  name: 'quiet',
  label: 'Dark',
  bg: const Color(0xFF161718),
  canvas: const Color(0xFF1F1F21),
  surface1: const Color(0xFF1F1F21),
  surface2: const Color(0xFF2A2A2C),
  surface3: const Color(0xFF37383B),
  border: const Color(0xFF2F2F31),
  border2: const Color(0xFF424345),
  accent: const Color(0xFFF1F1F3),
  accentFg: const Color(0xFF17171A),
  fg1: const Color(0xFFF2F2F3),
  fg2: const Color(0xFFC3C4C6),
  fg3: const Color(0xFFB0B1B3),
  fg4: const Color(0xFFADAEB0),
  ok: const Color(0xFFDCDCE0),
  run: const Color(0xFFFFC55C),
  danger: const Color(0xFFEDAFA3),
  diffAddFg: const Color(0xFFDCDCE0),
  diffDelFg: const Color(0xFFEDAFA3),
  diffAddBg: const Color(0xFF2B2C30),
  diffDelBg: const Color(0xFF3A2624),
);

final _quietDeskLightNow = _palette(
  name: 'quiet-light',
  label: 'Light',
  bg: const Color(0xFFEBECEC),
  canvas: const Color(0xFFFDFEFD),
  surface1: const Color(0xFFFDFEFD),
  surface2: const Color(0xFFFFFFFE),
  surface3: const Color(0xFFE2E2E4),
  border: const Color(0xFFEBEBEC),
  border2: const Color(0xFFE2E2E3),
  accent: const Color(0xFF1D1D21),
  accentFg: const Color(0xFFFFFFFF),
  fg1: const Color(0xFF181819),
  fg2: const Color(0xFF474849),
  fg3: const Color(0xFF5E5F61),
  fg4: const Color(0xFF5E5F61),
  ok: const Color(0xFF36363C),
  run: const Color(0xFF754700),
  danger: const Color(0xFFA8382A),
  diffAddFg: const Color(0xFF36363C),
  diffDelFg: const Color(0xFFA8382A),
  diffAddBg: const Color(0xFFEEEFF2),
  diffDelBg: const Color(0xFFFBE9E5),
);


/// Proposed desktop colours, drawn with --dart-define=PALETTE=cool or warm.
const _proposal = String.fromEnvironment('PALETTE');

ThemePreset get _quietDesk => switch (_proposal) {
      'cool' => _coolDark,
      'warm' => _warmDark,
      _ => _quietDeskNow,
    };
ThemePreset get _quietDeskLight => switch (_proposal) {
      'cool' => _coolLight,
      'warm' => _warmLight,
      _ => _quietDeskLightNow,
    };

// Cool graphite: four surface steps you can tell apart, three text levels,
// a dimmer disabled, and real but calm green, red and amber.
final _coolDark = _palette(
  name: 'quiet',
  label: 'Dark',
  bg: const Color(0xFF131416),
  canvas: const Color(0xFF1C1D20),
  surface1: const Color(0xFF1C1D20),
  surface2: const Color(0xFF26272B),
  surface3: const Color(0xFF323338),
  border: const Color(0xFF2C2D31),
  border2: const Color(0xFF3F4045),
  accent: const Color(0xFFF2F2F4),
  accentFg: const Color(0xFF141417),
  fg1: const Color(0xFFF2F2F4),
  fg2: const Color(0xFFC6C8CC),
  fg3: const Color(0xFF9FA2A8),
  fg4: const Color(0xFF73767C),
  ok: const Color(0xFF86CFA0),
  run: const Color(0xFFF2BA55),
  danger: const Color(0xFFF2978D),
  diffAddFg: const Color(0xFF86CFA0),
  diffDelFg: const Color(0xFFF2978D),
  diffAddBg: const Color(0xFF17281F),
  diffDelBg: const Color(0xFF2E1C1B),
);

final _coolLight = _palette(
  name: 'quiet-light',
  label: 'Light',
  bg: const Color(0xFFE8E9EC),
  canvas: const Color(0xFFFFFFFF),
  surface1: const Color(0xFFFFFFFF),
  surface2: const Color(0xFFF3F4F6),
  surface3: const Color(0xFFE3E4E8),
  border: const Color(0xFFE3E4E7),
  border2: const Color(0xFFD3D4D8),
  accent: const Color(0xFF1B1C20),
  accentFg: const Color(0xFFFFFFFF),
  fg1: const Color(0xFF17181B),
  fg2: const Color(0xFF43464B),
  fg3: const Color(0xFF63666C),
  fg4: const Color(0xFF9A9DA3),
  ok: const Color(0xFF1D6B3E),
  run: const Color(0xFF8A5600),
  danger: const Color(0xFFB0372A),
  diffAddFg: const Color(0xFF1D6B3E),
  diffDelFg: const Color(0xFFB0372A),
  diffAddBg: const Color(0xFFE5F3EA),
  diffDelBg: const Color(0xFFFBE8E5),
);

// Warm graphite: the same steps with a faint warm cast, as on the phones.
final _warmDark = _palette(
  name: 'quiet',
  label: 'Dark',
  bg: const Color(0xFF141413),
  canvas: const Color(0xFF1D1D1B),
  surface1: const Color(0xFF1D1D1B),
  surface2: const Color(0xFF272724),
  surface3: const Color(0xFF33332F),
  border: const Color(0xFF2D2D2A),
  border2: const Color(0xFF40403C),
  accent: const Color(0xFFF2F2EE),
  accentFg: const Color(0xFF151513),
  fg1: const Color(0xFFF2F2EE),
  fg2: const Color(0xFFC9C8C2),
  fg3: const Color(0xFFA3A29A),
  fg4: const Color(0xFF77766F),
  ok: const Color(0xFF8ACB9C),
  run: const Color(0xFFF0B651),
  danger: const Color(0xFFF0968A),
  diffAddFg: const Color(0xFF8ACB9C),
  diffDelFg: const Color(0xFFF0968A),
  diffAddBg: const Color(0xFF1A271E),
  diffDelBg: const Color(0xFF2E1D1A),
);

final _warmLight = _palette(
  name: 'quiet-light',
  label: 'Light',
  bg: const Color(0xFFEBEAE6),
  canvas: const Color(0xFFFFFFFE),
  surface1: const Color(0xFFFFFFFE),
  surface2: const Color(0xFFF5F4F1),
  surface3: const Color(0xFFE6E5E0),
  border: const Color(0xFFE5E4DF),
  border2: const Color(0xFFD5D4CE),
  accent: const Color(0xFF1C1C19),
  accentFg: const Color(0xFFFFFFFF),
  fg1: const Color(0xFF191917),
  fg2: const Color(0xFF46453F),
  fg3: const Color(0xFF66655E),
  fg4: const Color(0xFF9D9C95),
  ok: const Color(0xFF246A3E),
  run: const Color(0xFF8A5600),
  danger: const Color(0xFFAE3A2B),
  diffAddFg: const Color(0xFF246A3E),
  diffDelFg: const Color(0xFFAE3A2B),
  diffAddBg: const Color(0xFFE7F2E9),
  diffDelBg: const Color(0xFFF9E9E5),
);

/// The two desktop palettes, for their previews in Settings.
ThemePreset get deskDarkPreset => _quietDesk;
ThemePreset get deskLightPreset => _quietDeskLight;

final _quietLight = _palette(
  name: 'quiet-light',
  label: 'Quiet Light',
  bg: const Color(0xFFFAFAF8),
  surface1: const Color(0xFFFFFFFF),
  surface2: const Color(0xFFF0F0EC),
  surface3: const Color(0xFFE6E6E1),
  border: const Color(0xFFE4E4DF),
  border2: const Color(0xFFD2D2CC),
  accent: const Color(0xFF1C1C1A),
  accentFg: const Color(0xFFFFFFFF),
  fg1: const Color(0xFF1C1C1A),
  fg2: const Color(0xFF55554F),
  // Darkened so fg3/fg4 clear 4.5:1 on surface3 and the desktop menu plate.
  fg3: const Color(0xFF64645C),
  fg4: const Color(0xFF66665E),
  ok: const Color(0xFF55554F),
  run: const Color(0xFF8A5A00),
  danger: const Color(0xFFB3261E),
  diffAddFg: const Color(0xFF2E6A45),
  diffDelFg: const Color(0xFF9A3B33),
  diffAddBg: const Color(0xFFE8F1EA),
  diffDelBg: const Color(0xFFF7E7E5),
);

// Ink: near-black monochrome with a rationed indigo accent (Linear).
final _ink = _palette(
  name: 'ink',
  label: 'Ink',
  bg: const Color(0xFF08090A),
  surface1: const Color(0xFF101112),
  surface2: const Color(0xFF1A1C1F),
  surface3: const Color(0xFF23262B),
  border: const Color(0xFF2B2F36),
  border2: const Color(0xFF3B404A),
  accent: const Color(0xFF808BE8),
  accentFg: const Color(0xFF08090E),
  fg1: const Color(0xFFE6EAF0),
  fg2: const Color(0xFFB6BECB),
  fg3: const Color(0xFF929AA8),
  fg4: const Color(0xFF878F9D),
  ok: const Color(0xFF7FC89B),
  run: const Color(0xFFE9B44C),
  danger: const Color(0xFFF08E8A),
  accentBg: const Color(0xFF222534),
  runBg: const Color(0xFF2E281A),
);

// Mist: neutral light scale, white cards, Vercel blue.
final _mist = _palette(
  name: 'mist',
  label: 'Mist',
  bg: const Color(0xFFFAFAFA),
  surface1: const Color(0xFFFFFFFF),
  surface2: const Color(0xFFF0F0F2),
  surface3: const Color(0xFFE6E6E9),
  border: const Color(0xFFDCDCE0),
  border2: const Color(0xFFC9C9CF),
  accent: const Color(0xFF0062D1),
  accentFg: const Color(0xFFFFFFFF),
  fg1: const Color(0xFF171717),
  fg2: const Color(0xFF4A4A4F),
  fg3: const Color(0xFF595960),
  fg4: const Color(0xFF65656C),
  ok: const Color(0xFF1E6E42),
  run: const Color(0xFF7A4F00),
  danger: const Color(0xFFB52B27),
  accentBg: const Color(0xFFE8F1FB),
  runBg: const Color(0xFFF0ECE3),
  diffAddFg: const Color(0xFF1E6E42),
  diffDelFg: const Color(0xFFB52B27),
);

// Slate Navy: navy-tinted dark surfaces with a crisp cyan accent (Stripe).
final _navy = _palette(
  name: 'navy',
  label: 'Slate Navy',
  bg: const Color(0xFF0D1526),
  surface1: const Color(0xFF131E33),
  surface2: const Color(0xFF1A2842),
  surface3: const Color(0xFF233352),
  border: const Color(0xFF2D3F61),
  border2: const Color(0xFF384F79),
  accent: const Color(0xFF5AC4E8),
  accentFg: const Color(0xFF081424),
  fg1: const Color(0xFFEDF2FA),
  fg2: const Color(0xFFB8C6DE),
  fg3: const Color(0xFF9AAACA),
  fg4: const Color(0xFF8C9DBE),
  ok: const Color(0xFF80CCA2),
  run: const Color(0xFFE9B44C),
  danger: const Color(0xFFF29492),
  accentBg: const Color(0xFF1E374E),
  runBg: const Color(0xFF313336),
);

// Paper: warm writing-paper ground with deep cyan ink (iA Writer).
final _paper = _palette(
  name: 'paper',
  label: 'Paper',
  bg: const Color(0xFFF5F4EF),
  surface1: const Color(0xFFFCFBF8),
  surface2: const Color(0xFFECEAE2),
  surface3: const Color(0xFFE2DFD5),
  border: const Color(0xFFD5D1C5),
  border2: const Color(0xFFC6C1B0),
  accent: const Color(0xFF126778),
  accentFg: const Color(0xFFFCFBF8),
  fg1: const Color(0xFF1F1E1B),
  fg2: const Color(0xFF47453F),
  fg3: const Color(0xFF57544D),
  fg4: const Color(0xFF64615A),
  ok: const Color(0xFF2A6842),
  run: const Color(0xFF7A4F00),
  danger: const Color(0xFFA33329),
  accentBg: const Color(0xFFE7EEEC),
  runBg: const Color(0xFFEEE8DD),
  diffAddFg: const Color(0xFF2A6842),
  diffDelFg: const Color(0xFFA33329),
);

// Graphite: warm-neutral dark, deliberately low chroma (Notion).
final _graphite = _palette(
  name: 'graphite',
  label: 'Graphite',
  bg: const Color(0xFF191919),
  surface1: const Color(0xFF212120),
  surface2: const Color(0xFF2A2A28),
  surface3: const Color(0xFF333330),
  border: const Color(0xFF3C3C38),
  border2: const Color(0xFF4E4E49),
  accent: const Color(0xFF7FA8D9),
  accentFg: const Color(0xFF11151B),
  fg1: const Color(0xFFEFEFEA),
  fg2: const Color(0xFFC0C0B9),
  fg3: const Color(0xFFA6A69F),
  fg4: const Color(0xFF9D9D96),
  ok: const Color(0xFF88C89E),
  run: const Color(0xFFE9B44C),
  danger: const Color(0xFFF0968E),
  accentBg: const Color(0xFF2F353C),
  runBg: const Color(0xFF3D3626),
);

// OLED: pure black ground, achromatic near-white accent (Raycast).
final _oled = _palette(
  name: 'oled',
  label: 'OLED',
  bg: const Color(0xFF000000),
  surface1: const Color(0xFF111214),
  surface2: const Color(0xFF1B1C1E),
  surface3: const Color(0xFF26282B),
  border: const Color(0xFF2F3033),
  border2: const Color(0xFF404146),
  accent: const Color(0xFFE6E8EC),
  accentFg: const Color(0xFF000000),
  fg1: const Color(0xFFF5F6F8),
  fg2: const Color(0xFFBDBFC5),
  fg3: const Color(0xFF9C9FA8),
  fg4: const Color(0xFF8D9099),
  ok: const Color(0xFF80CE9E),
  run: const Color(0xFFE9B44C),
  danger: const Color(0xFFF4908A),
  accentBg: const Color(0xFF2D2E30),
  runBg: const Color(0xFF2F291C),
);

/// Eight presets: the Quiet pair, then six flat design palettes. System is a
/// mode, not a palette.
final List<ThemePreset> allPresets = [
  _quiet,
  _quietLight,
  _ink,
  _mist,
  _navy,
  _paper,
  _graphite,
  _oled,
];

/// Each palette's counterpart across the brightness axis.
const Map<String, String> themePairs = {
  'quiet': 'quiet-light',
  'quiet-light': 'quiet',
  'ink': 'mist',
  'mist': 'ink',
  'navy': 'mist',
  'paper': 'graphite',
  'graphite': 'paper',
  'oled': 'mist',
};

/// Palettes that no longer ship; a saved one falls back to Quiet.
const _retiredThemes = {'white', 'hc-dark', 'hc-light'};

// Interim: Ink/Mist default pending the user's decision.
const String systemDark = 'quiet';
const String systemLight = 'quiet-light';

ThemePreset _systemPreset(bool light) => allPresets.firstWhere(
      (p) => p.name == (light ? systemLight : systemDark),
      orElse: () => _quiet,
    );

class AccentPreset {
  final String name;
  final String label;
  final Color accent;
  final Color accentFg;
  const AccentPreset({
    required this.name,
    required this.label,
    required this.accent,
    required this.accentFg,
  });
}

/// Accent recolours are gone: colour is status only. Kept empty so saved
/// accent names resolve to the default.
const List<AccentPreset> allAccents = [];

ThemePreset _withAccentOverride(ThemePreset base, AccentPreset? override) {
  if (override == null) return base;
  final a = override.accent;
  final hover = _lighten(a, 0.06);
  return ThemePreset(
    name: base.name,
    label: base.label,
    bg: base.bg,
    canvas: base.canvas,
    floor: base.floor,
    surface1: base.surface1,
    surface2: base.surface2,
    surface3: base.surface3,
    fg1: base.fg1,
    fg2: base.fg2,
    fg3: base.fg3,
    fg4: base.fg4,
    border: base.border,
    border2: base.border2,
    accent: a,
    accentHover: hover,
    accentFg: override.accentFg,
    accentBg: a.withValues(alpha: 0.14),
    accentLine: a.withValues(alpha: 0.38),
    accentRing: a.withValues(alpha: 0.45),
    accentFill: a,
    accentFillHover: hover,
    ok: base.ok,
    okBg: base.okBg,
    run: base.run,
    runBg: base.runBg,
    danger: base.danger,
    dangerBg: base.dangerBg,
    diffAddBg: base.diffAddBg,
    diffDelBg: base.diffDelBg,
    diffAddFg: base.diffAddFg,
    diffDelFg: base.diffDelFg,
    diffGutter: base.diffGutter,
  );
}

class FontPreset {
  final String family;
  final String label;
  final String description;
  const FontPreset({
    required this.family,
    required this.label,
    required this.description,
  });
}

// Snippet ships its own two faces and no others: Snippet Text for the
// interface and Snippet Code for code. Both are built from Geist and Geist
// Mono under the SIL Open Font License (assets/fonts/Snippet*-LICENSE.txt).
const List<FontPreset> allFonts = [
  FontPreset(
    family: 'SnippetText',
    label: 'Snippet Text',
    description: 'Snippet\'s own text face, built from Geist',
  ),
];

const List<FontPreset> allMonoFonts = [
  FontPreset(
    family: 'SnippetCode',
    label: 'Snippet Code',
    description: 'Snippet\'s own code face, built from Geist Mono',
  ),
];

/// Settings shows a font picker only when there is more than one font to pick.
bool get kFontChoice => allFonts.length > 1 || allMonoFonts.length > 1;

// ---------------------------------------------------------------------------
// Color helpers
// ---------------------------------------------------------------------------

Color _lighten(Color c, double amount) {
  final hsl = HSLColor.fromColor(c);
  return hsl
      .withLightness((hsl.lightness + amount).clamp(0.0, 1.0))
      .toColor()
      .withValues(alpha: c.a);
}

// ---------------------------------------------------------------------------
// ThemeManager — singleton, syncs active theme with daemon and caches offline
// ---------------------------------------------------------------------------

class ThemeManager extends ChangeNotifier {
  static const _legacyIndexKey = 'theme_index';
  static const _prefsKey = 'theme_name';
  static const _systemPrefsKey = 'theme_system';
  static const activeJsonPrefsKey = 'theme_active_json';
  static const defaultTheme = 'quiet';
  static const defaultFont = 'SnippetText';

  /// Phone and desktop both read in Snippet Text.
  static String get platformFont => kMobile ? defaultFont : deskFont;
  static const deskFont = 'SnippetText';

  /// Set once a desktop has moved to the two graphite themes.
  static const _graphiteKey = 'desk_graphite_v1';

  /// Set once a phone has moved off the old Geist default, so a later
  /// choice of Geist in settings is kept.
  static const _phoneInterKey = 'phone_font_inter_v1';
  static const defaultMonoFont = 'SnippetCode';
  static const _accentPrefsKey = 'accent_name';
  static const _fontPrefsKey = 'ui_font_family';
  static const _monoFontPrefsKey = 'mono_font_family';

  static final ThemeManager instance = ThemeManager._();
  ThemeManager._();

  ResolvedTheme _resolved = ResolvedTheme.fromPreset(_quiet);
  bool _system = true;

  /// True until the user picks a palette: dark or light follows the device.
  /// Phones only: desktop never follows the device.
  bool get followsSystem => kMobile && _system;
  ResolvedTheme? _signedFor;
  String _signature = '';

  /// Changes only when the resolved tokens do, so list refreshes and
  /// reconnects do not force a full-tree rebuild.
  String get tokenSignature {
    if (!identical(_signedFor, _resolved)) {
      _signedFor = _resolved;
      _signature = jsonEncode(_resolved.toJson());
    }
    return _signature;
  }

  String? _activeId;

  static int _indexOr(Iterable<String> names, String name) {
    final i = names.toList().indexOf(name);
    return i < 0 ? 0 : i;
  }

  ResolvedTheme get resolved => _resolved;
  String get activeId => _activeId ?? _resolved.id;

  int get themeIndex {
    final id = _resolved.id == 'custom'
        ? (_resolved.base ?? defaultTheme)
        : _resolved.id;
    return _indexOr(allPresets.map((p) => p.name), id);
  }

  int get accentIndex {
    final a = _resolved.accentName;
    if (a == null || a.isEmpty) return -1;
    return allAccents.indexWhere((x) => x.name == a);
  }

  int get fontIndex =>
      _indexOr(allFonts.map((f) => f.family), _resolved.type.uiFont);
  int get monoFontIndex =>
      _indexOr(allMonoFonts.map((f) => f.family), _resolved.type.codeFont);

  /// Combined cache key so markdown style caches invalidate on any theme change.
  int get index => Object.hash(
        _resolved.id,
        _resolved.accentName,
        _resolved.type.uiFont,
        _resolved.type.codeFont,
        _resolved.type.scale,
        Object.hash(
          _resolved.type.weights.body,
          _resolved.type.weights.label,
          _resolved.type.weights.title,
          _resolved.type.weights.strong,
        ),
        _resolved.shape.radiusScale,
        _resolved.space.density,
        _resolved.motion.speed,
        _resolved.colorPreset.bg.toARGB32(),
        _resolved.colorPreset.accent.toARGB32(),
        _resolved.chat.sentRaw,
        _resolved.chat.sentTextRaw,
        _resolved.chat.fontSize.current,
        Object.hashAll([
          for (final e in _resolved.syntax.entries)
            Object.hash(e.key, e.value.toARGB32()),
        ]),
      );

  ThemePreset get baseTheme {
    if (_resolved.id == 'custom' && _resolved.base != null) {
      final match =
          allPresets.where((p) => p.name == _resolved.base).firstOrNull;
      if (match != null) return match;
    }
    return _resolved.colorPreset;
  }

  AccentPreset? get customAccent {
    final a = _resolved.accentName;
    if (a == null || a.isEmpty) return null;
    return allAccents.where((x) => x.name == a).firstOrNull;
  }

  ThemePreset get current => _resolved.effectivePreset;

  /// AppKit surfaces attached to the window follow the app palette. In System
  /// mode there is deliberately no override, so they follow the Mac itself.
  void syncMacWindowAppearance() {
    if (!kMacOS) return;
    final light = _resolved.effectivePreset.bg.computeLuminance() > 0.18;
    MacOSSystem.syncWindowAppearance(
        followsSystem ? 'system' : (light ? 'light' : 'dark'));
  }

  FontPreset get currentFont =>
      allFonts.where((f) => f.family == _resolved.type.uiFont).firstOrNull ??
      allFonts[_indexOr(allFonts.map((f) => f.family), platformFont)];

  FontPreset get currentMonoFont =>
      allMonoFonts
          .where((f) => f.family == _resolved.type.codeFont)
          .firstOrNull ??
      allMonoFonts[
          _indexOr(allMonoFonts.map((f) => f.family), defaultMonoFont)];

  @visibleForTesting
  void resetForTest() {
    _resolved = ResolvedTheme.fromPreset(_quiet);
    _activeId = null;
    notifyListeners();
  }

  Future<void> init() async {
    final p = await SharedPreferences.getInstance();
    var name = p.getString(_prefsKey);
    final legacy = p.getInt(_legacyIndexKey);
    if (name == null && legacy != null) {
      // Saved before Pure Black was prepended; index into the old order.
      // Old palette indexes no longer mean anything; follow the system.
      name = null;
      await p.remove(_legacyIndexKey);
    }
    if (name == 'white') name = defaultTheme;
    // Quiet v4 shipped as the default, but a saved choice always won, so
    // existing installs never saw it. Move them over once.
    if (p.getBool('quiet_v4_migrated') != true) {
      await p.setBool('quiet_v4_migrated', true);
      if (name != null) {
        name = null;
        await p.remove(_prefsKey);
        await p.remove(activeJsonPrefsKey);
      }
    }

    _system = p.getBool(_systemPrefsKey) ?? true;
    if (_system) name = null;
    if (!kMobile) {
      await _initDesktop(p, name);
      return;
    }
    // First run follows the system; a saved choice always wins.
    final isLight =
        PlatformDispatcher.instance.platformBrightness == Brightness.light;
    final fallbackPreset = allPresets[_indexOr(allPresets.map((t) => t.name),
        name ?? (isLight ? systemLight : systemDark))];
    final savedAccent = p.getString(_accentPrefsKey);
    final accentName = savedAccent != null &&
            savedAccent.isNotEmpty &&
            allAccents.any((a) => a.name == savedAccent)
        ? savedAccent
        : null;
    final savedFont = p.getString(_fontPrefsKey);
    final uiFont =
        savedFont != null && allFonts.any((f) => f.family == savedFont)
            ? savedFont
            : platformFont;
    final savedMono = p.getString(_monoFontPrefsKey);
    final codeFont =
        savedMono != null && allMonoFonts.any((f) => f.family == savedMono)
            ? savedMono
            : defaultMonoFont;

    final cachedJson = _system ? null : p.getString(activeJsonPrefsKey);
    if (cachedJson != null && cachedJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedJson);
        if (decoded is Map<String, dynamic>) {
          final cached =
              ResolvedTheme.fromJson(decoded, fallbackPreset: _quiet);
          if (!_retiredThemes.contains(cached.id)) {
            var restored = cached;
            if (kMobile && p.getBool(_phoneInterKey) != true) {
              // The cached theme carries the old phone default; move it to
              // Inter once.
              if (restored.type.uiFont == 'Geist' && savedFont == null) {
                restored = restored.copyWith(
                    type: restored.type.copyWith(uiFont: platformFont));
                await p.setString(
                    activeJsonPrefsKey, jsonEncode(restored.toJson()));
              }
              await p.setBool(_phoneInterKey, true);
            }
            _resolved = restored;
            _activeId = restored.id;
            syncMacWindowAppearance();
            notifyListeners();
            return;
          }
        }
      } catch (_) {}
    }

    _resolved = ResolvedTheme.fromPreset(
      fallbackPreset,
      accentName: accentName,
      uiFont: uiFont,
      codeFont: codeFont,
    );
    _activeId = _resolved.id;
    syncMacWindowAppearance();
    notifyListeners();
  }

  /// Desktop offers Light and Dark only. Whatever was saved before maps to
  /// one of them once; the device is read only when nothing was chosen.
  Future<void> _initDesktop(SharedPreferences p, String? name) async {
    final migrated = p.getBool(_graphiteKey) == true;
    ResolvedTheme? cached;
    final json = !migrated && _system ? null : p.getString(activeJsonPrefsKey);
    final fontsJson = p.getString(activeJsonPrefsKey);
    ResolvedTheme? saved;
    try {
      if (fontsJson != null && fontsJson.isNotEmpty) {
        saved = ResolvedTheme.fromJson(
            jsonDecode(fontsJson) as Map<String, dynamic>,
            fallbackPreset: _quiet);
      }
    } catch (_) {}
    if (json != null) cached = saved;

    final bool light;
    if (cached != null && !_retiredThemes.contains(cached.id)) {
      light = cached.effectivePreset.bg.computeLuminance() > 0.18;
    } else if (allPresets.any((t) => t.name == name)) {
      light =
          allPresets.firstWhere((t) => t.name == name).bg.computeLuminance() >
              0.18;
    } else {
      light = WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.light;
    }

    var uiFont =
        saved?.type.uiFont ?? p.getString(_fontPrefsKey) ?? platformFont;
    if (!migrated && uiFont == defaultFont) uiFont = platformFont;
    if (!allFonts.any((f) => f.family == uiFont)) uiFont = platformFont;
    final mono = saved?.type.codeFont ?? p.getString(_monoFontPrefsKey);
    final preset = _systemPreset(light);
    final next = ResolvedTheme.fromPreset(
      preset,
      accentName: null,
      uiFont: uiFont,
      codeFont:
          allMonoFonts.any((f) => f.family == mono) ? mono! : defaultMonoFont,
    );
    // Later launches keep a cached theme whole (scale, weights, radii).
    _system = false;
    _resolved =
        migrated && saved != null && saved.id == preset.name ? saved : next;
    _activeId = _resolved.id;
    syncMacWindowAppearance();
    notifyListeners();
    await p.setBool(_graphiteKey, true);
    await p.setBool(_systemPrefsKey, false);
    await p.setString(_prefsKey, preset.name);
    await p.setString(activeJsonPrefsKey, jsonEncode(_resolved.toJson()));
    await p.remove(_accentPrefsKey);
    await p.remove('desk_black');
  }

  // Local only until the daemon theme store ships; the cache is what init restores.
  Future<void> _commit(ResolvedTheme next) async {
    final safe = _retiredThemes.contains(next.id)
        ? ResolvedTheme.fromPreset(_quiet)
        : next;
    final before = _resolved;
    _resolved = safe;
    _activeId = safe.id;
    syncMacWindowAppearance();
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(activeJsonPrefsKey, jsonEncode(safe.toJson()));
    } catch (_) {
      if (kMobile) return;
      _resolved = before;
      _activeId = before.id;
      syncMacWindowAppearance();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> applyTheme(String id) => setName(id);

  /// Phones only: Quiet dark or light by the system brightness.
  Future<void> useSystem() async {
    if (!kMobile) return;
    _system = true;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_systemPrefsKey, true);
    } catch (_) {}
    final light =
        PlatformDispatcher.instance.platformBrightness == Brightness.light;
    final preset = _systemPreset(light);
    await _commit(ResolvedTheme.fromPreset(
      preset,
      accentName: null,
      uiFont: _resolved.type.uiFont,
      codeFont: _resolved.type.codeFont,
    ));
  }

  /// The device switched dark or light; only matters while following it.
  Future<void> syncSystem() async {
    if (!followsSystem) return;
    final light =
        PlatformDispatcher.instance.platformBrightness == Brightness.light;
    final want = _systemPreset(light);
    if (_resolved.id == want.name) return;
    await useSystem();
  }

  Future<void> setIndex(int i) async {
    if (i < 0 || i >= allPresets.length) return;
    final preset = allPresets[i];
    final wasSystem = _system;
    _system = false;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_systemPrefsKey, false);
    } catch (_) {}
    if (!wasSystem && _resolved.id == preset.name) return;
    await _commit(ResolvedTheme.fromPreset(
      preset,
      accentName: _resolved.accentName,
      uiFont: _resolved.type.uiFont,
      codeFont: _resolved.type.codeFont,
    ));
  }

  Future<void> setName(String name) async {
    final target = name == 'white' ? defaultTheme : name;
    final i = allPresets.indexWhere((p) => p.name == target);
    if (i >= 0) await setIndex(i);
  }

  Future<void> setAccentName(String? name) async {
    final nextName = (name == null || name.isEmpty)
        ? null
        : (allAccents.any((a) => a.name == name) ? name : null);
    if (nextName == _resolved.accentName) return;
    await _commit(_resolved.copyWith(accentName: nextName));
  }

  Future<void> setFontFamily(String family) async {
    if (!allFonts.any((f) => f.family == family)) return;
    if (family == _resolved.type.uiFont) return;
    await _commit(_resolved.copyWith(
      type: _resolved.type.copyWith(uiFont: family),
    ));
  }

  Future<void> setMonoFontFamily(String family) async {
    if (!allMonoFonts.any((f) => f.family == family)) return;
    if (family == _resolved.type.codeFont) return;
    await _commit(_resolved.copyWith(
      type: _resolved.type.copyWith(codeFont: family),
    ));
  }
}

/// Convenience accessor — same as `ThemeManager.instance.current`.
ThemePreset get currentTheme {
  final t = ThemeManager.instance.current;
  if (kMobile) return t;
  return switch (t.name) {
    'quiet' => _quietDesk,
    'quiet-light' => _quietDeskLight,
    _ => t,
  };
}

/// Marks every descendant element dirty so theme token updates reach subtrees
/// that read static getters without depending on [Theme.of].
void rebuildThemeElements(BuildContext context) {
  void rebuild(Element e) {
    e.markNeedsBuild();
    e.visitChildren(rebuild);
  }

  (context as Element).visitChildren(rebuild);
}

// ---------------------------------------------------------------------------
// AppColors — dynamic getters that read from the active theme preset. Every
// `AppColors.xxx` call site works unchanged; the value shifts when the user
// picks a different theme.
// ---------------------------------------------------------------------------

class AppColors {
  // Surfaces
  static Color get bg => currentTheme.bg;
  static Color get canvas => currentTheme.canvas.withValues(
      alpha: ThemeManager.instance.resolved.translucency.canvasAlpha.current);

  /// Full-page background.
  static Color get pageBg => bg;
  static Color get pageCanvas => canvas;
  static Color get floor => currentTheme.floor;
  static Color get surface1 => currentTheme.surface1;
  static Color get surface2 => currentTheme.surface2;
  static Color get surface3 => currentTheme.surface3;

  static Color get base => currentTheme.bg;
  static Color get raised => currentTheme.surface1;
  static Color get overlay => currentTheme.surface2;
  static Color get hover => currentTheme.surface3;
  static Color get line => currentTheme.border;

  /// Between rows of a tonal card: the page showing through, not an outline.
  static Color get cardGap => kMobile ? currentTheme.border : panelBg;

  /// Desktop dialogs sit on the page with no dimming; their own shadow
  /// lifts them. Phones keep a scrim under sheets.
  static const Color _noScrim = Color(0x00000000);

  static Color get lineStrong => currentTheme.border2;

  /// Pane rows, pane dividers and the panel edge: keep these barely
  /// above the pane fill, fainter than card outlines.
  /// One device pixel on desktop: seams and card edges stay soft on Retina.
  static double get hairline {
    if (kMobile) return 1;
    final views = PlatformDispatcher.instance.views;
    final dpr = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
    return 1 / math.max(1.0, dpr);
  }

  static Color get paneLine => currentTheme.border;

  /// The seam between the chat and its side panel: clearly visible, unlike
  /// the in-pane hairlines.
  static Color get paneSeam =>
      quietDesk ? currentTheme.border2 : currentTheme.border;

  static bool get _light => currentTheme.bg.computeLuminance() > 0.18;

  /// Desktop light themes dim the page by about 20 percent; the sheet's own
  /// shadow lifts it instead of a heavy grey wash.
  static const Color _deskLightScrim = Color(0x33000000);

  // Spec: dark rgba(0,0,0,0.58); light rgba(20,20,18,0.36) so paper stays warm.
  static Color get scrim => !kMobile
      ? _noScrim
      : ThemeManager.instance.resolved.translucency.scrim == 0.6 && _light
          ? (kMobile ? const Color(0x5C141412) : _deskLightScrim)
          : const Color(0xFF000000).withValues(
              alpha: ThemeManager.instance.resolved.translucency.scrim == 0.6
                  ? 0.58
                  : ThemeManager.instance.resolved.translucency.scrim);
  // Lighter than the full scrim, for floating glass sheets.
  static Color get glassScrim => const Color(0xFF000000).withValues(
      alpha: ThemeManager.instance.resolved.translucency.glassScrim);

  /// Lift for a desktop sheet or dialog over the scrim; with the light 20
  /// percent scrim the shadow, not the wash, separates the sheet.
  static List<BoxShadow> get sheetShadow => [
        BoxShadow(
          color: const Color(0xFF000000).withValues(alpha: _light ? 0.18 : 0.4),
          blurRadius: 32,
          offset: const Offset(0, 12),
        ),
      ];

  /// Behind every centred desktop dialog, Settings included.
  static Color get modalScrim => !kMobile
      ? _noScrim
      : _light && ThemeManager.instance.resolved.translucency.modalScrim == 0.38
          ? _deskLightScrim
          : const Color(0xFF000000).withValues(
              alpha: ThemeManager.instance.resolved.translucency.modalScrim);

  static bool get _quietDeskOn =>
      !kMobile &&
      (currentTheme.name == 'quiet' || currentTheme.name == 'quiet-light');

  /// Desktop graphite pair: neutral plus amber, no accent hue anywhere.
  static bool get quietDesk => _quietDeskOn;

  /// Desktop window chrome: sidebar column, tab strip and status bar. In
  /// graphite it is the ground itself, with no dividers.
  static Color get windowBg => kMobile || _quietDeskOn
      ? currentTheme.bg
      : Color.lerp(currentTheme.bg, currentTheme.surface1, 0.45)!;

  /// Selected row plate: s3 is reserved for selection (and focus), so it
  /// always sits a clear step above the s2 hover plate.
  static Color get sidebarPlate => currentTheme.surface3;

  /// Sidebar keyboard-focus plate.
  static Color get sidebarFocus => currentTheme.surface3;

  /// Pointer hover plate: s2 on desktop, one step under the s3 selection.
  static Color get hoverPlate => kMobile
      ? Color.lerp(currentTheme.surface1, currentTheme.surface2, 0.5)!
      : currentTheme.surface2;

  /// Desktop window chrome.
  static Color get windowChrome => windowBg;

  /// The inset desktop panel fill.
  static Color get panelFill => panelBg;

  /// The inset desktop panel; phones keep the page background.
  static Color get panelBg => kMobile ? currentTheme.bg : currentTheme.surface1;
  static Color get panelOutline => currentTheme.border;
  static Color get sidebarPanel => currentTheme.surface1;
  static Color get paneBg =>
      kMobile ? currentTheme.bg : const Color(0x00000000);
  static Color get tint1 => kMobile
      ? currentTheme.surface1
      : currentTheme.fg1.withValues(alpha: 0.05);
  static Color get tint2 => kMobile
      ? currentTheme.surface2
      : currentTheme.fg1.withValues(alpha: 0.08);
  static Color get tint3 => kMobile
      ? currentTheme.surface3
      : currentTheme.fg1.withValues(alpha: 0.11);
  static Color get glassSurface => currentTheme.surface2;
  static Color get glassBorder => currentTheme.border;

  // Foreground
  static Color get fg1 => currentTheme.fg1;
  static Color get fg2 => currentTheme.fg2;
  static Color get fg3 => currentTheme.fg3;

  /// The palette's fourth step, for disabled controls only. Quiet text stops
  /// at fg3: fg4 sat within 1.1:1 of it and added no hierarchy.
  static Color get fgDisabled => currentTheme.fg4;

  // Borders
  static Color get border => currentTheme.border;
  static Color get border2 => currentTheme.border2;

  // Accent
  static Color get accent => currentTheme.accent;
  static Color get accentHover => currentTheme.accentHover;
  static Color get accentFg => currentTheme.accentFg;
  static Color get accentBg => currentTheme.accentBg;
  static Color get accentLine => currentTheme.accentLine;
  static Color get accentRing => currentTheme.accentRing;
  static Color get accentFill => currentTheme.accentFill;
  static Color get accentFillHover => currentTheme.accentFillHover;

  // Status
  static Color get ok => currentTheme.ok;
  static Color get okBg => currentTheme.okBg;
  static Color get run => currentTheme.run;

  // Desktop keeps amber for what needs you, so other states name their own.
  /// Under way, or waiting on something other than you.
  static Color get busy => kMobile ? run : fg2;
  static Color get busyBg => kMobile ? runBg : surface3;

  /// Something failed.
  static Color get fault => kMobile ? run : danger;
  static Color get lineGone => kMobile ? run : currentTheme.diffDelFg;

  /// Opaque amber tint for needs-you surfaces (attention bar, needs-you
  /// banner): 342F24 on dark, E8E4D9 on light (spec 3 rule G).
  static Color get attentionTint => quietDesk
      ? Desk.needsCard
      : currentTheme.bg.computeLuminance() > 0.18
          ? const Color(0xFFE8E4D9)
          : const Color(0xFF342F24);
  static Color get runBg => currentTheme.runBg;
  static Color get danger => currentTheme.danger;
  static Color get dangerBg => currentTheme.dangerBg;

  // Diff
  static Color get diffAddBg => currentTheme.diffAddBg;
  static Color get diffDelBg => currentTheme.diffDelBg;
  static Color get diffAddFg => currentTheme.diffAddFg;
  static Color get diffDelFg => currentTheme.diffDelFg;
  static Color get diffGutter => currentTheme.diffGutter;
}

Color get readingBg => AppColors.canvas;

/// Desktop raised surfaces (composer, code blocks, cards): s2 with r16 and a
/// border2 hairline, so they lift clearly off the bg/s1 page. s3 stays
/// reserved for hover and selection. Chat bubbles keep their own ruling.
abstract final class Raised {
  static Color get fill => AppColors.surface2;
  static Color get line => AppColors.border2;
  static double get radius => R.of(16);

  static Border border({bool hairline = true}) => Border.all(
      color: hairline ? line : Colors.transparent, width: AppColors.hairline);

  static BoxDecoration decoration({bool hairline = true, double? radius}) =>
      BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius ?? Raised.radius),
        border: border(hairline: hairline),
      );
}

// ---------------------------------------------------------------------------
// Radius — small and precise. Large radii read consumer/toy; a developer tool
// wants edges that feel engineered.
// ---------------------------------------------------------------------------

/// Desktop pane rows and their tab pills, shared by the
/// window tabs, the pane rows and the right panel.
abstract final class PaneRow {
  static bool get _quietLight => !kMobile && currentTheme.name == 'quiet-light';

  /// Active pane-pill plate, a step above the window tab.
  static Color get plate =>
      _quietLight ? currentTheme.surface3 : currentTheme.surface2;

  /// Active window-tab plate.
  static Color get tabPlate => _quietLight
      ? Color.lerp(currentTheme.surface2, currentTheme.surface3, 0.7)!
      : currentTheme.surface2;

  /// Active labels sit well below white.
  static Color get labelOn => _quietLight
      ? Color.lerp(AppColors.fg1, AppColors.fg2, 0.72)!
      : Color.lerp(AppColors.fg1, AppColors.fg2, kMobile ? 0.6 : 0.25)!;

  static const double height = 44;
  static const double pill = 28;
  static const double radius = 7;
  static double get label => kMobile ? 12.5 : 13;
  static const double icon = 14;
  static Color get labelOff => _quietLight
      ? AppColors.fg3
      : Color.lerp(AppColors.fg2, AppColors.fg3, 0.45)!;
}

class R {
  static ThemeShapeTokens get _shape => ThemeManager.instance.resolved.shape;
  static double get _scale => math.max(0.0, _shape.radiusScale);

  // Desktop follows the tighter ladder; phone radii read as toys at pointer
  // scale. A theme can still go smaller, never rounder.
  static double _cap(double v, double desk) => kMobile ? v : math.min(v, desk);

  static double get xs => _cap(_shape.radii.xs, 4) * _scale;
  static double get sm => _cap(_shape.radii.sm, 6) * _scale;
  static double get chip => _cap(_shape.radii.chip, 6) * _scale;
  static double get md => _cap(_shape.radii.md, 7) * _scale;
  static double get card => _cap(_shape.radii.card, 10) * _scale;
  static double get lg => _cap(_shape.radii.lg, 12) * _scale;
  static double get sheetTop => _shape.radii.sheetTop * _scale;
  // Desktop buttons and chips are rounded rectangles; dots and meters under
  // 14 px tall still come out round.
  static double get pill => _cap(_shape.radii.pill, 7 * _scale);

  /// An off-scale radius that still follows the theme's radius scale.
  static double of(double v) => v * _scale;
}

/// Outline of an agent avatar of [size], circle or squircle per the theme.
ShapeBorder avatarBorder(double size, {BorderSide side = BorderSide.none}) =>
    ThemeManager.instance.resolved.shape.avatar == 'squircle'
        ? RoundedSuperellipseBorder(
            side: side,
            borderRadius: BorderRadius.all(Radius.circular(size * 0.36)))
        : CircleBorder(side: side);

ShapeDecoration avatarDecoration(double size,
        {required Color color, BorderSide side = BorderSide.none}) =>
    ShapeDecoration(color: color, shape: avatarBorder(size, side: side));

/// Bottom sheet timing per platform: Material 3 emphasized curves on
/// Android, a critically damped spring shape on iOS, the dialog timing on
/// desktop.
class SheetMotion {
  static bool get _android => kMobile && kAndroidLook;

  static Duration get enter => !kMobile
      ? const Duration(milliseconds: 200)
      : _android
          ? const Duration(milliseconds: 400)
          : const Duration(milliseconds: 500);
  static Duration get exit => !kMobile
      ? const Duration(milliseconds: 200)
      : _android
          ? const Duration(milliseconds: 200)
          : const Duration(milliseconds: 320);

  static const Curve _iosSpring = Cubic(0.32, 0.72, 0, 1);
  static Curve get curve => !kMobile
      ? Curves.easeOut
      : _android
          ? Easing.emphasizedDecelerate
          : _iosSpring;
  // Reverse runs from 1 to 0, so the exit curve is flipped into that frame.
  static Curve get reverseCurve => !kMobile
      ? Curves.easeOut
      : _android
          ? Easing.emphasizedAccelerate.flipped
          : _iosSpring.flipped;

  /// Moves inside an open sheet: detent changes, settling after a drag.
  static const Duration settle = Duration(milliseconds: 300);
}

/// True inside a sheet or dialog that already dims the screen, so a sheet
/// opened from it adds no second scrim.
bool alreadyDimmed(BuildContext context) =>
    (ModalRoute.of(context)?.barrierColor?.a ?? 0) > 0;

AnimationStyle get sheetMotion => AnimationStyle(
      duration: SheetMotion.enter,
      reverseDuration: SheetMotion.exit,
      curve: SheetMotion.curve,
      reverseCurve: SheetMotion.reverseCurve,
    );

/// The only spacing values the app uses.
class S {
  // Phones always use the stock scale at density 1: a saved or imported theme
  // must not shrink the 16pt gutter below the spec.
  static ThemeSpaceScale get _scale =>
      kMobile ? ThemeSpaceScale.defaults : _space.scale;
  static ThemeSpaceTokens get _space => ThemeManager.instance.resolved.space;
  static double get _density => kMobile ? 1.0 : math.max(0.0, _space.density);

  static double get s2 => _scale.s2 * _density;
  static double get s4 => _scale.s4 * _density;
  static double get s6 => _scale.s6 * _density;
  static double get s8 => _scale.s8 * _density;
  static double get s12 => _scale.s12 * _density;
  static double get s16 => _scale.s16 * _density;
  static double get s20 => _scale.s20 * _density;
  static double get s24 => _scale.s24 * _density;
  static double get s32 => _scale.s32 * _density;
  static double get s40 => _scale.s40 * _density;

  /// An off-scale spacing value that still follows the theme's density.
  static double of(double v) => v * _density;
}

/// Overlays lift with a surface step plus this shadow; nothing else casts one.
/// Desktop floats with no shadow at all: menus, popovers, the palette and
/// hover cards are set apart by their fill and a faint edge.
List<BoxShadow> get overlayShadow => !kMobile ? const [] : [
      BoxShadow(
          color: Colors.black.withValues(
              alpha: currentTheme.bg.computeLuminance() > 0.18 ? 0.18 : 0.45),
          blurRadius: 24,
          offset: const Offset(0, 8)),
    ];

// ---------------------------------------------------------------------------
// Motion — the ONE place durations and curves are decided.
//
// Transitions used to pick their own number at each call site (11 distinct
// durations under 400ms), so the same gesture read differently on different
// screens. The stock Flutter curves are also too weak to read as intentional;
// these are the stronger custom variants.
// ---------------------------------------------------------------------------

class Motion {
  static ThemeMotionTokens get _motion => ThemeManager.instance.resolved.motion;
  static double get _speed => _motion.speed.clamp(0.1, 10.0);

  static Duration _scaled(int ms) => ms <= 0
      ? Duration.zero
      : Duration(milliseconds: (ms / _speed).round().clamp(1, 60000));

  /// Pointer-down acknowledgement — the fastest thing in the app.
  static Duration get press => _scaled(_motion.durations.press);

  /// Hover, colour and icon swaps.
  static Duration get quick => _scaled(_motion.durations.quick);

  /// A small surface appearing or changing: pills, chips, inline rows.
  static Duration get fast => _scaled(_motion.durations.fast);

  /// Panels, drawers, switches.
  static Duration get base => _scaled(_motion.durations.base);

  /// Sheets, menus and dialogs arriving.
  static Duration get open => _scaled(_motion.durations.open);

  /// Anything leaving — always shorter than it took to arrive.
  static Duration get close => _scaled(_motion.durations.close);

  /// Route push and pop.
  static Duration get page => _scaled(_motion.durations.page);

  /// A deliberate, infrequent change. Never for a repeated interaction.
  static Duration get slow => _scaled(_motion.durations.slow);

  /// One direction of the looping "working" breath on a live status glyph.
  static Duration get pulse => _scaled(_motion.durations.pulse);

  /// Fast start, long soft settle — the iOS sheet curve.
  static Cubic get enter {
    final c = _motion.curves.enter;
    return Cubic(c[0], c[1], c[2], c[3]);
  }

  static Cubic get exit {
    final c = _motion.curves.exit;
    return Cubic(c[0], c[1], c[2], c[3]);
  }

  static const move = Curves.easeInOut;

  /// For reverseCurve and switchOutCurve: a reverse runs t from 1 to 0, so
  /// the exit shape is flipped to leave fast and settle soft.
  static Curve get reverse => exit.flipped;
}

/// True when the platform asks for motion to be reduced.
///
/// Reduced motion means FEWER and gentler animations, not zero: opacity and
/// colour still help a person follow what changed, while position, scale and
/// looping motion are dropped. Every animated state change keeps a static cue
/// (colour, icon, label) regardless — motion is never the only channel.
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

// ---------------------------------------------------------------------------
// Mobile metrics.
//
// The design language is one system at two densities, not two designs. Phones
// scale UP for touch (a 44pt minimum target) and down in density; they do NOT
// change the palette, the weight ramp, or the zero-border rule.
//
// These lived as inline `kMobile ? a : b` ternaries scattered across a 5k-line
// screen, which is how the two densities drifted apart. One table instead.
// ---------------------------------------------------------------------------

class M {
  // Pinned on phones like S.*: a saved theme must not shrink gutters or targets.
  static ThemeSpaceMetrics get _metrics => kMobile
      ? ThemeSpaceMetrics.defaults
      : ThemeManager.instance.resolved.space.metrics;
  static double get _typeScale => ThemeManager.instance.resolved.type.scale;

  /// Phone content follows the desktop pane/composer inset: 16px. Touch targets
  /// grow on mobile; the visual gutter does not become a second design system.
  static double get gutter => _metrics.gutter.current;

  /// Touch geometry. These are hit areas, not typography scales.
  static double get navRow => _metrics.navRow.current;
  static double get minTarget => _metrics.minTarget.current;
  static double get appBarHeight => _metrics.appBarHeight.current;

  /// Editorial hierarchy: page titles create a clear entry point, while section
  /// titles and row labels step down without collapsing into the same visual size.
  static double get pageTitle => 24.0 * _typeScale;
  static double get sectionTitle => 18.0 * _typeScale;

  /// Reading text is intentionally larger than compact metadata. The 15px row
  /// title keeps navigation scannable without competing with conversation prose.
  static double get rowTitle => 15.0 * _typeScale;
  static double get body => 17.0 * _typeScale;
  static double get meta => 12.0 * _typeScale;
  static double get monoMeta => 10.0 * _typeScale;

  /// Phone row geometry: a 52px visual rhythm with a >=44px target, rather than
  /// turning every row into a card.
  static double get rowHeight => _metrics.rowHeight.current;
  static double get rowPadH => _metrics.rowPadH.current;

  /// Legacy shell-strip metrics remain for narrow desktop only; phone navigation
  /// no longer renders that strip.
  static double get tabStripHeight => _metrics.tabStripHeight.current;
  static double get tabIconSize => _metrics.tabIconSize.current;
  static double get tabActionSize => _metrics.tabActionSize.current;
}

/// Inset between a pane's edge and the composer card.
///
/// Measured: the reference's card sits at x274 inside a pane starting at x258 —
/// 16px a side. The composer was previously full-bleed when embedded, which is
/// why it stuck to the sides of the shell.
const double kComposerGutter = 16;

// ---------------------------------------------------------------------------
// Typography — Snippet Text for UI and body, Snippet Code for code and data.
//
// Desktop: 400 for prose, 500 for titles, row titles and controls; nothing
// heavier than 500. Phone: 400 for everything; size carries the hierarchy.
// ---------------------------------------------------------------------------

FontWeight _fontWeightFor(int value) {
  // Phone never goes heavier than 400, desktop never heavier than 500.
  final idx = ((value / 100).round() - 1).clamp(0, kMobile ? 3 : 4);
  return FontWeight.values[idx];
}

/// Role weights — prefer these over raw `FontWeight.wNNN` so the ramp stays
/// consistent across the app.
class W {
  static ThemeTypeWeights get _weights =>
      ThemeManager.instance.resolved.type.weights;

  static FontWeight get body => _fontWeightFor(_weights.body);
  static FontWeight get label => _fontWeightFor(_weights.label);
  static FontWeight get title => _fontWeightFor(_weights.title);
  static FontWeight get strong => _fontWeightFor(_weights.strong);
}

FontWeight weightFor(FontWeight w) {
  // The user's ruling: nothing on the phone renders heavier than 400.
  final cap = kMobile ? FontWeight.w400.value : FontWeight.w500.value;
  return w.value > cap ? _fontWeightFor(cap) : w;
}

/// Text keeps the face's own spacing; only titles from 20px tighten, to -2%
/// at 28px.
double _tracking(double size) {
  return size < 20 ? 0 : size * -0.02 * ((size - 18) / 10).clamp(0.0, 1.0);
}

/// The smallest interface text on desktop.
const kDeskSmallest = 12.0;

/// One step denser on desktop and web: every size there is drawn this much
/// smaller, never under [kDeskSmallest]. Phones keep their sizes.
const kDeskDensity = 0.94;

double _atLeast(double size) => kMobile
    ? size
    : math.max(kDeskSmallest, size <= kDeskSmallest ? size : size * kDeskDensity);

/// Keeps the line as tall as [size] made it, so rows do not grow.
double _sameLine(double size, double height) =>
    math.max(height * size / _atLeast(size), math.min(height, 1.15));

TextStyle sans(double size,
        {FontWeight? weight,
        double? height,
        double? spacing,
        Color? color,
        bool tabular = false}) =>
    TextStyle(
      fontFamily: kSansFamily,
      fontSize: _atLeast(size),
      fontWeight: weightFor(weight ?? W.body),
      height: _sameLine(size, height ?? 1.33),
      letterSpacing: spacing ?? _tracking(_atLeast(size)),
      color: color ?? AppColors.fg2,
      // Proportional digits have different widths, so a ticking timer or a
      // counter shimmers and reflows as it updates. Inter ships `tnum`,
      // so this is a real substitution.
      fontFeatures:
          tabular || !kMobile ? const [FontFeature.tabularFigures()] : null,
    );

TextStyle display(double size,
        {FontWeight? weight, Color? color, double? height}) =>
    TextStyle(
      fontFamily: kSansFamily,
      fontSize: _atLeast(size),
      fontWeight: weightFor(weight ?? W.title),
      height: height ?? 1.15,
      letterSpacing: _tracking(size),
      color: color ?? AppColors.fg1,
      fontFeatures: kMobile ? null : const [FontFeature.tabularFigures()],
    );

/// Numbers, ids, commands and other data: the chosen monospace face.
TextStyle mono(double size,
        {FontWeight? weight,
        double? height,
        double? spacing,
        Color? color,
        bool tabular = true}) =>
    TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: const ['SnippetCode', 'monospace'],
      fontSize: _atLeast(size),
      fontWeight: weightFor(weight ?? W.body),
      height: _sameLine(size, height ?? 1.45),
      letterSpacing: spacing,
      color: color ?? AppColors.fg1,
      fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
    );

/// Real code: the user's chosen monospace face.
TextStyle codeMono(double size,
        {FontWeight? weight,
        double? height,
        double? spacing,
        Color? color,
        bool tabular = true}) =>
    // A monospace face is fixed-width already, so `tabular` defaults on and is
    // accepted only so call sites can share one signature with `sans()`.
    TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: const ['SnippetCode', 'monospace'],
      fontSize: _atLeast(size),
      fontWeight: weightFor(weight ?? W.body),
      height: _sameLine(size, height ?? 1.45),
      letterSpacing: spacing,
      color: color ?? AppColors.fg1,
      fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
    );

/// The ONE uppercase label style: small, 500, with POSITIVE tracking.
///
/// Small capitals need a little positive letter-spacing or the letters crowd
/// together. `_tracking()` is built for sentence-case UI text and runs tight
/// from 13px up, so uppercase labels pass their own `spacing:`.
/// Five call sites had drifted into three different treatments (no spacing,
/// `0.4`, `0.5`) with three different inks; this is the single replacement.
TextStyle caps(double size,
        {Color? color, double? spacing, FontWeight? weight}) =>
    sans(size,
        weight: weight ?? W.label,
        color: color,
        spacing: spacing ?? size * 0.06);

String get kSansFamily => ThemeManager.instance.currentFont.family;
const kSerifFamily = 'Literata';

/// The agent's own writing on a phone: a screen serif at a reading size, so a
/// long answer reads like a page rather than a wall of UI text.
TextStyle serif(double size,
        {FontWeight? weight,
        double? height,
        Color? color,
        FontStyle? fontStyle}) =>
    TextStyle(
      fontFamily: kSerifFamily,
      fontSize: size,
      fontWeight: weightFor(weight ?? W.body),
      fontStyle: fontStyle,
      height: height ?? 1.6,
      color: color ?? AppColors.fg1,
    );
const kMonoFamily = 'SnippetCode';

String get monoFamily => ThemeManager.instance.currentMonoFont.family;

/// Type roles. Screens use these, not raw sizes.
class TS {
  static ThemeTypeTokens get _type => ThemeManager.instance.resolved.type;
  static ThemeTypeStyle _style(String key) =>
      _type.styles[key] ?? ThemeTypeTokens.defaultStyles[key]!;

  static TextStyle _sansStyle(
    String key,
    Color defaultColor, {
    Color? color,
    bool tabular = false,
  }) {
    final s = _style(key);
    final scale = _type.scale;
    return TextStyle(
      fontFamily: kSansFamily,
      fontSize: _atLeast(s.size.current * scale),
      fontWeight: _fontWeightFor(s.weight),
      height: _sameLine(s.size.current * scale, s.height.current),
      letterSpacing: s.tracking.current * scale,
      color: color ?? defaultColor,
      fontFeatures:
          tabular || !kMobile ? const [FontFeature.tabularFigures()] : null,
    );
  }

  static TextStyle _codeStyle(String key, Color defaultColor, {Color? color}) {
    final s = _style(key);
    final scale = _type.scale;
    final tracking = s.tracking.current * scale;
    return TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: const ['SnippetCode', 'monospace'],
      fontSize: _atLeast(s.size.current * scale),
      fontWeight: _fontWeightFor(s.weight),
      height: _sameLine(s.size.current * scale, s.height.current),
      letterSpacing: tracking == 0.0 ? null : tracking,
      color: color ?? defaultColor,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static TextStyle pageTitle([Color? c]) =>
      _sansStyle('pageTitle', AppColors.fg1, color: c);
  static TextStyle sectionTitle([Color? c]) =>
      _sansStyle('sectionTitle', AppColors.fg1, color: c);
  static TextStyle rowTitle([Color? c]) =>
      _sansStyle('rowTitle', AppColors.fg1, color: c);
  static TextStyle body([Color? c]) =>
      _sansStyle('body', AppColors.fg2, color: c);
  static TextStyle ui([Color? c]) => _sansStyle('ui', AppColors.fg2, color: c);
  static TextStyle label([Color? c]) =>
      _sansStyle('label', AppColors.fg2, color: c);
  static TextStyle meta([Color? c]) =>
      _sansStyle('meta', AppColors.fg3, color: c, tabular: true);
  static TextStyle caption([Color? c]) =>
      _sansStyle('caption', AppColors.fg3, color: c);
  static TextStyle overline([Color? c]) =>
      _sansStyle('overline', AppColors.fg3, color: c);

  /// The agent's prose: the body sans a step up, with reading line height.
  static TextStyle reading([Color? c]) =>
      _sansStyle('reading', AppColors.fg1, color: c);
  static TextStyle code([Color? c]) =>
      _codeStyle('code', AppColors.fg2, color: c);
  static TextStyle codeSmall([Color? c]) =>
      _codeStyle('codeSmall', AppColors.fg3, color: c);
}

// ---------------------------------------------------------------------------
// Material ThemeData — derived from the active palette.
// ---------------------------------------------------------------------------

ThemeData buildAppTheme() {
  final c = currentTheme;
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: kSansFamily,
    brightness:
        c.bg.computeLuminance() > 0.18 ? Brightness.light : Brightness.dark,
    colorScheme: ColorScheme(
      brightness:
          c.bg.computeLuminance() > 0.18 ? Brightness.light : Brightness.dark,
      surface: c.bg,
      primary: c.accentFill,
      secondary: c.accentFill,
      error: c.danger,
      onSurface: c.fg1,
      onPrimary: c.accentFg,
      onSecondary: c.accentFg,
      onError: Colors.white,
    ),
  );
  return base.copyWith(
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: SnappyPageTransitionsBuilder(),
      TargetPlatform.iOS: SnappyPageTransitionsBuilder(),
      TargetPlatform.macOS: SnappyPageTransitionsBuilder(),
      TargetPlatform.windows: SnappyPageTransitionsBuilder(),
      TargetPlatform.linux: SnappyPageTransitionsBuilder(),
    }),
    dividerColor: c.border,
    textSelectionTheme: TextSelectionThemeData(
      selectionColor: c.accent.withValues(alpha: 0.35),
      cursorColor: c.accent,
      selectionHandleColor: c.accent,
    ),
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    // Phones: no square flash under a finger; the row itself is the feedback.
    highlightColor:
        kMobile ? Colors.transparent : c.surface3.withValues(alpha: 0.7),
    hoverColor:
        kMobile ? Colors.transparent : c.surface3.withValues(alpha: 0.5),
    popupMenuTheme: PopupMenuThemeData(
      color: c.surface2,
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.4),
      surfaceTintColor: Colors.transparent,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.lg),
          side: BorderSide(color: c.border)),
    ),
    // One UI family everywhere. A second near-identical sans-serif: at UI
    // sizes the two are almost indistinguishable, so every Material widget
    // (menus, tooltips, dialogs, text fields) rendered in a different family
    // than the app's own text around it — which reads as a mistake rather than
    // a pairing. One UI family.
    textTheme: _weightedTextTheme(base.textTheme
        .apply(fontFamily: kSansFamily, bodyColor: c.fg1, displayColor: c.fg1)),
    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 12),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.accentFill,
      foregroundColor: c.accentFg,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.lg)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: c.accent),
    ),
  );
}

/// Material widgets inherit their weights from here, so this is the single
/// place that decides what reads as "heavy". Body copy stays at 400 and only
/// titles/labels step up to 500 — no 600+ anywhere in the inherited theme.
TextTheme _weightedTextTheme(TextTheme t) {
  TextStyle? w(TextStyle? s, FontWeight weight) =>
      s?.copyWith(fontWeight: weightFor(weight));
  return t.copyWith(
    displayLarge: w(t.displayLarge, W.label),
    displayMedium: w(t.displayMedium, W.label),
    displaySmall: w(t.displaySmall, W.label),
    headlineLarge: w(t.headlineLarge, W.label),
    headlineMedium: w(t.headlineMedium, W.label),
    headlineSmall: w(t.headlineSmall, W.label),
    titleLarge: w(t.titleLarge, W.label),
    titleMedium: w(t.titleMedium, W.label),
    titleSmall: w(t.titleSmall, W.label),
    bodyLarge: w(t.bodyLarge, W.body),
    bodyMedium: w(t.bodyMedium, W.body),
    bodySmall: w(t.bodySmall, W.body),
    labelLarge: w(t.labelLarge, W.label),
    labelMedium: w(t.labelMedium, W.label),
    labelSmall: w(t.labelSmall, W.label),
  );
}

/// Route transition: a short slide with a fade, settling on [Motion.enter].
/// The outgoing page drifts a little the other way so the two read as one move.
class SnappyPageTransitionsBuilder extends PageTransitionsBuilder {
  const SnappyPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Motion.page;

  @override
  Duration get reverseTransitionDuration => Motion.close;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion(context)) {
      return FadeTransition(opacity: animation, child: child);
    }
    final incoming = CurvedAnimation(
        parent: animation, curve: Motion.enter, reverseCurve: Motion.reverse);
    final outgoing = CurvedAnimation(
        parent: secondaryAnimation,
        curve: Motion.enter,
        reverseCurve: Motion.reverse);
    return SlideTransition(
      position: Tween(begin: Offset.zero, end: const Offset(-0.06, 0))
          .animate(outgoing),
      child: SlideTransition(
        position: Tween(begin: const Offset(0.08, 0), end: Offset.zero)
            .animate(incoming),
        child: FadeTransition(opacity: incoming, child: child),
      ),
    );
  }
}

/// The status bar height, read from the view too: a sheet route can strip the
/// top padding from the context a full-height sheet sees.
double statusBarInset(BuildContext context) {
  final view = View.of(context);
  final fromView = view.padding.top / view.devicePixelRatio;
  final fromContext = MediaQuery.maybePaddingOf(context)?.top ?? 0;
  return fromContext > fromView ? fromContext : fromView;
}
