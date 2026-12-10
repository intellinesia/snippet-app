import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/composer/composer_pill.dart';
import 'package:snippet/media_views.dart';

// The recording pill once said "Slide to cancel" with no gesture behind it.
void main() {
  Future<int Function()> pumpPill(WidgetTester t) async {
    var discarded = 0;
    final buf = WaveBuffer();
    for (var i = 0; i < 80; i++) {
      buf.add(0.3 + (i % 5) / 10);
    }
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: 390,
            child: ComposerVoicePill(
              recording: true,
              time: '0:07',
              wave: LiveRecordingWave(buffer: buf, live: true),
              playing: false,
              onDiscard: () => discarded++,
              onPlay: () {},
              onStop: () {},
              onSend: () {},
            ),
          ),
        ),
      ),
    ));
    await t.pump();
    return () => discarded;
  }

  Offset labelX(WidgetTester t) =>
      t.getTopLeft(find.textContaining('to cancel'));
  Offset timerX(WidgetTester t) => t.getTopLeft(find.text('0:07'));

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('$platform: content follows the finger, cancels past threshold',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      final count = await pumpPill(t);
      final slide = find.byKey(const ValueKey('voice-slide-cancel'));
      expect(slide, findsOneWidget);
      final start = labelX(t);
      final timer0 = timerX(t);

      final g = await t.startGesture(t.getCenter(slide));
      await g.moveBy(const Offset(-20, 0)); // past touch slop
      await g.moveBy(const Offset(-40, 0));
      await t.pump();
      // The timer and wave track the finger 1:1; the hint glides after them.
      expect(timerX(t).dx - timer0.dx, lessThan(-35));
      expect(labelX(t).dx - start.dx, lessThan(-5));
      expect(find.text('Slide to cancel'), findsOneWidget);

      await g.moveBy(const Offset(-80, 0));
      await t.pump();
      expect(find.text('Release to cancel'), findsOneWidget);
      // Armed, the hint is fully inside the pill, not clipped off its edge.
      expect(labelX(t).dx, greaterThanOrEqualTo(t.getTopLeft(slide).dx));
      await g.up();
      await t.pump();
      expect(count(), 1);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('$platform: short slide springs back without cancelling',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      final count = await pumpPill(t);
      final slide = find.byKey(const ValueKey('voice-slide-cancel'));
      final start = labelX(t);
      final g = await t.startGesture(t.getCenter(slide));
      await g.moveBy(const Offset(-20, 0));
      await g.moveBy(const Offset(-30, 0));
      await t.pump();
      await g.up();
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 60));
      }
      expect(count(), 0);
      expect(labelX(t).dx, closeTo(start.dx, 0.5));
      // Sliding right never moves the content past its rest position.
      final g2 = await t.startGesture(t.getCenter(slide));
      await g2.moveBy(const Offset(60, 0));
      await t.pump();
      expect(labelX(t).dx, closeTo(start.dx, 0.5));
      await g2.up();
      await t.pump();
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
