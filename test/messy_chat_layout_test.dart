import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/reader/agent_notes.dart' show FaceDot, NoteTag;
import 'package:snippet/desk/reader/artifact_stack.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/screens/artifact_viewer.dart' show ArtifactRow;
import 'package:snippet/desk/reader/work_log.dart'
    show RunTag, StepDot, WorkFold, kNoteKind;
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/messy_chat.dart';

// The messy chat, measured: no old step rows, no outline at rest, one line
// of work per message, and every note's icon and words on the chat's grid.

void main() {
  late List<_Socket> sockets;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    sockets = [];
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      final s = _Socket(uri);
      sockets.add(s);
      return s;
    };
  });
  tearDown(() => DaemonClient.wsConnector = null);

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester t,
      {double width = 1100, bool ended = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 6000);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: SessionScreen(
        client: DaemonClient('https://messy.invalid', 't'),
        sessionId: 'polish',
        title: 'Desktop sidebar polish',
        embedded: true,
        live: true,
      ),
    ));
    await settle(t);
    for (final s in sockets) {
      if (s.closed || !s.uri.path.contains('attach')) continue;
      s.add({
        'wire': 'snapshot',
        'session_id': 'polish',
        'status': 'running',
        'events': [
          ...messyChat(),
          if (ended) ...[
            {
              'kind': 'tool_result',
              'tool_name': 'bash',
              'result': {
                'data': {
                  'exit_code': 0,
                  'stdout': 'Built app-arm64-v8a-release.apk'
                }
              }
            },
            {'kind': 'assistant_text', 'text': 'The APK is built.'},
          ],
        ],
      });
    }
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets('once the run ends, its group is one line beside the message',
      (t) async {
    await show(t, ended: true);
    expect(find.byType(WorkFold), findsNothing);
    expect(find.text('Running flutter build'), findsNothing);
    final last = t.getRect(find.text('The APK is built.'));
    final beside = [
      ...find.byType(RunTag).evaluate(),
      ...find.byType(NoteTag).evaluate(),
    ]
        .map((e) => t.getRect(find.byWidget(e.widget)))
        .where((r) => r.top < last.bottom + 4 && r.bottom > last.top - 4)
        .toList();
    expect(beside, hasLength(1));
    await close(t);
  });

  for (final width in [1100.0, 760.0]) {
    testWidgets('the messy chat holds together at $width', (t) async {
      await show(t, width: width);
      expect(find.textContaining('Here is where it stands'), findsOneWidget);

      // No list of step rows anywhere, live or done.
      expect(find.byWidgetPredicate((w) => '${w.runtimeType}' == '_RowView'),
          findsNothing);

      // Nothing outlined at rest: no ring of 1.5pt or more, but a circle's.
      bool ringed(Decoration? d) =>
          d is BoxDecoration &&
          d.shape != BoxShape.circle &&
          d.border != null &&
          d.border!.top.width >= 1.5;
      expect(
          [
            for (final c
                in t.widgetList<Container>(find.byType(Container))) ...[
              c.decoration,
              c.foregroundDecoration
            ],
            for (final b
                in t.widgetList<DecoratedBox>(find.byType(DecoratedBox)))
              b.decoration,
          ].where(ringed),
          isEmpty);

      // One line of work per message: no two lines of work stacked with
      // nothing else between them.
      final lines = [
        ...find.byType(RunTag).evaluate(),
        ...find.byType(NoteTag).evaluate(),
        ...find.byType(WorkFold).evaluate(),
      ].map((e) => t.getRect(find.byWidget(e.widget))).toList()
        ..sort((a, b) => a.top.compareTo(b.top));
      // Two finished groups, and the live line, which carries the last
      // group's messages too while its run goes on.
      expect(lines.length, 3);
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].top - lines[i - 1].bottom, greaterThan(8),
            reason: 'two lines of work stacked at ${lines[i].top}');
      }

      // Artifacts in a row are one stack; a text message splits them; a
      // lone one is a stack without arrows.
      expect(find.byType(ArtifactStack), findsNWidgets(3));
      expect(find.text('1 of 4'), findsOneWidget);
      // A stack names its front one once: on its small card, or under it.
      for (final e in find.byType(ArtifactStack).evaluate()) {
        final under = find.descendant(
            of: find.byElementPredicate((x) => x == e),
            matching: find.byKey(const ValueKey('stack-name')));
        final card = find.descendant(
            of: find.byElementPredicate((x) => x == e),
            matching: find.byType(ArtifactPlainCard));
        expect(
            under.evaluate().isNotEmpty && card.evaluate().isNotEmpty, isFalse);
      }
      expect(find.byType(ArtifactRow), findsNothing);

      // Agents' reactions leave no line: the notes on both sides of them
      // stay one group.
      expect(find.textContaining('reacted'), findsNothing);
      expect(find.textContaining('agent:cadence'), findsNothing);

      // The live run is one line, in readable words.
      expect(find.byType(WorkFold), findsOneWidget);
      expect(find.text('Running flutter build'), findsOneWidget);
      expect(t.widget<WorkFold>(find.byType(WorkFold)).notes, hasLength(2));

      // A chat with one agent shows no faces: its messages with other
      // agents are the chat bubble's circle, in one count with the steps.
      expect(find.byType(FaceDot), findsNothing);
      expect(
          find.descendant(
              of: find.byType(WorkFold),
              matching: find.byWidgetPredicate(
                  (w) => w is StepDot && w.icon == kNoteKind)),
          findsOneWidget);
      expect(
          find.descendant(of: find.byType(WorkFold), matching: find.text('3')),
          findsOneWidget);

      // The notes' icons on one line and their words on another, with the
      // messages' words.
      final text = t.getTopLeft(find.textContaining('On it. I will check')).dx;
      // Not the icons on the artifact cards, which sit inside their stack.
      double iconX(String name) => t
          .getCenter(find
              .byWidgetPredicate(
                  (w) => w is AppIcon && w.name == name && w.size <= 14)
              .evaluate()
              .where((e) =>
                  e.findAncestorWidgetOfExactType<ArtifactPlainCard>() == null)
              .map((e) => find.byElementPredicate((x) => x == e))
              .first)
          .dx;
      final icon = iconX('file-diff');
      for (final words in [
        'Reply still owed',
        '16 files changed',
        'Claude Code went silent',
        'Couldn\u2019t load the picture',
      ]) {
        final f = find.textContaining(words, findRichText: true);
        expect(f, findsWidgets, reason: words);
        // A line's icon starts where a message's words do, and its own
        // words follow at the icon gap.
        expect(t.getTopLeft(f.first).dx, closeTo(text + 16 + kInlineIconGap, 0.5),
            reason: words);
      }
      expect(icon - text, closeTo(8, 0.5));
      for (final name in ['image']) {
        expect(iconX(name), closeTo(icon, 0.5), reason: name);
      }
      await close(t);
    });
  }
}

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  _Socket(this.uri);
  final Uri uri;
  bool closed = false;
  final _controller = StreamController<dynamic>.broadcast();
  void add(Object frame) => _controller.add(jsonEncode(frame));
  @override
  Stream get stream => _controller.stream;
  @override
  late final WebSocketSink sink = _Sink(this);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _Sink implements WebSocketSink {
  _Sink(this._socket);
  final _Socket _socket;
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) {
    _socket.closed = true;
    return _socket._controller.close();
  }

  @override
  Future get done => _socket._controller.done;
}
