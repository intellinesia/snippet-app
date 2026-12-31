import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/models.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

import 'support/wake_fakes.dart';

GroupSummary _group() => GroupSummary.fromJson({
      'id': 'group:1',
      'title': 'jh',
      'members': [
        {'kind': 'human', 'id': 'human'},
        {'kind': 'agent', 'id': 'scout'},
      ],
      'lead': 'scout',
      'created_at': '2026-11-12T00:00:00Z',
    });

class _Client extends FakeWakeClient {
  _Client({this.group});

  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  final CoordinationAgent? agent = null;
  GroupSummary? group;
  final List<CoordinationEvent> threadEvents = const [];

  int agentLoads = 0;
  int agentFailures = 0;
  bool updateFails = false;
  final added = <String>[];
  final removed = <String>[];
  final leads = <String>[];
  final titles = <String>[];
  final profiles = <String?>[];
  final desks = <String?>[];
  String? deletedAgent;
  String? deletedGroup;

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'profiles': [
          {'name': 'argon', 'provider': 'openai', 'model': 'gpt'},
          {'name': 'claude', 'provider': 'anthropic', 'model': 'opus'},
        ],
      });

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async {
    if (agentLoads++ < agentFailures) throw Exception('offline');
    return [
      if (agent != null) agent!,
      CoordinationAgent.fromJson(
          {'id': 'scout', 'display_name': 'Revenue Scout'}),
      CoordinationAgent.fromJson({'id': 'snippet', 'display_name': 'Snippet'}),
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
      DirectThreadPage(events: threadEvents);

  @override
  Future<List<CoordinationEvent>> groupEvents(String id,
          {int after = 0, int limit = 100}) async =>
      threadEvents;

  @override
  Future<GroupSummary> updateGroup(String id,
      {String? title,
      String? lead,
      List<String>? addMembers,
      List<String>? removeMembers}) async {
    if (updateFails) throw Exception('offline');
    final g = group!;
    if (addMembers != null) added.addAll(addMembers);
    if (removeMembers != null) removed.addAll(removeMembers);
    if (lead != null) leads.add(lead);
    if (title != null) titles.add(title);
    final members = [
      for (final m in g.members)
        if (!(removeMembers ?? const []).contains(m.id))
          {'kind': m.kind, 'id': m.id},
      for (final id in addMembers ?? const []) {'kind': 'agent', 'id': id},
    ];
    group = GroupSummary.fromJson({
      'id': g.id,
      'title': title ?? g.title,
      'members': members,
      'lead': lead ?? g.lead,
      'created_at': g.createdAt,
    });
    return group!;
  }

  @override
  Future<void> deleteGroup(String id) async => deletedGroup = id;

  @override
  Future<void> deleteAgent(String id) async => deletedAgent = id;

  @override
  Future<void> setAgentProfile(String agentId, String? profile) async =>
      profiles.add(profile);

  @override
  Future<void> setAgentDeskProfile(String agentId, String? profile) async =>
      desks.add(profile);
}

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final img = await b.toImage();
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Widget _app(Widget child) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: child),
    );

void _phone(WidgetTester tester) {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
}

Finder _groupLeadTooltip() => find.byWidgetPredicate(
    (widget) => widget is Tooltip && widget.message == 'Group lead');

void main() {
  testWidgets('group sheet lists members and Add member calls updateGroup',
      (tester) async {
    _phone(tester);
    final client = _Client(group: _group());
    await tester.pumpWidget(_app(Builder(
      builder: (ctx) => Center(
        child: TextButton(
          onPressed: () => showGroupInfo(ctx,
              client: client, group: _group(), onOpenTasks: () {}),
          child: const Text('open'),
        ),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('jh'), findsOneWidget);
    expect(find.textContaining('2 members'), findsOneWidget);
    expect(find.text('You'), findsWidgets);
    expect(find.text('Revenue Scout'), findsWidgets);
    expect(_groupLeadTooltip(), findsOneWidget);
    expect(find.text('Leads the group'), findsNothing);
    expect(find.text('Owner'), findsNothing);
    expect(find.text('Admin'), findsNothing);
    expect(find.text('Member'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Add member'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Snippet'));
    await tester.pumpAndSettle();
    expect(client.added, ['snippet']);
    expect(client.group!.agentIds, contains('snippet'));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('docked group panel opens Add member as a nested page',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);
    final client = _Client(group: _group());
    await tester.pumpWidget(_app(Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: 340,
        height: 800,
        child: RepaintBoundary(
          key: const ValueKey('shot'),
          child: GroupInfoPanel(
              client: client, group: _group(), docked: true, onClose: () {}),
        ),
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Leads'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Add member'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.bySemanticsLabel('Add member'), findsOneWidget);
    expect(find.text('Snippet'), findsOneWidget);
    await tester.tap(find.text('Snippet'));
    await tester.pumpAndSettle();
    expect(client.added, ['snippet']);
    expect(find.textContaining("3 members"), findsOneWidget);

    await _shot(tester, 'group_members');
    expect(find.text('Lead'), findsNothing);
    expect(find.text('Leads'), findsOneWidget);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop group panel says what did not load or save',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);
    final client = _Client(group: _group())..agentFailures = 1;
    await tester.pumpWidget(_app(Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: 340,
        height: 800,
        child: GroupInfoPanel(
            client: client, group: _group(), docked: true, onClose: () {}),
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load agents"), findsOneWidget);
    expect(find.text('Add member'), findsNothing);
    // Who is in the group stays on show.
    expect(find.text('Leads'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load agents"), findsNothing);

    client.updateFails = true;
    await tester.tap(find.bySemanticsLabel('Add member'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Snippet'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't add Snippet"), findsOneWidget);

    client.updateFails = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't add Snippet"), findsNothing);
    expect(client.added, ['snippet']);
    debugDefaultTargetPlatformOverride = null;
  });
}
