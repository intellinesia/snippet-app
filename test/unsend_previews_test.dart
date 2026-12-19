import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/screens/agent_card.dart';
import 'package:snippet/screens/agents_sidebar_panel.dart';

const _thread = 'direct:agent:alpha|human:local';
const _leadThread = 'direct:agent:lead|human:local';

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

CoordinationEvent _leadEv(String id, int seq, String body,
        [Map<String, dynamic> extra = const {}]) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': _leadThread,
      'sequence': seq,
      'event_type': 'direct_message.sent',
      'actor_kind': 'agent',
      'actor_id': 'lead',
      'created_at': '2026-11-12T10:00:0${seq}Z',
      'payload': {'body': body, ...extra},
    });

SessionInfo _leadSession() => SessionInfo.fromJson({
      'id': 'lead',
      'title': 'Lead',
      'status': 'idle',
    });

class _Client extends DaemonClient {
  _Client(String url, {this.includeLead = false}) : super(url, 'test-token');

  final bool includeLead;
  final _events = DeviceEventHub.local();
  bool failThreads = false;
  int pageCalls = 0;
  Future<DirectThreadPage> Function(String peerId, int call)? pageHandler;
  List<CoordinationEvent> page = [
    _ev('m1', 1, 'earlier words'),
    _ev('m2', 2, 'leaked secret'),
  ];
  List<CoordinationEvent> leadPage = [
    _leadEv('l1', 1, 'lead earlier words'),
    _leadEv('l2', 2, 'lead leaked secret'),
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
        if (includeLead)
          CoordinationAgent.fromJson({
            'id': 'lead',
            'display_name': 'Lead',
            'handle': 'lead',
            'kind': 'lead',
            'status': 'active',
            'last_message': {
              'text': 'lead leaked secret',
              'from': 'agent',
              'at': '2026-11-12T10:00:02Z',
            },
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
      if (includeLead)
        DirectThreadSummary.fromJson({
          'thread_id': _leadThread,
          'peer_kind': 'agent',
          'peer_id': 'lead',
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
  }) {
    final call = ++pageCalls;
    final handler = pageHandler;
    if (handler != null) return handler(peerId, call);
    return Future.value(
        DirectThreadPage(events: peerId == 'lead' ? leadPage : page));
  }
}

const _stamp = {'at': '2026-11-12T10:05:00Z', 'by_kind': 'human'};

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('a live unsend in an agent chat refreshes its preview',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client('https://live.invalid');
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: AgentsSidebarPanel(client: client))));
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsOneWidget);

    client.page = [
      _ev('m1', 1, 'earlier words'),
      _ev('m2', 2, '', {'unsent': _stamp})
    ];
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
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: AgentsSidebarPanel(client: client))));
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
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: AgentsSidebarPanel(client: client))));
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsOneWidget);
    await t.pumpWidget(const SizedBox());

    // Unsent while the panel was away; the shell marks the previews stale.
    client.page = [
      _ev('m1', 1, 'earlier words'),
      _ev('m2', 2, '', {'unsent': _stamp})
    ];
    markDirectPreviewsStale(client.baseUrl, _thread);
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: AgentsSidebarPanel(client: client))));
    expect(find.textContaining('leaked secret'), findsNothing);
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsNothing);
    expect(find.textContaining('earlier words'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a live unsend in the Lead chat blanks and refreshes its preview',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = _Client('https://lead-live.invalid', includeLead: true);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AgentsSidebarPanel(
                client: client,
                lead: _leadSession(),
                onOpenLead: () {},
                embedded: true))));
    await t.pumpAndSettle();
    expect(_preview('lead leaked secret'), findsOneWidget);

    client.leadPage = [
      _leadEv('l1', 1, 'lead earlier words'),
      _leadEv('l2', 2, '', {'unsent': _stamp})
    ];
    client.deviceEvents.add({
      'kind': 'message_unsent',
      'event_id': 'l2',
      'thread_id': _leadThread,
    });
    await t.pumpAndSettle();
    expect(_preview('lead leaked secret'), findsNothing);
    expect(_preview('lead earlier words'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a failed Lead preview refetch leaves the unsend blank',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = _Client('https://lead-blank.invalid', includeLead: true);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AgentsSidebarPanel(
                client: client,
                lead: _leadSession(),
                onOpenLead: () {},
                embedded: true))));
    await t.pumpAndSettle();
    expect(_preview('lead leaked secret'), findsOneWidget);

    client.failThreads = true;
    client.deviceEvents.add({
      'kind': 'message_unsent',
      'event_id': 'l2',
      'thread_id': _leadThread,
    });
    await t.pumpAndSettle();
    expect(_preview('lead leaked secret'), findsNothing);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'a remount after a Lead unsend does not paint the remembered preview',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = _Client('https://lead-remount.invalid', includeLead: true);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AgentsSidebarPanel(
                client: client,
                lead: _leadSession(),
                onOpenLead: () {},
                embedded: true))));
    await t.pumpAndSettle();
    expect(_preview('lead leaked secret'), findsOneWidget);
    await t.pumpWidget(const SizedBox());

    client.leadPage = [
      _leadEv('l1', 1, 'lead earlier words'),
      _leadEv('l2', 2, '', {'unsent': _stamp})
    ];
    markDirectPreviewsStale(client.baseUrl, _leadThread);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AgentsSidebarPanel(
                client: client,
                lead: _leadSession(),
                onOpenLead: () {},
                embedded: true))));
    expect(_preview('lead leaked secret'), findsNothing);
    await t.pumpAndSettle();
    expect(_preview('lead leaked secret'), findsNothing);
    expect(_preview('lead earlier words'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a pre-unsend preview fetch cannot restore the unsent text',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client('https://race.invalid');
    final gates = <Completer<DirectThreadPage>>[];
    client.pageHandler = (peerId, call) {
      while (gates.length < call) {
        gates.add(Completer<DirectThreadPage>());
      }
      return gates[call - 1].future;
    };
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: AgentsSidebarPanel(client: client))));
    await t.pump();
    await t.pump();
    expect(client.pageCalls, greaterThan(0));

    client.deviceEvents.add(
        {'kind': 'message_unsent', 'event_id': 'm2', 'thread_id': _thread});
    await t.pump();
    gates[0].complete(DirectThreadPage(events: [
      _ev('m1', 1, 'earlier words'),
      _ev('m2', 2, 'leaked secret'),
    ]));
    await t.pump();
    expect(find.textContaining('leaked secret'), findsNothing);

    for (var i = 0; gates.length < 2 && i < 10; i++) {
      await t.pump();
    }
    expect(gates.length, greaterThanOrEqualTo(2));
    gates[1].complete(DirectThreadPage(events: [
      _ev('m1', 1, 'earlier words'),
      _ev('m2', 2, '', {'unsent': _stamp}),
    ]));
    await t.pumpAndSettle();
    expect(find.textContaining('leaked secret'), findsNothing);
    expect(find.textContaining('earlier words'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}

/// A sidebar row whose preview carries [text]. Desktop rows can be one line,
/// so this reads the preview the row holds rather than painted text.
Finder _preview(String text) => find.byWidgetPredicate(
    (w) => w is AgentRowShell && w.preview.contains(text),
    description: 'agent row previewing "$text"');
