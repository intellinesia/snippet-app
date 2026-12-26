import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/direct_notifications.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// The daemon's side of Lead's chat: [last] messages, read up to [read].
class _Client extends DaemonClient {
  _Client() : super('https://lead-${_next++}.invalid', 'test-token');
  static int _next = 0;

  int last = 3;
  int read = 0;
  bool supported = true;
  bool fails = false;
  final reads = <(String, int, String)>[];

  @override
  Future<List<DirectThreadSummary>> directThreads({
    String actorKind = 'human',
    String actorId = 'local',
  }) async =>
      [
        DirectThreadSummary.fromJson({
          'thread_id': directThreadIdFor('lead'),
          'peer_kind': 'agent',
          'peer_id': 'lead',
          'last_sequence': last,
          'unread': last - read,
        }),
      ];

  @override
  Future<DirectThreadPage> agentThreadPage({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int? beforeSequence,
    bool latest = false,
    int limit = 100,
  }) async =>
      DirectThreadPage(readThroughSupported: supported, events: [
        CoordinationEvent.fromJson({
          'event_id': 'e$last',
          'thread_id': directThreadIdFor('lead'),
          'sequence': last,
          'event_type': 'direct_message.sent',
          'actor_kind': 'agent',
          'actor_id': 'lead',
          'payload': {'body': 'message $last'},
          'created_at': '2026-12-07T10:00:00Z',
        }),
      ]);

  @override
  Future<void> markAgentThreadReadThrough({
    required String peerId,
    required int sequence,
    required String eventId,
  }) async {
    reads.add((peerId, sequence, eventId));
    if (fails) throw Exception('offline');
    read = sequence;
  }
}

void main() {
  late List<_Socket> sockets;
  late _Client client;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    sockets = [];
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      final s = _Socket(uri);
      sockets.add(s);
      return s;
    };
    client = _Client();
    directUnread.value = const {'lead': 3};
  });
  tearDown(() {
    DaemonClient.wsConnector = null;
    directUnread.value = const {};
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester t,
      {bool live = true, String id = 'lead'}) async {
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: SessionScreen(
        client: client,
        sessionId: id,
        title: 'Lead',
        embedded: true,
        acceptDrops: live,
        live: live,
      ),
    ));
    await settle(t);
    for (final s in sockets) {
      if (s.closed || !s.uri.path.contains('attach')) continue;
      s.add({
        'wire': 'snapshot',
        'session_id': id,
        'status': 'idle',
        'events': [
          for (var i = 0; i < 40; i++)
            {'kind': 'assistant_text', 'text': 'Reply $i'},
        ],
      });
    }
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets('viewing Lead reads its messages, then each new one', (t) async {
    await show(t);
    expect(client.reads, [('lead', 3, 'e3')]);
    expect(directUnread.value, {'lead': 0});

    client.last = 4;
    unawaited(_sync(client));
    await settle(t);
    expect(client.reads.last, ('lead', 4, 'e4'));
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('a hidden Lead tab keeps the count until it is shown', (t) async {
    await show(t, live: false);
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    await show(t);
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('an app in the background keeps the count', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await show(t);
    expect(client.reads, isEmpty);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('scrolled up, a new message waits for the end', (t) async {
    await show(t);
    final list = find.byType(Scrollable).first;
    await t.drag(list, const Offset(0, 400));
    await settle(t);
    client.last = 4;
    unawaited(_sync(client));
    await settle(t);
    expect(directUnread.value, {'lead': 1});
    await t.drag(list, const Offset(0, -2000));
    await settle(t);
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('another session leaves Lead unread', (t) async {
    await show(t, id: 'work');
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    await close(t);
  });

  testWidgets('a failed read keeps the count and does not spin', (t) async {
    client.fails = true;
    await show(t);
    expect(directUnread.value, {'lead': 3});
    final tries = client.reads.length;
    await settle(t);
    expect(client.reads.length, tries);
    client.fails = false;
    unawaited(_sync(client));
    await settle(t);
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('a daemon without bounded reads is left alone', (t) async {
    client.supported = false;
    await show(t);
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    await close(t);
  });
}

Future<void> _sync(_Client c) => syncDirectMessages(
    Instance(name: '', url: c.baseUrl, token: c.token),
    client: c);

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  _Socket(this.uri);
  final Uri uri;
  bool closed = false;
  final _controller = StreamController<dynamic>.broadcast();
  void add(Object frame) => _controller.add(jsonEncode(frame));
  @override
  Stream get stream => _controller.stream;
  @override
  late final WebSocketSink sink = _Sink(this);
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
  _Sink(this._socket);
  final _Socket _socket;
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) {
    _socket.closed = true;
    return _socket._controller.close();
  }

  @override
  Future get done => _socket._controller.done;
}
