import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/chat/agent_panel_body.dart';
import 'package:snippet/models.dart';

import 'support/wake_fakes.dart';

class _Client extends FakeWakeClient {
  @override
  Future<List<TaskItem>> tasks({
    String? status,
    String? agentId,
    int? limit,
  }) async =>
      const [];
}

class _LeadClient extends _Client {
  String profile = 'running';
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [
        SessionInfo.fromJson({'id': 's1', 'title': 'Lead', 'profile': profile})
      ];
}

class _FlakyClient extends _Client {
  bool down = true;
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      down ? throw Exception('offline') : const [];
}

const _prose = 'Hi boss, the consolidated desktop pass is provisional.';
const _detail = 'Reviewing the settings dialog spec';

CoordinationAgent _agent({String state = 'idle'}) =>
    CoordinationAgent.fromJson({
      'id': 'mobile-ui-design',
      'display_name': 'Mobile UI Design',
      'last_message': {
        'text': _prose,
        'at': DateTime.now()
            .subtract(const Duration(hours: 3))
            .toUtc()
            .toIso8601String(),
      },
      'presence': state == 'idle'
          ? {'state': 'idle'}
          : {
              'state': state,
              'detail': _detail,
              'since': DateTime.now()
                  .subtract(const Duration(minutes: 4))
                  .toUtc()
                  .toIso8601String(),
            },
    });

Future<void> _pump(WidgetTester t, {String state = 'idle'}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(400, 1400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: AgentPanelBody(
          client: _Client(),
          agentId: 'mobile-ui-design',
          name: 'Mobile UI Design',
          sub: 'mobile-ui-design · swe-2.1',
          agent: _agent(state: state),
          onInbox: () {},
          onBoard: () {},
          onMemory: () {},
          onTasks: () {},
          settings: [AgentSettingRow('activity', 'Automated wakes', () {})],
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('panel never presents quiet or working presence', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await _pump(t, state: 'working');
    expect(find.textContaining('Quiet'), findsNothing);
    expect(find.text(_detail), findsNothing);
    expect(find.text('Working'), findsNothing);
    expect(find.text('Working on'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('waiting presence stays visible with what it waits on',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await _pump(t, state: 'waiting');
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.text(_detail), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("Lead's model row follows its session, not the saved profile",
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = _LeadClient();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AgentPanelBody(
            client: client,
            agentId: 'lead',
            name: 'Lead',
            sub: 'Coordinator',
            sessionId: 's1',
            onModel: () {},
            agent: CoordinationAgent.fromJson(
                {'id': 'lead', 'display_name': 'Lead', 'profile': 'saved'}),
            settings: const [],
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('running'), findsOneWidget);
    expect(find.text('saved'), findsNothing);

    client.profile = 'picked';
    modelsRevision.value++;
    await t.pumpAndSettle();
    expect(find.text('picked'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('sessions that fail to load say so and can be retried',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = _FlakyClient();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AgentPanelBody(
              client: client,
              agentId: 'acra',
              name: 'Acra',
              sub: 'Builder',
              settings: const []),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text("Couldn't load sessions"), findsOneWidget);
    expect(find.text("Couldn't load tasks"), findsNothing);

    client.down = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text("Couldn't load sessions"), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  test('working on is the latest live session the agent runs', () {
    SessionInfo s(String id, String agent, String status, int at) =>
        SessionInfo.fromJson({
          'id': id,
          'title': id,
          'status': status,
          'worker_agent_id': agent,
          'last_active': at,
        });
    final all = [
      s('old', 'a', 'running', 10),
      s('new', 'a', 'running', 20),
      s('idle', 'a', 'idle', 30),
      s('other', 'b', 'running', 40),
    ];
    expect(agentWorkingOn(all, 'a')?.id, 'new');
    expect(agentWorkingOn(all, 'c'), isNull);
  });
}
