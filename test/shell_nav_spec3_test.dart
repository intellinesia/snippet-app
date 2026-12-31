import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/screens/mobile_home/collapsing_root.dart';
import 'package:snippet/theme.dart';

// Quiet mobile L1: the tab header is one compact row, title beside the
// controls, at every width and text scale up to 200%.
void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final w in [360.0, 393.0, 430.0]) {
      for (final scale in [1.0, 1.35, 2.0]) {
        testWidgets('compact header ${platform.name} w=$w s=$scale',
            (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(w, 852);
            tester.view.padding = const FakeViewPadding(top: 59);
            addTearDown(tester.view.reset);
            await tester.pumpWidget(MaterialApp(
              theme: buildAppTheme(),
              builder: (c, ch) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: ch!),
              home: Scaffold(
                body: SafeArea(
                  bottom: false,
                  child: CollapsingRoot(
                    title: 'Sessions',
                    actions: [
                      SizedBox(
                          key: const ValueKey('action'),
                          width: 48,
                          height: 48,
                          child: Container()),
                    ],
                    child: ListView(padding: EdgeInsets.zero, children: [
                      for (var i = 0; i < 40; i++)
                        SizedBox(
                            key: ValueKey('row$i'),
                            height: 56,
                            child: Text('row $i')),
                    ]),
                  ),
                ),
              ),
            ));
            expect(tester.takeException(), isNull);
            final title = find.text('Sessions');
            expect(title, findsOneWidget);
            expect(tester.widget<Text>(title).style!.fontSize,
                mkCompactTitle().fontSize);
            // Nothing anywhere is heavier than 500.
            expect(
                tester.widget<Text>(title).style!.fontWeight, FontWeight.w500);
            final t = tester.getRect(title);
            final act = tester.getRect(find.byKey(const ValueKey('action')));
            final header = tester.getRect(find.byType(MkCompactHeader));
            // Same row, vertically centred, title left of the controls.
            expect((t.center.dy - act.center.dy).abs(), lessThanOrEqualTo(1));
            expect(
                (t.center.dy - header.center.dy).abs(), lessThanOrEqualTo(1));
            expect(t.right, lessThanOrEqualTo(act.left));
            expect(t.left, inInclusiveRange(16, 20));
            // At 100% the list starts ~112pt down (59 status + 52/56 row).
            final row0 = tester.getRect(find.byKey(const ValueKey('row0')));
            expect(row0.top, header.bottom);
            if (scale == 1.0) expect(row0.top, inInclusiveRange(108, 118));
            // No fold: scrolling keeps the header and title where they were.
            await tester.drag(find.byType(ListView), const Offset(0, -200));
            await tester.pumpAndSettle();
            expect(tester.getRect(title), t);
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }
    }
  }

  // Settings index: MkPage in compact mode, back and search on the title row.
  for (final scale in [1.0, 2.0]) {
    testWidgets('compact MkPage s=$scale', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(393, 852);
        tester.view.padding = const FakeViewPadding(top: 59);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          builder: (c, ch) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: ch!),
          home: Scaffold(
            body: MkPage(
              title: 'Settings',
              compact: true,
              onBack: () {},
              actions: [MkAction('search', 'Search settings', () {})],
              slivers: const [
                SliverToBoxAdapter(
                    child: SizedBox(
                        key: ValueKey('first'), height: 56, child: Text('x'))),
              ],
            ),
          ),
        ));
        expect(tester.takeException(), isNull);
        final title = find.text('Settings');
        expect(title, findsOneWidget);
        expect(tester.widget<Text>(title).style!.fontSize,
            mkCompactTitle().fontSize);
        final t = tester.getRect(title);
        final search = tester.getRect(find.bySemanticsLabel('Search settings'));
        final back = tester.getRect(find.bySemanticsLabel('Back'));
        expect((t.center.dy - search.center.dy).abs(), lessThanOrEqualTo(1));
        expect((t.center.dy - back.center.dy).abs(), lessThanOrEqualTo(1));
        expect(t.left, greaterThanOrEqualTo(back.right));
        expect(t.right, lessThanOrEqualTo(search.left));
        if (scale == 1.0) {
          final first = tester.getRect(find.byKey(const ValueKey('first')));
          expect(first.top, inInclusiveRange(108, 124));
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
