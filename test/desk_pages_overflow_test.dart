import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/desk/desk_rail.dart' show DeskToolButton;

import 'support/agent_shell_harness.dart';

// Every page the desktop rail opens, at a small and a large window and at
// larger text: nothing overflows. A RenderFlex overflow anywhere fails here,
// with the page it happened on.
void main() {
  for (final (size, scale) in const [
    (Size(1024, 700), 1.0),
    (Size(1440, 900), 1.0),
    (Size(1024, 700), 1.3),
  ]) {
    testWidgets(
        'every rail page fits at ${size.width.round()}x${size.height.round()}, '
        'text x$scale', (tester) async {
      final daemon = await tester.runAsync(() => FakeDaemon.start());
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      try {
        await mountShell(tester, daemon!, size: size);
        expect(tester.takeException(), isNull, reason: 'the first page');
        // The rail: its buttons, top to bottom, each by its label.
        final labels = [
          for (final w in tester.widgetList<DeskToolButton>(
              find.byType(DeskToolButton)))
            w.label
        ];
        expect(labels, isNotEmpty);
        for (final label in labels) {
          final f = find.byWidgetPredicate(
              (w) => w is DeskToolButton && w.label == label);
          if (f.evaluate().isEmpty) continue;
          await tester.tap(f.first, warnIfMissed: false);
          await settle(tester);
          expect(tester.takeException(), isNull, reason: label);
          // Close whatever opened over the page.
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester, 2);
          expect(tester.takeException(), isNull, reason: '$label, closed');
        }
      } finally {
        await closeShell(tester);
        await tester.runAsync(() => daemon!.server.close(force: true));
      }
    });
  }
}
