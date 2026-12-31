import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class FakeClient extends DaemonClient {
  FakeClient() : super('http://127.0.0.1:9090', 'tok');

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [
        SessionInfo.fromJson({
          'id': 'sess-r4',
          'title': 'Header test',
          'status': 'running',
          'agent_id': 'rook',
        }),
      ];

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson(
            {'id': 'rook', 'display_name': 'Rook', 'handle': 'rook'}),
      ];
}

Future<_Socket> _pumpSession(WidgetTester tester, Map<String, dynamic> snap,
    {Size size = const Size(390, 844)}) async {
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
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
      client: FakeClient(),
      sessionId: 'sess-r4',
      title: 'Header test',
      onMenu: () {},
    ),
  ));
  _Socket? found;
  for (var i = 0; i < 50 && found == null; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    for (final s in sockets) {
      if (s.uri.path.contains('attach')) found = s;
    }
  }
  final attach = found ??
      sockets.lastWhere((s) => s.uri.path.contains('attach'));
  attach.controller.add(jsonEncode({
    'wire': 'snapshot',
    'session_id': 'sess-r4',
    'workspace': '/tmp/proj',
    ...snap,
  }));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  return attach;
}


Finder _subtitle(String text) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.hint == text);

void main() {
  testWidgets('running lanes do not revive the superseded batch pill',
      (tester) async {
    await _pumpSession(tester, {
      'status': 'running',
      'events': [],
      'lanes': [
        {'id': 'l1', 'title': 'Goldens', 'status': 'running', 'started_at': ''},
        {'id': 'l2', 'title': 'Note', 'status': 'completed', 'started_at': ''},
        {'id': 'l3', 'title': 'Old', 'status': 'cancelled', 'started_at': ''},
      ],
    });
    expect(_subtitle('Running - proj'), findsOneWidget);
    expect(find.text('2 lanes · 1 done'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a waiting message that is only a note is listed by its title',
      (tester) async {
    await _pumpSession(tester, {
      'status': 'running',
      'events': [],
      'queued_inputs': [
        {
          'id': 'q1',
          'text': '',
          'message_id': 'sm-1',
          'meta': [
            {'id': 'n', 'kind': 'note', 'title': 'Buy milk', 'attach': true}
          ],
        },
      ],
    });
    expect(find.text('Buy milk'), findsOneWidget);
    expect(find.text('file'), findsNothing, reason: 'its name says it already');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('finished lanes alone show no pill', (tester) async {
    await _pumpSession(tester, {
      'status': 'idle',
      'events': [],
      'lanes': [
        {'id': 'l2', 'title': 'Note', 'status': 'completed', 'started_at': ''},
      ],
    });
    expect(find.textContaining('lane'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('approval pending: waiting on you and the asks row',
      (tester) async {
    final at = DateTime.now()
            .subtract(const Duration(minutes: 2, seconds: 5))
            .millisecondsSinceEpoch ~/
        1000;
    await _pumpSession(tester, {
      'status': 'waiting_for_input',
      'events': [
        {
          'kind': 'approval_request',
          'tool_name': 'bash',
          'summary': 'git push',
          'index': 1,
          'total': 1,
          'at': at,
        },
      ],
    });
    expect(_subtitle('Needs you - proj'), findsOneWidget);
    // The ask is one compact row, as on desktop: the command, then
    // Approve and Deny.
    expect(find.byType(PhoneAskRow), findsOneWidget);
    expect(find.text('git push'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Deny'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('linked words in your own message open the item',
      (tester) async {
    await _pumpSession(tester, {
      'status': 'idle',
      'events': [
        {
          'kind': 'user_input',
          'text': 'One row failed. See [how](meta:how).',
          'message_id': 'm-1',
          'meta': [
            {'id': 'how', 'title': 'How I checked', 'md': 'Compared by hand.'},
          ],
        },
      ],
    });
    expect(find.text('How I checked'), findsNothing);
    await tester.tap(find.text('how'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('How I checked'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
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
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => Future.value();
  @override
  Future get done => Future.value();
}
