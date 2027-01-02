import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/tasks/task_checklist.dart';
import 'package:snippet/screens/tasks/task_detail_screen.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

class ChecklistDaemon extends DaemonClient {
  ChecklistDaemon() : super('http://checklist.invalid', 'unused');
  final _events = DeviceEventHub.local();
  @override
  DeviceEventHub get deviceEvents => _events;
  var reads = 0;
  var status = 'in_progress';
  final approvals = <int?>[];
  @override
  Future<TaskStatus> submitTaskVerdict(String id, String verdict,
      [List<String> findings = const [], int? checklistRevision]) async {
    approvals.add(checklistRevision);
    if (checklistRevision != checklist?['revision']) {
      throw const TaskVerdictConflict(
          'Checklist changed. Review the updated items.');
    }
    status = 'done';
    return TaskStatus.done;
  }

  Map<String, dynamic>? checklist;
  @override
  Future<TaskItem> getTask(String id) async {
    reads++;
    return TaskItem.fromJson({
      'id': id,
      'thread_id': 'room-1',
      'title': 'Prepare the release',
      'description': 'Check the build and give the desk a tested download.',
      'status': status,
      'checklist': checklist,
    });
  }

  @override
  Future<List<CoordinationEvent>> coordinationEvents(String threadId,
          {int afterSequence = 0, int limit = 100}) async =>
      [];
  @override
  Future<List<TaskAgent>> taskAgents(String id) async => [];
  @override
  Future<List<TaskTurn>> taskTurns(String id) async => [];
  @override
  Future<List<BoardEntry>> taskLog(String id, {int limit = 50}) async => [];
  @override
  Future<TaskLinks> taskLinks(String id) async => const TaskLinks();
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [];
  @override
  Future<List<TaskItem>> tasks(
          {String? status, String? agentId, int? limit}) async =>
      [];

  void changed(String task, {String type = 'task.checklist_updated'}) =>
      deviceEvents.add({
        'kind': 'coordination_event',
        'event': {
          'event_type': type,
          'thread_id': 'room-1',
          'payload': {'task_id': task}
        }
      });
}

Map<String, dynamic> checklist({bool fixComplete = false}) => {
      'revision': 7,
      'items': [
        {
          'id': 'fix',
          'text': 'Verify the download on a phone',
          'status': fixComplete ? 'done' : 'in_progress'
        },
        {'id': 'build', 'text': 'Build the Android app', 'status': 'done'},
        {
          'id': 'sign',
          'text': 'Verify the package signature',
          'status': 'done'
        },
        {
          'id': 'publish',
          'text': 'Share the download',
          'status': 'blocked',
          'note': 'Waiting for the device check.'
        },
        {
          'id': 'old',
          'text': 'Build a desktop installer',
          'status': 'pending',
          'removed': true
        },
      ],
    };

Future<void> showDetail(WidgetTester t, ChecklistDaemon client,
    {required bool phone, double scale = 1, double? width}) async {
  debugDefaultTargetPlatformOverride =
      phone ? TargetPlatform.android : TargetPlatform.linux;
  SharedPreferences.setMockInitialValues({});
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width ?? (phone ? 360 : 1100), phone ? 820 : 750);
  addTearDown(() {
    t.view.reset();
    debugDefaultTargetPlatformOverride = null;
  });
  await t.pumpWidget(RepaintBoundary(
    key: const ValueKey('checklist-capture'),
    child: MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale), disableAnimations: true),
          child: child!),
      home: phone
          ? TaskDetailScreen(client: client, taskId: 't1')
          : TaskDetailScreen(client: client, taskId: 't1', pane: true),
    ),
  ));
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

class _CrewDaemon extends ChecklistDaemon {
  _CrewDaemon(this.crew);
  final List<(String, String)> crew;
  @override
  Future<List<TaskAgent>> taskAgents(String id) async => [
        for (final (agent, role) in crew)
          TaskAgent.fromJson({
            'task_id': id,
            'agent_id': agent,
            'role': role,
            'status': 'active',
          }),
      ];
}

void main() {
  testWidgets('a desktop task names who the work is done by', (t) async {
    for (final (crew, names) in [
      ([('moss', 'implementer'), ('ada', 'reviewer')], 'Moss'),
      (
        [
          for (final a in ['moss', 'juno', 'ada', 'finn', 'wren'])
            (a, 'implementer')
        ],
        'Moss, Juno, Ada +2'
      ),
    ]) {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1500, 900);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          theme: buildAppTheme(),
          home: TaskDetailScreen(client: _CrewDaemon(crew), taskId: 't1')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Work done by'), findsOneWidget);
      expect(find.text(names), findsWidgets);
      expect(find.text('Implementer'), findsNothing);
      expect(find.text('Reviewer'),
          crew.length == 2 ? findsOneWidget : findsNothing);
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test(
      'summary, malformed and future rows cannot accidentally count as complete',
      () {
    expect(TaskItem.fromJson({}).checklist.items, isEmpty);
    final boardTask = TaskItem.fromJson({
      'checklist_summary': {'done': 1, 'total': 3},
    });
    expect(boardTask.checklistTotal, 3);
    expect(boardTask.movedTo(TaskStatus.inProgress).checklistDone, 1);
    final task = TaskItem.fromJson({
      'checklist': {
        'revision': 8,
        'items': [
          ...checklist()['items'] as List,
          {'id': 'future', 'text': 'Future item', 'status': 'new_state'},
          {'id': 'bad'},
          null,
        ]
      }
    });
    final c = task.movedTo(TaskStatus.blocked).checklist;
    expect(c.revision, 8);
    expect(c.current.length, 5);
    expect(c.doneCount, 2);
    expect(c.current.last.status, ChecklistStatus.unknown);
  });

  testWidgets(
      'a changed desk contract rejects a stale human approval and reloads without resubmitting',
      (t) async {
    final c = ChecklistDaemon()
      ..status = 'in_review'
      ..checklist = {
        'revision': 2,
        'items': [
          {'id': 'a', 'text': 'Build the app', 'status': 'done'}
        ],
      };
    try {
      await showDetail(t, c, phone: true);
      expect(find.textContaining('1 of 1 step'), findsOneWidget);
      c.checklist = {
        'revision': 3,
        'items': [
          {'id': 'a', 'text': 'Build the app', 'status': 'done'},
          {'id': 'b', 'text': 'Verify the signature', 'status': 'pending'},
        ]
      };
      await t.tap(find.text('Approve'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 150));
      expect(c.approvals, [2]);
      expect(c.status, 'in_review');
      expect(find.textContaining('1 of 2 steps'), findsOneWidget);
      expect(find.text('1 step is still open'), findsOneWidget);
      // Approve waits for the last step.
      await t.tap(find.text('Approve'));
      await t.pump();
      expect(c.approvals, [2]);

      // The session finishes the last item *before* reporting its result.
      c.status = 'in_progress';
      (c.checklist!['items'] as List).last['status'] = 'done';
      c.changed('t1');
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      expect(find.textContaining('2 of 2 steps'), findsOneWidget);
      expect(find.byKey(const ValueKey('mark-done')), findsNothing);
      expect(find.text('Approve'), findsNothing);

      // The distinct review signal, not a checklist edit, enables review.
      c.status = 'in_review';
      c.changed('t1', type: 'task.in_review');
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      await t.tap(find.text('Approve'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 150));
      expect(c.approvals, [2, 3]);
      expect(c.status, 'done');
      expect(find.text('Approve'), findsNothing);
      expect(t.takeException(), isNull);
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final phone in [true, false]) {
    testWidgets(
        '${phone ? 'Phone' : 'Desktop'} shows every step in order with its state, however long',
        (t) async {
      final long = 'Ask for the shared album. ' * 15;
      final states = [
        for (var i = 0; i < 12; i++) ('s$i', 'Step $i', 'done', null),
        ('now', 'The one under way', 'in_progress', null),
        ('stuck', long.trim(), 'blocked', 'Waiting for its owner.'),
        ('next', 'The last one', 'pending', null),
      ];
      final task = TaskItem.fromJson({
        'id': 't1',
        'title': 'T',
        'status': 'in_progress',
        'checklist': {
          'revision': 1,
          'items': [
            for (final (id, text, status, note) in states)
              {
                'id': id,
                'text': text,
                'status': status,
                if (note != null) 'note': note,
                'updated_at': '2026-12-01T10:00:00Z',
              }
          ]
        }
      });
      debugDefaultTargetPlatformOverride =
          phone ? TargetPlatform.android : TargetPlatform.linux;
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: SingleChildScrollView(
                  child: SizedBox(
                      width: 320, child: TaskChecklistSection(task))))));
      var y = -1.0;
      for (final (id, text, _, _) in states) {
        final at = t.getTopLeft(find.byKey(ValueKey(id))).dy;
        expect(at, greaterThan(y));
        y = at;
        expect(find.text(text), findsOneWidget);
      }
      Finder on(String id, String words) => find.descendant(
          of: find.byKey(ValueKey(id)),
          matching: find.textContaining(words, findRichText: true));
      expect(on('s0', 'Done'), findsOneWidget);
      expect(on('now', 'Working'), findsOneWidget);
      expect(on('stuck', 'Blocked'), findsOneWidget);
      expect(on('stuck', 'Waiting for its owner.'), findsOneWidget);
      // A step nobody has touched says so, without a time.
      expect(find.text('Not started', findRichText: true), findsOneWidget);
      expect(t.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final phone in [true, false]) {
    testWidgets(
        '${phone ? 'Phone' : 'Desktop pane'} opens an old task and updates only for its checklist or reconnect',
        (t) async {
      final c = ChecklistDaemon();
      try {
        await showDetail(t, c, phone: phone, scale: phone ? 2 : 1);
        // A wide desktop page shows the details beside the conversation.
        if (phone) {
          await t.ensureVisible(find.byKey(const ValueKey('task-more')));
          await t.pump();
          await t.tap(find.byKey(const ValueKey('task-more')));
          await t.pump();
        }
        expect(find.text('Checklist'), findsNothing);
        final initial = c.reads;
        c.checklist = checklist();
        c.changed('different-task');
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(c.reads, initial);
        c.changed('t1');
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await t.pump();
        expect(c.reads, initial + 1);
        expect(find.text('2 of 4 done'), findsOneWidget);
        final active = find.byKey(const ValueKey('fix'));
        expect(
            find.descendant(
                of: active,
                matching: find.text('Working')),
            findsOneWidget);
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('mark-done')), findsNothing);
        c.checklist = checklist(fixComplete: true);
        c.deviceEvents.add({'kind': DeviceEventHub.reconnected});
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await t.pump();
        expect(find.text('3 of 4 done'), findsOneWidget);
        expect(find.descendant(of: active, matching: find.text('Done')),
            findsOneWidget);
        expect(find.text('Build a desktop installer'), findsNothing);
        final toggle = find.text('Show 1 removed item');
        if (phone) {
          await t.dragUntilVisible(
              toggle.hitTestable(),
              find.byKey(const ValueKey('task-detail-scroll')),
              const Offset(0, -220));
        } else {
          await t.ensureVisible(toggle);
        }
        await t.pump(const Duration(milliseconds: 200));
        await t.tap(toggle);
        await t.pump();
        expect(find.text('Build a desktop installer'), findsOneWidget);
        expect(find.text('3 of 4 done'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pump();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
