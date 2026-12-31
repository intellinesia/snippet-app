import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/canvas/canvas_link.dart' show CanvasCardSegment;
import 'package:snippet/canvas/artifact_link_card.dart' show LinkedPreviews;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/canvas/canvas_link_card.dart';
import 'package:snippet/chat/shared_artifact_line.dart';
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

  /// Messages the service sent as Lead, from no session.
  final notices = <int>{};
  final payloads = <int, Map<String, Object?>>{};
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
              ...?payloads[i],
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
List<Map<String, Object?>> _send(int i) => [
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
            'thread_id': directThreadIdFor('lead'),
          },
        },
      },
    ];

/// Lead's `present.share` delivering message [i]. Neither receipt the service
/// returns has a sequence.
List<Map<String, Object?>> _present(
        int i, Object? target, Map<String, Object?> shared) =>
    [
      {
        'kind': 'tool_call',
        'tool_name': 'present',
        'arguments': {'action': 'share', 'to': 'human', 'artifact_id': target},
      },
      {
        'kind': 'tool_result',
        'tool_name': 'present',
        'result': {
          'status': 'success',
          'data': {
            'event_id': 'e$i',
            'thread_id': directThreadIdFor('lead'),
            'to': 'human',
            ...shared,
          },
        },
      },
    ];

const _artifact = {
  'session': 'lead',
  'id': 'plan',
  'version': 1,
  'title': 'Release plan',
  'kind': 'markdown',
  'url': '/a',
};

List<Map<String, Object?>> _shareArtifact(int i) => _present(i, 'plan', {
      'artifact': _artifact,
      'ref': 'lead/plan@1',
    });

List<Map<String, Object?>> _shareCanvas(int i,
        {String link = 'canvas:board-1/frame-2'}) =>
    _present(i, link, {
      'canvas': {'id': 'board-1', 'title': 'Checkout board', 'link': link},
      'link': link,
    });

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

  void snapshot(List<Map<String, Object?>> events,
      {String id = 'lead', bool working = false}) {
    for (final s in sockets) {
      if (s.closed || !s.uri.path.contains('attach')) continue;
      s.add({
        'wire': 'snapshot',
        'session_id': id,
        'status': working ? 'running' : 'idle',
        'events': events,
      });
    }
  }

  Widget screen({bool live = true, String id = 'lead'}) => MaterialApp(
        theme: buildAppTheme(),
        home: SessionScreen(
          client: client,
          sessionId: id,
          title: 'Lead',
          embedded: true,
          acceptDrops: live,
          live: live,
        ),
      );

  Future<void> show(WidgetTester t, List<Map<String, Object?>> events,
      {bool live = true, String id = 'lead', bool working = false}) async {
    await t.pumpWidget(screen(live: live, id: id));
    await settle(t);
    snapshot(events, id: id, working: working);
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

  testWidgets('sends above the screen stay unread until scrolled to',
      (t) async {
    await show(t, [
      ..._send(1), ..._send(2), ..._send(3), ..._replies(80), //
    ]);
    // In front and at the end, with every send above the viewport.
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    for (var i = 0; i < 40 && client.reads.isEmpty; i++) {
      await t.drag(find.byType(Scrollable).first, const Offset(0, 300));
      await settle(t);
    }
    // The whole list: nothing was acknowledged on the way up.
    expect(client.reads, [('lead', 3, 'e3')]);
    expect(directUnread.value, {'lead': 0});
    await close(t);
  });

  testWidgets('a stale cached transcript neither draws nor reads', (t) async {
    await show(t, _replies(80));
    await close(t);
    client.reads.clear();
    client.read = 0;
    directUnread.value = const {'lead': 3};
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    // Reopened: the live transcript, not yet here, has rows for the sends.
    await t.pumpWidget(screen());
    await settle(t);
    expect(find.textContaining('Reply 79', findRichText: true), findsWidgets);
    expect(find.text('message 3'), findsNothing);
    expect(client.reads, isEmpty);

    snapshot([..._send(1), ..._send(2), ..._send(3), ..._replies(80)]);
    await settle(t);
    expect(find.text('message 3'), findsNothing);
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    await close(t);
  });

  testWidgets('while Lead works, a message waits for its own row', (t) async {
    await show(t, sent, working: true);
    client.last = 4;
    unawaited(_sync(client));
    await settle(t);
    expect(client.reads, [('lead', 3, 'e3')]);
    expect(directUnread.value, {'lead': 1});
    expect(find.text('message 4'), findsNothing);

    snapshot([...sent, ..._send(4)], working: true);
    await settle(t);
    expect(client.reads.last, ('lead', 4, 'e4'));
    expect(directUnread.value, {'lead': 0});
    expect(find.text('message 4'), findsNothing);
    await close(t);
  });

  testWidgets('a reminder sent as Lead is drawn, then read', (t) async {
    await show(t, sent);
    client
      ..last = 4
      ..notices.add(4);
    unawaited(_sync(client));
    await settle(t);
    expect(find.text('message 4'), findsOneWidget);
    expect(client.reads.last, ('lead', 4, 'e4'));
    expect(directUnread.value, {'lead': 0});
    // Reading it does not take it away.
    await settle(t);
    expect(find.text('message 4'), findsOneWidget);
    await close(t);
  });

  testWidgets('a reminder below the screen stays unread', (t) async {
    await show(t, sent);
    final list = find.byType(Scrollable).first;
    await t.drag(list, const Offset(0, 900));
    await settle(t);
    client
      ..last = 4
      ..notices.add(4);
    unawaited(_sync(client));
    await settle(t);
    expect(client.reads, [('lead', 3, 'e3')]);
    expect(directUnread.value, {'lead': 1});
    await t.drag(list, const Offset(0, -4000));
    await settle(t);
    expect(client.reads.last, ('lead', 4, 'e4'));
    await close(t);
  });

  // Drawn as its preview, the same way a canvas shows in any chat.
  final canvasCard = find.byWidgetPredicate((w) =>
      w is LinkedPreviews &&
      w.segments.length == 1 &&
      w.segments.first is CanvasCardSegment &&
      (w.segments.first as CanvasCardSegment).title == 'Checkout board' &&
      (w.segments.first as CanvasCardSegment).ref.format() ==
          'canvas:board-1/frame-2');

  for (final (name, share, card) in [
    ('an artifact', _shareArtifact(3), find.byType(SharedArtifactLine)),
    ('a canvas', _shareCanvas(3), canvasCard),
  ]) {
    testWidgets('$name share is drawn as its card, and read there', (t) async {
      await show(t, [..._replies(40), ...share], working: true);
      expect(card, findsOneWidget);
      expect(find.textContaining('Shared a'), findsNothing);
      expect(client.reads, [('lead', 3, 'e3')]);
      expect(directUnread.value, {'lead': 0});
      await close(t);
    });

    testWidgets('$name share above the screen stays unread until scrolled to',
        (t) async {
      await show(t, [...share, ..._replies(80)], working: true);
      expect(client.reads, isEmpty);
      expect(directUnread.value, {'lead': 3});
      for (var i = 0; i < 40 && client.reads.isEmpty; i++) {
        await t.drag(find.byType(Scrollable).first, const Offset(0, 300));
        await settle(t);
      }
      expect(card, findsOneWidget);
      expect(client.reads, [('lead', 3, 'e3')]);
      await close(t);
    });
  }

  testWidgets('a share with no card is not read from its tool row', (t) async {
    await show(t, [..._replies(40), ..._shareCanvas(3, link: 'canvas:')],
        working: true);
    expect(find.byType(CanvasLinkCard), findsNothing);
    expect(client.reads, isEmpty);
    expect(directUnread.value, {'lead': 3});
    await close(t);
  });

  testWidgets('a share made outside the present tool is drawn with its card',
      (t) async {
    await show(t, sent);
    client
      ..last = 4
      ..payloads[4] = {
        'body': 'Checkout board\ncanvas:board-1/frame-2',
        'canvas': {
          'id': 'board-1',
          'title': 'Checkout board',
          'link': 'canvas:board-1/frame-2',
        },
      };
    unawaited(_sync(client));
    await settle(t);
    // Drawn as its preview, the same way anything else shared shows.
    expect(find.byType(LinkedPreviews), findsOneWidget);
    expect(client.reads.last, ('lead', 4, 'e4'));

    client
      ..last = 5
      ..payloads[5] = {'body': 'Release plan', 'artifact': _artifact};
    unawaited(_sync(client));
    await settle(t);
    expect(find.byType(SharedArtifactLine), findsOneWidget);
    expect(client.reads.last, ('lead', 5, 'e5'));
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
