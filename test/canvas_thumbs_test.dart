import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/canvas/canvas_models.dart';
import 'package:snippet/canvas/canvas_painter.dart';
import 'package:snippet/canvas/canvas_screen.dart';
import 'package:snippet/theme.dart';

import 'canvas_layout_test.dart' show EmptyCanvasClient;

class ThumbClient extends EmptyCanvasClient {
  ThumbClient(this.png);

  final Uint8List png;
  final List<String> fetches = <String>[];
  final StreamController<CanvasRevEvent> events =
      StreamController<CanvasRevEvent>.broadcast();
  int rev = 3;
  int frameRev = 1;
  String theme = '';
  bool fail = false;
  Completer<void>? gate;

  @override
  Future<CanvasSnapshot> fetchCanvas() async => CanvasSnapshot(
        canvasId: 'c',
        rev: rev,
        theme: theme,
        frames: [
          CanvasFrame(
              id: 'a', title: 'A', x: 0, y: 0, w: 400, h: 400, rev: frameRev),
        ],
      );

  @override
  Future<Uint8List> fetchThumbPng(String frameId, double scale,
      {int? rev}) async {
    fetches.add('$frameId@$rev x$scale');
    await gate?.future;
    if (fail) throw StateError('render failed');
    return png;
  }

  @override
  Stream<CanvasRevEvent> get revEvents => events.stream;
}

InfiniteCanvasPainter _painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<InfiniteCanvasPainter>()
    .single;

ui.Image? _shown(WidgetTester tester) {
  final p = _painter(tester);
  return p.cache.bestAvailable('a',
      rev: canvasEffectiveRev(p.index.frameById('a')!, p.previewRev),
      theme: p.theme,
      preferredScale: 1,
      allowOlder: p.previewRev == null);
}

/// Image decoding needs real time; the queue and its timers need fake time.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<ThumbClient> _client(WidgetTester tester) async {
  final png = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFF00FF00), BlendMode.src);
    final image = await recorder.endRecording().toImage(400, 400);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  });
  final client = ThumbClient(png!);
  addTearDown(client.events.close);
  return client;
}

Future<void> _open(WidgetTester tester, ThumbClient client) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1100, 700);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: CanvasScreen(key: UniqueKey(), client: client, onClose: () {}),
  ));
  await _settle(tester);
}

Future<void> _zoom(WidgetTester tester, double scale) async {
  _painter(tester)
      .viewport
      .setPanZoom(tx: 300, ty: 200, scale: scale);
  await tester.pump();
}

void main() {
  testWidgets('previews show at every zoom and are downloaded once',
      (tester) async {
    final client = await _client(tester);
    await _open(tester, client);
    await _zoom(tester, 1);
    await _settle(tester);
    final loaded = client.fetches.length;

    for (final zoom in [0.6, 0.3, 0.19, 0.1, 0.04, 0.3, 1.0]) {
      await _zoom(tester, zoom);
      expect(_shown(tester), isNotNull, reason: 'at $zoom');
      expect(
          find.byWidgetPredicate((w) =>
              w is CustomPaint && w.painter is InfiniteCanvasPainter),
          paints..drawImageRect(),
          reason: 'at $zoom');
      await _settle(tester);
    }
    _painter(tester).viewport.panBy(const Offset(5000, 0));
    await _settle(tester);
    await _zoom(tester, 1);
    expect(_shown(tester), isNotNull);

    await _open(tester, client);
    await _zoom(tester, 1);
    await _settle(tester);
    expect(_shown(tester), isNotNull);
    expect(client.fetches.length, loaded, reason: '${client.fetches}');
  });

  testWidgets('an edit swaps the preview in place without a pan',
      (tester) async {
    final client = await _client(tester);
    await _open(tester, client);
    final before = _shown(tester);
    expect(before, isNotNull);

    client
      ..rev = 4
      ..frameRev = 4
      ..gate = Completer<void>()
      ..events.add(const CanvasRevEvent(rev: 4, frameIds: ['a']));
    await _settle(tester);
    expect(client.fetches.last, startsWith('a@4 '));
    expect(_shown(tester), same(before), reason: 'held while loading');

    client.gate!.complete();
    await _settle(tester);
    expect(_shown(tester), isNotNull);
    expect(_shown(tester), isNot(same(before)));
  });

  testWidgets('a theme edit reloads frames whose revision did not move',
      (tester) async {
    final client = await _client(tester);
    await _open(tester, client);
    client
      ..rev = 5
      ..theme = ':root{--sn-bg:#000}'
      ..events.add(const CanvasRevEvent(rev: 5, frameIds: ['a']));
    await _settle(tester);
    expect(client.fetches.last, startsWith('a@5 '));
  });

  testWidgets('a failed update drops the old render, then retries by itself',
      (tester) async {
    final client = await _client(tester);
    await _open(tester, client);
    client
      ..rev = 4
      ..frameRev = 4
      ..fail = true
      ..events.add(const CanvasRevEvent(rev: 4, frameIds: ['a']));
    await _settle(tester);
    expect(_shown(tester), isNull);

    client.fail = false;
    await tester.pump(const Duration(seconds: 15));
    await _settle(tester);
    expect(_shown(tester), isNotNull);
  });
}
