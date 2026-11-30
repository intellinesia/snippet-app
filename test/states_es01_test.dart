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
        expect(body.width, lessThanOrEqualTo(290));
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

  testWidgets('empty block sits a little above centre', (t) async {
    await _pump(t, 393, 1, const EmptyState(icon: 'list', title: 'T', body: 'B'));
    final block = t.getRect(find
        .ancestor(of: find.text('T'), matching: find.byType(Column))
        .first);
    expect(block.center.dx, closeTo(393 / 2, 1));
    expect(block.center.dy, lessThan(400));
    expect(block.center.dy, greaterThan(300));
  });

  testWidgets('skeleton absent under 400 ms, geometry after', (t) async {
    await _pump(t, 393, 1, const ListSkeleton());
    await t.pump(const Duration(milliseconds: 399));
    expect(find.byType(Skeleton), findsNothing);
    await t.pump(const Duration(milliseconds: 2));
    final sk = find.byType(Skeleton);
    expect(sk, findsNWidgets(12));
    expect(t.getRect(sk.at(0)), const Rect.fromLTWH(24, 14, 28, 28)
        .shift(Offset(0, t.getRect(sk.at(0)).top - 14)));
    expect(t.getSize(sk.at(0)), const Size(28, 28));
    expect(t.getRect(sk.at(1)).left, 64);
    expect(t.getSize(sk.at(1)), const Size(182.7, 8));
    expect(t.getSize(sk.at(2)), const Size(117.5, 6));
    expect(t.getRect(sk.at(3)).top - t.getRect(sk.at(0)).top, 56);
  });
}
