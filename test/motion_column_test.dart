import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/motion_column.dart';
import 'package:snippet/theme.dart';

/// Rows that arrive or leave ease their height, so the rows under them
/// slide instead of jumping, and a leaving row is gone once it has shrunk.
void main() {
  Widget host(List<String> ids) => MaterialApp(
        theme: buildAppTheme(),
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            child: MotionColumn(children: [
              for (final id in ids)
                SizedBox(key: ValueKey(id), height: 50, child: Text(id)),
            ]),
          ),
        ),
      );

  testWidgets('a new row grows in and the row under it slides', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(host(['a', 'c']));
    expect(t.getTopLeft(find.text('c')).dy, 50);
    await t.pumpWidget(host(['a', 'b', 'c']));
    await t.pump(const Duration(milliseconds: 60));
    final mid = t.getTopLeft(find.text('c')).dy;
    expect(mid, greaterThan(50));
    expect(mid, lessThan(100));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('c')).dy, 100);
  });

  testWidgets('a removed row shrinks away, then is gone', (t) async {
    await t.pumpWidget(host(['a', 'b', 'c']));
    await t.pumpWidget(host(['a', 'c']));
    await t.pump(const Duration(milliseconds: 60));
    // Still there, on its way out, and c has not jumped up yet.
    expect(find.text('b'), findsOneWidget);
    final mid = t.getTopLeft(find.text('c')).dy;
    expect(mid, greaterThan(50));
    expect(mid, lessThan(100));
    await t.pumpAndSettle();
    expect(find.text('b'), findsNothing);
    expect(t.getTopLeft(find.text('c')).dy, 50);
  });

  testWidgets('an instant-exit row leaves at once', (t) async {
    Widget h(bool b) => MaterialApp(
          home: MotionColumn(children: [
            if (b)
              const MotionInstantExit(
                  key: ValueKey('x'), child: SizedBox(height: 40, child: Text('x'))),
            const SizedBox(key: ValueKey('y'), height: 40, child: Text('y')),
          ]),
        );
    await t.pumpWidget(h(true));
    await t.pumpWidget(h(false));
    expect(find.text('x'), findsNothing);
  });
}
