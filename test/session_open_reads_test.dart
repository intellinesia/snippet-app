import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  testWidgets('opening a session reads the session list once', (tester) async {
    // The desktop composer names the model, which proves both loaders finished.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    DaemonClient.wsConnector =
        (uri, {connectTimeout, pingInterval}) => _Socket();
    addTearDown(() => DaemonClient.wsConnector = null);

    final hits = <String>[];
    // Bound and served in real async, so its idle timer is not a fake one.
    final server = (await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        hits.add(req.uri.path);
        final body = switch (req.uri.path) {
          '/sessions' => [
              {
                'id': 's1',
                'title': 'One',
                'folder': '/tmp',
                'profile': 'pinned-model'
              }
            ],
          '/config' => {
              'active': 'default-model',
              'profiles': [
                {
                  'name': 'default-model',
                  'provider': 'p',
                  'model': 'm',
                  'active': true
                },
                {'name': 'pinned-model', 'provider': 'p', 'model': 'n'},
              ],
            },
          _ => null,
        };
        if (body == null) req.response.statusCode = 404;
        req.response.write(jsonEncode(body));
        await req.response.close();
      });
      return server;
    }))!;

    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: SessionScreen(
        client: DaemonClient('http://127.0.0.1:${server.port}', 'tok'),
        sessionId: 's1',
        title: 'One',
        embedded: true,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    final pinned = find.textContaining('pinned-model');
    for (var i = 0; i < 100 && pinned.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(pinned, findsWidgets);
    expect(hits.where((p) => p == '/sessions'), hasLength(1));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => server.close(force: true));
    // Past the longest request timeout, so no timer outlives the test.
    await tester.pump(const Duration(minutes: 6));
    debugDefaultTargetPlatformOverride = null;
  });
}

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  final _incoming = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => _incoming.stream;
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
