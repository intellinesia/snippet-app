import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/attachment_model.dart';
import 'package:snippet/canvas/canvas_client.dart';
import 'package:snippet/canvas/canvas_desk.dart';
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
  Future<CanvasPin> createPin({
    required String frameId,
    String? elId,
    required double dx,
    required double dy,
    required String text,
    List<MessageAttachment> items = const [],
    String? idempotencyKey,
  }) async {
    final pin = CanvasPin(
        id: 'new-pin', frameId: frameId, dx: dx, dy: dy, text: text);
    pins.add(pin);
    return pin;
  }

  @override
  Future<List<CanvasOpBatch>> fetchOps({int since = 0}) async => [
        for (var rev = 1; rev <= 3; rev++)
          CanvasOpBatch(
              rev: rev,
              batchId: 'b$rev',
              author: 'sashy',
              label: 'Change $rev',
              ts: DateTime.now()),
      ];

  @override
  Future<CanvasSnapshot> fetchCanvas() async {
    final base = await super.fetchCanvas();
    return CanvasSnapshot(
        canvasId: base.canvasId, rev: 3, frames: base.frames);
  }

  @override
  Future<CanvasPin> patchPin(String pinId,
      {String? status,
      String? reply,
      String? text,
      List<MessageAttachment> items = const [],
      String? idempotencyKey}) async {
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

    await tester.tap(find.text('Pins 1'));
    await tester.pump();
    expect(find.text('Open 1'), findsOneWidget);
    expect(find.text('Resolved 1'), findsOneWidget);
    expect(find.text('Need spacing pass'), findsOneWidget);
    expect(find.text('Resolved copy pass'), findsNothing);
    expect(find.text('Reply'), findsNothing);

    await tester.tap(find.text('Resolved 1'));
    await tester.pump();
    expect(find.text('Resolved copy pass'), findsOneWidget);
    expect(find.text('Need spacing pass'), findsNothing);

    await tester.tap(find.text('Open 1'));
    await tester.pump();
    await tester.tap(find.text('Need spacing pass'));
    await tester.pumpAndSettle();
    expect(find.byType(CanvasThreadCard), findsOneWidget);
    await tester.enterText(
        find.byType(TextField).last, 'Tighten the hero spacing.');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('You: Tighten the hero spacing.'), findsOneWidget);

    await tester.tap(find.text('Resolve'));
    await tester.pumpAndSettle();
    expect(find.text('Resolved 2'), findsOneWidget);
    expect(find.text('Reopen'), findsOneWidget);
    semantics.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  for (final size in const [Size(1100, 700), Size(520, 700)]) {
    testWidgets('a pin note is written on the canvas at ${size.width}',
        (tester) async {
      final client = PinStateCanvasClient();
      await pumpCanvasState(tester, client, size: size);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.pump();
      expect(find.text('Click where the pin should go'), findsOneWidget);

      final at = Offset(size.width / 3, 250);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(CanvasComposer), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      final note = tester.getRect(find.byType(CanvasComposer));
      expect(note.left >= 0 && note.right <= size.width, isTrue);

      // Letters belong to the note, not to the canvas shortcuts.
      await tester.enterText(find.byType(TextField), 'Move this');
      for (final key in [
        LogicalKeyboardKey.keyV,
        LogicalKeyboardKey.keyF,
        LogicalKeyboardKey.slash,
      ]) {
        expect(await tester.sendKeyEvent(key), isFalse);
      }
      await tester.pump();
      expect(find.text('Find a frame'), findsNothing);

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(client.pins.last.text, 'Move this');
      expect(find.byType(CanvasComposer), findsNothing);
      // The keyboard is back on the canvas.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.pump();
      expect(find.text('Click where the pin should go'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a step shows on the canvas without changing it',
      (tester) async {
    await pumpCanvasState(tester, PinStateCanvasClient());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Steps'));
    await tester.pumpAndSettle();
    expect(find.textContaining('latest'), findsOneWidget);
    expect(find.text('Undo this step'), findsNothing);
    await tester.tap(find.text('Change 2'));
    await tester.pumpAndSettle();
    expect(find.text('Viewing step 2 of 3'), findsOneWidget);
    expect(find.text('Undo this step'), findsOneWidget);
    await tester.tap(find.text('Back to latest'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Viewing step'), findsNothing);
    // The latest step can be undone too.
    await tester.tap(find.text('Change 3'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Viewing step'), findsNothing);
    expect(find.text('Undo this step'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a narrow panel covers the canvas instead of squeezing it',
      (tester) async {
    await pumpCanvasState(tester, PinStateCanvasClient(),
        size: const Size(720, 700));
    await tester.pumpAndSettle();
    final before = tester.getRect(find.byType(CanvasMapDock));
    await tester.tap(find.text('Pins 1'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(CanvasPanel)),
        const Rect.fromLTRB(380, 48, 720, 700));
    expect(tester.getRect(find.byType(CanvasMapDock)), before);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(CanvasPanel), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Share copies the link and says to what', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpCanvasState(tester, PinStateCanvasClient());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next frame'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pump();
    expect(find.text('Link to Home copied'), findsOneWidget);
    expect(copied, contains('(canvas:'));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Link to Home copied'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('offline takes the place of the frame count', (tester) async {
    final client = OfflineAfterRefreshClient();
    addTearDown(client.close);
    await pumpCanvasState(tester, client);
    expect(find.text('2 frames'), findsOneWidget);

    client.reconnects.add(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.takeException(), isNull);
    expect(find.text('Offline, showing a saved copy'), findsOneWidget);
    expect(find.text('2 frames'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Canvas unavailable'), findsNothing,
        reason:
            'cached structure stays visible instead of blocking the canvas');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('loading is said in the header', (tester) async {
    await pumpCanvasState(tester, NeverLoadingCanvasClient());
    expect(tester.takeException(), isNull);
    expect(find.text('Loading frames'), findsOneWidget);
    expect(find.byType(DelayedSpinner), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('phone loading uses a static orientation-preserving skeleton',
      (tester) async {
    await pumpCanvasState(tester, NeverLoadingCanvasClient(),
        size: const Size(393, 852), platform: TargetPlatform.android);
    expect(tester.takeException(), isNull);
    expect(find.text('Rendering server frames'), findsOneWidget);
    expect(find.text('Static skeleton · no motion'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.byType(DelayedSpinner), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
