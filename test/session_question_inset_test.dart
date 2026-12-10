import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// While a question is pending the composer is gone, so the question card
/// must clear the home indicator itself (the composer's 26 / inset-8 rule).
void main() {
  testWidgets('a pending question clears the bottom inset on phone',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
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
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: SessionScreen(
        client: DaemonClient('http://127.0.0.1:9090', 'tok'),
        sessionId: 'sess-q',
        title: 'Question inset',
        onMenu: () {},
      ),
    ));
    for (var i = 0;
        i < 3 && sockets.every((s) => !s.uri.path.contains('attach'));
        i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    sockets
        .lastWhere((s) => s.uri.path.contains('attach'))
        .controller
        .add(jsonEncode({
          'wire': 'snapshot',
          'session_id': 'sess-q',
          'status': 'waiting_for_input',
          'events': [],
          'pending_question': {
            'questions': [
              {
                'id': 'q1',
                'text': 'Which deployment target?',
                'answer_kind': {
                  'kind': 'single_choice',
                  'choices': [
                    {'value': 'staging', 'label': 'Staging'},
                    {'value': 'prod', 'label': 'Production'},
                  ],
                },
              },
            ],
          },
        }));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final card = find
        .byWidgetPredicate((w) => w.runtimeType.toString() == 'QuestionBar');
    expect(card, findsOneWidget);
    expect(tester.getRect(card).bottom, 844 - 26);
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
