import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/quiet.dart';
import 'package:snippet/widgets.dart' show Spinner;

Future<void> _pump(WidgetTester t, double w, double scale, Widget child) async {
  t.view.physicalSize = Size(w, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    builder: (c, ch) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: ch!),
    home: Scaffold(body: Align(alignment: Alignment.topLeft, child: child)),
  ));
}

void main() {
  for (final w in [360.0, 393.0, 430.0]) {
    for (final s in [1.0, 1.35, 2.0]) {
      testWidgets('banner at $w x$s', (t) async {
        await _pump(t, w, s,
            QuietOfflineBanner(machine: 'Studio Mac', since: '14:02', onRetry: () {}));
        expect(t.takeException(), isNull);
        // One slim line inside the sheet's 12 inset, under the bar.
        final box = t.getRect(find.byKey(const ValueKey('connection-strip')));
        expect(box.left, 12);
        expect(box.width, w - 24);
        expect(box.top, 8);
        expect(box.height, greaterThanOrEqualTo(44));
        expect(find.text("Couldn't reach Studio Mac"), findsOneWidget);
        final target =
            t.getRect(find.byKey(const ValueKey('connection-strip-action')));
        expect(target.height, greaterThanOrEqualTo(44));
        expect(target.width, greaterThanOrEqualTo(48));
        expect(target.right, lessThanOrEqualTo(box.right));
        expect(target.center.dy, closeTo(box.center.dy, 0.5));
      });
    }
  }

  testWidgets('one line only; Try again shows it is working while pending',
      (t) async {
    final c = Completer<void>();
    await _pump(t, 393, 1,
        QuietOfflineBanner(machine: 'Mac', onRetry: () => c.future));
    expect(find.textContaining('Last updated'), findsNothing);
    expect(t.getSize(find.byKey(const ValueKey('connection-strip'))).height, 44);
    expect(find.byType(Spinner), findsNothing);
    await t.tap(find.byKey(const ValueKey('connection-strip-action')));
    await t.pump();
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byType(Spinner), findsOneWidget);
    c.complete();
    await t.pump();
    await t.pump();
    expect(find.byType(Spinner), findsNothing);
  });
}
