import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/agent_directory.dart';
import 'package:snippet/api.dart';
import 'package:snippet/crew_status.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/all_agents_phone.dart';
import 'package:snippet/screens/mobile_home/home_data.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/sidebar.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

Map<String, dynamic> marketScoutPayload() => {
      'id': 'market-scout',
      'display_name': 'Scottie',
      'nickname': 'Scottie',
      'handle': 'scottie',
      'kind': 'worker',
      'status': 'active',
      'capabilities': const [],
      'character': '24',
      'profile': 'claude-code',
      'last_message': null,
      'presence': null,
      'needs_you': 0,
      'task_counts': const <String, int>{},
    };

CoordinationAgent marketScout() =>
    CoordinationAgent.fromJson(marketScoutPayload());

class _VisibilityClient extends DaemonClient {
  _VisibilityClient(String url) : super(url, 'test');

  final _events = DeviceEventHub.local();
  List<CoordinationAgent> agents = const [];
  Map<String, String> taskStatuses = const {};
  int agentCalls = 0;

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async {
    agentCalls++;
    return agents;
  }

  @override
  Future<TaskItem> getTask(String id) async => TaskItem.fromJson({
        'id': id,
        'status': taskStatuses[id] ?? 'in_progress',
      });

  @override
  Future<List<GroupSummary>> groups() async => const [];

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson(const {'profiles': []});
}

void main() {
  test('build agent accepts the asynchronous build task id', () {
    final body = jsonEncode({
      'build_id': 'build-row-1',
      'task_id': 'task-build-1',
      'status': 'accepted',
    });

    expect(agentBuildTaskId(body), 'task-build-1');
    expect(agentBuildTaskId('{}'), isNull);
  });

  test('a no-activity active agent parses and is standing by, not hidden', () {
    final agent = marketScout();

    expect(agent.id, 'market-scout');
    expect(agent.status, 'active');
    expect(agent.displayName, 'Scottie');
    expect(agent.needsYou, 0);
    expect(agent.presence, isNull);

    final rows = agentRows([agent], const []);
    expect(rows.working, isEmpty);
    expect(rows.needs, isEmpty);
    expect(rows.asleep, hasLength(1));
    expect(rows.asleep.single.agent.id, 'market-scout');
    expect(rows.asleep.single.state, CrewState.standingBy);
  });

  testWidgets('All agents renders a no-activity standing-by agent',
      (tester) async {
    final client = _VisibilityClient('https://agent-surface.invalid');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: QuietAgentsScreen(
          client: client,
          agents: [marketScout()],
          sessions: const [],
          groups: const [],
          onOpenAgent: (_) {},
          onOpenLead: () {},
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('Scottie'), findsOneWidget);
    expect(find.textContaining('Standing by'), findsWidgets);
  });

  testWidgets('All agents does not present desk presence as working',
      (tester) async {
    final payload = marketScoutPayload()
      ..['presence'] = {
        'state': 'working',
        'detail': 'Triaging the desk',
        'session': 'inbox-market-scout',
        'since': DateTime.now().toUtc().toIso8601String(),
      };
    final client = _VisibilityClient('https://agent-surface.invalid');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: QuietAgentsScreen(
          client: client,
          agents: [CoordinationAgent.fromJson(payload)],
          sessions: const [],
          groups: const [],
          onOpenAgent: (_) {},
          onOpenLead: () {},
        ),
      ),
    ));
    await tester.pump();

    final filters = tester.widget<MkFilterGroup<AllFilter>>(
        find.byType(MkFilterGroup<AllFilter>));
    expect(
        filters.options.firstWhere((o) => o.value == AllFilter.working).count,
        0);
    expect(
        filters.options.firstWhere((o) => o.value == AllFilter.idle).count, 1);
    expect(find.textContaining('Triaging the desk'), findsNothing);
    expect(find.byType(MkStateMark), findsNothing);
  });

  testWidgets('agent build completion refreshes the shared directory',
      (tester) async {
    final client = _VisibilityClient('https://agent-build.invalid')
      ..taskStatuses = const {'build-1': 'done'}
      ..agents = const [];
    final feed = watchCoordinationAgents(client);
    addTearDown(feed.dispose);
    await tester.pump();
    expect(feed.data, isEmpty);

    client.agents = [marketScout()];
    final completed = await awaitAgentBuild(
      client,
      'build-1',
      pause: (_) async {},
    );

    expect(completed, isTrue);
    expect(client.agentCalls, greaterThanOrEqualTo(2));
    expect(feed.data?.map((a) => a.id), contains('market-scout'));
  });

  testWidgets('build completion reaches the phone Agents home', (tester) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _VisibilityClient('https://agent-phone.invalid')
      ..taskStatuses = const {'build-1': 'done'};
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Sidebar(
          instances: const [],
          active: null,
          client: client,
          selectedSessionId: null,
          sessions: const [],
          sessionsLoading: false,
          onRefreshSessions: () {},
          onNewSession: () {},
          onSelectInstance: (_) {},
          onOpenLead: () {},
          onOpenSession: (_, __, ___) {},
          onAddInstance: () {},
          onRenameInstance: (_, __) {},
          onRemoveInstance: (_) {},
          onSessionDeleted: (_) {},
          health: {client.baseUrl: true},
          onRefreshHealth: () {},
          topInset: false,
          mobileHome: MobileHome.agents,
          onMobileHome: (_) {},
          agent: null,
          onAgent: (_) {},
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('Scottie'), findsNothing);

    client.agents = [marketScout()];
    expect(
      await awaitAgentBuild(client, 'build-1', pause: (_) async {}),
      isTrue,
    );
    await tester.pump();

    debugDefaultTargetPlatformOverride = null;
    expect(find.text('Scottie'), findsOneWidget);
  });

  testWidgets('app resume revalidates the shared directory', (tester) async {
    final client = _VisibilityClient('https://agent-resume.invalid');
    final feed = watchCoordinationAgents(client);
    addTearDown(feed.dispose);
    await tester.pump();
    expect(feed.data, isEmpty);
    final calls = client.agentCalls;

    client.agents = [marketScout()];
    WidgetsBinding.instance
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(client.agentCalls, greaterThan(calls));
    expect(feed.data?.map((a) => a.id), contains('market-scout'));
  });

  testWidgets('open thread events revalidate the shared directory',
      (tester) async {
    final client = _VisibilityClient('https://agent-open-thread.invalid');
    final feed = watchCoordinationAgents(client);
    addTearDown(feed.dispose);
    await tester.pump();
    expect(feed.data, isEmpty);
    final calls = client.agentCalls;

    client.agents = [marketScout()];
    client.deviceEvents.add({'kind': 'open_thread', 'id': 'le-1'});
    await tester.pump(const Duration(milliseconds: 350));

    expect(client.agentCalls, greaterThan(calls));
    expect(feed.data?.map((a) => a.id), contains('market-scout'));
  });
}
