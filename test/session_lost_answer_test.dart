import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/toast.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// A question answer the session never gets has to come back as it was given.
void main() {
  for (final (platform, refused) in [
    for (final p in [TargetPlatform.iOS, TargetPlatform.linux])
      for (final r in [false, true]) (p, r)
  ]) {
    testWidgets(
        'a ${refused ? 'refused' : 'lost'} answer is sent again as picked, '
        '${platform.name}',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      resetToastsForTest();
      SharedPreferences.setMockInitialValues({});
      final sockets = <_Socket>[];
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        final s = _Socket(uri);
        sockets.add(s);
        return s;
      };
      addTearDown(() => DaemonClient.wsConnector = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = platform == TargetPlatform.iOS
          ? const Size(390, 844)
          : const Size(1200, 800);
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
                      {'value': 'dev', 'label': 'Development'},
                    ],
                  },
                },
              ],
            },
          }));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final answers = <String>[];
      Object? nonce;
      void listen() {
        for (final s in sockets) {
          for (final frame in (s.sink as _Sink).sent) {
            final m = jsonDecode(frame as String) as Map;
            if (m['kind'] != 'answer') continue;
            answers.add('${m['value']}');
            nonce = m['nonce'];
          }
          (s.sink as _Sink).sent.clear();
        }
      }

      Future<void> send(String button) async {
        await tester.tap(find.text(button));
        await tester.pump(const Duration(milliseconds: 200));
        listen();
      }

      // On a desktop chat one tap on an answer sends it.
      final tapSends = kTightChat && platform == TargetPlatform.linux;
      if (tapSends) {
        await send('Production');
      } else {
        await tester.tap(find.text('Production'));
        await tester.pump();
        await send('Send');
      }
      expect(answers, ['Which deployment target?\n→ Production (prod)']);

      if (refused) {
        sockets
            .lastWhere((s) => s.uri.path.contains('attach'))
            .controller
            .add(jsonEncode({
              'wire': 'refused',
              'input': 'answer',
              'nonce': nonce,
              'error': 'cannot read session metadata',
            }));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
            find.text("Your answer wasn't taken. Cannot read session metadata."),
            findsOneWidget);
      } else {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }
      listen();
      answers.removeRange(1, answers.length);
      await send(platform == TargetPlatform.linux ? 'Retry' : 'Send');
      expect(answers, hasLength(2));
      expect(answers.last, answers.first);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 30));
      debugDefaultTargetPlatformOverride = null;
    });
  }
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
  final sent = <dynamic>[];
  @override
  void add(dynamic data) => sent.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => Future.value();
  @override
  Future get done => Future.value();
}
