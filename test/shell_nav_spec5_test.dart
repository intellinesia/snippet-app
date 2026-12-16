import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/artifacts_screen.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('http://127.0.0.1:1', 'test');
  @override
  Future<List<Map<String, dynamic>>> getArtifactCards() async => [
        for (var i = 0; i < 30; i++)
          {'id': 'a$i', 'kind': 'document', 'title': 'Doc $i', 'rev': 1}
      ];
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
    for (final scale in [1.0, 1.35, 2.0]) {
      testWidgets('artifacts root w=$w s=$scale', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(w, 852);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
            _wrap(scale, ArtifactsScreen(client: _Client())));
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull);
        final t = find.text('Artifacts').last;
        final style = tester.widget<Text>(t).style!;
        final pos = tester.getTopLeft(t);
        // New canvas moved into the Show sheet; search is the header action.
        final plus = tester.getRect(find.bySemanticsLabel('Search'));
        // ignore: avoid_print
        print('artifacts w=$w s=$scale size=${style.fontSize} x=${pos.dx} plus=${plus.size}');
        // Title follows the kit's compact header (size and inset owned there).
        expect(style.fontSize, mkCompactTitle().fontSize);
        // Title and search share one row, vertically centred.
        expect((tester.getRect(t).center.dy - plus.center.dy).abs(),
            lessThanOrEqualTo(1));
        expect(pos.dx, inInclusiveRange(16, 20));
        expect(plus.width, greaterThanOrEqualTo(48));
        expect(plus.height, greaterThanOrEqualTo(48));
        // No fold: the title stays put while the list scrolls.
        final before = tester.getRect(t);
        await tester.drag(find.byType(ListView).first, const Offset(0, -200));
        await tester.pumpAndSettle();
        expect(tester.getRect(t), before);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
