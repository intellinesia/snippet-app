import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/screens/agents_sidebar_panel.dart';

const _thread = 'direct:agent:alpha|human:local';

CoordinationEvent _ev(String id, int seq, String body,
        [Map<String, dynamic> extra = const {}]) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': _thread,
      'sequence': seq,
      'event_type': 'direct_message.sent',
      'actor_kind': 'agent',
      'actor_id': 'alpha',
      'created_at': '2026-11-12T10:00:0${seq}Z',
      'payload': {'body': body, ...extra},
    });

class _Client extends DaemonClient {
  _Client(String url) : super(url, 'test-token');

  final _events = DeviceEventHub.local();
  bool failThreads = false;
  List<CoordinationEvent> page = [
    _ev('m1', 1, 'earlier words'),
    _ev('m2', 2, 'leaked secret'),
  ];

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({
          'id': 'alpha',
          'display_name': 'Alpha',
          'handle': 'alpha',
          'role': 'r',
          'status': 'active',
        }),
      ];

  @override
  Future<List<GroupSummary>> groups() async => const [];

  @override
  Future<List<DirectThreadSummary>> directThreads({
    String actorKind = 'human',
    String actorId = 'local',
  }) async {
    if (failThreads) throw StateError('offline');
    return [
        DirectThreadSummary.fromJson({
          'thread_id': _thread,
          'peer_kind': 'agent',
          'peer_id': 'alpha',
          'last_sequence': 2,
        }),
      ];
  }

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
      DirectThreadPage(events: page);
}

const _stamp = {'at': '2026-11-12T10:05:00Z', 'by_kind': 'human'};

void main() {
  testWidgets('a live unsend in an agent chat refreshes its preview',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client('https://live.invalid');
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: AgentsSidebarPanel(client: client))));
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsOneWidget);

    client.page = [_ev('m1', 1, 'earlier words'), _ev('m2', 2, '', {'unsent': _stamp})];
    client.deviceEvents.add(
        {'kind': 'message_unsent', 'event_id': 'm2', 'thread_id': _thread});
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsNothing);
    expect(find.textContaining('earlier words'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the frame blanks the preview before, and without, a refetch',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client('https://blank.invalid');
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: AgentsSidebarPanel(client: client))));
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsOneWidget);

    client.failThreads = true;
    client.deviceEvents.add(
        {'kind': 'message_unsent', 'event_id': 'm2', 'thread_id': _thread});
    // The refetch fails; only the frame itself can have cleared the text.
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsNothing);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  test('directPeerAgent reads either thread order', () {
    expect(directPeerAgent('direct:agent:alpha|human:local'), 'alpha');
    expect(directPeerAgent('direct:human:local|agent:zed'), 'zed');
    expect(directPeerAgent('group:g1'), isNull);
  });

  testWidgets('a remount after an unsend does not paint the remembered preview',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client('https://remount.invalid');
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: AgentsSidebarPanel(client: client))));
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsOneWidget);
    await t.pumpWidget(const SizedBox());

    // Unsent while the panel was away; the shell marks the previews stale.
    client.page = [_ev('m1', 1, 'earlier words'), _ev('m2', 2, '', {'unsent': _stamp})];
    markDirectPreviewsStale(client.baseUrl, _thread);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: AgentsSidebarPanel(client: client))));
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsNothing);
    expect(find.textContaining('earlier words'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
