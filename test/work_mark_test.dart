import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/ambient_loop.dart';
import 'package:snippet/desk/work_mark.dart';
import 'package:snippet/theme.dart';

// The one working mark: the same box in every state, so a row never moves
// when work finishes, fails, waits or stops; still when motion is reduced.
void main() {
  Widget app(Widget child, {bool still = false}) => MaterialApp(
        theme: buildAppTheme(),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Scaffold(
              body: Center(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
            child,
            const Text('words', key: ValueKey('after')),
          ]))),
        ),
      );

  testWidgets('every state keeps the box, so the words never jump',
      (t) async {
    Offset? words;
    for (final s in WorkState.values) {
      await t.pumpWidget(app(WorkMark(state: s)));
      await t.pump();
      expect(t.getSize(find.byKey(ValueKey('work-mark-${s.name}'))),
          const Size.square(kWorkMark));
      final at = t.getTopLeft(find.byKey(const ValueKey('after')));
      words ??= at;
      expect(at, words, reason: s.name);
      expect(find.bySemanticsLabel(WorkMark.label(s)), findsOneWidget);
    }
  });

  testWidgets('it moves while working and stops once the work stops',
      (t) async {
    await t.pumpWidget(app(const WorkMark()));
    await t.pump(const Duration(milliseconds: 100));
    expect(AmbientClock.instance.isRunning, isTrue);
    await t.pumpWidget(app(const WorkMark(state: WorkState.done)));
    await t.pump(const Duration(milliseconds: 100));
    expect(AmbientClock.instance.isRunning, isFalse);
  });

  testWidgets('every look holds still when motion is reduced', (t) async {
    for (final look in WorkLook.values) {
      await t.pumpWidget(app(WorkMark(look: look), still: true));
      await t.pump(const Duration(milliseconds: 500));
      expect(AmbientClock.instance.isRunning, isFalse, reason: look.name);
    }
  });

  test('the app uses the dots, which match the phone', () {
    expect(WorkMark.appLook, WorkLook.dots);
  });
}
