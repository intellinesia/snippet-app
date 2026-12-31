import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/attachment_model.dart';
import 'package:snippet/canvas/canvas_client.dart';
import 'package:snippet/canvas/canvas_models.dart';
import 'package:snippet/canvas/canvas_screen.dart';
import 'package:snippet/theme.dart';

const _shotKey = ValueKey('canvas-redesign-shot');

class CaptureCanvasClient implements CanvasClient {
  final List<CanvasPin> _pins = [
    const CanvasPin(
        id: 'p1',
        frameId: 'home',
        dx: 0.28,
        dy: 0.20,
        text: 'Check hero spacing',
        author: 'sashy'),
    const CanvasPin(
        id: 'p2',
        frameId: 'pricing',
        dx: 0.62,
        dy: 0.46,
        text: 'Resolved copy pass',
        status: 'resolved',
        author: 'acra'),
  ];

  @override
  Future<CanvasSnapshot> fetchCanvas() async => const CanvasSnapshot(
        canvasId: 'c',
        rev: 18,
        frames: [
          CanvasFrame(
              id: 'home', title: 'Home', x: 0, y: 0, w: 390, h: 800, rev: 4),
          CanvasFrame(
              id: 'pricing',
              title: 'Pricing',
              x: 510,
              y: 20,
              w: 390,
              h: 800,
              rev: 3),
          CanvasFrame(
              id: 'checkout',
              title: 'Checkout',
              x: 1020,
              y: 80,
              w: 390,
              h: 800,
              rev: 2),
        ],
      );
  @override
  Future<Uint8List> fetchThumbPng(String frameId, double scale, {int? rev}) =>
      Future.error('no server bitmap in test');
  @override
  Future<List<CanvasElementRect>> fetchLayout(String frameId,
          {int? rev}) async =>
      const [];
  @override
  Future<String?> hitTestRemote(String frameId, double x, double y) async =>
      null;
  @override
  Future<List<CanvasPin>> fetchPins() async => List.unmodifiable(_pins);

  @override
  Future<CanvasPin> createPin(
          {required String frameId,
          String? elId,
          required double dx,
          required double dy,
          required String text,
          List<MessageAttachment> items = const [],
          String? idempotencyKey}) =>
      throw UnimplementedError();
  @override
  Future<CanvasPin> patchPin(String pinId,
      {String? status,
      String? reply,
      String? text,
      List<MessageAttachment> items = const [],
      String? idempotencyKey}) async {
    final index = _pins.indexWhere((pin) => pin.id == pinId);
    if (index < 0) throw StateError('missing pin');
    final updated = _pins[index].copyWith(status: status, reply: reply);
    _pins[index] = updated;
    return updated;
  }

  @override
  Future<List<CanvasOpBatch>> fetchOps({int since = 0}) async => [
        CanvasOpBatch(
          rev: 18,
          batchId: 'b18',
          author: 'sashy',
          label: 'Tighten checkout hierarchy',
          ts: DateTime.utc(2026, 12, 9, 8, 52),
          changes: const [
            CanvasOpChange(op: 'update_frame', frameId: 'checkout'),
          ],
        ),
        CanvasOpBatch(
          rev: 17,
          batchId: 'b17',
          author: 'acra',
          label: 'Revise pricing cards',
          ts: DateTime.utc(2026, 12, 9, 8, 43),
          changes: const [
            CanvasOpChange(op: 'update_frame', frameId: 'pricing'),
          ],
        ),
        CanvasOpBatch(
          rev: 16,
          batchId: 'b16',
          author: 'snippet',
          label: 'Move hero media',
          ts: DateTime.utc(2026, 12, 9, 8, 31),
          changes: const [
            CanvasOpChange(op: 'update_frame', frameId: 'home'),
          ],
        ),
      ];
  @override
  Future<int> revertBatch(String batchId) async => 0;
  @override
  Stream<CanvasRevEvent> get revEvents => const Stream.empty();
  @override
  Stream<void> get onReconnected => const Stream.empty();
  @override
  void dispose() {}
}

class LoadingCaptureClient extends CaptureCanvasClient {
  final Completer<CanvasSnapshot> _pending = Completer<CanvasSnapshot>();
  @override
  Future<CanvasSnapshot> fetchCanvas() => _pending.future;
  @override
  Future<List<CanvasPin>> fetchPins() async => const [];
  @override
  Future<List<CanvasOpBatch>> fetchOps({int since = 0}) async => const [];
}

class EmptyCaptureClient extends CaptureCanvasClient {
  @override
  Future<CanvasSnapshot> fetchCanvas() async =>
      const CanvasSnapshot(canvasId: 'c', rev: 0, frames: []);
  @override
  Future<List<CanvasPin>> fetchPins() async => const [];
  @override
  Future<List<CanvasOpBatch>> fetchOps({int since = 0}) async => const [];
}

class ErrorCaptureClient extends CaptureCanvasClient {
  @override
  Future<CanvasSnapshot> fetchCanvas() async =>
      throw TimeoutException('capture offline');
  @override
  Future<List<CanvasPin>> fetchPins() async => const [];
  @override
  Future<List<CanvasOpBatch>> fetchOps({int since = 0}) async => const [];
}

class OfflineAfterRefreshClient extends CaptureCanvasClient {
  final StreamController<void> reconnects = StreamController<void>.broadcast();
  int _fetches = 0;

  @override
  Future<CanvasSnapshot> fetchCanvas() async {
    _fetches++;
    if (_fetches == 1) return super.fetchCanvas();
    throw StateError('connection lost');
  }

  @override
  Stream<void> get onReconnected => reconnects.stream;

  Future<void> close() => reconnects.close();
}

Future<void> writeShot(WidgetTester tester, String dir, String name) async {
  await tester.runAsync(() async {
    await Directory(dir).create(recursive: true);
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png')
        .writeAsBytesSync(bytes!.buffer.asUint8List(), flush: true);
    image.dispose();
  });
}

Future<void> pumpCanvas(
  WidgetTester tester,
  Size size, {
  TargetPlatform platform = TargetPlatform.linux,
  CanvasClient? client,
  double textScale = 1.0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  debugDefaultTargetPlatformOverride = platform;
  await tester.pumpWidget(RepaintBoundary(
    key: _shotKey,
    child: MaterialApp(
      key: ValueKey(
          'capture-app-$platform-${size.width}x${size.height}-$textScale-${client?.runtimeType ?? CaptureCanvasClient}'),
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: CanvasScreen(
            key: ValueKey('canvas-$platform-${size.width}-$textScale'),
            client: client ?? CaptureCanvasClient(),
            onClose: () {},
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 120));
}

void main() {
  testWidgets('write desktop redesign captures', (tester) async {
    const dir = String.fromEnvironment('SHOT_DIR');
    if (dir.isEmpty) return;
    final semantics = tester.ensureSemantics();
    await pumpCanvas(tester, const Size(1440, 900));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-desktop-wide');

    for (var i = 0; i < 7; i++) {
      await tester.tap(find.bySemanticsLabel('Zoom out'));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await writeShot(tester, dir, 'canvas-desktop-orient');
    await tester.tap(find.bySemanticsLabel('Fit canvas, shortcut F'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(300, 400));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Copy link'), findsOneWidget);
    await writeShot(tester, dir, 'canvas-desktop-inspector');

    await tester.tap(find.text('Pins 2'));
    await tester.pump(const Duration(milliseconds: 80));
    await writeShot(tester, dir, 'canvas-desktop-pins');

    await tester.tap(find.text('Check hero spacing'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-desktop-pin-thread');

    await tester.tap(find.text('Steps'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await writeShot(tester, dir, 'canvas-desktop-steps');

    await tester.tap(find.text('Revise pricing cards'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-desktop-step-preview');

    await tester.tap(find.text('Revert').at(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.text('Revert step?'), findsOneWidget);
    await writeShot(tester, dir, 'canvas-desktop-revert-guard');

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    await pumpCanvas(tester, const Size(1024, 700));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-desktop-compact');

    await pumpCanvas(tester, const Size(1024, 700),
        client: LoadingCaptureClient());
    await writeShot(tester, dir, 'canvas-desktop-loading');

    await pumpCanvas(tester, const Size(1024, 700),
        client: EmptyCaptureClient());
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-desktop-empty');

    await pumpCanvas(tester, const Size(1024, 700),
        client: ErrorCaptureClient());
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-desktop-error');

    final offline = OfflineAfterRefreshClient();
    addTearDown(offline.close);
    await pumpCanvas(tester, const Size(1024, 700), client: offline);
    expect(tester.takeException(), isNull);
    offline.reconnects.add(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-desktop-offline');

    await pumpCanvas(
      tester,
      const Size(393, 852),
      platform: TargetPlatform.android,
    );
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-mobile-android');

    await tester.tap(find.widgetWithText(InkWell, 'Pins 2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 430));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-mobile-android-pins-sheet');

    await tester.tap(find.text('Check hero spacing'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(tester.takeException(), isNull);
    await tester.enterText(
        find.byType(TextField).last, 'Try review-history copy in the hero.');
    await tester.tap(find.text('Post'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-mobile-android-pin-thread');

    await tester.tap(find.byType(IconButton).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.tap(find.bySemanticsLabel('Share canvas'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-mobile-android-share-sheet');

    await tester.tap(find.byType(IconButton).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.tap(find.text('Steps'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-mobile-android-steps-sheet');

    await tester.tap(find.byType(IconButton).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    await pumpCanvas(
      tester,
      const Size(393, 852),
      platform: TargetPlatform.iOS,
    );
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-mobile-ios');

    await pumpCanvas(
      tester,
      const Size(375, 812),
      platform: TargetPlatform.iOS,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.bySemanticsLabel('More canvas actions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-mobile-ios-compact-share-menu');

    await pumpCanvas(
      tester,
      const Size(393, 852),
      platform: TargetPlatform.android,
      textScale: 1.6,
    );
    expect(tester.takeException(), isNull);
    await writeShot(tester, dir, 'canvas-mobile-android-large-text');

    debugDefaultTargetPlatformOverride = null;
    semantics.dispose();
  });
}
