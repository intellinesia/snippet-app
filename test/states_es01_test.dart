import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/components.dart';
import 'package:snippet/widgets.dart';

const _widths = [360.0, 393.0, 430.0];
const _scales = [1.0, 1.35, 2.0];

Future<void> _pump(WidgetTester t, double w, double scale, Widget child) async {
  t.view.physicalSize = Size(w, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    builder: (c, ch) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: ch!),
    home: Scaffold(body: child),
  ));
}

void main() {
  for (final w in _widths) {
    for (final s in _scales) {
      testWidgets('empty block at $w x$s', (t) async {
        await _pump(
            t,
            w,
            s,
            EmptyState(
              icon: 'list',
              title: 'No tasks yet',
              body: 'Ask an agent to create one, or add your own.',
              action: StateButton('New task', onTap: () {}),
            ));
        expect(t.takeException(), isNull);
        // A grey mochi stands in for the icon.
        expect(find.byType(EmptyMochi), findsOneWidget);
        final body = t.getRect(
            find.text('Ask an agent to create one, or add your own.'));
        expect(body.width, lessThanOrEqualTo(300));
        expect(body.center.dx, closeTo(w / 2, 1));
        final btn = t.getSize(find.byType(StateButton));
        expect(btn.height, greaterThanOrEqualTo(48));
        if (s == 1.0) {
          expect(btn.height, 48);
          expect(btn.width, lessThan(160));
        }
      });
    }
  }

  testWidgets('empty block sits in the middle, like the index pages', (t) async {
    await _pump(t, 393, 1, const EmptyState(icon: 'list', title: 'T', body: 'B'));
    final block = t.getRect(find
        .ancestor(of: find.text('T'), matching: find.byType(Column))
        .first);
    expect(block.center.dx, closeTo(393 / 2, 1));
    // Centred in the space under the header, as every phone empty is.
    final page = t.getRect(find.byType(EmptyState));
    expect(block.center.dy, closeTo(page.center.dy, 1));
  });

  testWidgets('phone placeholder waits a moment, then fills the list at full size',
      (t) async {
    await _pump(t, 393, 1, const ListSkeleton());
    await t.pump(const Duration(milliseconds: 250));
    expect(find.byType(PhoneListSkeleton), findsOneWidget);
    final late = t.widget<AnimatedOpacity>(find.descendant(
        of: find.byType(PhoneListSkeleton),
        matching: find.byType(AnimatedOpacity)));
    expect(late.opacity, 0);
    await t.pump(const Duration(milliseconds: 100));
    expect(
        t
            .widget<AnimatedOpacity>(find.descendant(
                of: find.byType(PhoneListSkeleton),
                matching: find.byType(AnimatedOpacity)))
            .opacity,
        1);
    // Rows at the real list's 64, as many as fill the screen.
    final rows = find.descendant(
        of: find.byType(PhoneListSkeleton),
        matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.height == 64));
    expect(rows.evaluate().length, greaterThanOrEqualTo(6));
    expect(t.getSize(rows.first).width, 393);
  });
}
