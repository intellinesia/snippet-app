import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/phone_agent_page.dart';
import 'package:snippet/theme.dart';

class _C extends DaemonClient {
  _C() : super('http://127.0.0.1:9', 'tok');
}

Future<Rect?> _openMore(WidgetTester t, TargetPlatform plat) async {
  debugDefaultTargetPlatformOverride = plat;
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  const inset = FakeViewPadding(top: 141, bottom: 102);
  t.view.padding = inset;
  t.view.viewPadding = inset;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: PhoneAgentPage(
      agent: CoordinationAgent.fromJson(
          {'id': 'moss', 'display_name': 'Moss', 'role': 'Reviewer'}),
      client: _C(),
      sessions: const [],
      onClose: () {},
      onOpenSession: (_) {},
      onAllSessions: () {},
    ),
  ));
  await t.pump(const Duration(milliseconds: 300));
  final ask = find.textContaining('Ask Moss');
  final rect = ask.evaluate().isEmpty ? null : t.getRect(ask.first);
  await t.tap(find.bySemanticsLabel('More'));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  return rect;
}

void main() {
  SharedPreferences.setMockInitialValues({});

  for (final light in [false, true]) {
    testWidgets('iPhone More sheet covers the ask bar (light: $light)',
        (t) async {
      await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
      final ask = await _openMore(t, TargetPlatform.iOS);
      final card = t.getRect(find.byType(BackdropFilter).last);
      // The floating ask bar under the sheet is fully covered, no crescent.
      expect(ask, isNotNull);
      expect(card.contains(ask!.topLeft) && card.contains(ask.bottomRight),
          isTrue);
      // 8 off the screen edges, down to 8 above the bottom.
      expect(card.left, 8);
      expect(card.right, 390 - 8);
      expect(card.bottom, 844 - 8);
      final rows = find.byType(MkSheetAction);
      expect(rows, findsNWidgets(4));
      for (var i = 0; i < 4; i++) {
        expect(t.getSize(rows.at(i)).height, 52);
      }
      final delete = t.widget<MkSheetAction>(rows.last);
      expect(delete.label, 'Delete');
      expect(delete.destructive, isTrue);
      final ink = t.widget<Text>(find.text('Delete')).style!.color;
      expect(ink, AppColors.danger);
      // Delete sits below the neutral run, set apart by the hairline gap.
      expect(t.getRect(rows.last).top - t.getRect(rows.at(2)).bottom, 17);
      expect(MK.sheetFill.computeLuminance() > 0.5, light);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('Android More rows are 56 with a 40 rail', (t) async {
    await ThemeManager.instance.setName('quiet');
    await _openMore(t, TargetPlatform.android);
    final rows = find.byType(MkSheetAction);
    expect(rows, findsNWidgets(4));
    expect(t.getSize(rows.first).height, 56);
    final icon = t.getRect(find.descendant(
        of: rows.first, matching: find.byType(SizedBox)).first);
    expect(icon.width, 40);
    expect(find.text('Moss'), findsWidgets);
    debugDefaultTargetPlatformOverride = null;
  });
}
