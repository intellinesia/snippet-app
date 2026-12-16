import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/canvas/canvas_screen.dart';
import 'package:snippet/screens/artifact_viewer.dart';
import 'package:snippet/screens/artifacts_screen.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show Btn;

import 'canvas_layout_test.dart' show EmptyCanvasClient;

class _Daemon extends DaemonClient {
  _Daemon() : super('http://127.0.0.1:9', 'tok');
  @override
  Future<List<Map<String, dynamic>>> getArtifactCards() async => [
        {'id': 'c1', 'kind': 'canvas', 'title': 'Pricing board'},
      ];
}

void main() {
  for (final phone in [true, false]) {
    final tag = phone ? 'phone' : 'desktop';
    Future<void> setUpEnv(WidgetTester t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = phone ? const Size(393, 852) : const Size(1400, 900);
      addTearDown(t.view.reset);
      debugDefaultTargetPlatformOverride =
          phone ? TargetPlatform.android : TargetPlatform.linux;
    }

    testWidgets('artifacts chips and New canvas measure targets ($tag)',
        (tester) async {
      await setUpEnv(tester);
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(body: ArtifactsScreen(client: _Daemon()))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final Size chip;
      final Size fresh;
      if (phone) {
        // The kind capsule lives in search; open it to measure a segment.
        await tester.tap(find.bySemanticsLabel('Search'));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        chip = tester.getSize(find.byWidgetPredicate((w) =>
            w is Semantics &&
            w.properties.button == true &&
            (w.properties.label ?? '').startsWith('All')));
        // The composer is the page's one creation.
        fresh = tester.getSize(find.byWidgetPredicate((w) =>
            w is Semantics && w.properties.label == 'Start a canvas'));
      } else {
        // Desktop filter chips are PaneRow.pill (28) high.
        chip = tester.getSize(find
            .ancestor(of: find.text('All'), matching: find.byType(Container))
            .first);
        fresh = tester.getSize(find
            .ancestor(of: find.text('New canvas'), matching: find.byType(Btn))
            .first);
      }
      // ignore: avoid_print
      print('ARTIFACTS $tag chip=$chip newCanvas=$fresh');
      expect(chip.height, greaterThanOrEqualTo(phone ? 44 : 28));
      expect(fresh.height, greaterThanOrEqualTo(phone ? 48 : 28));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('viewer More and Close measure targets ($tag)', (tester) async {
      await setUpEnv(tester);
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: ArtifactViewer(
                  client: _Daemon(), session: 's', id: 'a', onClose: () {}))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      if (phone) {
        for (final tip in ['More', 'Close']) {
          final s = tester.getSize(find.byTooltip(tip));
          // ignore: avoid_print
          print('VIEWER phone $tip=$s');
          expect(s.width, greaterThanOrEqualTo(44));
          expect(s.height, greaterThanOrEqualTo(44));
        }
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('canvas pills and toolbar measure targets ($tag)',
        (tester) async {
      await setUpEnv(tester);
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: CanvasScreen(
              client: EmptyCanvasClient(),
              title: 'Pricing board',
              onClose: () {})));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final sizes = <String, Size>{};
      // Labelled chrome controls across the command bar, pills, the phone
      // dock and the phone orientation bar.
      for (final l in [
        'Select', 'Pin', 'Hand', 'Zoom', 'Fit', 'Frame navigator', 'Pins,',
        'Steps', 'Share', 'Back from canvas', 'Share canvas', 'Add pin',
        'Previous frame', 'Next frame',
      ]) {
        for (final e
            in find.bySemanticsLabel(RegExp('^${RegExp.escape(l)}')).evaluate()) {
          sizes[l] = tester.getSize(find.byWidget(e.widget));
        }
      }
      // ignore: avoid_print
      print('CANVAS $tag $sizes');
      expect(sizes.keys, isNotEmpty);
      for (final e in sizes.entries) {
        expect(e.value.height,
            greaterThanOrEqualTo(phone ? 44 : 40),
            reason: e.key);
      }
      if (phone) {
        expect(find.text('Pricing board'), findsOneWidget);
        expect(find.textContaining('Canvas  r'), findsNothing);
        expect(find.textContaining('rev 3'), findsOneWidget);
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }

}
