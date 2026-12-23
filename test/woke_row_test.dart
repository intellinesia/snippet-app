import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/screens/lead/lead_state.dart';
import 'package:snippet/screens/session_coordination_cards.dart';
import 'package:snippet/theme.dart';

const _id = '98d59b61-177c-4da2-a6e3-d35b9842fbae';

void main() {
  testWidgets('a woke row is one line that shows its brief once, without ids',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: EdgeInsets.all(40),
            child: SizedBox(
              width: 500,
              child: AutonomousRoundCard(
                round: AutonomousRound(
                    time: 'Wed 09:59',
                    firstRound: false,
                    quiet: false,
                    changed: [],
                    open: [],
                    due: ['Check cleanup task $_id. Confirm it was claimed.'],
                    scheduled: []),
              ),
            ),
          ),
        ),
      ),
    ));
    expect(find.textContaining('Check cleanup'), findsNothing);
    expect(t.getSize(find.byType(AutonomousRoundCard)).height, 30);
    final spoken = t.ensureSemantics();
    void says({required bool open}) => expect(
        t.getSemantics(find.text('Woke on schedule')),
        matchesSemantics(
            label: 'Woke on schedule\nWed 09:59',
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            isFocusable: true,
            hasTapAction: true,
            hasFocusAction: true,
            hasExpandedState: true,
            isExpanded: open));
    says(open: false);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text('Woke on schedule')));
    await t.pump();
    final lit = find.byWidgetPredicate((w) =>
        w is DecoratedBox &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).color == Desk.yourFill);
    final fill = t.getRect(lit), time = t.getRect(find.text('Wed 09:59'));
    expect(fill.left, lessThan(time.left));
    expect(fill.right, greaterThan(time.right));

    await t.tap(find.text('Woke on schedule'));
    await t.pumpAndSettle();
    final brief =
        find.textContaining('Check cleanup task. Confirm it was claimed.');
    expect(brief, findsOneWidget);
    expect(find.textContaining(_id), findsNothing);
    says(open: true);
    spoken.dispose();
    expect(t.getRect(brief).left,
        t.getRect(find.text('Woke on schedule')).left);
    debugDefaultTargetPlatformOverride = null;
  });
}
