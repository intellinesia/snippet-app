import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/screens/mobile_home/mobile_home_screen.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

CoordinationEvent _ev(
  String id,
  int seq,
  String actorKind,
  String body, {
  String actorId = 'growth',
  String threadId = 'thread',
  Map<String, dynamic> extra = const {},
}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': threadId,
      'sequence': seq,
      'actor_kind': actorKind,
      'actor_id': actorKind == 'human' ? 'local' : actorId,
      'idempotency_key': 'k-$id',
      'created_at': DateTime(2026, 11, 12, 10, 0, seq).toIso8601String(),
      'payload': {'body': body, ...extra},
    });

GroupSummary _group({
  required String id,
  required String title,
  bool archived = false,
}) =>
    GroupSummary.fromJson({
      'id': id,
      'title': title,
      'members': [
        {'kind': 'human', 'id': 'local'},
        {'kind': 'agent', 'id': 'growth'},
        {'kind': 'agent', 'id': 'snippet'},
        {'kind': 'agent', 'id': 'skipper'},
      ],
      'lead': 'growth',
      'created_at': '2026-11-12T00:00:00Z',
      'last_event_at': '2026-11-12T10:00:00Z',
      if (archived) ...{
        'status': 'archived',
        'archived_at': '2026-11-12T11:00:00Z',
      },
    });

class _Client extends DaemonClient {
  _Client({
    required this.directEvents,
    required this.deliveries,
    required this.groupEventsForThread,
    required this.groupList,
  }) : super('https://daemon.invalid', 'test-token');

  final List<CoordinationEvent> directEvents;
  final Map<String, MessageDelivery> deliveries;
  final List<CoordinationEvent> groupEventsForThread;
  final List<GroupSummary> groupList;
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<List<GroupSummary>> groups() async => groupList;

  @override
  Future<List<GroupSummary>> groupsIncludingArchived() async => groupList;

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
      DirectThreadPage(events: directEvents, deliveries: deliveries);

  @override
  Future<List<CoordinationEvent>> groupEvents(String id,
          {int after = 0, int limit = 100}) async =>
      groupEventsForThread;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'growth', 'display_name': 'Growth'}),
        CoordinationAgent.fromJson(
            {'id': 'snippet', 'display_name': 'Snippet'}),
        CoordinationAgent.fromJson(
            {'id': 'skipper', 'display_name': 'Skipper'}),
      ];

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
  }) async {}
}

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(find.byWidgetPredicate(
        (w) =>
            w is RepaintBoundary &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('receipt-ux-shot')));
    final img = await b.toImage(pixelRatio: 1);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _pump(
  WidgetTester t,
  Widget child, {
  required bool light,
  required String surface,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(390, 844);
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  await t.pumpWidget(RepaintBoundary(
    key: ValueKey('receipt-ux-shot-$surface'),
    child: MaterialApp(
        debugShowCheckedModeBanner: false, theme: buildAppTheme(), home: child),
  ));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _openMessageInfo(WidgetTester tester, String text) async {
  await tester.longPress(find.text(text));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.tap(find.text('Message info'));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  final group = _group(id: 'group:g1', title: 'Harness Improvements');
  final archived = _group(
    id: 'group:archived',
    title: 'Archived old crew',
    archived: true,
  );
  final deliveredAt = DateTime(2026, 11, 12, 10, 1);
  final seenAt = DateTime(2026, 11, 12, 10, 2);

  final direct = [
    _ev('d1', 1, 'agent', 'I can put the detail in message info.'),
    _ev('d2', 2, 'human', 'First receipt detail'),
    _ev('d3', 3, 'human', 'Second accepted only'),
  ];
  final deliveries = {
    'd2': MessageDelivery(deliveredAt: deliveredAt, readAt: seenAt),
  };
  final groupEvents = [
    _ev('g1', 1, 'agent', 'Receipts are now compact ticks.',
        actorId: 'growth', threadId: 'group:g1'),
    _ev(
      'g2',
      2,
      'human',
      'Much better. Who has seen this?',
      threadId: 'group:g1',
      extra: {
        'receipts': {
          'agents': [
            {
              'agent_id': 'growth',
              'state': 'replied',
              'delivered_at': deliveredAt.toIso8601String(),
              'seen_at': seenAt.toIso8601String(),
              'replied_at':
                  seenAt.add(const Duration(minutes: 1)).toIso8601String(),
            },
            {
              'agent_id': 'snippet',
              'state': 'seen',
              'delivered_at': deliveredAt.toIso8601String(),
              'seen_at': seenAt.toIso8601String(),
            },
            {'agent_id': 'skipper', 'state': 'skipped'},
          ],
        },
      },
    ),
  ];

  for (final light in [true, false]) {
    final suffix = light ? 'light' : 'dark';
    testWidgets('receipt UX captures $suffix', (tester) async {
      addTearDown(tester.view.reset);
      final client = _Client(
        directEvents: direct,
        deliveries: deliveries,
        groupEventsForThread: groupEvents,
        groupList: [group, archived],
      );

      await _pump(
        tester,
        Scaffold(
          body: MobileHomeScreen(
            client: client,
            sessions: const [],
            agents: const [],
            onOpenSession: (_) {},
            onOpenAgent: (_) {},
            onOpenLead: () {},
            onSettings: () {},
            onPlus: (_) {},
          ),
        ),
        light: light,
        surface: 'home',
      );
      await tester.tap(find.byKey(const ValueKey('everyone-handle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Harness Improvements'), findsOneWidget);
      expect(find.text('Archived old crew'), findsNothing);
      await _shot(tester, 'group-list-archived-hidden-$suffix');

      await _pump(
        tester,
        AgentThreadScreen(
            client: client, agentId: 'growth', agentName: 'Growth'),
        light: light,
        surface: 'dm',
      );
      expect(find.text('Delivered'), findsNothing);
      expect(find.textContaining('Read '), findsNothing);
      await _shot(tester, 'agent-dm-compact-ticks-$suffix');

      await _openMessageInfo(tester, 'First receipt detail');
      expect(find.byKey(const ValueKey('message-info-row-Growth')),
          findsOneWidget);
      await _shot(tester, 'agent-dm-message-info-$suffix');

      await _pump(
        tester,
        GroupThreadScreen(client: client, group: group),
        light: light,
        surface: 'group',
      );
      expect(find.textContaining('Delivered to'), findsNothing);
      await _shot(tester, 'group-compact-ticks-$suffix');

      await _openMessageInfo(tester, 'Much better. Who has seen this?');
      expect(find.byKey(const ValueKey('message-info-row-Growth')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('message-info-row-Skipper')),
          findsOneWidget);
      await _shot(tester, 'group-message-info-$suffix');
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
