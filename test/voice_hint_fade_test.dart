import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/composer/composer_pill.dart';
import 'package:snippet/media_views.dart';

// Recording on the phone: "Slide to cancel" shows for a second, then fades so
// the thin wave has the pill to itself; sliding brings it back.
void main() {
  double hintOpacity(WidgetTester t) => t
      .widget<Opacity>(find
          .ancestor(
              of: find.textContaining('to cancel'),
              matching: find.byType(Opacity))
          .first)
      .opacity;

  testWidgets('the cancel hint fades after a second and returns on slide',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final buf = WaveBuffer();
      for (var i = 0; i < 40; i++) {
        buf.add(0.4);
      }
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 390,
              child: ComposerVoicePill(
                recording: true,
                time: '0:01',
                wave: LiveRecordingWave(buffer: buf, live: true),
                playing: false,
                onDiscard: () {},
                onPlay: () {},
                onStop: () {},
                onSend: () {},
              ),
            ),
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 500));
      expect(hintOpacity(t), 1);
      await t.pump(const Duration(milliseconds: 1200));
      expect(hintOpacity(t), 0);

      final g = await t.startGesture(
          t.getCenter(find.byKey(const ValueKey('voice-slide-cancel'))));
      await g.moveBy(const Offset(-20, 0));
      await g.moveBy(const Offset(-20, 0));
      await t.pump();
      expect(hintOpacity(t), 1);
      await g.up();
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpWidget(const SizedBox.shrink());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
