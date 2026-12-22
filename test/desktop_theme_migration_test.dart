import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/theme.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final tm = ThemeManager.instance;

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.linux);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    binding.platformDispatcher.clearPlatformBrightnessTestValue();
    tm.resetForTest();
  });

  Future<SharedPreferences> launch(
      Map<String, Object> saved, Brightness device) async {
    SharedPreferences.setMockInitialValues(saved);
    binding.platformDispatcher.platformBrightnessTestValue = device;
    tm.resetForTest();
    await tm.init();
    return SharedPreferences.getInstance();
  }

  Map<String, Object> chose(String name, {bool black = false}) => {
        'quiet_v4_migrated': true,
        'theme_system': false,
        'theme_name': name,
        if (black) 'desk_black': true,
      };

  for (final (label, saved, device, want) in [
    (
      'System on a dark screen',
      {'theme_system': true},
      Brightness.dark,
      'quiet'
    ),
    (
      'System on a light screen',
      {'theme_system': true},
      Brightness.light,
      'quiet-light'
    ),
    ('Black', chose('quiet', black: true), Brightness.light, 'quiet'),
    ('another dark preset', chose('navy'), Brightness.light, 'quiet'),
    ('another light preset', chose('paper'), Brightness.dark, 'quiet-light'),
    (
      'nothing saved, light',
      <String, Object>{},
      Brightness.light,
      'quiet-light'
    ),
    ('nothing saved, dark', <String, Object>{}, Brightness.dark, 'quiet'),
  ]) {
    test('$label becomes $want once', () async {
      final p = await launch(Map.of(saved), device);
      expect(tm.activeId, want);
      expect(tm.followsSystem, isFalse);
      expect(p.getString('theme_name'), want);
      expect(p.getBool('theme_system'), isFalse);
      expect(p.containsKey('desk_black'), isFalse);

      // A second launch on the opposite device brightness keeps the result.
      binding.platformDispatcher.platformBrightnessTestValue =
          device == Brightness.dark ? Brightness.light : Brightness.dark;
      tm.resetForTest();
      await tm.init();
      await tm.syncSystem();
      expect(tm.activeId, want);
    });
  }

  test('a saved Inter moves to Geist once and a later Inter is kept', () async {
    final inter = ResolvedTheme.fromPreset(allPresets.first, uiFont: 'Inter');
    await launch({
      ...chose('quiet'),
      'accent_name': 'violet',
      ThemeManager.activeJsonPrefsKey: jsonEncode(inter.toJson()),
    }, Brightness.dark);
    expect(tm.currentFont.family, 'Geist');
    expect((await SharedPreferences.getInstance()).containsKey('accent_name'),
        isFalse);
    await tm.setFontFamily('Inter');
    tm.resetForTest();
    await tm.init();
    expect(tm.currentFont.family, 'Inter');
  });

  test('another saved font is left alone', () async {
    final manrope =
        ResolvedTheme.fromPreset(allPresets.first, uiFont: 'Manrope');
    await launch({
      ...chose('quiet'),
      ThemeManager.activeJsonPrefsKey: jsonEncode(manrope.toJson()),
    }, Brightness.dark);
    expect(tm.currentFont.family, 'Manrope');
  });

  test('desktop palettes are graphite and the phone pair is untouched',
      () async {
    await launch(chose('quiet'), Brightness.dark);
    expect(currentTheme.bg, const Color(0xFF161718));
    await tm.setName('quiet-light');
    expect(currentTheme.bg, const Color(0xFFEBECEC));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(currentTheme.bg, const Color(0xFFFAFAF8));
  });
}
