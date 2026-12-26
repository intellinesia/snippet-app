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
  bool fails = false;

  /// Messages the service sent as Lead, with no row in its session.
  final notices = <int>{};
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
      DirectThreadPage(readThroughSupported: true, events: [
        for (var i = 1; i <= last; i++)
          CoordinationEvent.fromJson({
            'event_id': 'e$i',
            'thread_id': directThreadIdFor('lead'),
            'sequence': i,
            'event_type': 'direct_message.sent',
            'actor_kind': 'agent',
            'actor_id': 'lead',
            'payload': {
              'body': 'message $i',
              if (!notices.contains(i)) 'origin_session': 'lead',
            },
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

List<Map<String, Object?>> _replies(int n) => [
      for (var i = 0; i < n; i++) {'kind': 'assistant_text', 'text': 'Reply $i'},
    ];

/// Lead's step sending message [i], with the receipt the service returns.
List<Map<String, Object?>> _send(int i, {String to = 'lead'}) => [
      {
        'kind': 'tool_call',
        'tool_name': 'message',
        'arguments': {'action': 'send', 'to': 'human', 'body': 'message $i'},
      },
      {
        'kind': 'tool_result',
        'tool_name': 'message',
        'result': {
          'status': 'ok',
          'data': {
            'event_id': 'e$i',
            'sequence': i,
            'thread_id': directThreadIdFor(to),
          },
        },
      },
    ];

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

  void snapshot(List<Map<String, Object?>> events, {String id = 'lead'}) {
    for (final s in sockets) {
      if (s.closed || !s.uri.path.contains('attach')) continue;
      s.add({
        'wire': 'snapshot',
        'session_id': id,
        'status': 'idle',
        'events': events,
      });
    }
  }

  Future<void> show(WidgetTester t, List<Map<String, Object?>> events,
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
    snapshot(events, id: id);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
  }

  final sent = [..._replies(40), ..._send(1), ..._send(2), ..._send(3)];

  testWidgets('viewing Lead reads the messages its rows show', (t) async {
    await show(t, sent);
    expect(client.reads, [('lead', 3, 'e3')]);
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('a message with no row yet stays unread until its row is drawn',
      (t) async {
    await show(t, sent);
    client.last = 4;
    unawaited(_sync(client));
    await settle(t);
    // In front, at the end, and still not acknowledged.
    expect(client.reads, [('lead', 3, 'e3')]);
    expect(directUnread.value, {'lead': 1});

    snapshot([...sent, ..._send(4)]);
    await settle(t);
    expect(client.reads.last, ('lead', 4, 'e4'));
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('the read stops at the newest message drawn', (t) async {
    await show(t, [..._replies(40), ..._send(1), ..._send(2)]);
    expect(client.reads, [('lead', 2, 'e2')]);
    expect(directUnread.value, {'lead': 1});
    await close(t);
  });

  testWidgets('a row below the screen stays unread until scrolled to',
      (t) async {
    await show(t, [..._replies(40), ..._send(1), ..._send(2)]);
    final list = find.byType(Scrollable).first;
    await t.drag(list, const Offset(0, 600));
    await settle(t);
    snapshot([..._replies(40), ..._send(1), ..._send(2), ..._replies(20), ..._send(3)]);
    await settle(t);
    expect(directUnread.value, {'lead': 1});
    await t.drag(list, const Offset(0, -4000));
    await settle(t);
    expect(client.reads.last, ('lead', 3, 'e3'));
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets("Lead's sends to someone else read nothing", (t) async {
    await show(t, [..._replies(4), ..._send(3, to: 'ana')]);
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    await close(t);
  });

  testWidgets('notices with no row of their own are not counted', (t) async {
    client.notices.addAll([2, 3]);
    unawaited(_sync(client));
    await settle(t);
    expect(directUnread.value, {'lead': 1});
    await close(t);
  });

  testWidgets('a hidden Lead tab keeps the count until it is shown', (t) async {
    await show(t, sent, live: false);
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    await show(t, sent);
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('an app in the background keeps the count', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await show(t, sent);
    expect(client.reads, isEmpty);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('another session leaves Lead unread', (t) async {
    await show(t, sent, id: 'work');
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    await close(t);
  });

  testWidgets('a failed read keeps the count and does not spin', (t) async {
    client.fails = true;
    await show(t, sent);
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
