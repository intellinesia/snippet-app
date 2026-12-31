import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/attachment_model.dart';
import 'package:snippet/canvas/canvas_desk.dart';
import 'package:snippet/canvas/canvas_models.dart';
import 'package:snippet/canvas/canvas_threads.dart';

import 'canvas_layout_test.dart' show EmptyCanvasClient;
import 'canvas_redesign_states_test.dart' show pumpCanvasState;

Map<String, dynamic> _say(String who, String text) => {
      'author': {'kind': who == 'user' ? 'user' : 'agent', 'id': who},
      'text': text,
      'ts': 1766500000,
    };

CanvasPin _pin(String id, List<Map<String, dynamic>> said,
        {String status = 'open',
        List<Map<String, dynamic>>? options,
        String frame = 'a',
        double dy = 0.2}) =>
    CanvasPin.fromJson({
      'id': id,
      'frame_id': frame,
      'dx': 0.5,
      'dy': dy,
      'text': said.first['text'],
      'author': said.first['author'],
      'status': status,
      'comments': said,
      if (options != null) 'options': options,
    });

final _checkout = _pin('q1', [
  _say('mobile-design', 'Which checkout should we build?')
], options: [
  {'label': 'One page', 'sub': 'Fewer steps.', 'ref': 'a', 'recommended': true},
  {'label': 'Three steps', 'ref': 'canvas:c/b@1'},
]);
final _photo =
    _pin('q2', [_say('mobile-design', 'Can this photo go?')], dy: 0.6);

class _Threads extends EmptyCanvasClient {
  _Threads([List<CanvasPin> start = const []]) : pins = [...start];
  final List<CanvasPin> pins;
  final sent = <String>[];
  bool down = false;

  void put(CanvasPin pin) {
    pins
      ..removeWhere((p) => p.id == pin.id)
      ..add(pin);
  }

  @override
  Future<List<CanvasPin>> fetchPins() async => [...pins];

  @override
  Future<CanvasPin> createPin(
      {required String frameId,
      String? elId,
      required double dx,
      required double dy,
      required String text,
      List<MessageAttachment> items = const [],
      String? idempotencyKey}) async {
    if (down) throw StateError('offline');
    final pin = _pin('mine', [_say('user', text)]);
    pins.add(pin);
    return pin;
  }

  @override
  Future<CanvasPin> patchPin(String pinId,
      {String? status,
      String? reply,
      String? text,
      List<MessageAttachment> items = const [],
      String? idempotencyKey}) async {
    if (down) throw StateError('offline');
    final i = pins.indexWhere((p) => p.id == pinId);
    final p = pins[i];
    if (reply != null) sent.add(reply);
    return pins[i] = CanvasPin(
        id: p.id,
        frameId: p.frameId,
        dx: p.dx,
        dy: p.dy,
        text: text ?? p.text,
        status: status ?? p.status,
        options: p.options,
        comments: [
          CanvasComment(
              kind: p.comments.first.kind,
              author: p.comments.first.author,
              text: text ?? p.text),
          ...p.comments.skip(1),
          if (reply != null)
            CanvasComment(kind: 'user', author: 'You', text: reply),
        ]);
  }
}

Future<void> _open(WidgetTester t, _Threads client,
    {Size size = const Size(1100, 700)}) async {
  await pumpCanvasState(t, client, size: size);
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('whose turn it is follows who spoke last', () {
    CanvasThread of(List<Map<String, dynamic>> said) =>
        CanvasThread(_pin('p', said));
    final asked = of([_say('user', 'Can people pay?')]);
    expect((asked.waiting, asked.needsYou), (true, false));
    final answered =
        of([_say('user', 'Can people pay?'), _say('sashy', 'Yes.')]);
    expect(answered.state, 'Sashy answered');
    final yours = of([_say('sashy', 'Which one?')]);
    expect(yours.needsYou, isTrue);
    expect(of([_say('sashy', 'Which one?'), _say('user', 'A')]).needsYou,
        isFalse);
    expect(
        of([
          _say('sashy', 'Which one?'),
          _say('user', 'A'),
          _say('sashy', 'Thanks.')
        ]).needsYou,
        isFalse);
    expect(of([_say('sashy', 'I moved this.')]).needsYou, isFalse);
    expect(readsAsQuestion('See https://x.test/?a=1'), isFalse);
    expect(readsAsQuestion('Wider? It looks cramped'), isTrue);
  });

  test('an answer is new until read, and old ones are not new', () async {
    final before = _pin('old', [_say('user', 'Why?'), _say('sashy', 'So.')]);
    final memory = CanvasPinMemory('c');
    await memory.load();
    memory.settle([before]);
    expect(memory.look(memory.thread(before)), CanvasPinLook.question);

    final fresh = _pin('new', [_say('user', 'Why?'), _say('sashy', 'So.')]);
    memory.settle([before, fresh]);
    expect(memory.look(memory.thread(fresh)), CanvasPinLook.answered);
    memory.markRead(memory.thread(fresh));
    await pumpEventQueue();

    final later = CanvasPinMemory('c');
    await later.load();
    later.settle([before, fresh]);
    expect(later.look(later.thread(fresh)), CanvasPinLook.question);
  });

  testWidgets('a question is asked at a spot, waits and is answered',
      (t) async {
    final client = _Threads();
    await _open(t, client);
    await t.sendKeyEvent(LogicalKeyboardKey.keyP);
    await t.pump();
    // No mouse: the pin starts on the canvas, arrows move it, Enter places it.
    for (final key in [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight
    ]) {
      await t.sendKeyEvent(key);
    }
    await t.tapAt(const Offset(480, 300));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    expect(find.text('Add'), findsOneWidget);
    expect(primaryFocus?.context?.findAncestorWidgetOfExactType<TextField>(),
        isNotNull,
        reason: 'typing works at once');
    await t.enterText(find.byType(TextField), 'Can people pay?');
    await t.pump();
    expect(find.text('Ask'), findsOneWidget);

    client.down = true;
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text("Couldn't send. Your words are still here."),
        findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byType(CanvasComposer), findsNothing);

    client.down = false;
    await t.tapAt(const Offset(480, 300));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    expect(find.text('Can people pay?'), findsOneWidget, reason: 'words kept');
    await t.tap(find.text('Ask'));
    await t.pumpAndSettle();
    expect(find.text('Waiting for an answer'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);

    client.put(_pin('mine', [
      _say('user', 'Can people pay?'),
      _say('mobile-design', 'Yes, with an email.'),
    ]));
    await t.pump(const Duration(seconds: 16));
    await t.pumpAndSettle();
    expect(find.text('Mobile Design answered'), findsOneWidget);
    expect(find.text('Mobile Design: Yes, with an email.'), findsOneWidget);
    expect(t.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final size in const [Size(1100, 700), Size(520, 700)]) {
    testWidgets('an agent is answered on the canvas at ${size.width}',
        (t) async {
      final client = _Threads([_checkout, _photo]);
      await _open(t, client, size: size);
      expect(find.byType(CanvasAnswerCard), findsOneWidget,
          reason: 'opens by itself');
      expect(
          find.descendant(
              of: find.byType(CanvasAnswerCard), matching: find.text('1 of 2')),
          findsOneWidget);
      expect(find.text("Mobile Design's pick"), findsOneWidget);
      expect(find.bySemanticsLabel('2 to answer'), findsOneWidget);
      final card = t.getRect(find.byType(CanvasAnswerCard));
      expect(card.left >= 0 && card.right <= size.width, isTrue);
      expect(card.bottom <= size.height, isTrue);

      // Nothing chosen: Send does nothing.
      await t.tap(find.text('Send'));
      await t.pump();
      expect(client.sent, isEmpty);

      await t.tap(find.text('B. Three steps'));
      await t.pump();
      client.down = true;
      await t.tap(find.text('Send'));
      await t.pumpAndSettle();
      expect(find.text("Couldn't send your answer"), findsOneWidget);
      client.down = false;
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(client.sent, ['B. Three steps']);
      expect(find.text('Answered'), findsOneWidget);
      expect(find.bySemanticsLabel('1 to answer'), findsOneWidget);

      await t.tap(find.text('Change answer'));
      await t.pumpAndSettle();
      // Its own words replace the choice.
      await t.enterText(find.byType(TextField), 'A, delivery first');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(client.sent.last, 'A, delivery first');

      await t.tap(find.text('Next question'));
      await t.pumpAndSettle();
      expect(find.text('Can this photo go?'), findsOneWidget);
      await t.tap(find.text('Let Mobile Design decide'));
      await t.pumpAndSettle();
      expect(client.sent.last, 'You decide.');
      expect(find.textContaining('to answer'), findsNothing);
      expect(t.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('N goes to a question and the keyboard answers it', (t) async {
    final client = _Threads([_checkout]);
    await _open(t, client);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byType(CanvasAnswerCard), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.keyN);
    await t.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
    }
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(client.sent, ['B. Three steps']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the panel puts your questions first and opens them there',
      (t) async {
    final client = _Threads([
      _pin('note', [_say('user', 'Make it smaller.')]),
      _checkout,
    ]);
    await _open(t, client);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.tap(find.bySemanticsLabel('1 to answer'));
    await t.pumpAndSettle();
    final yours = t.getTopLeft(find.text('Which checkout should we build?'));
    final note = t.getTopLeft(find.text('Make it smaller.'));
    expect(yours.dy, lessThan(note.dy));
    await t.tap(find.text('Which checkout should we build?'));
    await t.pumpAndSettle();
    expect(find.byType(CanvasAnswerCard), findsOneWidget);
    expect(find.byType(CanvasPinsList), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a resolved pin leaves the canvas when its card closes',
      (t) async {
    final client = _Threads([
      _pin('note', [_say('user', 'Make it smaller.')]),
    ]);
    final semantics = t.ensureSemantics();
    await _open(t, client);
    await t.tap(find.text('Pins 1'));
    await t.pumpAndSettle();
    await t.tap(find.text('Make it smaller.'));
    await t.pumpAndSettle();
    await t.tap(find.text('Resolve'));
    await t.pumpAndSettle();
    expect(find.text('Reopen'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(
        find.semantics.byLabel(RegExp('^Pin 1, resolved')).evaluate(), isEmpty);
    semantics.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
