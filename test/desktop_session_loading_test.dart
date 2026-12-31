import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/session.dart' show SessionScreen;
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// Opening a session this machine holds no copy of.

final _sockets = <_Socket>[];
bool _up = true;

void testWidgets(String name, Future<void> Function(WidgetTester) body,
        {TargetPlatform on = TargetPlatform.linux}) =>
    ft.testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = on;
      SharedPreferences.setMockInitialValues({});
      _sockets.clear();
      _up = true;
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        final s = _Socket();
        if (uri.path == '/attach') {
          _up ? _sockets.add(s) : unawaited(s.controller.close());
        }
        return s;
      };
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      try {
        await body(t);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 20));
      } finally {
        DaemonClient.wsConnector = null;
        debugDefaultTargetPlatformOverride = null;
      }
    });

final _failed = find.text("Couldn't load session");

Future<void> _open(WidgetTester t, String id, {VoidCallback? onBack}) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
        key: ValueKey(id),
        client: DaemonClient('http://127.0.0.1:9191', 't'),
        sessionId: id,
        title: 'Fix the export',
        embedded: true,
        onBack: onBack),
  ));
  await t.pump(const Duration(milliseconds: 500));
}

Future<void> _wait(WidgetTester t, int seconds) async {
  for (var i = 0; i < seconds * 2; i++) {
    await t.pump(const Duration(milliseconds: 500));
  }
}

Future<void> _answer(WidgetTester t, String id) async {
  _sockets.last.controller.add(jsonEncode({
    'wire': 'snapshot',
    'session_id': id,
    'status': 'idle',
    'events': [
      {'kind': 'user_input', 'text': 'Hello there'}
    ],
  }));
  await _wait(t, 1);
}

void main() {
  testWidgets('no answer says so, keeps the draft, and Retry loads it',
      (t) async {
    var back = 0;
    await _open(t, 'quiet', onBack: () => back++);
    await t.enterText(find.byType(TextField), 'my draft');
    await _wait(t, 5);
    expect(_failed, findsNothing);
    await _wait(t, 12);
    expect(_failed, findsOneWidget);
    expect(find.text('Fix the export'), findsWidgets);
    expect(find.text('my draft'), findsOneWidget);
    await t.tap(find.text('Back'));
    expect(back, 1);

    await t.tap(find.text('Retry'));
    await _wait(t, 1);
    expect(_failed, findsNothing);
    await _answer(t, 'quiet');
    expect(find.textContaining('Hello there'), findsOneWidget);
    expect(find.text('my draft'), findsOneWidget);
  });

  testWidgets('offline without a copy says that, and opens once back',
      (t) async {
    _up = false;
    await _open(t, 'gone');
    await _wait(t, 8);
    expect(_failed, findsOneWidget);
    expect(find.textContaining('no saved copy'), findsOneWidget);
    expect(find.text('Back'), findsNothing);
    _up = true;
    await _wait(t, 13);
    await _answer(t, 'gone');
    expect(_failed, findsNothing);
    expect(find.textContaining('Hello there'), findsOneWidget);

    // What is already here stays readable.
    _up = false;
    unawaited(_sockets.last.controller.close());
    await _wait(t, 20);
    expect(_failed, findsNothing);
    expect(find.textContaining('Hello there'), findsOneWidget);
  });

  testWidgets('phones keep waiting as before', on: TargetPlatform.android,
      (t) async {
    await _open(t, 'phone');
    await _wait(t, 17);
    expect(_failed, findsNothing);
  });
}

class _Socket extends StreamChannelMixin<dynamic> implements WebSocketChannel {
  final controller = StreamController<dynamic>.broadcast();
  @override
  Stream<dynamic> get stream => controller.stream;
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
  Future<void> addStream(Stream<dynamic> stream) async {}
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
  @override
  Future<void> get done => Future.value();
}
