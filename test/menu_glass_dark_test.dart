import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/app_popover.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/theme.dart';

double _lum(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _ratio(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  testWidgets('dark menus are a dark glass, readable over a bright page',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() => ThemeManager.instance.setName('quiet'));
    final tint = DeskGlass.surfaceTint;
    // Darker than a mid grey, and close to opaque enough to hold its own.
    expect(tint.a, greaterThanOrEqualTo(0.7));
    expect(tint.r, lessThan(0.15));
    for (final page in [Colors.white, const Color(0xFFFFE680), Colors.black]) {
      final rest = Color.alphaBlend(tint, page);
      final hover = Color.alphaBlend(Desk.hoverFill, rest);
      for (final ink in [AppColors.fg1, AppColors.fg2]) {
        expect(_ratio(ink, rest), greaterThanOrEqualTo(4.5),
            reason: '$ink over $rest');
        expect(_ratio(ink, hover), greaterThanOrEqualTo(4.5),
            reason: '$ink over hovered $hover');
      }
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
