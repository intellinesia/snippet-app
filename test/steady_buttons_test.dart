import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit/controls.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

/// Working buttons keep their words: a spinner shows the wait, and the label
/// never swaps to "Saving…" or "Approving".
void main() {
  Future<void> pump(WidgetTester t, Widget child) => t.pumpWidget(MaterialApp(
      theme: buildAppTheme(), home: Scaffold(body: Center(child: child))));

  for (final phone in [false, true]) {
    testWidgets(
        'busy Btn keeps its label and waits (${phone ? 'phone' : 'desktop'})',
        (t) async {
      debugDefaultTargetPlatformOverride =
          phone ? TargetPlatform.android : TargetPlatform.linux;
      try {
        var taps = 0;
        await pump(t, Btn('Save', busy: true, onTap: () => taps++));
        expect(find.text('Save'), findsOneWidget);
        expect(find.byType(Spinner), findsOneWidget);
        await t.tap(find.text('Save'));
        expect(taps, 0);
        await pump(t, Btn('Save', onTap: () => taps++));
        expect(find.byType(Spinner), findsNothing);
        await t.tap(find.text('Save'));
        expect(taps, 1);
      } finally {
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('phone pills and big buttons keep their label while busy',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      var taps = 0;
      await pump(
          t,
          Column(mainAxisSize: MainAxisSize.min, children: [
            MkPill('Create', busy: true, onTap: () => taps++),
            MkBigButton('Connect', busy: true, onTap: () => taps++),
            BusyLabel('Post', busy: true),
          ]));
      expect(find.text('Create'), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Post'), findsOneWidget);
      expect(find.byType(Spinner), findsNWidgets(3));
      await t.tap(find.text('Create'));
      await t.tap(find.text('Connect'));
      expect(taps, 0);
    } finally {
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
