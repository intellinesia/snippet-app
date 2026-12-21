import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/clock.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/macos_system.dart';
import 'package:snippet/screens/shell_rail.dart';
import 'package:snippet/text_size.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';
import 'package:snippet/widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('m1: wallClock renders both system clock conventions', () {
    final at = DateTime(2026, 11, 13, 20, 5);
    expect(wallClock(at, use24Hour: true), '20:05');
    expect(wallClock(at, use24Hour: false), '8:05 pm');
    expect(wallClock(DateTime(2026, 11, 13, 0, 5), use24Hour: false),
        '12:05 am');
    expect(wallClock(DateTime(2026, 11, 13, 12, 5), use24Hour: false),
        '12:05 pm');
  });

  test('m1: wake times follow the shared clock preference', () {
    final old = ClockFormat.instance.value;
    addTearDown(() => ClockFormat.instance.setForTest(old));
    final now = DateTime(2026, 11, 1, 12);
    final at = DateTime(2026, 11, 1, 9, 5).millisecondsSinceEpoch ~/ 1000;
    ClockFormat.instance.setForTest(true);
    expect(wakeTime(at, now), 'today 09:05');
    ClockFormat.instance.setForTest(false);
    expect(wakeTime(at, now), 'today 9:05 am');
  });

  testWidgets('m1: clock sync prefers the native macOS setting', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var native24 = false;
    messenger.setMockMethodCallHandler(MacOSSystem.channel, (call) async {
      if (call.method == 'uses24HourClock') return native24;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(MacOSSystem.channel, null);
      debugDefaultTargetPlatformOverride = null;
      ClockFormat.instance.setForTest(true);
    });

    ClockFormat.instance.setForTest(true);
    await ClockFormat.instance.sync();
    expect(ClockFormat.instance.value, isFalse);
    native24 = true;
    await ClockFormat.instance.sync();
    expect(ClockFormat.instance.value, isTrue);
    messenger.setMockMethodCallHandler(MacOSSystem.channel, null);
    debugDefaultTargetPlatformOverride = null;
    ClockFormat.instance.setForTest(true);
  });

  testWidgets('M4: the macOS window appearance follows the chosen theme',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final modes = <String>[];
    messenger.setMockMethodCallHandler(MacOSSystem.channel, (call) async {
      if (call.method == 'setWindowAppearance') {
        modes.add((call.arguments as Map)['mode'] as String);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(MacOSSystem.channel, null);
      debugDefaultTargetPlatformOverride = null;
      tester.platformDispatcher.clearPlatformBrightnessTestValue();
    });

    final tm = ThemeManager.instance;
    modes.clear();
    await tm.setName('quiet');
    await tester.pump();
    expect(modes, isNotEmpty);
    expect(modes.last, 'dark');

    await tm.setName('quiet-light');
    await tester.pump();
    expect(modes.last, 'light');

    // Desktop never follows the device.
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tm.setName('quiet');
    await tm.useSystem();
    await tm.syncSystem();
    await tester.pump();
    expect(tm.activeId, 'quiet');
    expect(modes.last, 'dark');
    messenger.setMockMethodCallHandler(MacOSSystem.channel, null);
    debugDefaultTargetPlatformOverride = null;
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
  });

  test('M6: the sidebar grows with text and caps at 320 pt', () {
    expect(sidebarWidthFor(1440, textScale: 2.0), 320);
    expect(sidebarWidthFor(1000, textScale: 1.3), closeTo(301.6, 0.001));
    expect(sidebarWidthFor(1000, textScale: 0.85), 220);
    expect(sidebarWidthFor(1440, textScale: 1.0), 264);
  });

  testWidgets('M6: desktop icons scale while phone icons keep native metrics',
      (tester) async {
    Future<Size> measure(TargetPlatform platform) async {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: KeyedSubtree(
            key: ValueKey(platform),
            child: const Center(
                child: AppIcon('definitely-not-a-quiet-icon', size: 16)),
          ),
        ),
      ));
      final box = find
          .descendant(
              of: find.byType(AppIcon), matching: find.byType(SizedBox))
          .first;
      return tester.getSize(box);
    }

    expect(await measure(TargetPlatform.macOS), const Size(32, 32));
    expect(await measure(TargetPlatform.android), const Size(16, 16));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('M6: composer chip height follows the desktop text scaler',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Center(
          child: DeskTonalChip(onTap: () {}, child: const Text('Auto')),
        ),
      ),
    ));
    final outer = find.descendant(
        of: find.byType(DeskTonalChip), matching: find.byType(SizedBox)).first;
    expect(tester.getSize(outer).height, 56);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('M6: the native traffic-light strip follows the effective scaler',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    TextSize.instance.reset();
    MacOSSystem.resetForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final heights = <double>[];
    messenger.setMockMethodCallHandler(MacOSSystem.channel, (call) async {
      if (call.method == 'setTitlebarHeight') {
        heights.add(((call.arguments as Map)['height'] as num).toDouble());
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(MacOSSystem.channel, null);
      debugDefaultTargetPlatformOverride = null;
      TextSize.instance.reset();
      MacOSSystem.resetForTest();
    });

    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(2)),
      child: TextSizeScope(child: SizedBox()),
    ));
    await tester.pump();
    expect(heights, isNotEmpty);
    expect(heights.last, 80);

    TextSize.instance.bigger();
    await tester.pump();
    expect(heights.last, closeTo(92, 0.001));
    messenger.setMockMethodCallHandler(MacOSSystem.channel, null);
    debugDefaultTargetPlatformOverride = null;
    TextSize.instance.reset();
    MacOSSystem.resetForTest();
  });
}
