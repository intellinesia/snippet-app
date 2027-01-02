// A reply's round icons sit on its last line, never over the line above.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/run_glass.dart';
import 'package:snippet/theme.dart';

void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets('the icons sit on the last line at text scale $scale',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      t.view.devicePixelRatio = 2;
      t.view.physicalSize = const Size(900, 1600);
      addTearDown(t.view.reset);
      const text = 'Snippet will still continue as post-merge evidence. Any '
          'defect can be corrected in a small follow-up PR.\n\nDone.';
      final style = sans(16, height: 1.45);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: MediaQuery(
          data: MediaQueryData(
              size: const Size(450, 800),
              textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 400,
                  child: PhoneMarkedReply(
                    text: text,
                    style: style,
                    tagWidth: 70,
                    tag: const SizedBox(
                        height: 40,
                        width: 70,
                        child: Center(
                            child: SizedBox(
                                key: ValueKey('dots'), width: 60, height: 18))),
                    child: Text(text, key: const ValueKey('words'), style: style),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      final words = t.getRect(find.byKey(const ValueKey('words')));
      final dots = t.getRect(find.byKey(const ValueKey('dots')));
      final line = 16 * 1.45 * scale;
      // Level with the last line's middle, and clear of the line above.
      expect(dots.center.dy, closeTo(words.bottom - line / 2, 1.5));
      expect(dots.top, greaterThanOrEqualTo(words.bottom - line));
      // The marks take no room: the message ends where its words do.
      expect(t.getRect(find.byType(PhoneMarkedReply)).bottom,
          closeTo(words.bottom, 0.5));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
