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

  // Spec section 8: More opens an anchored grouped menu, not a sheet, with
  // Delete agent divided at the bottom in danger ink.
  for (final plat in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final light in [false, true]) {
      testWidgets('More opens the anchored menu ($plat, light: $light)',
          (t) async {
        await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
        await _openMore(t, plat);
        final more = t.getRect(find.bySemanticsLabel('More').first);
        expect(find.byType(MkSheetAction), findsNothing);

        final labels = ['Model', 'Pause', 'Rename', 'Delete agent'];
        final rows = [
          for (final l in labels) t.getRect(find.bySemanticsLabel(l).last)
        ];
        for (final r in rows) {
          expect(r.height, greaterThanOrEqualTo(48));
          // Drops from the More button, end-aligned, inside the screen.
          expect(r.top, greaterThan(more.bottom));
          expect(r.right, lessThanOrEqualTo(390 - 8));
        }
        for (var i = 1; i < rows.length; i++) {
          expect(rows[i].top, greaterThanOrEqualTo(rows[i - 1].bottom));
        }
        // The hairline sets the destructive row apart from the neutral run.
        expect(rows.last.top - rows[2].bottom, greaterThanOrEqualTo(1));
        expect(t.widget<Text>(find.text('Delete agent').last).style!.color,
            AppColors.danger);
        expect(t.widget<Text>(find.text('Model').last).style!.color,
            isNot(AppColors.danger));
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
