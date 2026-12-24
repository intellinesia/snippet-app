import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/chat/agent_panel_body.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_wake_panel.dart';
import 'package:snippet/wake_models.dart';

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

class _BusyClient extends _Client {
  _BusyClient(this.count);
  final int count;
  bool down = false;
  List<CoordinationAgent>? agents = const [];
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      down
          ? throw Exception('offline')
          : [
              for (var i = 0; i < count; i++)
                SessionInfo.fromJson({
                  'id': 'j$i',
                  'title': 'Job $i',
                  'status': 'running',
                  'worker_agent_id': 'mobile-ui-design',
                  'last_active': 100 - i,
                })
            ];
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async =>
      agents ?? (throw Exception('offline'));
}

class _NothingClient extends FakeWakeClient {
  bool up = false;
  @override
  Future<List<TaskItem>> tasks(
          {String? status, String? agentId, int? limit}) async =>
      throw Exception('offline');
  @override
  Future<WakeSchedule?> wake(String owner, {String? name}) async =>
      throw Exception('offline');
  @override
  Future<WakeBook> wakeBook({String? owner, String? kind}) async =>
      up ? super.wakeBook(owner: owner, kind: kind) : throw Exception('offline');
}

Widget _about(DaemonClient client, CoordinationAgent? agent,
        {String id = 'mobile-ui-design'}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AgentPanelBody(
              client: client,
              agentId: id,
              name: 'Mobile UI Design',
              sub: 'Designer',
              agent: agent,
              settings: const []),
        ),
      ),
    );

Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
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

  testWidgets('three running sessions show, the rest behind a count',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = _BusyClient(5);
    await t.pumpWidget(_about(client, _agent()));
    await _frames(t);
    expect(find.textContaining('Job '), findsNWidgets(3));
    await t.tap(find.text('2 more'));
    await _frames(t);
    expect(find.textContaining('Job '), findsNWidgets(5));

    // A failed refresh keeps them, and does not claim they still run.
    client.down = true;
    await t.pumpWidget(_about(client, _agent(state: 'waiting')));
    await _frames(t);
    expect(find.text("Couldn't load sessions"), findsOneWidget);
    expect(find.text('Last seen working on'), findsOneWidget);
    expect(find.textContaining('Job '), findsNWidgets(5));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Lead counts nothing before its tasks and wake are known',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await t.pumpWidget(_about(_NothingClient(), null, id: 'lead'));
    await t.pump();
    expect(find.text('Tasks today'), findsNothing);
    expect(find.text('Next wake'), findsNothing);
    await _frames(t);
    expect(find.text("Couldn't load tasks"), findsOneWidget);
    expect(find.text('Tasks today'), findsNothing);
    expect(find.text('Off'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a failed agent keeps its name, a removed one says so',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = _BusyClient(1)..agents = null;
    var back = 0;
    Widget info(CoordinationAgent? agent) => MaterialApp(
          home: Scaffold(
            body: AgentInfoPanel(
                client: client,
                agentId: 'mobile-ui-design',
                name: 'Mobile UI Design',
                agent: agent,
                docked: true,
                onClose: () => back++),
          ),
        );
    await t.pumpWidget(info(null));
    await _frames(t);
    expect(find.text('Mobile UI Design'), findsOneWidget);
    expect(find.textContaining("Couldn't load this agent"), findsOneWidget);
    expect(find.text('Job 0'), findsOneWidget);

    client.agents = [_agent()];
    await t.tap(find.text('Retry'));
    await _frames(t);
    expect(find.textContaining("Couldn't load this agent"), findsNothing);

    await t.pumpWidget(info(_agent()));
    client.agents = [];
    await t.pumpWidget(info(null));
    await _frames(t);
    expect(find.text('Agent unavailable'), findsOneWidget);
    await t.tap(find.text('Back'));
    expect(back, 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('wakes that did not load are not called none', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = _NothingClient();
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: AgentWakePanel(
                    client: client, owner: 'a', name: 'Design')))));
    await _frames(t);
    expect(find.text("Couldn't load wakes"), findsOneWidget);
    expect(find.textContaining('No wake schedule'), findsNothing);
    client.up = true;
    await t.tap(find.text('Retry'));
    await _frames(t);
    expect(find.text("Couldn't load wakes"), findsNothing);
    expect(find.textContaining('No wake schedule'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  test('working on is every live session the agent runs, latest first', () {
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
    expect(agentWorkingOn(all, 'a').map((s) => s.id), ['new', 'old']);
    expect(agentWorkingOn(all, 'c'), isEmpty);
  });
}
