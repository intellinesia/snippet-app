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
  _Client(this.page) : super('https://daemon.invalid', 'test-token');

  DirectThreadPage page;
  int reads = 0;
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
    reads++;
  }
}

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
    final client = _Client(DirectThreadPage(events: [_event(1)]));

    await _openThread(tester, client);
    expect(client.reads, greaterThanOrEqualTo(1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    client.reads = 0;
    directUnread.value = const {'divine': 1};

    await _openThread(tester, client);
    expect(client.reads, 1);
    expect(directUnread.value, {'divine': 0});
  });

  testWidgets('a new message at the capped end of an open thread marks read',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = _Client(DirectThreadPage(events: [
      for (var sequence = 1; sequence <= 100; sequence++) _event(sequence)
    ]));

    await _openThread(tester, client);
    client.reads = 0;
    client.page = DirectThreadPage(events: [
      for (var sequence = 2; sequence <= 101; sequence++) _event(sequence)
    ]);
    client.emitDirectMessage();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(client.reads, 1);
  });
}
