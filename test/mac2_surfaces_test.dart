import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/screens/agent_card.dart';
import 'package:snippet/screens/sidebar_tiles.dart';
import 'package:snippet/screens/wake_rows.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';

// MAC-2 surface rulings: M2 ladder, M3 selected row, m4 collapse target,
// m5 single-line rows, m6 scrim, m7 wake type column, m9 Quiet toggle.

void _desk(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (t) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await body(t);
    } finally {
      await ThemeManager.instance.setName('quiet');
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Widget _app(Widget child) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: Align(alignment: Alignment.topLeft, child: child)),
    );

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  _desk('M2/M3 every preset: raised s2, hover s2, selection s3, all distinct',
      (t) async {
    for (final p in allPresets) {
      await ThemeManager.instance.setName(p.name);
      expect(Raised.fill, AppColors.surface2, reason: p.name);
      expect(Raised.line, AppColors.border2, reason: p.name);
      expect(Raised.radius, 16, reason: p.name);
      expect(AppColors.hoverPlate, AppColors.surface2, reason: p.name);
      expect(sidebarSelectedPlate(), AppColors.surface3, reason: p.name);
      // Each step off the chrome and the pane is a different tone.
      final steps = {
        AppColors.windowBg,
        AppColors.surface2,
        AppColors.surface3,
      };
      expect(steps.length, 3, reason: p.name);
      expect(
          _contrast(AppColors.surface2, AppColors.surface3), greaterThan(1.05),
          reason: p.name);
      expect(
          _contrast(AppColors.windowBg, AppColors.surface3), greaterThan(1.08),
          reason: p.name);
    }
  });

  _desk('m6 desktop dialogs have no scrim; their shadow lifts them',
      (t) async {
    await ThemeManager.instance.setName('quiet-light');
    expect(AppColors.modalScrim.a, 0);
    expect(AppColors.scrim.a, 0);
    expect(AppColors.settingsScrim.a, 0);
    expect(AppColors.sheetShadow, isNotEmpty);
    expect(AppColors.dialogShadow, isNotEmpty);
    await ThemeManager.instance.setName('quiet');
    expect(AppColors.modalScrim.a, 0);
  });

  _desk('m8 text stops at fg3; fg4 survives only as fgDisabled', (t) async {
    expect(sidebarMetaInk(), AppColors.fg3);
    expect(AppColors.fgDisabled, currentTheme.fg4);
  });

  _desk('m9 Quiet on toggle is an fg1 knob on s3, no accent', (t) async {
    for (final name in ['quiet', 'quiet-light']) {
      await ThemeManager.instance.setName(name);
      await t
          .pumpWidget(_app(SettingsSwitch(key: ValueKey(name), value: true)));
      await t.pumpAndSettle();
      final track = t.widget<AnimatedContainer>(find.descendant(
          of: find.byType(SettingsSwitch),
          matching: find.byType(AnimatedContainer)));
      expect((track.decoration as BoxDecoration).color, AppColors.surface3,
          reason: name);
      final knob = t.widget<Container>(find.byWidgetPredicate((w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).shape == BoxShape.circle));
      expect((knob.decoration as BoxDecoration).color, AppColors.fg1,
          reason: name);
    }
    // Other presets keep their accent.
    await ThemeManager.instance.setName('ink');
    expect(Grouped.toggleOn, AppColors.accent);
  });

  _desk('M3 selected agent row: s3 r7 inset 6, title fg1 500', (t) async {
    await t.pumpWidget(_app(SizedBox(
      width: 280,
      child: AgentRowShell(
        avatar: const SizedBox.expand(),
        name: 'Mira',
        preview: 'Reviewing the build',
        selected: true,
        onTap: () {},
      ),
    )));
    final plate = find.byWidgetPredicate((w) =>
        w is AnimatedContainer &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).color == AppColors.surface3);
    expect(plate, findsOneWidget);
    final deco = t.widget<AnimatedContainer>(plate).decoration as BoxDecoration;
    // A Mac source-list row: a small radius, not a pill.
    expect(deco.borderRadius, BorderRadius.circular(kSidebarRowRadius));
    expect(kSidebarRowRadius, 7);
    expect(t.getRect(plate).left - t.getRect(find.byType(AgentRowShell)).left,
        kSidebarRowInset);
    final title = t.widget<Text>(find.text('Mira'));
    expect(title.style?.color, AppColors.fg1);
    expect(title.style?.fontWeight, FontWeight.w500);
  });

  _desk('m5 a row without a preview centres its title on the avatar',
      (t) async {
    await t.pumpWidget(_app(SizedBox(
      width: 280,
      child: AgentRowShell(
        avatar: const SizedBox.expand(key: ValueKey('avatar')),
        name: 'Ops Scribe',
        preview: '',
        onTap: () {},
      ),
    )));
    final avatar = t.getRect(find.byKey(const ValueKey('avatar')));
    final title = t.getRect(find.text('Ops Scribe'));
    expect((title.center.dy - avatar.center.dy).abs(), lessThan(1));
  });

  _desk('m4 only the label and chevron collapse; chevron shows at rest',
      (t) async {
    var toggles = 0;
    await t.pumpWidget(_app(SizedBox(
      width: 240,
      child: SidebarSectionHeader('Agents', onToggle: () => toggles++),
    )));
    expect(
        find.byKey(const ValueKey('sidebar-section-chevron')), findsOneWidget);
    final target =
        t.getRect(find.byKey(const ValueKey('sidebar-section-toggle')));
    expect(target.width, lessThan(80));
    // A click in the empty middle of the row no longer collapses the list.
    await t.tapAt(Offset(target.right + 60, target.center.dy));
    expect(toggles, 0);
    await t.tap(find.text('Agents'));
    expect(toggles, 1);
    await t.tap(find.byKey(const ValueKey('sidebar-section-chevron')));
    expect(toggles, 2);
  });

  _desk('m7 a constant wake type drops its column; mixed types keep it',
      (t) async {
    WakeEntry wake(String id, WakeType type) => WakeEntry(
          type: type,
          id: id,
          owner: 'builder',
          ownerKind: 'agent',
          title: 'QA sweep of the latest origin main build $id',
          detail: '',
          status: WakeStatus.pending,
          nextAt: 1790000000,
        );
    Future<void> pump(List<WakeEntry> entries) => t.pumpWidget(_app(SizedBox(
          width: 900,
          child: WakeDeskTable(
            entries: entries,
            ownerName: (_) => 'Builder',
            actions: const WakeRowActions(),
            now: DateTime(2026, 1, 1),
          ),
        )));

    await pump([wake('a', WakeType.every), wake('b', WakeType.every)]);
    expect(find.text('Type'), findsNothing);
    expect(find.byKey(const ValueKey('wake-type-a')), findsNothing);
    final wide = t.getSize(find.textContaining('QA sweep').first).width;

    await pump([wake('a', WakeType.every), wake('b', WakeType.watch)]);
    expect(find.text('Type'), findsOneWidget);
    expect(find.byKey(const ValueKey('wake-type-a')), findsOneWidget);
    final narrow = t.getSize(find.textContaining('QA sweep').first).width;
    expect(wide, greaterThan(narrow));
  });
}
