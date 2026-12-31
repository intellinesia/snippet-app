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
import 'package:snippet/tool_activity.dart' show ToolStep, toolSentence;
import 'package:snippet/screens/session.dart';
import 'package:snippet/chat/quiet_tile.dart';
import 'package:snippet/chat/run_glass.dart' show PhoneRunTag;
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
      {double width = 1100,
      bool ended = false,
      List<Map<String, dynamic>>? events}) async {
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
          ...?events,
          if (events == null) ...messyChat(),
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

  testWidgets('three gaps set the rhythm between rows', (t) async {
    Map<String, dynamic> lane(String id, String body) =>
        {'kind': 'agent_message', 'agent_id': 'lane «$id»', 'body': body};
    await show(t, events: [
      {'kind': 'user_input', 'text': 'Tighten the rows.'},
      {'kind': 'assistant_text', 'text': 'First message.'},
      {'kind': 'assistant_text', 'text': 'Second message.'},
      {
        'kind': 'turn_changes',
        'status': 'done',
        'add': 3,
        'del': 1,
        'total_files': 1,
        'files': [
          {'path': 'lib/a.dart', 'add': 3, 'del': 1}
        ],
      },
      // Lanes that ask keep their own lines.
      lane('Rows', 'Should the rows be tighter?'),
      lane('Icons', 'Do the icons need PNGs?'),
      {'kind': 'assistant_text', 'text': 'Third message.'},
      {'kind': 'user_input', 'text': 'Thanks.'},
    ]);
    Rect box(String text) =>
        t.getRect(find.textContaining(text, findRichText: true).first);
    double gap(String a, String b) => box(b).top - box(a).bottom;
    // Text boxes carry their line's own leading, so each gap is read
    // within a point or two of its value.
    final message = gap('First message.', 'Second message.');
    expect(message, closeTo(kGapMedium, 1));
    expect(gap('Second message.', '1 file changed'), closeTo(kGapMedium, 3));
    expect(gap('Do the icons', 'Third message.'), closeTo(kGapMedium, 3));
    // Quiet lines sit close together, well under two messages' gap.
    for (final (a, b) in [
      ('1 file changed', 'Should the rows'),
      ('Should the rows', 'Do the icons'),
    ]) {
      expect(gap(a, b), inInclusiveRange(kGapSmall, kGapSmall + 4),
          reason: '$a to $b');
    }
    // A change of speaker stands well apart.
    expect(gap('Third message.', 'Thanks.'), greaterThanOrEqualTo(kGapLarge));
    expect(gap('Tighten the rows.', 'First message.'),
        greaterThanOrEqualTo(kGapLarge));
    await close(t);
  });

  testWidgets('on the phone, quiet lines in a row sit close, with room to tap',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    Map<String, dynamic> lane(String id, String body) =>
        {'kind': 'agent_message', 'agent_id': 'lane «$id»', 'body': body};
    await show(t, width: 393, events: [
      {'kind': 'assistant_text', 'text': 'First message.'},
      // Lanes that ask keep their own lines.
      lane('Rows', 'Should the rows be tighter?'),
      lane('Icons', 'Do the icons need PNGs?'),
      {'kind': 'assistant_text', 'text': 'Second message.'},
      {'kind': 'assistant_text', 'text': 'Third message.'},
    ]);
    Rect box(String text) =>
        t.getRect(find.textContaining(text, findRichText: true).first);
    double gap(String a, String b) => box(b).top - box(a).bottom;
    expect(gap('Should the rows', 'Do the icons'), lessThan(kGapMedium - 2));
    // A message keeps its usual distance from the quiet lines around it.
    expect(gap('First message.', 'Should the rows'), closeTo(kGapMedium, 3));
    expect(gap('Do the icons', 'Second message.'), closeTo(kGapMedium, 3));
    expect(gap('Second message.', 'Third message.'), closeTo(kGapMedium, 1));
    // Each line's tap area runs into the gaps beside its words.
    final line = t.getRect(find.ancestor(
        of: find.textContaining('Should the rows', findRichText: true),
        matching: find.byType(ConstrainedBox)).first);
    expect(line.height, greaterThanOrEqualTo(kQuietPhoneRow));
    await close(t);
  });

  testWidgets('on the phone, notes on both sides of a message are one count',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    Map<String, dynamic> note(String body) =>
        {'kind': 'agent_message', 'agent_id': 'reviewer', 'body': body};
    await show(t, width: 393, events: [
      {'kind': 'user_input', 'text': 'Check the headers.'},
      {'kind': 'assistant_text', 'text': 'Asking the reviewer.'},
      note('One.'),
      note('Two.'),
      {'kind': 'assistant_text', 'text': 'The headers are in.'},
      note('Three.'),
      note('Four.'),
      {'kind': 'user_input', 'text': 'Great.'},
    ]);
    final tags = find.byType(PhoneRunTag);
    expect(tags, findsOneWidget, reason: 'no count on a row of its own');
    expect(t.widget<PhoneRunTag>(tags).notes, hasLength(4));
    await close(t);
  });

  for (final phone in [false, true]) {
    testWidgets(
        'quiet rows join the marks of the message before them '
        '(${phone ? 'phone' : 'desktop'})', (t) async {
      if (phone) debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      Map<String, dynamic> lane(String id, String body) =>
          {'kind': 'agent_message', 'agent_id': 'lane «$id»', 'body': body};
      final events = [
        {'kind': 'user_input', 'text': 'Tidy the sidebar.'},
        {'kind': 'assistant_text', 'text': 'First message.'},
        lane('Rows', 'Rows are tighter now.'),
        {'kind': 'profile_switched', 'from': 'gpt-astra', 'to': 'opus'},
        lane('Headers', 'Should the headers stay pinned?'),
        {'kind': 'assistant_text', 'text': 'Second message.'},
      ];
      await show(t, width: phone ? 393 : 1100, events: events);
      // No row of their own; the lane that asks keeps its line.
      expect(find.textContaining('Rows are tighter', findRichText: true),
          findsNothing);
      expect(find.textContaining('hit its limit', findRichText: true),
          findsNothing);
      expect(find.textContaining('Should the headers', findRichText: true),
          findsOneWidget);
      List<ToolStep> marks() => phone
          ? t.widget<PhoneRunTag>(find.byType(PhoneRunTag).first).steps
          : t.widget<RunTag>(find.byType(RunTag).first).steps;
      Element tag() => (phone ? find.byType(PhoneRunTag) : find.byType(RunTag))
          .evaluate()
          .first;
      // In their order, as steps of their own.
      expect([for (final s in marks()) toolSentence(s)], [
        'Rows: Rows are tighter now.',
        'GPT Astra hit its limit \u00b7 now on Opus',
      ]);
      // The marks sit beside the message before them.
      final first = t.getRect(find.text('First message.'));
      final at = t.getRect(find.byElementPredicate((e) => e == tag()));
      expect(at.top, lessThan(first.bottom + 44));
      expect(at.top, greaterThan(first.top - 12));
      final before = tag();
      // A new row joins the same marks, which keep their place.
      for (final s in sockets) {
        if (s.closed || !s.uri.path.contains('attach')) continue;
        s.add({
          'wire': 'snapshot',
          'session_id': 'polish',
          'status': 'running',
          'events': [
            ...events.take(4),
            lane('Icons', 'PNGs are in the folder.'),
            ...events.skip(4),
          ],
        });
      }
      await settle(t);
      expect(marks(), hasLength(3));
      expect(identical(tag(), before), isTrue,
          reason: 'the same marks, so an open list stays open');
      await close(t);
    });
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
      // A ring in the page's own colour only parts overlapping marks.
      bool ringed(Decoration? d) =>
          d is BoxDecoration &&
          d.shape != BoxShape.circle &&
          d.border != null &&
          d.border!.top.width >= 1.5 &&
          d.border!.top.color != AppColors.surface1;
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
      // One finished group, which also holds the quiet rows after its
      // message, and the live line, which carries the last group's messages
      // too while its run goes on.
      expect(lines.length, 2);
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
            matching: find.byType(QuietTile));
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
                  e.findAncestorWidgetOfExactType<QuietTile>() == null)
              .map((e) => find.byElementPredicate((x) => x == e))
              .first)
          .dx;
      final icon = iconX('file-diff');
      for (final words in [
        'Reply still owed',
        '16 files changed',
        // A system note like "went silent" now sits in a message's marks.
        'Couldn\u2019t load the picture',
      ]) {
        final f = find.textContaining(words, findRichText: true);
        expect(f, findsWidgets, reason: words);
        // A line's icon starts where a message's words do, never in the
        // margin, and its words follow at the icon gap.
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
