import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/theme.dart';

/// Snippet Text and Snippet Code are the only fonts, on phone and desktop.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('they are the only choices, so there is no font picker', () {
    expect([for (final f in allFonts) f.family], ['SnippetText']);
    expect([for (final f in allMonoFonts) f.family], ['SnippetCode']);
    expect(kFontChoice, isFalse);
  });

  for (final plat in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    test(
        'a phone or desktop with an older saved font reads in Snippet '
        '(${plat.name})', () async {
      debugDefaultTargetPlatformOverride = plat;
      SharedPreferences.setMockInitialValues({});
      ThemeManager.instance.resetForTest();
      expect(ThemeManager.platformFont, 'SnippetText');
      final cached = ResolvedTheme.fromPreset(allPresets.first,
          uiFont: 'Geist', codeFont: 'GeistMono');
      SharedPreferences.setMockInitialValues({
        ThemeManager.activeJsonPrefsKey: jsonEncode(cached.toJson()),
        'quiet_v4_migrated': true,
        'theme_system': false,
        'theme_name': 'quiet',
        'ui_font_family': 'Inter',
        'mono_font_family': 'FiraCode',
      });
      ThemeManager.instance.resetForTest();
      await ThemeManager.instance.init();
      expect(ThemeManager.instance.currentFont.family, 'SnippetText');
      expect(ThemeManager.instance.currentMonoFont.family, 'SnippetCode');
      expect(sans(15).fontFamily, 'SnippetText');
      expect(mono(13).fontFamily, 'SnippetCode');

      // Asking for a font that is gone changes nothing.
      await ThemeManager.instance.setFontFamily('Inter');
      expect(sans(15).fontFamily, 'SnippetText');
    });
  }

  test('text keeps the face\'s own spacing below 20px', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    ThemeManager.instance.resetForTest();
    expect(sans(13).letterSpacing, 0);
    expect(sans(28).letterSpacing!, lessThan(0));
  });
}
