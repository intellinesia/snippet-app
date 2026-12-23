import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/theme.dart';

/// Phones read in Inter with Inter's own spacing; desktop keeps its rules.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final plat in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('a phone that cached the old Geist default moves to Inter once '
        '(${plat.name})', () async {
      debugDefaultTargetPlatformOverride = plat;
      SharedPreferences.setMockInitialValues({});
      ThemeManager.instance.resetForTest();
      await ThemeManager.instance.setName('quiet');
      await ThemeManager.instance.setFontFamily('Geist');
      expect(ThemeManager.instance.currentFont.family, 'Geist');
      final p = await SharedPreferences.getInstance();
      final cached = jsonDecode(
          p.getString(ThemeManager.activeJsonPrefsKey)!) as Map<String, dynamic>;
      SharedPreferences.setMockInitialValues({
        ThemeManager.activeJsonPrefsKey: jsonEncode(cached),
        'quiet_v4_migrated': true,
        'theme_system': false,
        'theme_name': 'quiet',
      });
      ThemeManager.instance.resetForTest();
      await ThemeManager.instance.init();
      expect(ThemeManager.instance.currentFont.family, 'Inter');
      expect(sans(15).fontFamily, 'Inter');

      // Picking Geist again afterwards is kept.
      await ThemeManager.instance.setFontFamily('Geist');
      final again = (await SharedPreferences.getInstance())
          .getString(ThemeManager.activeJsonPrefsKey)!;
      SharedPreferences.setMockInitialValues({
        ThemeManager.activeJsonPrefsKey: again,
        'quiet_v4_migrated': true,
        'theme_system': false,
        'theme_name': 'quiet',
        'phone_font_inter_v1': true,
      });
      ThemeManager.instance.resetForTest();
      await ThemeManager.instance.init();
      expect(ThemeManager.instance.currentFont.family, 'Geist');
      await ThemeManager.instance.setFontFamily('Inter');
    });
  }

  test('phone Inter spacing: looser captions, tighter titles', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    ThemeManager.instance.resetForTest();
    await ThemeManager.instance.setFontFamily('Inter');
    expect(sans(10).letterSpacing!, greaterThan(0));
    expect(sans(15).letterSpacing!, lessThan(0));
    expect(sans(28).letterSpacing!, lessThan(sans(15).letterSpacing!));
  });

  test('desktop Inter uses the same dynamic spacing and never goes below 12px', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    ThemeManager.instance.resetForTest();
    expect(sans(13).letterSpacing, closeTo(-0.04, 0.01));
    expect(sans(15).letterSpacing, closeTo(-0.13, 0.01));
    expect(sans(10).fontSize, 12);
    expect(sans(10).letterSpacing, sans(12).letterSpacing);
  });
}
