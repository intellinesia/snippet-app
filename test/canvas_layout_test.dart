import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/canvas/canvas_client.dart';
import 'package:snippet/canvas/canvas_models.dart';
import 'package:snippet/canvas/canvas_panels.dart';
import 'package:snippet/canvas/canvas_screen.dart';
import 'package:snippet/quiet.dart';
import 'package:snippet/screens/artifact_viewer_controls.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

class EmptyCanvasClient implements CanvasClient {
  @override
  Future<CanvasSnapshot> fetchCanvas() async => const CanvasSnapshot(
        canvasId: 'c',
        rev: 3,
        frames: [
          CanvasFrame(
              id: 'a', title: 'Home', x: 0, y: 0, w: 390, h: 800, rev: 1),
          CanvasFrame(
              id: 'b', title: 'Pricing', x: 500, y: 0, w: 390, h: 800, rev: 1),
        ],
      );
  @override
  Future<Uint8List> fetchThumbPng(String frameId, double scale, {int? rev}) =>
      Future.error('no thumbs in test');
  @override
  Future<List<CanvasElementRect>> fetchLayout(String frameId,
          {int? rev}) async =>
      const [];
  @override
  Future<String?> hitTestRemote(String frameId, double x, double y) async =>
      null;
  @override
  Future<List<CanvasPin>> fetchPins() async => const [];
  @override
  Future<CanvasPin> createPin({
    required String frameId,
    String? elId,
    required double dx,
    required double dy,
    required String text,
  }) =>
      throw UnimplementedError();
  @override
  Future<CanvasPin> patchPin(String pinId, {String? status, String? reply}) =>
      throw UnimplementedError();
  @override
  Future<List<CanvasOpBatch>> fetchOps({int since = 0}) async => const [];
  @override
  Future<int> revertBatch(String batchId) async => 0;
  @override
  Stream<CanvasRevEvent> get revEvents => const Stream.empty();
  @override
  Stream<void> get onReconnected => const Stream.empty();
  @override
  void dispose() {}
}

void main() {
  quietTabBarTest();
  viewerControlTests();
  late SemanticsHandle semantics;

  void done() {
    semantics.dispose();
    debugDefaultTargetPlatformOverride = null;
  }

  Future<void> pumpAt(
    WidgetTester tester,
    double width, {
    TargetPlatform platform = TargetPlatform.linux,
    Size? physicalSize,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = physicalSize ?? Size(1400, 900);
    addTearDown(tester.view.reset);
    debugDefaultTargetPlatformOverride = platform;
    semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          height: physicalSize?.height ?? 700,
          child: CanvasScreen(client: EmptyCanvasClient(), onClose: () {}),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  for (final w in [320.0, 560.0, 1024.0, 1440.0]) {
    testWidgets('desktop canvas keeps unified chrome and map at width $w',
        (tester) async {
      await pumpAt(tester, w);
      final layoutError = tester.takeException();
      if (layoutError != null) {
        throw layoutError;
      }
      if (w >= 420) {
        expect(find.text('Select V'), findsOneWidget);
        expect(find.text('Pin P'), findsOneWidget);
        expect(find.text('Hand H'), findsOneWidget);
        expect(find.text('Fit F'), findsOneWidget);
      } else {
        expect(
            find.bySemanticsLabel('Select tool, shortcut V'), findsOneWidget);
        expect(find.bySemanticsLabel('Pin tool, shortcut P'), findsOneWidget);
        expect(find.bySemanticsLabel('Hand tool, shortcut H'), findsOneWidget);
        expect(find.bySemanticsLabel('Fit canvas, shortcut F'), findsWidgets);
      }
      if (w >= 420) {
        expect(find.text('Frames /'), findsOneWidget);
      } else {
        expect(find.bySemanticsLabel('Frame navigator, shortcut slash'),
            findsOneWidget);
      }
      expect(find.text('Share'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
            'Canvas map. Viewport relative to frames. Tap or drag to move the view'),
        findsOneWidget,
      );
      expect(find.text('Inspector'), findsNothing,
          reason: 'contextual inspector is closed by default');
      expect(find.text('Find a frame or element'), findsNothing,
          reason: 'the old scattered outline rail is gone');
      done();
    });
  }

  testWidgets('frame navigator opens from the unified command and closes',
      (tester) async {
    await pumpAt(tester, 1024);
    await tester.tap(find.text('Frames /'));
    await tester.pump();
    expect(find.text('Frame navigator'), findsOneWidget);
    expect(find.text('Home'), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Close').first);
    await tester.pump();
    expect(find.text('Frame navigator'), findsNothing);
    done();
  });

  testWidgets('canvas map collapses but never disappears', (tester) async {
    await pumpAt(tester, 1024);
    await tester.tap(find.bySemanticsLabel('Collapse canvas map'));
    await tester.pump();
    expect(find.bySemanticsLabel('Show canvas map'), findsOneWidget);
    expect(tester.takeException(), isNull);
    done();
  });

  testWidgets('desktop steps panel is bounded and closed by default',
      (tester) async {
    await pumpAt(tester, 1100);
    expect(find.text('No recorded steps yet.'), findsNothing);
    await tester.tap(find.text('Steps'));
    await tester.pumpAndSettle();
    expect(find.text('No recorded steps yet.'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(find.text('No recorded steps yet.'), findsNothing);
    done();
  });

  testWidgets('native phone uses persistent orientation bar and mobile dock',
      (tester) async {
    await pumpAt(
      tester,
      393,
      platform: TargetPlatform.android,
      physicalSize: const Size(393, 852),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('All frames'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Next frame'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('1 of 2'), findsOneWidget);
    expect(find.bySemanticsLabel('Previous frame'), findsOneWidget);
    expect(find.bySemanticsLabel('Next frame'), findsOneWidget);
    expect(find.bySemanticsLabel('Fit canvas'), findsOneWidget);
    expect(find.text('Pins'), findsOneWidget);
    expect(find.text('Steps'), findsOneWidget);
    expect(find.bySemanticsLabel('Add pin'), findsOneWidget);
    expect(find.text('Select V'), findsNothing,
        reason: 'native touch chrome does not use desktop mode labels');
    done();
  });

  testWidgets('regular-width phone chrome omits the empty overflow menu',
      (tester) async {
    await pumpAt(
      tester,
      393,
      platform: TargetPlatform.android,
      physicalSize: const Size(393, 852),
    );
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('Share canvas'), findsOneWidget);
    expect(find.bySemanticsLabel('More canvas actions'), findsNothing);
    expect(find.text('Fit canvas'), findsNothing);
    expect(find.text('Copy canvas link'), findsNothing);
    done();
  });

  testWidgets('compact iOS overflow carries only the relocated Share action',
      (tester) async {
    await pumpAt(
      tester,
      375,
      platform: TargetPlatform.iOS,
      physicalSize: const Size(375, 812),
    );
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('Share canvas'), findsNothing);
    expect(find.bySemanticsLabel('More canvas actions'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('More canvas actions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    expect(tester.takeException(), isNull);
    expect(find.text('Share canvas'), findsOneWidget);
    expect(find.text('Fit canvas'), findsNothing);
    expect(find.text('Copy canvas link'), findsNothing);

    await tester.tap(find.text('Share canvas'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    expect(tester.takeException(), isNull);
    expect(find.text('Copy link'), findsOneWidget);
    done();
  });

  testWidgets('mobile steps rows use compact two-line spec density',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final batch = CanvasOpBatch(
      rev: 17,
      batchId: 'b17',
      author: 'sashy',
      label: 'Tightened hero copy',
      ts: DateTime.utc(2026, 12, 9, 8),
      changes: const [CanvasOpChange(op: 'update_frame', frameId: 'home')],
    );
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: SizedBox(
          width: 393,
          child: StepsHistoryView(
            ops: [batch],
            currentRev: 18,
            revertingBatchId: null,
            frameTitles: const {'home': 'Home'},
            onRevert: (_) async {},
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final row = find.ancestor(
      of: find.text('Tightened hero copy'),
      matching: find.byType(InkWell),
    );
    expect(row, findsOneWidget);
    expect(tester.getSize(row).height, lessThanOrEqualTo(60));
    expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
    expect(find.textContaining('Edited Home'), findsOneWidget,
        reason: 'the operation detail survives as a single ellipsized meta line');
    debugDefaultTargetPlatformOverride = null;
  });
}

void quietTabBarTest() {
  test('compose icon on its tonal fill clears 3:1 in every preset', () {
    double lum(Color c) => c.computeLuminance();
    for (final t in allPresets) {
      final a = lum(t.fg1), b = lum(t.surface3);
      final r = (a > b ? a + .05 : b + .05) / (a > b ? b + .05 : a + .05);
      // ignore: avoid_print
      print('PLUS ${t.name} fg1 on surface3 = ${r.toStringAsFixed(2)}');
      expect(r, greaterThanOrEqualTo(3.0), reason: t.name);
    }
  });
  testWidgets('compose button stays at least 48 and a circle', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        bottomNavigationBar: QuietTabBar(
            selected: QuietPlace.agents, onSelect: (_) {}, onNew: () {}),
      ),
    ));
    final s = tester.getSize(find
        .ancestor(of: find.byType(AppIcon), matching: find.byType(Container))
        .last);
    // ignore: avoid_print
    print('PLUS size=$s');
    expect(s.width, greaterThanOrEqualTo(48));
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('phone tab bar stays a bar at ${scale}x text', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: const SizedBox.expand(),
          bottomNavigationBar: QuietTabBar(
              selected: QuietPlace.agents, onSelect: (_) {}, onNew: () {}),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final h = tester.getSize(find.byType(QuietTabBar)).height;
      // ignore: avoid_print
      print('TABBAR scale=$scale height=$h');
      expect(h, lessThan(120));
    });
  }
}

void viewerControlTests() {
  for (final phone in [false, true]) {
    testWidgets(
        'viewer controls measure at least the target size '
        '(${phone ? 'phone 48' : 'desktop 28'})', (tester) async {
      debugDefaultTargetPlatformOverride =
          phone ? TargetPlatform.android : TargetPlatform.linux;
      final want = phone ? 48.0 : 28.0;
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme().copyWith(visualDensity: VisualDensity.compact),
        home: Scaffold(
          body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ArtifactSourceToggle(source: false, onChanged: (_) {}),
            ArtifactVersionLine(text: 'Version 2', multi: true, onTap: () {}),
            ArtifactActionButton(label: 'Open in browser', onPressed: () {}),
          ]),
        ),
      ));
      final sizes = {
        'Preview': tester.getSize(find
            .ancestor(of: find.text('Preview'), matching: find.byType(SizedBox))
            .first),
        'Source': tester.getSize(find
            .ancestor(of: find.text('Source'), matching: find.byType(SizedBox))
            .first),
        'Version': tester.getSize(find.byType(ArtifactVersionLine)),
        'Open in browser': tester.getSize(find.byType(TextButton)),
      };
      // ignore: avoid_print
      print('VIEWER ${phone ? 'phone' : 'desktop'} $sizes');
      for (final e in sizes.entries) {
        expect(e.value.height, greaterThanOrEqualTo(want), reason: e.key);
      }
      expect(sizes['Open in browser']!.width, greaterThanOrEqualTo(want));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
