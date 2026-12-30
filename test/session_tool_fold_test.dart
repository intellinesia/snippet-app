import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/run_glass.dart' show PhoneRunTag;
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// Regression test for the transcript fold fix: invisible events — whitespace-only
// assistant text, error echoes — must not split a run of consecutive
// tool calls into singleton "Ran …" rows. Before the fix, every event branch
// flushed the open run up front; now only visible output does.
void main() {
  testWidgets('tool calls merge across invisible events on phone',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});

    final sockets = <_Socket>[];
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      final s = _Socket(uri);
      sockets.add(s);
      return s;
    };
    addTearDown(() => DaemonClient.wsConnector = null);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final client = DaemonClient('http://127.0.0.1:9090', 'tok');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: SessionScreen(
        client: client,
        sessionId: 'sess-fold',
        title: 'Fold test',
        embedded: true,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 500));

    Map<String, dynamic> bashCall(String cmd) => {
          'kind': 'tool_call',
          'tool_name': 'bash',
          'arguments': {'command': cmd},
        };
    Map<String, dynamic> bashResult() => {
          'kind': 'tool_result',
          'tool_name': 'bash',
          'result': {
            'status': 'ok',
            'data': {'exit_code': 0, 'stdout': ''},
          },
        };

    final attach = sockets.lastWhere((s) => s.uri.path.contains('attach'));
    attach.controller.add(jsonEncode({
      'wire': 'snapshot',
      'session_id': 'sess-fold',
      'status': 'waiting_for_input',
      'events': [
        bashCall('echo one'),
        bashResult(),
        // Genuinely invisible events: whitespace-only assistant text and an
                {'kind': 'assistant_text', 'text': '   '},
        bashCall('echo two'),
        bashResult(),
        {'kind': 'assistant_text', 'text': 'Both scripts ran.'},
      ],
    }));

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // One set of circles for the whole run, under the message it led to,
    // not one per tool call.
    expect(find.byType(PhoneRunTag), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    // Singleton rows would read "Ran echo one"/"Ran echo two"; merged they don't.
    expect(find.textContaining('Ran echo one'), findsNothing);
    expect(find.textContaining('Ran echo two'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    debugDefaultTargetPlatformOverride = null;
  });
}

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  _Socket(this.uri);
  final Uri uri;
  final controller = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => controller.stream;
  @override
  late final WebSocketSink sink = _Sink();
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
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async {}
  @override
  Future get done => Future.value();
}
