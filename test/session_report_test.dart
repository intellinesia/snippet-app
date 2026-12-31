import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/clock.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/desk/reader/session_report.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session.dart';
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

Future<_Socket> _open(WidgetTester t, String id) async {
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
  t.view.physicalSize = const Size(932, 884);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
      client: DaemonClient('http://127.0.0.1:9090', 'tok'),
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

final _report = find.byKey(const ValueKey('session-report'));

void main() {
  test('the report is the last words of the latest turn, never invented', () {
    expect(sessionReport(const [_ask, _done])?.text, 'All tests passed.');
    expect(sessionReport(const [_ask, _done, _ask]), isNull);
    expect(sessionReport(const [_ask]), isNull);
    expect(
        sessionReport(const [
          _ask,
          _done,
          {'kind': 'model_error', 'message': 'Overloaded'},
        ]),
        isNull);
  });

  test('finished time names the day, then the date', () {
    ClockFormat.instance.setForTest(false);
    addTearDown(() => ClockFormat.instance.setForTest(true));
    final now = DateTime(2026, 12, 21, 9);
    String when(DateTime at) => finishedWhen(at, now: now);
    expect(when(DateTime(2026, 12, 21, 8, 5)), 'today, 8:05 am');
    expect(when(DateTime(2026, 12, 20, 19, 56)), 'yesterday, 7:56 pm');
    expect(when(DateTime(2026, 12, 18, 19, 56)), 'Friday, 7:56 pm');
    expect(when(DateTime(2026, 12, 1, 19, 56)), '1 December, 7:56 pm');
    expect(when(DateTime(2025, 12, 31, 19, 56)), '31 December 2025, 7:56 pm');
  });

  testWidgets('a finished session opens on its report and can show the rest',
      (t) async {
    knownSessions['fin'] = SessionInfo.fromJson({
      'id': 'fin',
      'branch': 'snippet/2df582f5',
      'total_changes': {'files': 3, 'added': 61, 'removed': 15},
    });
    addTearDown(() => knownSessions.remove('fin'));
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
    expect(_report, findsOneWidget);
    expect(find.text('Please fix it'), findsNothing);
    expect(find.text('Pull request'), findsNothing);
    expect(find.text('snippet/2df582f5'), findsOneWidget);
    expect(t.getSize(find.byKey(const ValueKey('session-facts'))).height,
        67 + 2); // and its two lines

    await t.tap(find.byKey(const ValueKey('reader-previous')));
    await t.tap(find.byKey(const ValueKey('reader-next')));
    expect(opened, ['session:older']);

    await t.tap(find.text('Open session'));
    await t.pump(const Duration(milliseconds: 300));
    expect(_report, findsNothing);
    expect(find.textContaining('Please fix it'), findsOneWidget);
    await t.tap(find.text('Open report'));
    await t.pump(const Duration(milliseconds: 300));
    expect(_report, findsOneWidget);
    expect(t.takeException(), isNull);
    await _close(t);
  });

  testWidgets('a session that was running stays on its transcript', (t) async {
    final socket = await _open(t, 'live');
    socket.push('running', const [_ask]);
    await t.pump();
    socket.push('idle', const [_ask, _done]);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(_report, findsNothing);
    expect(find.text('Open report'), findsOneWidget);
    await _close(t);
  });
}
