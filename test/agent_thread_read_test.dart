import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/direct_notifications.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/swr.dart';

CoordinationEvent _event(int sequence) => CoordinationEvent.fromJson({
      'event_id': 'e$sequence',
      'thread_id': 'direct:agent:divine|human:local',
      'sequence': sequence,
      'event_type': 'direct_message.sent',
      'actor_kind': 'agent',
      'actor_id': 'divine',
      'payload': {'body': 'message $sequence'},
      'idempotency_key': 'k$sequence',
      'created_at': '2026-12-07T10:00:00Z',
    });

class _Client extends DaemonClient {
  _Client(this.page) : super('https://daemon-${_next++}.invalid', 'test-token');

  static int _next = 0;
  DirectThreadPage page;
  final reads = <(int, String)>[];
  int legacyReads = 0;
  int _readThrough = 0;
  int serverOnlyUnread = 0;
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  void emitDirectMessage() => _events.add({
        'kind': 'coordination_event',
        'event': {
          'event_type': 'direct_message.sent',
          'thread_id': 'direct:agent:divine|human:local',
        },
      });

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
      page;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => const [];

  @override
  Future<List<InboxEntry>> agentInbox(
    String agentId, {
    String? contains,
    String? kind,
    int? before,
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<void> markAgentThreadRead({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
  }) async {
    legacyReads++;
  }

  @override
  Future<void> markAgentThreadReadThrough({
    required String peerId,
    required int sequence,
    required String eventId,
  }) async {
    reads.add((sequence, eventId));
    if (sequence > _readThrough) _readThrough = sequence;
  }

  @override
  Future<List<DirectThreadSummary>> directThreads({
    String actorKind = 'human',
    String actorId = 'local',
  }) async => [
    DirectThreadSummary.fromJson({
      'thread_id': directThreadIdFor('divine'),
      'peer_kind': 'agent',
      'peer_id': 'divine',
      'last_sequence': page.events.last.sequence + serverOnlyUnread,
      'unread': page.events.where((e) => e.sequence > _readThrough).length + serverOnlyUnread,
    }),
  ];
}

DirectThreadPage _page(int lo, int hi) => DirectThreadPage(
  events: [for (var n = lo; n <= hi; n++) _event(n)],
  readThroughSupported: true,
);

Future<void> _openThread(WidgetTester tester, _Client client) async {
  await tester.pumpWidget(MaterialApp(
    home: AgentThreadScreen(
      client: client,
      agentId: 'divine',
      agentName: 'Divine',
    ),
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDirectCancel = (_) async {};
  });
  tearDown(() {
    debugDirectCancel = null;
    directUnread.value = const {};
  });

  testWidgets('reopening a cached direct thread marks it read again',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _Client(_page(1, 1));

    await _openThread(tester, client);
    expect(client.reads, [(1, 'e1')]);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    client.reads.clear();
    // This server row has not reached the chat yet. A receipt for message 1
    // cannot zero its badge.
    client.serverOnlyUnread = 1;
    directUnread.value = const {'divine': 1};

    await _openThread(tester, client);
    expect(client.reads, [(1, 'e1')]);
    expect(client.legacyReads, 0);
    expect(directUnread.value, {'divine': 1});
  });

  testWidgets('a new message at the capped end of an open thread marks read',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _Client(_page(1, 100));

    await _openThread(tester, client);
    client.reads.clear();
    client.page = _page(2, 101);
    client.emitDirectMessage();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(client.reads, [(101, 'e101')]);
  });

  testWidgets('an incoming DM stays unread while the user is up in history',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _Client(_page(1, 100));
    await _openThread(tester, client);
    expect(client.reads.last, (100, 'e100'));

    // The reversed transcript scrolls towards older rows at positive offsets.
    final transcript = tester.state<ScrollableState>(
        find.byType(Scrollable).first);
    transcript.position.jumpTo(600);
    await tester.pumpAndSettle();
    expect(transcript.position.pixels, greaterThan(400));
    client.reads.clear();

    client.page = _page(2, 101);
    client.emitDirectMessage();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(client.reads, isEmpty);
    expect(transcript.position.pixels, greaterThan(400));

    transcript.position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(client.reads, [(101, 'e101')]);
  });

  testWidgets('old daemon capability absence never falls back to mark all',
      (tester) async {
    final client = _Client(DirectThreadPage(events: [_event(1)]));
    await _openThread(tester, client);
    expect(client.reads, isEmpty);
    expect(client.legacyReads, 0);
  });
}
