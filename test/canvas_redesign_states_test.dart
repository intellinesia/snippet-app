import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/canvas/canvas_client.dart';
import 'package:snippet/canvas/canvas_models.dart';
import 'package:snippet/canvas/canvas_screen.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show DelayedSpinner;

import 'canvas_layout_test.dart' show EmptyCanvasClient;

class PinStateCanvasClient extends EmptyCanvasClient {
  final List<CanvasPin> pins = [
    const CanvasPin(
      id: 'open-pin',
      frameId: 'a',
      dx: 0.3,
      dy: 0.2,
      text: 'Need spacing pass',
      author: 'sashy',
    ),
    const CanvasPin(
      id: 'resolved-pin',
      frameId: 'b',
      dx: 0.6,
      dy: 0.5,
      text: 'Resolved copy pass',
      status: 'resolved',
      author: 'acra',
    ),
  ];

  @override
  Future<List<CanvasPin>> fetchPins() async => List.unmodifiable(pins);

  @override
  Future<CanvasPin> patchPin(String pinId,
      {String? status, String? reply}) async {
    final index = pins.indexWhere((pin) => pin.id == pinId);
    if (index < 0) throw StateError('missing pin');
    final updated = pins[index].copyWith(status: status, reply: reply);
    pins[index] = updated;
    return updated;
  }
}

class OfflineAfterRefreshClient extends EmptyCanvasClient {
  final StreamController<void> reconnects = StreamController<void>.broadcast();
  int _loads = 0;

  @override
  Future<CanvasSnapshot> fetchCanvas() async {
    _loads++;
    if (_loads == 1) return super.fetchCanvas();
    throw TimeoutException('offline in test');
  }

  @override
  Stream<void> get onReconnected => reconnects.stream;

  Future<void> close() => reconnects.close();
}

class NeverLoadingCanvasClient extends EmptyCanvasClient {
  final Completer<CanvasSnapshot> pending = Completer<CanvasSnapshot>();
  @override
  Future<CanvasSnapshot> fetchCanvas() => pending.future;
}

Iterable<String> _semanticsLabels(SemanticsNode node) sync* {
  yield node.getSemanticsData().label;
  for (final child in node
      .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) {
    yield* _semanticsLabels(child);
  }
}

bool _hasSemanticsLabel(WidgetTester tester, String label) {
  final view = tester.view;
  final rv = tester.binding.renderViews
      .firstWhere((r) => r.flutterView == view);
  final root = rv.owner?.semanticsOwner?.rootSemanticsNode;
  return root != null && _semanticsLabels(root).contains(label);
}

Future<void> pumpCanvasState(
  WidgetTester tester,
  CanvasClient client, {
  Size size = const Size(1100, 700),
  TargetPlatform platform = TargetPlatform.linux,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  debugDefaultTargetPlatformOverride = platform;
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: CanvasScreen(client: client, onClose: () {}),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 120));
}

void main() {
  testWidgets('desktop pins filter, inline thread, and reply composer work',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpCanvasState(tester, PinStateCanvasClient());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      _hasSemanticsLabel(tester,
          'Frame Home, 390 by 800 pixels, server render pending, 1 open pin'),
      isTrue,
      reason: 'frames announce title, dimensions, render state, and open pins',
    );

    await tester.tap(find.text('Pins 2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('Open 1'), findsOneWidget);
    expect(find.text('Resolved 1'), findsOneWidget);
    expect(find.text('Need spacing pass'), findsOneWidget);
    expect(find.text('Resolved copy pass'), findsNothing);

    await tester.tap(find.text('Resolved 1'));
    await tester.pump();
    expect(find.text('Resolved copy pass'), findsOneWidget);
    expect(find.text('Need spacing pass'), findsNothing);

    await tester.tap(find.text('Open 1'));
    await tester.pump();
    await tester.tap(find.text('Need spacing pass'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    expect(tester.takeException(), isNull);
    expect(find.text('The agent receives'), findsOneWidget);
    expect(find.text('Reply to pin'), findsOneWidget);
    expect(find.text('Post'), findsOneWidget);

    await tester.enterText(
        find.byType(TextField).last, 'Tighten the hero spacing.');
    await tester.tap(find.text('Post'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('You: Tighten the hero spacing.'), findsWidgets);
    semantics.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'refresh failure over a loaded canvas is a non-blocking offline state',
      (tester) async {
    final client = OfflineAfterRefreshClient();
    addTearDown(client.close);
    await pumpCanvasState(tester, client);
    expect(find.text('Offline · showing saved canvas'), findsNothing);

    client.reconnects.add(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.takeException(), isNull);
    expect(find.text('Offline · showing saved canvas'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Canvas unavailable'), findsNothing,
        reason:
            'cached structure stays visible instead of blocking the canvas');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('loading uses a static orientation-preserving skeleton',
      (tester) async {
    await pumpCanvasState(tester, NeverLoadingCanvasClient());
    expect(tester.takeException(), isNull);
    expect(find.text('Rendering server frames'), findsOneWidget);
    expect(find.text('Static skeleton · no motion'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.byType(DelayedSpinner), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
