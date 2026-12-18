import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/agent_character.dart';
import 'package:snippet/api.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/screens/tasks/task_phone_detail.dart';
import 'package:snippet/theme.dart';

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

class _TaskClient extends DaemonClient {
  _TaskClient(this.row) : super('https://daemon.invalid', 'test-token');
  Map<String, dynamic> row;

  @override
  Future<TaskItem> getTask(String id) async => TaskItem.fromJson(row);

  @override
  Future<List<BoardEntry>> taskLog(String taskId, {int limit = 50}) async =>
      const [];

  @override
  Future<TaskLinks> taskLinks(String id) async => const TaskLinks();

  @override
  Future<List<TaskItem>> tasks(
          {String? status, String? agentId, int? limit}) async =>
      [TaskItem.fromJson(row)];

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson(
            {'id': 'duke', 'display_name': 'Duke', 'handle': 'duke'})
      ];

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [
        SessionInfo.fromJson(
            {'id': 's1', 'folder': '/x/snippet-mobile', 'agent_id': 'duke'})
      ];

  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => const [];
}

Map<String, dynamic> _taskRow([String status = 'in_progress']) => {
      'id': 't1',
      'title': 'Investigate unread badge stuck after open',
      'status': status,
      'priority': 2,
      'created_by_kind': 'agent',
      'created_by_id': 'duke',
      'owner_agent_id': 'duke',
      'session_id': 's1',
      'description':
          'Investigate the boss-visible unread badge bug. Cover both the Agents-list read-cursor path and Android notification dismissal.',
    };

CoordinationAgent _agent(String id, {bool lead = false}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name':
          id == 'lead' ? 'Lead' : id[0].toUpperCase() + id.substring(1),
      'handle': id,
      'status': 'active',
      if (lead) 'kind': 'lead',
    });

SessionInfo _session(String id, String agent, {bool running = true}) =>
    SessionInfo.fromJson({
      'id': id,
      'agent_id': agent,
      'title': running ? 'Work for $agent' : 'Finished for $agent',
      'status': running ? 'running' : 'idle',
      'running': running,
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 300,
    });

Widget _app(Widget child) => RepaintBoundary(
      key: const ValueKey('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: child,
      ),
    );

Widget _homeCapture() {
  final agents = [
    _agent('lead', lead: true),
    _agent('rook'),
    _agent('moss'),
    _agent('ivy'),
  ];
  final sessions = [
    _session('s-rook', 'rook'),
    _session('s-moss', 'moss'),
    _session('s-ivy', 'ivy', running: false),
  ];
  return Scaffold(
    backgroundColor: AppColors.bg,
    extendBody: true,
    body: SafeArea(
      child: QuietHomeScreen(
        sessions: sessions,
        agents: agents,
        onOpenSession: (_) {},
        onOpenSessions: () {},
        onSettings: () {},
        onSearch: () {},
      ),
    ),
    bottomNavigationBar: MkTabBar(
      tabs: const [
        MkTab('Agents', 'agents'),
        MkTab('Sessions', 'sessions'),
        MkTab('Artifacts', 'artifacts'),
        MkTab('Tasks', 'list-checks'),
      ],
      selected: 0,
      onSelect: (_) {},
      onCompose: () {},
    ),
  );
}

Future<void> _pumpPhone(WidgetTester t, Widget child) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(393, 852);
  addTearDown(t.view.reset);
  await t.pumpWidget(_app(child));
  await t.runAsync(() async {
    await CharacterRoster.load();
    await Future<void>.delayed(const Duration(milliseconds: 120));
  });
  await t.pump();
  await t
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
  await t.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  for (final light in [false, true]) {
    testWidgets('capture phone visuals ${light ? 'light' : 'dark'}', (t) async {
      final suffix = light ? 'light' : 'dark';
      await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
      try {
        await _pumpPhone(t, _homeCapture());
        await t.tap(find.bySemanticsLabel('Needs you'));
        await t.pumpAndSettle(const Duration(milliseconds: 500));
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)));
        await t.pump();
        await _shot(t, 'agents-needs-empty-$suffix');

        await _pumpPhone(
            t,
            TaskPhoneDetail(
                key: UniqueKey(),
                client: _TaskClient(_taskRow()),
                taskId: 't1'));
        await _shot(t, 'task-mark-done-doing-$suffix');
        await _pumpPhone(
            t,
            TaskPhoneDetail(
                key: UniqueKey(),
                client: _TaskClient(_taskRow('in_review')),
                taskId: 't1'));
        await _shot(t, 'task-mark-done-review-$suffix');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
