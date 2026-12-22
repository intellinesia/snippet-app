import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/theme.dart';

void main() {
  testWidgets(
      'review at 200% in a 520px reader keeps seeking and Send in reach',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      double? fraction;
      final taps = <String>[];
      for (final recording in [true, false]) {
        await t.pumpWidget(MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
                body: MediaQuery(
                    data:
                        const MediaQueryData(textScaler: TextScaler.linear(2)),
                    child: Center(
                        child: SizedBox(
                            width: 472,
                            child: DeskVoiceCard(
                              recording: recording,
                              sending: false,
                              playing: false,
                              label: 'Voice note',
                              time: recording ? '0:28' : '0:00 / 0:28',
                              wave: const SizedBox.expand(),
                              onDiscard: () => taps.add('discard'),
                              onPlay: () => taps.add('play'),
                              onStop: () => taps.add('stop'),
                              onSend: () => taps.add('send'),
                              onMore: () => taps.add('more'),
                              onSeek: (f) => fraction = f,
                            )))))));
        final seek = find.byKey(const ValueKey('voice-seek'));
        expect(t.takeException(), isNull);
        if (recording) {
          expect(seek, findsNothing);
          await t.tap(find.text('Stop'));
        } else {
          expect(find.text('Stop'), findsNothing);
          final track = t.getRect(seek);
          expect(track.width, greaterThanOrEqualTo(28));
          await t.tapAt(track.center);
          expect(fraction, closeTo(.5, .01));
          await t.tap(find.byTooltip('Play'));
          for (final action in ['Add more', 'Cancel', 'Send']) {
            expect(
                t.getTopLeft(find.text(action)).dy, greaterThan(track.bottom));
            await t.tap(find.text(action));
          }
        }
      }
      expect(taps, ['stop', 'play', 'more', 'discard', 'send']);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
