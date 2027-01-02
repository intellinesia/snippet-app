import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/screens/session_rail.dart' show setSessionRailCollapsed;
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  final _in = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => _in.stream;
  @override
  late final WebSocketSink sink = _Sink(_in.sink);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();

  void push(String status, List<Map<String, dynamic>> events) =>
      _in.add(jsonEncode({
        'wire': 'snapshot',
        'status': status,
        'title': 'Fix the outage check',
        'events': events,
      }));
}

class _Sink implements WebSocketSink {
  _Sink(this._out);
  final StreamSink _out;
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => _out.close();
  @override
  Future get done => _out.done;
}

const _ask = {'kind': 'user_input', 'text': 'Please fix it'};
const _done = {'kind': 'assistant_text', 'text': 'All tests passed.'};

/// Lists the session as the daemon would, settled or not.
class _Client extends DaemonClient {
  _Client(this.me) : super('http://127.0.0.1:9090', 'tok');
  final Map<String, dynamic> me;
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      [SessionInfo.fromJson(me)];
}

Future<_Socket> _open(WidgetTester t, String id,
    {Map<String, dynamic>? me, Size size = const Size(932, 884)}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  final socket = _Socket();
  var attached = false;
  DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
    attached |= uri.path.contains('attach');
    return socket;
  };
  addTearDown(() => DaemonClient.wsConnector = null);
  SharedPreferences.setMockInitialValues({});
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
      client: _Client(me ?? {'id': id}),
      sessionId: id,
      title: 'Fix the outage check',
      embedded: true,
    ),
  ));
  for (var i = 0; i < 50 && !attached; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.pump();
  return socket;
}

Future<void> _close(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 300));
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump(const Duration(seconds: 3));
  debugDefaultTargetPlatformOverride = null;
}

/// No report page and no way between a report and the session: the
/// session itself is all there is.
void _noReport() {
  expect(find.byKey(const ValueKey('session-report')), findsNothing);
  expect(find.text('Open session'), findsNothing);
  expect(find.text('Open report'), findsNothing);
}

void main() {
  // Every state a session comes in opens on the session itself.
  for (final (status, events) in const [
    ('idle', [_ask, _done]),
    ('failed', [_ask, {'kind': 'model_error', 'message': 'Overloaded'}]),
    ('error', [_ask]),
    ('stopped', [_ask, _done]),
    ('running', [_ask]),
    ('waiting_for_input', [_ask, _done]),
  ]) {
    testWidgets('a $status session opens on the session itself', (t) async {
      final socket = await _open(t, 's-$status');
      socket.push(status, events);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      _noReport();
      expect(find.textContaining('Please fix it'), findsOneWidget);
      if (events.length > 1 && status != 'failed') {
        // What a report showed, the last words, is the session's last row.
        expect(find.textContaining('All tests passed.'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await _close(t);
    });
  }

  testWidgets('a session with nothing in it yet opens on the session',
      (t) async {
    final socket = await _open(t, 'empty');
    socket.push('idle', const []);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    _noReport();
    expect(t.takeException(), isNull);
    await _close(t);
  });

  testWidgets('a settled session shows its note and Wake in the session',
      (t) async {
    final socket = await _open(t, 'parked',
        me: {'id': 'parked', 'settled': true, 'branch': 'snippet/2df582f5'});
    socket.push('idle', const [_ask, _done]);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    _noReport();
    expect(find.text('Settled'), findsOneWidget);
    expect(find.text('Wake'), findsOneWidget);
    expect(find.textContaining('All tests passed.'), findsOneWidget);
    await _close(t);
  });

  testWidgets('a finished session keeps the header\u2019s steps and its title',
      (t) async {
    final opened = <String>[];
    DeskSeam.instance
      ..order.value = ['session:fin', 'session:older']
      ..open = opened.add;
    addTearDown(() => DeskSeam.instance
      ..order.value = const []
      ..open = null);
    final socket = await _open(t, 'fin');
    socket.push('idle', const [_ask, _done]);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    _noReport();
    expect(find.text('Fix the outage check'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('reader-previous')));
    await t.tap(find.byKey(const ValueKey('reader-next')));
    expect(opened, ['session:older']);
    // A follow-up is an ordinary message, not one "on this session".
    expect(find.textContaining('on this session'), findsNothing);
    await _close(t);
  });

  testWidgets(
      'what only the report showed sits in the side panel\u2019s overview',
      (t) async {
    final me = {
      'id': 'shipped',
      'branch': 'snippet/ws-reconnect-fix',
      'changes': {'files': 4, 'added': 86, 'removed': 12},
      'pr': {'number': 358, 'state': 'OPEN'},
      'finished_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200,
    };
    knownSessions['shipped'] = SessionInfo.fromJson(me);
    addTearDown(() => knownSessions.remove('shipped'));
    await t.runAsync(() => setSessionRailCollapsed(false));
    addTearDown(() => setSessionRailCollapsed(true));
    final socket =
        await _open(t, 'shipped', me: me, size: const Size(1440, 900));
    socket.push('idle', const [_ask, _done]);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    _noReport();
    expect(find.text('Pull request'), findsOneWidget);
    expect(find.text('#358 open'), findsOneWidget);
    expect(find.text('+86 \u221212 in 4 files'), findsOneWidget);
    // A session with no times on its events still says when it finished.
    expect(find.text('Finished'), findsOneWidget);
    expect(find.text('2h ago'), findsOneWidget);
    await _close(t);
  });
}
