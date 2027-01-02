import 'package:flutter/foundation.dart';
import 'package:snippet/desk/approval_card.dart' show DeskNeedsButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_press.dart';
import 'package:snippet/desk/desk_rows.dart' show DeskCardButton;
import 'package:snippet/desk/desk_seam.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/desk/tasks/desk_tasks_page.dart';
import 'package:snippet/desk/tasks/task_sections.dart' show DeskTaskFolds;
import 'package:snippet/models.dart';
import 'package:snippet/screens/tasks/task_detail_screen.dart';
import 'package:snippet/theme.dart';

class _Fake extends DaemonClient {
  _Fake() : super('http://tasks-menu-test', 't');
  bool agentsUp = true;
  final moved = <String, String>{};
  final refuses = <String>{};

  @override
  Future<TaskItem> setTaskStatus(String id, TaskStatus status) async {
    if (refuses.contains(id)) throw Exception('refused');
    moved[id] = status.wire;
    return TaskItem.fromJson({'id': id, 'title': id, 'status': status.wire});
  }

  @override
  Future<TaskItem> getTask(String id) async => TaskItem.fromJson({
        'id': id,
        'title': 'A $id task',
        'status': moved[id] ?? (id == 'review' ? 'in_review' : id),
        if (id == 'review') 'checklist_summary': {'done': 1, 'total': 3},
        'updated_at': '2026-11-01T00:00:00Z',
      });

  @override
  Future<List<TaskItem>> recentTasks(
          {required String status, required int limit}) async =>
      [
        for (final MapEntry(:key, :value) in moved.entries)
          if (value == status)
            TaskItem.fromJson({
              'id': key,
              'title': 'A $key task',
              'status': value,
              'updated_at': '2026-11-01T00:00:00Z',
            }),
        if (const {'todo', 'done', 'failed'}.contains(status) &&
            !moved.containsKey(status))
          TaskItem.fromJson({
            'id': status,
            'title': 'A $status task',
            'status': status,
            'created_by_kind': 'agent',
            'created_by_id': status == 'todo' ? 'writer' : 'rev',
            'updated_at': '2026-11-01T00:00:00Z',
          }),
        if (status == 'in_review')
          TaskItem.fromJson({
            'id': 'review',
            'title': 'A review',
            'status': status,
            'checklist_summary': {'done': 1, 'total': 3},
            'updated_at': '2026-11-01T00:00:00Z',
          }),
        if (status == 'backlog')
          TaskItem.fromJson({
            'id': 'mine',
            'title': 'A task of my own',
            'status': status,
            'created_by_kind': 'human',
            'created_by_id': 'local',
            'updated_at': '2026-11-01T00:00:00Z',
          }),
      ];

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async {
    if (!agentsUp) throw Exception('down');
    return [
      CoordinationAgent.fromJson(
          {'id': 'rev', 'display_name': 'Reviewer', 'handle': 'rev'}),
      CoordinationAgent.fromJson(
          {'id': 'writer', 'display_name': 'Writer', 'handle': 'writer'}),
    ];
  }

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      [];
}

Future<void> _open(WidgetTester t, _Fake client) async {
  // Finished work starts closed; these tests work with it opened, as the
  // user left it.
  SharedPreferences.setMockInitialValues({
    'desk_task_sections': ['done=1', 'cancelled=1'],
  });
  DeskTaskFolds.instance.reset();
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1300, 900);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Material(
      child: Row(children: [
        SizedBox(
          width: 340,
          child: ValueListenableBuilder(
            valueListenable: DeskSeam.instance.toolList,
            builder: (c, tool, _) => tool?.list(c) ?? const SizedBox(),
          ),
        ),
        Expanded(child: DeskTasksPage(client: client)),
      ]),
    ),
  ));
  await _settle(t);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 5));
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  testWidgets('the filter menu takes several choices without moving a row',
      (t) async {
    await _open(t, _Fake());
    await t.tap(find.byWidgetPredicate(
        (w) => w is DeskPress && w.label == 'Filter and sort'));
    await _settle(t);
    final reviewer = t.getCenter(find.text('Reviewer').last);
    expect(find.text('Filter by agent'), findsOneWidget);
    expect(find.text('local'), findsNothing);

    await t.tap(find.text('Writer').last);
    await _settle(t);
    expect(find.text('Clear filters'), findsOneWidget);
    expect(t.getCenter(find.text('Reviewer').last), reviewer);
    expect(find.text('A done task'), findsNothing);
    expect(find.text('A todo task'), findsWidgets);

    await t.tapAt(reviewer);
    await _settle(t);
    expect(find.text('A done task'), findsWidgets);
    expect(find.text('A todo task'), findsNothing);
    expect(find.text('Clear filters'), findsOneWidget);

    await t.tapAt(const Offset(1200, 850));
    await _settle(t);
    expect(find.text('Clear filters'), findsNothing);
    await _close(t);
  });

  testWidgets('the filter menu can show only what is stuck', (t) async {
    await _open(t, _Fake());
    await t.tap(find.byWidgetPredicate(
        (w) => w is DeskPress && w.label == 'Filter and sort'));
    await _settle(t);
    await t.tap(find.text('Failed').last);
    await _settle(t);
    expect(find.text('A failed task'), findsWidgets);
    expect(find.text('A done task'), findsNothing);
    await t.tap(find.text('Clear filters'));
    await _settle(t);
    expect(find.text('A done task'), findsWidgets);
    await _close(t);
  });

  testWidgets('Assign says when agents did not load, and tries again',
      (t) async {
    final client = _Fake()..agentsUp = false;
    await _open(t, client);
    await t.tap(find.text('A todo task').first, warnIfMissed: false);
    await _settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await _settle(t);
    expect(find.text("Couldn't load agents"), findsOneWidget);

    client.agentsUp = true;
    await t.tap(find.text('Try again'));
    await _settle(t);
    expect(find.text('Assign to'), findsOneWidget);
    expect(find.text('Reviewer'), findsOneWidget);
    await _close(t);
  });

  Future<void> pickAndMove(WidgetTester t) async {
    await t.tap(find.text('A todo task').first, warnIfMissed: false);
    await _settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.keyX);
    await _settle(t);
    await t.tap(find.text('A failed task').first, warnIfMissed: false);
    await _settle(t);
    expect(find.text('2 selected'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await _settle(t);
    await t.tap(find.text('Working').last);
    await _settle(t);
  }

  testWidgets('moving several tasks can be undone', (t) async {
    final client = _Fake();
    await _open(t, client);
    await pickAndMove(t);
    expect(client.moved, {'todo': 'in_progress', 'failed': 'in_progress'});
    expect(find.text('2 tasks moved to Working'), findsOneWidget);
    // Moved again by someone else, so Undo leaves it.
    client.moved['failed'] = 'done';
    await t.tap(find.text('Undo'));
    await _settle(t);
    expect(client.moved, {'todo': 'todo', 'failed': 'done'});
    await _close(t);
  });

  testWidgets('an open task follows a move made from the list', (t) async {
    await _open(t, _Fake());
    final open = find.descendant(
        of: find.byType(TaskDetailScreen), matching: find.text('Working'));
    await pickAndMove(t);
    expect(open, findsOneWidget);
    await t.tap(find.text('Undo'));
    await _settle(t);
    expect(open, findsNothing);
    await _close(t);
  });

  testWidgets('a task that would not move stays selected', (t) async {
    final client = _Fake()..refuses.add('failed');
    await _open(t, client);
    await pickAndMove(t);
    expect(find.text("1 of 2 moved. 1 couldn't be changed."), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    await _close(t);
  });

  testWidgets('a review says why Approve is off', (t) async {
    await _open(t, _Fake());
    await t.tap(find.text('A review').first, warnIfMissed: false);
    await _settle(t);
    final approve = t.widget(find.byWidgetPredicate((w) =>
        (w is DeskCardButton && w.label == 'Approve') ||
        (w is DeskNeedsButton && w.label == 'Approve')));
    expect(
        approve is DeskCardButton
            ? approve.onTap
            : (approve as DeskNeedsButton).onTap,
        isNull);
    expect(
        find.textContaining('2 checklist items are still open.',
            findRichText: true),
        findsOneWidget);
    await _close(t);
  });
}
