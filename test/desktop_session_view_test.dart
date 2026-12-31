import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/screens/session_rail.dart'
    show sessionRailCollapsed, sessionRailFloating;
import 'package:snippet/chat/activity_dock.dart';
import 'package:snippet/chat/activity_sheet.dart' show SheetTitleBar;
import 'package:snippet/chat/run_glass.dart' show PhoneRunTag;
import 'package:snippet/desk/reader/work_log.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/drafts.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/tool_activity.dart';
import 'package:snippet/transcript.dart';
import 'package:snippet/widgets.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _FakeSocket extends StreamChannelMixin implements WebSocketChannel {
  final _controller = StreamController<dynamic>.broadcast();
  final List<String> sent = [];

  @override
  Stream get stream => _controller.stream;

  @override
  late final WebSocketSink sink = _FakeSink(_controller.sink, sent);

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Future<void> get ready => Future.value();

  void pushJson(Map<String, dynamic> payload) {
    _controller.add(jsonEncode(payload));
  }
}

class _FakeSink implements WebSocketSink {
  _FakeSink(this._sink, this._sent);
  final StreamSink _sink;
  final List<String> _sent;

  @override
  void add(dynamic data) {
    if (data is String) _sent.add(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream stream) => Future.value();

  @override
  Future close([int? closeCode, String? closeReason]) => _sink.close();

  @override
  Future get done => _sink.done;
}

Map<String, dynamic> _editCall(String path) => {
      'kind': 'tool_call',
      'tool_name': 'change_files',
      'arguments': {
        'path': path,
        'action': 'replace',
        'find': 'old',
        'with': 'new',
      },
    };

Map<String, dynamic> _editResult() => {
      'kind': 'tool_result',
      'tool_name': 'change_files',
      'result': {'status': 'ok'},
    };

Map<String, dynamic> _bashCall(String cmd) => {
      'kind': 'tool_call',
      'tool_name': 'bash',
      'arguments': {'command': cmd},
    };

Map<String, dynamic> _bashResult([int code = 0]) => {
      'kind': 'tool_result',
      'tool_name': 'bash',
      'result': {
        'data': {'exit_code': code},
      },
    };

Future<_FakeSocket> _pumpSession(
  WidgetTester tester, {
  required TargetPlatform platform,
  Size size = const Size(1280, 800),
  String sessionId = 'sess-1',
  bool embedded = false,
  VoidCallback? onTogglePanel,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final socket = _FakeSocket();
  final uris = <Uri>[];
  DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
    uris.add(uri);
    return socket;
  };
  addTearDown(() => DaemonClient.wsConnector = null);
  SharedPreferences.setMockInitialValues({});
  // Rail state is global; these cases were written against the docked panel.
  sessionRailCollapsed.value = false;
  sessionRailFloating.value = false;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
      client: DaemonClient('http://127.0.0.1:9090', 'tok'),
      sessionId: sessionId,
      title: 'Test Session',
      embedded: embedded,
      onTogglePanel: onTogglePanel,
    ),
  ));
  // The attach socket only opens after the disk-cache probe; wait for it or
  // the broadcast stream drops the first snapshot.
  for (var i = 0; i < 50 && !uris.any((u) => u.path.contains('attach')); i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump();
  return socket;
}

Future<void> _disposeSession(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpWidget(const SizedBox.shrink());
  // SessionDiskCache debounces saves on a static 2s timer; drain it so the
  // tree can be disposed without a pending timer.
  await tester.pump(const Duration(seconds: 3));
  debugDefaultTargetPlatformOverride = null;
}

List<Widget> _activityRows() => [
      for (var i = 0; i < 2; i++)
        DenseToolRow(ToolStep(tool: 'change_files', args: {
          'path': 'lib/f$i.dart',
          'action': 'replace',
          'find': 'a',
          'with': 'b',
        }, result: const {
          'status': 'ok'
        })),
      for (var i = 0; i < 6; i++)
        DenseToolRow(ToolStep(tool: 'bash', args: {
          'command': 'echo $i'
        }, result: const {
          'data': {'exit_code': 0}
        })),
    ];

void _usePhoneView() {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
}

Future<void> _pumpRows(WidgetTester tester, Widget child) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(body: child),
  ));
  await tester.pump();
}

void main() {
  test('activitySummary joins parts with dots in reading order', () {
    expect(activitySummary(const []), '');
    final summary = activitySummary([
      const ToolStep(
        tool: 'change_files',
        args: {
          'changes': [
            {'path': 'a.dart', 'action': 'replace', 'find': 'x', 'with': 'y'},
            {'path': 'b.dart', 'action': 'replace', 'find': 'x', 'with': 'y'},
            {'path': 'c.dart', 'action': 'replace', 'find': 'x', 'with': 'y'},
          ],
        },
        result: {'status': 'ok'},
      ),
      const ToolStep(
        tool: 'bash',
        args: {'command': 'ls'},
        result: {
          'data': {'exit_code': 0}
        },
      ),
      const ToolStep(
        tool: 'bash',
        args: {'command': 'pwd'},
        result: {
          'data': {'exit_code': 0}
        },
      ),
    ]);
    expect(summary, 'Edited 3 files, searched 1 time, ran pwd');
  });

  testWidgets(
      'a finished run is one tag; its steps open in the glass, one line each',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CollapsedActivity([
          DenseToolRow(ToolStep(tool: 'change_files', args: const {
            'path': 'lib/a.dart',
            'action': 'replace',
            'find': 'a',
            'with': 'b',
          }, result: const {
            'status': 'ok'
          })),
          DenseToolRow(ToolStep(tool: 'bash', args: const {
            'command': 'echo hi'
          }, result: const {
            'data': {'exit_code': 0}
          })),
        ]),
      ),
    ));
    await tester.pump();

    // Finished, it is its circles and count; a click opens every step in
    // the glass panel, one line each, and no rows open under it.
    expect(find.byType(RunTag), findsOneWidget);
    expect(find.byType(WorkLog), findsNothing);
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Steps'), findsOneWidget);
    expect(find.byType(WorkLog), findsNothing);
    expect(find.textContaining('a.dart'), findsOneWidget);
    expect(find.textContaining('echo hi'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a running step names its command and has no Stop of its own',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: CollapsedActivity(
          [
            DenseToolRow(
                ToolStep(tool: 'bash', args: {'command': 'flutter test'})),
          ],
          running: true,
        ),
      ),
    ));
    await tester.pump();

    // Folded, the run's one line names the step under way.
    expect(find.text('Running flutter test'), findsOneWidget);
    expect(find.text('Show'), findsNothing);
    // The composer has the only Stop.
    expect(find.text('Peek'), findsNothing);
    expect(find.text('Space'), findsNothing);
    expect(find.text('Stop'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('every answer says its agent to a screen reader, and Lead can be searched',
      (tester) async {
    final socket = await _pumpSession(tester,
        platform: TargetPlatform.linux, sessionId: 'lead', embedded: true);
    socket.pushJson({
      'wire': 'snapshot',
      'status': 'idle',
      'workspace': '/tmp/ws',
      'events': [
        {'kind': 'user_input', 'text': 'merge it'},
        {'kind': 'assistant_text', 'text': 'Merging now.'},
        _bashCall('gh pr merge'),
        _bashResult(),
        {'kind': 'assistant_text', 'text': 'Merged.'},
        {'kind': 'user_input', 'text': 'thanks'},
        {'kind': 'assistant_text', 'text': 'Any time.'},
      ],
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    List<String> names() => [
          for (final p in tester.widgetList<ReaderBubble>(find.byType(ReaderBubble)))
            p.name
        ];
    expect(names().where((n) => n == 'Lead'), hasLength(3));
    expect(names().where((n) => n == 'You'), hasLength(2));
    expect(find.text('Merged.', findRichText: true), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pump();
    await tester.enterText(
        find.byKey(const ValueKey('reader-search-field')), 'merg');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('3 of 3'), findsOneWidget);
    expect(
        tester
            .widgetList<ReaderBubble>(find.byType(ReaderBubble))
            .where((p) => p.found),
        hasLength(1));
    await _disposeSession(tester);
  });

  testWidgets('phone keeps the dock between tool calls while the model thinks',
      (tester) async {
    final socket = await _pumpSession(tester,
        platform: TargetPlatform.android, size: const Size(390, 844));
    socket.pushJson({
      'wire': 'snapshot',
      'status': 'running',
      'workspace': '/tmp/ws',
      'events': [
        {'kind': 'user_input', 'text': 'fix it'},
        _bashCall('echo 1'),
        _bashResult(),
      ],
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(ActivityDock), findsOneWidget);
    expect(find.byType(ActivityPill), findsNothing);
    await _disposeSession(tester);
  });

  for (final desktop in [true, false]) {
    testWidgets(
        'SessionScreen renders collapsed activity (${desktop ? 'desktop' : 'phone'})',
        (tester) async {
      final socket = await _pumpSession(
        tester,
        platform: desktop ? TargetPlatform.linux : TargetPlatform.android,
        size: desktop ? const Size(1280, 800) : const Size(390, 844),
      );
      socket.pushJson({
        'wire': 'snapshot',
        'status': 'running',
        'workspace': '/tmp/ws',
        'events': [
          {'kind': 'user_input', 'text': 'fix it'},
          _editCall('a.dart'),
          _editResult(),
          _editCall('b.dart'),
          _editResult(),
          _editCall('c.dart'),
          _editResult(),
          _bashCall('echo 1'),
          _bashResult(),
          _bashCall('echo 2'),
          _bashResult(),
          {'kind': 'assistant_text', 'text': 'Done editing.'},
          _bashCall('flutter analyze'),
        ],
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      if (desktop) {
        // The finished run folds to one line, or sits at the right of the
        // message it led to; the live one is its own line.
        expect(find.byType(WorkFold), findsNWidgets(kStepsRight ? 1 : 2));
        expect(find.byType(RunTag), findsNWidgets(kStepsRight ? 1 : 0));
        // The live run's line names the step under way.
        expect(find.textContaining('flutter analyze'), findsOneWidget);
        await tester.tap(kStepsRight
            ? find.byType(RunTag)
            : find.byWidgetPredicate((w) => w is WorkFold && !w.running));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        // The finished run opens, in floating glass where the steps grow out
        // of their circles; the live one stays one folded line.
        expect(find.byType(WorkLog),
            findsNWidgets(kGlassSteps ? 0 : (kCompactTools ? 1 : 2)));
        for (final name in ['a.dart', 'b.dart', 'c.dart']) {
          expect(find.textContaining(name), findsOneWidget);
        }
        expect(find.textContaining('flutter analyze'), findsOneWidget);
        expect(find.byType(DenseToolRow), findsNothing);
      } else {
        // Phone: the finished run is one set of circles on the chat's right
        // edge, the live run a quiet full-width 'Working' meta line.
        expect(find.byType(WorkLine), findsNothing);
        expect(find.byType(DenseToolRow), findsNothing);
        expect(find.byType(PhoneRunTag), findsOneWidget);
        expect(find.byType(ActivityDock), findsOneWidget);
        final dock = tester.getRect(find.byType(ActivityDock));
        expect(dock.height, 44);
        expect(dock.width, 390);
        expect(
            find.descendant(
                of: find.byType(ActivityDock),
                matching: find.textContaining('Working', findRichText: true)),
            findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('run-marks')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        // The circles open the steps sheet: a centred title over the steps.
        expect(find.byType(SheetTitleBar), findsOneWidget);
        expect(find.textContaining('a.dart', findRichText: true),
            findsWidgets);
      }

      await _disposeSession(tester);
    });
  }

  testWidgets(
      'tapping the summary reveals the rows and tapping again hides '
      'them', (tester) async {
    _usePhoneView();
    await _pumpRows(tester, CollapsedActivity(_activityRows()));

    // Phone: the run folds into one summary line; a tap opens the rows.
    await tester.tap(find.byType(PhoneFoldLine));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(DenseToolRow), findsNWidgets(8));
    expect(find.text('Show'), findsNothing);
    expect(find.text('Hide'), findsNothing);

    await tester.tap(find.byType(PhoneFoldLine));
    await tester.pumpAndSettle();

    expect(find.byType(DenseToolRow), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'work summary shows outcome when collapsed and command '
      'duration when expanded', (tester) async {
    _usePhoneView();
    await _pumpRows(
      tester,
      CollapsedActivity(const [
        DenseToolRow(ToolStep(
            tool: 'read_file',
            args: {'path': 'lib/a.dart'},
            result: {'status': 'ok'})),
        DenseToolRow(ToolStep(tool: 'change_files', args: {
          'path': 'lib/a.dart',
          'action': 'replace',
          'find': 'old',
          'with': 'new',
        }, result: {
          'status': 'ok'
        })),
        DenseToolRow(ToolStep(tool: 'bash', args: {
          'command': 'flutter test test/work_notes_test.dart'
        }, result: {
          'status': 'ok',
          'data': {
            'exit_code': 0,
            'duration_ms': 1400,
            'stdout': '00:01 +7: All tests passed!',
          },
        })),
      ]),
    );

    // Phone: one summary line; it opens the rows.
    expect(find.byType(PhoneFoldLine), findsOneWidget);
    final summary = find.byType(PhoneFoldLine);

    await tester.tap(summary);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(DenseToolRow), findsNWidgets(3));
    await tester.tap(find
        .textContaining('flutter test test/work_notes_test.dart',
            findRichText: true)
        .last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('1.4s'), findsWidgets);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('session queues every restored attachment in order', (t) async {
    SharedPreferences.setMockInitialValues({});
    const id = 'multi-draft';
    Drafts.instance.save(
      Drafts.keyFor('http://127.0.0.1:9090', id),
      Draft(attachments: [
        for (var i = 1; i <= 8; i++)
          DraftAttachment(
              name: '$i.txt',
              remotePath: '/u/$i.txt',
              uploadRef: 'upload:$i.txt'),
      ]),
      now: true,
    );
    final socket = await _pumpSession(t,
        platform: TargetPlatform.linux, sessionId: id);
    socket.pushJson({
      'wire': 'snapshot',
      'session_id': id,
      'status': 'running',
      'events': [],
    });
    await t.pump();
    await t.pump();
    t.widget<ChatComposer>(find.byType(ChatComposer)).onSend();
    await t.pump();
    final queued = socket.sent.map(jsonDecode).singleWhere(
        (frame) => frame['kind'] == 'queue');
    expect(queued.containsKey('attachments'), isFalse);
    expect([for (final item in queued['meta'] as List) item['ref']],
        [for (var i = 1; i <= 8; i++) 'upload:$i.txt']);
    await _disposeSession(t);
  });
}
