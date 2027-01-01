import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/model/classify_session.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/screens/routing_screen.dart' show limitLabel;
import 'package:snippet/wake_models.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
Map<String, dynamic> _call(String tool, Map<String, dynamic> args) =>
    {'kind': 'tool_call', 'tool_name': tool, 'arguments': args};
Map<String, dynamic> _res(String tool, String r) =>
    {'kind': 'tool_result', 'tool_name': tool, 'result': r};
List<Map<String, dynamic>> _events() => [
      {
        'kind': 'user_input',
        'text': 'Keep an eye on CI for #150 and merge it once it is green.'
      },
      {
        'kind': 'assistant_text',
        'text': 'CI is still running on #150. I will look again in 20 minutes.'
      },
      _call('schedule_wake', {
        'in_minutes': 20,
        'note': 'Check CI on #150 and merge if green.'
      }),
      _res('schedule_wake', 'Wake set for 20 minutes from now.'),
      {
        'kind': 'user_input',
        'text':
            '<wake set="2026-12-19T04:18:03Z">\n<note>You asked to be woken now.</note>\n'
                '<wake_note>Check CI on #150 and merge if green.</wake_note>\n'
                '<instructions>Do what the note says.</instructions>\n</wake>'
      },
      {
        'kind': 'user_input',
        'text': '<watch name="ci" watch_id="w1" mode="stream" event="change" lines="2" held="0">\n'
            '<body>\nbuild: passed\nlint: running\n</body>\n<note>your own watch fired.</note>\n</watch>'
      },
      _call('bash', {'command': 'gh pr checks 150'}),
      _res('bash', 'build pass\nlint pending\ntest pending'),
      {
        'kind': 'assistant_text',
        'text':
            'Build passed, lint and tests are still running. I will check again in 15 minutes and merge if all three are green.'
      },
      _call('schedule_wake', {
        'in_seconds': 900,
        'note': 'Check CI on #150 again and merge if green.'
      }),
      _res('schedule_wake', 'Wake set for 15 minutes from now.'),
    ];

void main() {
  group('classifier', () {
    test('a pending wake knows when it is due', () {
      PendingWake? wake(List<Map<String, dynamic>> calls, {Object? at}) =>
          classifySession([
            for (final args in calls)
              {
                ..._call('schedule_wake', args),
                if (at != null) 'at_ms': at,
              }
          ], const SessionCtx(sessionId: 'w', phone: false))
              .pendingWake;
      expect(wake([{'in_seconds': 90, 'note': 'x'}], at: 5000000)!.dueAt, 5090);
      expect(wake([{'in_minutes': 15}], at: 5000000)!.dueAt, 5900);
      expect(wake([{'in_minutes': 15}])!.dueAt, 0);
      // Listing or cancelling sets nothing.
      expect(wake([{}], at: 5000000), isNull);
      expect(wake([{'in_minutes': 15}, {}], at: 5000000)!.dueAt, 5900);
      expect(wake([{'in_minutes': 15}, {'cancel': 'w1'}], at: 5000000), isNull);
    });

    List<TranscriptItem> items(List<Map<String, dynamic>> ev) =>
        classifySession(ev, const SessionCtx(sessionId: 'w', phone: true))
            .items;

    test('wake notes, watch lines and set-a-wake calls take no row', () {
      final view = classifySession(
          _events(), const SessionCtx(sessionId: 'w', phone: true));
      expect(view.items.whereType<EnvelopeItem>(), isEmpty);
      expect(view.items.whereType<UserTurnItem>(), hasLength(1));
      final runs = view.items.whereType<ToolRunItem>().toList();
      expect(runs, hasLength(1));
      expect(runs.single.entries, hasLength(1));
      expect(
          view.pendingWake?.note, 'Check CI on #150 again and merge if green.');
    });

    test('a wake that fired is no longer pending', () {
      final ev = _events()..removeRange(8, 11);
      expect(
          classifySession(ev, const SessionCtx(sessionId: 'w', phone: true))
              .pendingWake,
          isNull);
    });

    test('a limit wait shows above the composer until something follows', () {
      final wait = {'kind': 'limit_wait', 'profile': 'opus', 'resets_at': 99};
      final parked = classifySession([_events().first, wait],
          const SessionCtx(sessionId: 'w', phone: true));
      expect(parked.limitWait?.profile, 'opus');
      expect(parked.items.whereType<SignalItem>(), isEmpty);
      final resumed = classifySession([
        _events().first,
        wait,
        {'kind': 'assistant_text', 'text': 'Back.'}
      ], const SessionCtx(sessionId: 'w', phone: true));
      expect(resumed.limitWait, isNull);
    });

    test('a stop that is the newest thing sits above the composer', () {
      final bad = {
        'kind': 'invalid_tool_call',
        'tool_name': 'x',
        'error': 'no'
      };
      final err = {'kind': 'model_error', 'message': 'overloaded'};
      final restart = {
        'kind': 'system_decision',
        'step': 'restart',
        'reasoning': 'Snippet restarted while this turn was running.'
      };
      SessionView v(List<Map<String, dynamic>> ev) =>
          classifySession(ev, const SessionCtx(sessionId: 'w', phone: true));
      for (final stop in [bad, err, restart]) {
        final now = v([_events().first, stop]);
        expect(now.above, hasLength(1), reason: '${stop['kind']}');
        expect(now.items.whereType<NoticeItem>(), isEmpty);
        expect(now.items.whereType<ErrorRunItem>(), isEmpty);
        for (final next in [
          {'kind': 'assistant_text', 'text': 'Done.'},
          {'kind': 'user_input', 'text': 'go on'},
        ]) {
          final past = v([_events().first, stop, next]);
          expect(past.above, isEmpty, reason: '${stop['kind']}');
          expect(past.items.whereType<NoticeItem>(), isEmpty);
          expect(past.items.whereType<ErrorRunItem>(), isEmpty);
        }
      }
      // Two stops in a row: only the newest says where things stand.
      expect(
          v([_events().first, err, restart]).above.single, isA<NoticeItem>());
    });
  });

  testWidgets('desk wake follows Lead and Hunter across switches', (t) async {
    SharedPreferences.setMockInitialValues({});
    await ThemeManager.instance.setName('quiet');
    final client = _DeskClient();
    late _Socket socket;
    DaemonClient.wsConnector =
        (uri, {connectTimeout, pingInterval}) => socket = _Socket();
    addTearDown(() => DaemonClient.wsConnector = null);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1100, 760);
    addTearDown(t.view.reset);

    Future<void> showDesk(String id, int? due, {bool live = true}) async {
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: SessionScreen(
          client: client,
          sessionId: id,
          live: live,
          title: id,
          onMenu: () {},
        ),
      ));
      await t.pump(const Duration(milliseconds: 400));
      if (!live) return;
      socket.controller.add(jsonEncode({
        'wire': 'snapshot',
        'status': 'idle',
        'event_offset': 0,
        'events': _events(),
      }));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 400));
      }
      expect(find.byKey(const ValueKey('wait-wake')),
          due == null ? findsNothing : findsOneWidget);
      if (due != null) {
        expect(find.textContaining('Wake-up pending at ${limitLabel(due)}'),
            findsOneWidget);
      }
    }

    await showDesk('lead', client.lead);
    await showDesk('lead', null, live: false);
    client.lead = null;
    await showDesk('lead', null);
    await showDesk('inbox-hunter', client.hunter);
    final delayed = Completer<List<SessionInfo>>();
    client.delayed = delayed;
    await showDesk('lead', null);
    client.delayed = null;
    await showDesk('inbox-hunter', client.hunter);
    delayed.complete([SessionInfo.fromJson({'id': 'lead', 'next_wake_at': _now + 120})]);
    await t.pump();
    await t.pump();
    expect(find.textContaining('Wake-up pending at ${limitLabel(client.hunter)}'),
        findsOneWidget);
    await showDesk('lead', null);
    await showDesk('inbox-hunter', client.hunter);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  for (final plat in [TargetPlatform.android, TargetPlatform.linux]) {
    testWidgets('a pending wake shows above the composer (${plat.name})',
        (t) async {
      debugDefaultTargetPlatformOverride = plat;
      final socket = _Socket();
      DaemonClient.wsConnector =
          (uri, {connectTimeout, pingInterval}) => socket;
      addTearDown(() => DaemonClient.wsConnector = null);
      SharedPreferences.setMockInitialValues({});
      await ThemeManager.instance.setName('quiet');
      knownSessions['worker'] = SessionInfo.fromJson({
        'id': 'worker',
        'title': 'Merge #150 when CI is green',
        'status': 'idle',
        'last_active': _now,
        'next_wake_at': _now + 900,
      });
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = plat == TargetPlatform.linux
          ? const Size(1100, 760)
          : const Size(412, 892);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: SessionScreen(
          client: DaemonClient('http://127.0.0.1:9090', 'tok'),
          sessionId: 'worker',
          title: 'Merge #150 when CI is green',
          onMenu: () {},
        ),
      ));
      await t.pump(const Duration(milliseconds: 400));
      socket.controller.add(jsonEncode({
        'wire': 'snapshot',
        'status': 'idle',
        'workspace': '/tmp/w',
        'event_offset': 0,
        'events': _events(),
      }));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 400));
      }
      expect(find.byKey(const ValueKey('wait-wake')), findsOneWidget);
      expect(find.textContaining('Wake-up pending at'), findsOneWidget);
      expect(find.textContaining('Woke on a note'), findsNothing);
      expect(find.textContaining('new lines'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
      knownSessions.remove('worker');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}

class _DeskClient extends DaemonClient {
  _DeskClient() : super('http://127.0.0.1:9090', 'tok');
  Completer<List<SessionInfo>>? delayed;
  int? lead = _now + 1800;
  final hunter = _now + 3600;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      delayed?.future ?? [
        SessionInfo.fromJson({
          'id': 'lead',
          'status': 'idle',
          if (lead != null) 'next_wake_at': lead,
        }),
      ];

  @override
  Future<WakeBook> wakeBook({String? owner, String? kind}) async =>
      WakeBook.fromJson({
        'wakes': [
          for (final (id, at) in [
            ('inbox-other', _now + 60),
            ('inbox-hunter', hunter + 900),
            ('inbox-hunter', hunter),
          ])
            {'kind': 'once', 'session_id': id, 'next_run_at': at},
        ],
      });
}

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  final controller = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => controller.stream;
  @override
  late final WebSocketSink sink = _Sink(controller.sink);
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
  final StreamSink _sink;
  _Sink(this._sink);
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => _sink.close();
  @override
  Future get done => _sink.done;
}
