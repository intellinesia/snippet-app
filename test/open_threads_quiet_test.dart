import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/desk/tasks/desk_tasks_page.dart' show deskTaskRequest;
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/open_threads/chase_card.dart';
import 'package:snippet/open_threads/open_thread.dart';
import 'package:snippet/open_threads/open_thread_sheets.dart';
import 'package:snippet/screens/group_messaging.dart' show GroupThreadScreen;
import 'package:snippet/screens/lead/coordination_agent_detail.dart';
import 'package:snippet/screens/open_threads_screen.dart';
import 'package:snippet/screens/phone_agent_page.dart';
import 'package:snippet/screens/tasks/task_common.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

final _check = DateTime.now().add(const Duration(hours: 3));

final _items = [
  OpenThread(
      id: 'a',
      owner: 'scout',
      title: 'Asked one',
      state: 'asked',
      version: 1,
      cycle: 1,
      chaseDueAt: _check.toUtc().toIso8601String()),
  OpenThread(
      id: 'o',
      owner: 'scout',
      title: 'Checked one',
      state: 'open',
      version: 1,
      cycle: 1,
      nextCheckAt: _check.toUtc().toIso8601String()),
  const OpenThread(
      id: 'w',
      owner: 'scout',
      title: 'Waiting one',
      state: 'open',
      version: 1,
      cycle: 1),
  const OpenThread(
      id: 't',
      owner: 'scout',
      title: 'Tasked one',
      state: 'tasked',
      version: 1,
      cycle: 1,
      taskId: 'task-1'),
];

Finder _chip(String label) => find.descendant(
    of: find.byType(MkFilterGroup<String>),
    matching: find.textContaining(label, findRichText: true));

Future<_Client> _phone(WidgetTester tester, List<OpenThread> items) async {
  final client = _Client(items);
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  tester.view.physicalSize = const Size(412, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: OpenThreadsScreen(client: client),
  ));
  await tester.pumpAndSettle();
  return client;
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('the filter chips start at the left edge', (tester) async {
    await _phone(tester, _items);
    final all = tester.getTopLeft(_chip('All').first);
    expect(all.dx, lessThan(40));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('header and chips match the Agents page', (tester) async {
    await _phone(tester, _items);
    expect(find.text(openThreadsTitle), findsOneWidget);
    for (final chip in ['All', 'Needs you', 'Waiting', 'Closed']) {
      expect(_chip(chip), findsWidgets);
    }
    // Needs you keeps only the asks; Waiting keeps the rest.
    await tester.tap(_chip('Needs you').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('open-thread-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-thread-o')), findsNothing);
    await tester.tap(_chip('Waiting').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('open-thread-a')), findsNothing);
    expect(find.byKey(const ValueKey('open-thread-o')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-thread-t')), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('rows read Needs you, Waiting, Checks back <when>',
      (tester) async {
    await _phone(tester, _items);
    final when = openThreadWhen(_check, DateTime.now());
    bool meta(String text) => find
        .byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText() == 'Scout \u00b7 $text')
        .evaluate()
        .isNotEmpty;
    expect(meta('Needs you'), isTrue);
    expect(meta('Checks back $when'), isTrue);
    expect(meta('Waiting'), isTrue);
    // Sections use Home's words.
    Finder section(String t) => find.byWidgetPredicate(
        (w) => w is MkIndexLabel && w.label == t);
    expect(section('Needs you'), findsOneWidget);
    expect(section('Waiting'), findsOneWidget);
    for (final word in ['Next reminder', 'Asked you', 'Check ', 'In a task ']) {
      expect(find.textContaining(word), findsNothing);
    }
    expect(tester.getSize(find.byKey(const ValueKey('open-thread-a'))).height,
        greaterThanOrEqualTo(64));
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.linux]) {
    testWidgets(
        '${platform.name}: ignores legacy deadlines and keeps holds, linked tasks and completion visible',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      final mobile = platform == TargetPlatform.android;
      tester.view.physicalSize =
          mobile ? const Size(390, 844) : const Size(1100, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final due = now.add(const Duration(hours: 8));
      final later = now.add(const Duration(hours: 2));
      final hold = now.add(const Duration(hours: 1));
      final dueTime = openThreadWhen(due, now);
      final laterTime = openThreadWhen(later, now);
      final json = {
        'id': 'promise',
        'owner': 'scout',
        'title': 'Check the delivery',
        'state': 'open',
        'deadline_at': due.toUtc().toIso8601String(),
        'next_check_at': later.toUtc().toIso8601String(),
      };
      final items = [
        OpenThread.fromJson(
            {...json, 'not_before': hold.toUtc().toIso8601String()}),
        OpenThread.fromJson({
          ...json,
          'id': 'later',
          'deadline_at': null,
          'not_before': later.toUtc().toIso8601String(),
        }),
        OpenThread.fromJson({...json, 'id': 'legacy', 'deadline_at': null}),
      ];
      final client = _Client(items);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: OpenThreadsScreen(client: client, tab: !mobile),
      ));
      await tester.pumpAndSettle();

      Finder row(String id) => find.byKey(ValueKey('open-thread-$id'));
      Finder label(String id, String text) => find.descendant(
          of: row(id), matching: find.textContaining(text, findRichText: true));
      expect(label('promise', 'Due $dueTime'), findsNothing);
      expect(label('promise', laterTime), findsNothing);
      expect(label('promise', 'Not before ${openThreadWhen(hold, now)}'),
          findsOneWidget);
      expect(label('later', 'Not before $laterTime'), findsOneWidget);
      expect(label('legacy', '${mobile ? 'Checks back' : 'Check'} $laterTime'),
          findsOneWidget);

      items
        ..clear()
        ..addAll([
          OpenThread.fromJson({...json, 'state': 'done'}),
          OpenThread.fromJson({...json, 'id': 'checking', 'phase': 'checking'}),
          OpenThread.fromJson(
              {...json, 'id': 'waiting', 'phase': 'waiting_evidence'}),
          OpenThread.fromJson({
            ...json,
            'id': 'task',
            'state': 'tasked',
            'task_id': 'task-1',
            'task_status': 'blocked',
            'task_blocker': 'Needs the staging logs',
          }),
        ]);
      client.deviceEvents.add({'kind': 'open_thread', 'id': 'promise'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(row('promise'), findsNothing);
      expect(label('checking', 'With your agent'), findsOneWidget);
      expect(label('checking', laterTime), findsNothing);
      expect(label('waiting', 'Waiting for an update'), findsOneWidget);
      expect(label('waiting', 'Due $dueTime'), findsNothing);
      expect(label('task', 'Blocked'), findsOneWidget);
      expect(label('task', 'Needs the staging logs'), findsOneWidget);
      expect(label('task', 'Due $dueTime'), findsNothing);
      await tester.tap(find.text('Closed', findRichText: true).first);
      await tester.pumpAndSettle();
      expect(label('promise', 'Done'), findsOneWidget);
      expect(label('promise', 'Due'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('opening le-bd70 goes straight to the chat and back returns to the list',
      (tester) async {
    const item = OpenThread(
        id: 'le-bd70a9c4-415c-4cfd-b937-ec16f490701c',
        owner: 'scout',
        title: 'Check the migration',
        threadId: 'older-thread',
        originMessage: 'original',
        askedThread: 'dm-scout',
        askedMessage: 'question',
        state: 'asked',
        version: 1,
        cycle: 1);
    final client = await _phone(tester, const [item]);
    client.lookupDelay = const Duration(milliseconds: 600);

    await tester.tap(find.byKey(
        const ValueKey('open-thread-le-bd70a9c4-415c-4cfd-b937-ec16f490701c')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(PhoneAgentPage), findsOneWidget);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PhoneAgentPage), findsOneWidget);
    expect(
        tester.widget<CoordinationAgentDetail>(
            find.byType(CoordinationAgentDetail)).focusEventId,
        'question');

    await tester.binding.handlePopRoute();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PhoneAgentPage), findsNothing);
    expect(find.byType(OpenThreadsScreen), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final archived in [false, true]) {
    testWidgets('group origin uses the visible room or resolves an archived one ($archived)',
        (tester) async {
      final id = archived ? 'past' : 'team';
      final client = await _phone(tester, [
        OpenThread(
            id: 'group-origin',
            owner: 'scout',
            title: 'Review the launch',
            threadId: 'group:$id',
            originMessage: 'launch',
            state: 'open',
            version: 1,
            cycle: 1),
      ]);
      await tester.tap(find.byKey(const ValueKey('open-thread-group-origin')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final chat = tester.widget<GroupThreadScreen>(find.byType(GroupThreadScreen));
      expect(chat.group.id, id);
      expect(chat.focusEventId, 'launch');
      expect(client.archiveLookups, archived ? 1 : 0);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('tasked shows a real blocker and opens its task in one tap',
      (tester) async {
    final client = _Client([
      OpenThread.fromJson({
        'id': 'blocked',
        'owner': 'scout',
        'title': 'Confirm the migration',
        'state': 'tasked',
        'task_id': 'task-1',
        'task_status': 'blocked',
        'task_blocker': 'Needs the staging logs',
      }),
    ]);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    openTasksInTab = () {};
    addTearDown(() => openTasksInTab = null);
    addTearDown(() => deskTaskRequest.value = null);
    await tester.pumpWidget(
        MaterialApp(home: OpenThreadsScreen(client: client, tab: true)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Blocked'), findsOneWidget);
    expect(find.text('Needs the staging logs'), findsOneWidget);
    expect(find.textContaining('In progress'), findsNothing);
    await tester.tap(find.text('Confirm the migration'));
    expect(deskTaskRequest.value?.id, 'task-1');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('reopened chat does not offer an already-answered chase',
      (tester) async {
    final client = _Client([
      OpenThread.fromJson({
        'id': 'answered',
        'owner': 'scout',
        'state': 'tasked',
        'version': 8,
        'cycle': 2,
        'task_id': 'task-2',
      }),
    ]);
    final event = CoordinationEvent.fromJson(
        {'event_id': 'question', 'thread_id': 'dm-scout'});
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OpenThreadChaseCard(
          client: client,
          event: event,
          items: const [
            ChaseItem(id: 'answered', cycle: 2, version: 7, title: 'Asked'),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('No longer pending · In a task'), findsOneWidget);
    expect(find.text('Do it'), findsNothing);
  });

  testWidgets('empty state explains the screen and fills the space',
      (tester) async {
    await _phone(tester, const []);
    expect(find.text('No follow-ups'), findsOneWidget);
    expect(find.text(openThreadsEmptyBody), findsOneWidget);
    expect(
        find.ancestor(
            of: find.byKey(const ValueKey('open-threads-empty')),
            matching: find.byType(ListView)),
        findsNothing);
    final empty =
        tester.getRect(find.byKey(const ValueKey('open-threads-empty')));
    final chips = tester.getRect(_chip('Closed').first);
    expect(empty.top, greaterThanOrEqualTo(chips.bottom));
    expect(empty.height, greaterThanOrEqualTo(240));
    final body = tester.getRect(find.text(openThreadsEmptyBody));
    // Centred: the copy sits in the middle of the block it fills.
    expect((body.center.dx - 206).abs(), lessThan(2));
    expect(body.top, greaterThan(empty.top));
    expect(body.bottom, lessThan(empty.bottom));
    debugDefaultTargetPlatformOverride = null;
  });
}

class _Client extends DaemonClient {
  _Client(this.items) : super('https://daemon.invalid', 'test-token');
  final List<OpenThread> items;
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<OpenThread?> openThreadById(String id) async =>
      items.where((item) => item.id == id).firstOrNull;

  Duration lookupDelay = Duration.zero;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async {
    if (lookupDelay != Duration.zero) await Future<void>.delayed(lookupDelay);
    return [
      CoordinationAgent.fromJson(
          {'id': 'scout', 'display_name': 'Scout', 'handle': 'scout'})
    ];
  }

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      const [];

  @override
  Future<List<DirectThreadSummary>> directThreads({
    String actorKind = 'human',
    String actorId = 'local',
  }) async {
    if (lookupDelay != Duration.zero) await Future<void>.delayed(lookupDelay);
    return [
      DirectThreadSummary.fromJson({
        'thread_id': 'dm-scout',
        'title': 'Scout',
        'peer_kind': 'agent',
        'peer_id': 'scout',
      })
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
      const DirectThreadPage(events: []);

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

  int archiveLookups = 0;

  @override
  Future<List<GroupSummary>> groups() async => [
        GroupSummary.fromJson({'id': 'team', 'title': 'Team'})
      ];

  @override
  Future<List<GroupSummary>> groupsIncludingArchived() async {
    archiveLookups++;
    return [
      ...await groups(),
      GroupSummary.fromJson({'id': 'past', 'title': 'Past', 'status': 'archived'})
    ];
  }

  @override
  Future<List<CoordinationEvent>> groupEventsAll(String id) async => const [];

  @override
  Future<OpenThreadPage> openThreads({
    String? owner,
    String? threadId,
    String? state,
    String? cursor,
    int? limit,
  }) async =>
      OpenThreadPage(items: [
        for (final t in items)
          if (t.state == state) t
      ]);
}
