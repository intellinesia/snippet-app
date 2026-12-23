import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/new_session_draft.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('http://127.0.0.1:1', 'test');
}

Widget _wrap(double scale, Widget home) => MaterialApp(
      theme: buildAppTheme(),
      builder: (c, ch) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: ch!),
      home: home,
    );

void main() {
  for (final w in [360.0, 393.0, 430.0]) {
    for (final s in [1.0, 1.35, 2.0]) {
      testWidgets('new session w=$w s=$s', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(w, 852);
        addTearDown(t.view.reset);
        await t.pumpWidget(_wrap(
            s,
            NewSessionDraft(
                client: _Client(),
                machineLabel: 'Mac mini',
                folder: '/Users/x/snippet-mobile-all',
                layout: NewSessionLayout.phone,
                onStart: (a, b, c, d) async {})));
        await t.pump();
        expect(t.takeException(), isNull);
        // Prompt box first: 16 inset, full content width.
        final card = t.getRect(find
            .ancestor(
                of: find.text('What should it do?'),
                matching: find.byType(Container))
            .last);
        expect(card.left, 16);
        expect(card.width, w - 32);
        expect(card.height, greaterThanOrEqualTo(150));
        // Setup rows are at least 48 high; the folder row names the folder.
        expect(t.getRect(find.bySemanticsLabel('snippet-mobile-all')).height,
            greaterThanOrEqualTo(48));
        // Disabled Start sits in the top bar with a 48 target.
        final start = t.getRect(find.bySemanticsLabel('Start'));
        expect(start.height, 48);
        expect(start.top, lessThan(80));
        await t.enterText(find.byType(TextField), 'Do the thing');
        await t.pump();
        expect(find.bySemanticsLabel('Start'), findsOneWidget);
      });
    }
  }

  testWidgets('no folder yet: a plain prompt to choose one, and no note',
      (t) async {
    Future<void> pump(String? folder) async {
      await t.pumpWidget(_wrap(
          1,
          NewSessionDraft(
              key: ValueKey(folder),
              client: _Client(),
              machineLabel: 'Mac mini',
              folder: folder,
              layout: NewSessionLayout.phone,
              onStart: (a, b, c, d) async {})));
      await t.pump();
    }

    await pump(null);
    final choose = t.widget<Text>(find.text('Choose folder')).style!;
    expect(choose.fontFamily, sans(16).fontFamily);
    expect(find.text('Starts in this folder.'), findsNothing);
    await pump('/a/b');
    expect(find.text('Starts in this folder.'), findsOneWidget);
  });

  testWidgets('keyboard open at 360 x 640 does not overflow', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 640);
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(
        1,
        NewSessionDraft(
            client: _Client(),
            machineLabel: 'Mac mini',
            folder: '/a/b',
            layout: NewSessionLayout.phone,
            onStart: (a, b, c, d) async {})));
    await t.pump();
    expect(t.takeException(), isNull);
  });
}
