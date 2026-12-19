import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/composer/composer_card.dart';
import 'package:snippet/composer/flip_move.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/theme.dart';

/// The phone composer follows the keyboard frame by frame, and controls
/// that change place when the layout flips slide there instead of jumping.
void main() {
  testWidgets('a control slides when the layout mode flips', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    Widget host(bool wide) => MaterialApp(
          theme: buildAppTheme(),
          home: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 300,
              child: FlipScope(
                mode: wide,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (wide) const SizedBox(height: 40),
                  Align(
                    alignment:
                        wide ? Alignment.centerLeft : Alignment.centerRight,
                    child: const FlipMove(
                        id: 'send',
                        child: SizedBox.square(
                            key: ValueKey('dot'), dimension: 20)),
                  ),
                ]),
              ),
            ),
          ),
        );
    await t.pumpWidget(host(false));
    await t.pump();
    final end = t.getTopLeft(find.byKey(const ValueKey('dot'))).dx;
    await t.pumpWidget(host(true));
    // The new layout puts it at the left edge; paint still shows it near
    // the right edge, then it slides over.
    final layoutX = t.getTopLeft(find.byKey(const ValueKey('dot'))).dx;
    expect(layoutX, lessThan(end));
    // A slide starts after the frame that found the move.
    await t.pump(const Duration(milliseconds: 16));
    expect(t.hasRunningAnimations, isTrue);
    await t.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('no slide while the mode stays the same', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    Widget host(double gap) => MaterialApp(
          theme: buildAppTheme(),
          home: Align(
            alignment: Alignment.topLeft,
            child: FlipScope(
              mode: 'one',
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(height: gap),
                const FlipMove(id: 'x', child: SizedBox.square(dimension: 10)),
              ]),
            ),
          ),
        );
    await t.pumpWidget(host(0));
    await t.pumpWidget(host(20));
    // Nothing was started, so nothing is left animating.
    expect(t.hasRunningAnimations, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the pill rides the keyboard frame by frame', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    addTearDown(t.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final input = TextEditingController();
    final voice =
        VoiceNoteController(client: DaemonClient('http://127.0.0.1:9', 'tok'));
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Column(children: [
          const Spacer(),
          ChatComposer(
            input: input,
            focus: FocusNode(),
            hint: 'Message',
            voice: voice,
            onSend: () {},
            canSend: () => input.text.isNotEmpty,
            hasDraft: () => input.text.isNotEmpty,
            onAttach: () {},
          ),
        ]),
      ),
    ));
    await t.pump(const Duration(milliseconds: 400));
    final rest = t.getRect(find.byType(ComposerPillSurface)).bottom;
    expect(rest, 852 - 26);
    // Each frame the keyboard rises, the pill sits on top of it at once:
    // never under it, and with no catching up afterwards.
    for (final inset in [60.0, 140.0, 220.0, 300.0]) {
      t.view.viewInsets = FakeViewPadding(bottom: inset);
      await t.pump(const Duration(milliseconds: 16));
      final bottom = t.getRect(find.byType(ComposerPillSurface)).bottom;
      expect(bottom, lessThanOrEqualTo(852 - inset - 8 + 0.01));
    }
    final open = t.getRect(find.byType(ComposerPillSurface)).bottom;
    expect(open, 852 - 300 - 8);
    await t.pump(const Duration(milliseconds: 400));
    expect(t.getRect(find.byType(ComposerPillSurface)).bottom, open);
    t.view.resetViewInsets();
    debugDefaultTargetPlatformOverride = null;
  });
}
