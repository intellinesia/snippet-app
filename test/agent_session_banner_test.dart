import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  for (final managed in ['agent', 'human']) {
    testWidgets('an open $managed session and its Mac banner', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('snippet/macos_notch');
      final shown = <Object?>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'showNotification') {
          shown.add((call.arguments as Map)['subtitle']);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final socket = _Socket();
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) => socket;
      addTearDown(() => DaemonClient.wsConnector = null);
      SharedPreferences.setMockInitialValues({});
      final id = 'worker-$managed';
      knownSessions[id] = SessionInfo.fromJson(
          {'id': id, 'title': 'Work', 'status': 'idle', 'managed_by': managed});
      addTearDown(() => knownSessions.remove(id));
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1100, 760);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: SessionScreen(
          client: DaemonClient('http://127.0.0.1:9090', 'tok'),
          sessionId: id,
          title: 'Work',
          onMenu: () {},
        ),
      ));
      await t.pump(const Duration(milliseconds: 400));
      Future<void> send(Map<String, dynamic> frame) async {
        socket.controller.add(jsonEncode(
            {'status': 'idle', 'workspace': '/tmp/w', ...frame}));
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 300));
        }
      }

      Map<String, dynamic> text(String s) =>
          {'kind': 'assistant_text', 'text': s};
      await send({
        'wire': 'snapshot',
        'event_offset': 0,
        'events': [text('Starting.')],
      });
      await send({
        'wire': 'delta',
        'new_events': [text('Tests pass.')],
        'event_count': 2,
        'total_events': 2,
      });
      expect(find.textContaining('Tests pass.'), findsOneWidget);
      expect(shown, managed == 'agent' ? isEmpty : hasLength(1));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
      debugDefaultTargetPlatformOverride = null;
    });
  }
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
