import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_list.dart' show DeskFilterChip;
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/desk/desk_status_row.dart';
import 'package:snippet/desk/tasks/task_peek.dart';
import 'package:snippet/desk/tasks/desk_tasks_page.dart';
import 'package:snippet/desk/tasks/task_sections.dart';
import 'package:snippet/mochi.dart' show AgentMochi;
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';

/// A machine with [counts] tasks of each status, newest first, served in
/// pages the way the daemon does.
class _Machine extends DaemonClient {
  _Machine(String name, this.counts) : super('http://$name', 't');
  final Map<String, int> counts;
  final asked = <String, List<int>>{};

  @override
  Future<List<TaskItem>> recentTasks(
      {required String status, required int limit}) async {
    (asked[status] ??= []).add(limit);
    final n = counts[status] ?? 0;
    return [
      for (var i = 0; i < n && i < limit; i++)
        TaskItem.fromJson({
          'id': '$status-$i',
          'title': '$status task $i',
          'status': status,
          'created_by_kind': 'agent',
          'created_by_id': 'acra',
          'status_reason': status == 'in_progress' ? 'working' : null,
          'current_step': status == 'in_progress' ? 'Running the tests' : null,
          'updated_at': DateTime.utc(2026, 12, 1)
              .subtract(Duration(minutes: i))
              .toIso8601String(),
        }),
    ];
  }

  final fetched = <String>[];

  @override
  Future<TaskItem> getTask(String id) async {
    fetched.add(id);
    final status = id.substring(0, id.lastIndexOf('-'));
    return TaskItem.fromJson({
      'id': id,
      'title': '$status task ${id.split('-').last}',
      'status': status,
      'description': 'What this task is for.',
      if (status == 'in_progress')
        'checklist': {
          'revision': 1,
          'items': [
            for (var i = 0; i < 6; i++)
              {
                'id': 's$i',
                'text': 'Step $i',
                'status': i < 2
                    ? 'done'
                    : i == 2
                        ? 'in_progress'
                        : 'pending',
              },
          ],
        },
    });
  }

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson(
            {'id': 'acra', 'display_name': 'Acra', 'handle': 'acra'}),
      ];

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [];
}

Future<void> _open(WidgetTester t, _Machine m,
    {Map<String, Object> prefs = const {}, double width = 340}) async {
  SharedPreferences.setMockInitialValues(prefs);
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
          width: width,
          child: ValueListenableBuilder(
            valueListenable: DeskSeam.instance.toolList,
            builder: (c, tool, _) => tool?.list(c) ?? const SizedBox(),
          ),
        ),
        Expanded(child: DeskTasksPage(client: m)),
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

Finder _inList(String text) =>
    find.descendant(of: find.byType(DeskListRow), matching: find.text(text));

Finder _head(DeskTaskSection s) =>
    find.byKey(ValueKey('desk-tasks-head-${s.name}'));

String _headText(WidgetTester t, DeskTaskSection s) => [
      for (final w in t.widgetList<Text>(
          find.descendant(of: _head(s), matching: find.byType(Text))))
        w.data ?? ''
    ].join();

void main() {
  test('a count past 99 reads 99+', () {
    expect(deskCount(7), '7');
    expect(deskCount(99), '99');
    expect(deskCount(100), '99+');
    expect(deskCount(1000), '99+');
    expect(deskCount(40, more: true), '40+');
    expect(deskCount(99, more: true), '99+');
  });

  testWidgets(
      'what needs the user comes first, then blocked, and finished work '
      'starts closed', (t) async {
    await _open(
        t,
        _Machine('order', {
          'todo': 2,
          'in_progress': 1,
          'blocked': 1,
          'in_review': 1,
          'done': 3,
          'cancelled': 2,
        }));
    final tops = [
      for (final s in DeskTaskSection.values) t.getTopLeft(_head(s)).dy
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(_headText(t, DeskTaskSection.needsYou), 'Needs you  ·  1');
    expect(_headText(t, DeskTaskSection.done), 'Done  ·  3');
    expect(find.text('done task 0'), findsNothing);
    expect(find.text('cancelled task 0'), findsNothing);
    expect(_inList('todo task 0'), findsOneWidget);
    // No "Show N more" buttons any more.
    expect(find.byType(DeskMoreButton), findsNothing);
    await _close(t);
  });

  testWidgets('a heading opens and closes its section, and it is remembered',
      (t) async {
    final m = _Machine('folds', {'todo': 1, 'done': 2});
    await _open(t, m);
    await t.tap(find.descendant(
        of: _head(DeskTaskSection.done), matching: find.text('Done')));
    await _settle(t);
    expect(find.text('done task 1'), findsOneWidget);
    await t.tap(find.descendant(
        of: _head(DeskTaskSection.todo), matching: find.text('To do')));
    await _settle(t);
    expect(_inList('todo task 0'), findsNothing);
    final p = await SharedPreferences.getInstance();
    expect(p.getStringList('desk_task_sections'),
        unorderedEquals(['done=1', 'todo=0']));
    await _close(t);

    // Opened again later, it is as the user left it.
    await _open(t, _Machine('folds-2', {'todo': 1, 'done': 2}),
        prefs: {'desk_task_sections': p.getStringList('desk_task_sections')!});
    expect(find.text('done task 1'), findsOneWidget);
    expect(_inList('todo task 0'), findsNothing);
    await _close(t);
  });

  testWidgets(
      'a row: status glyph, time on the title line, a coloured status '
      'and a very small face', (t) async {
    await _open(t, _Machine('row', {'in_progress': 1}));
    final row = find.ancestor(
        of: find.text('in_progress task 0'),
        matching: find.byType(DeskListRow));
    expect(
        find.descendant(
            of: row, matching: find.byKey(const ValueKey('glyph-working'))),
        findsOneWidget);
    final face = t.widget<AgentMochi>(find.descendant(
        of: row, matching: find.byKey(const ValueKey('task-row-face'))));
    expect(face.size, 14);
    // The face sits at the bottom right, the time at the top right.
    final rowBox = t.getRect(row);
    final faceBox = t.getRect(find.byKey(const ValueKey('task-row-face')));
    expect(faceBox.right, greaterThan(rowBox.right - 24));
    expect(faceBox.center.dy, greaterThan(rowBox.center.dy));
    final status = t.widget<RichText>(find.descendant(
        of: find.byType(DeskStatusLine), matching: find.byType(RichText)));
    expect(status.text.toPlainText(), 'Working  ·  Running the tests');
    await _close(t);
  });

  testWidgets('older tasks load as the end of a section scrolls into view',
      (t) async {
    final m = _Machine('more', {'done': 250});
    await _open(t, m, prefs: {
      'desk_task_sections': ['done=1']
    });
    expect(_headText(t, DeskTaskSection.done), 'Done  ·  99+');
    expect(m.asked['done'], [100]);
    // Nothing loads until the end is near.
    final list = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    expect(find.text('done task 99'), findsNothing);
    await t.scrollUntilVisible(find.text('done task 99'), 600,
        scrollable: list);
    await _settle(t);
    expect(m.asked['done']!.last, 200);
    await t.scrollUntilVisible(find.text('done task 199'), 600,
        scrollable: list);
    await _settle(t);
    expect(m.asked['done']!.last, 300);
    await t.scrollUntilVisible(find.text('done task 249'), 600,
        scrollable: list);
    await _settle(t);
    // All 250 are here; no more is asked for.
    expect(m.asked['done']!.last, 300);
    expect(find.byType(DeskLoadingRow), findsNothing);
    await _close(t);
  });

  testWidgets('a thousand tasks build only the rows in view', (t) async {
    await _open(t, _Machine('many', {'todo': 1000}));
    expect(_headText(t, DeskTaskSection.todo), 'To do  ·  99+');
    expect(find.byType(DeskListRow).evaluate().length, lessThan(40));
    await _close(t);
  });

  testWidgets('the tab pills are fully round', (t) async {
    await _open(t, _Machine('pills', {'todo': 1}));
    final pill = find.descendant(
        of: find.byType(DeskFilterChip).first,
        matching: find.byType(AnimatedContainer));
    final box = t.widget<AnimatedContainer>(pill).decoration as BoxDecoration;
    final h = t.getSize(pill).height;
    expect((box.borderRadius as BorderRadius).topLeft.x, h / 2);
    await _close(t);
  });

  testWidgets(
      'the title row holds filter and search, and the pills row ends in '
      'the plus, in line with them', (t) async {
    await _open(t, _Machine('head', {'todo': 1}));
    final title = t.getRect(find.byKey(const ValueKey('desk-tasks-title')));
    expect(find.text('Add a task'), findsNothing, reason: 'no add row');
    // Search is an icon until it is opened.
    expect(find.byKey(const ValueKey('desk-tasks-search')), findsNothing);
    final pills = t.getRect(find.byKey(const ValueKey('desk-tasks-all')));
    final search =
        t.getRect(find.byKey(const ValueKey('desk-tasks-search-open')));
    final add = t.getRect(find.byKey(const ValueKey('desk-tasks-add')));
    expect(search.center.dy, closeTo(title.center.dy, 1),
        reason: 'search sits in the title row');
    expect(add.center.dy, closeTo(pills.center.dy, 1),
        reason: 'the plus ends the pills row');
    expect(add.right, closeTo(search.right, 0.5),
        reason: 'the plus lines up under search');
    await t.tap(find.byKey(const ValueKey('desk-tasks-search-open')));
    await t.pump();
    expect(find.byKey(const ValueKey('desk-tasks-search')), findsOneWidget);
    expect(t.getRect(find.byKey(const ValueKey('desk-tasks-all'))), pills,
        reason: 'opening search moves nothing under it');
    await t.enterText(find.byKey(const ValueKey('desk-tasks-search')), 'zzz');
    await t.pump();
    expect(_inList('todo task 0'), findsNothing);
    // Escape closes the field and the search with it.
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byKey(const ValueKey('desk-tasks-search')), findsNothing);
    expect(_inList('todo task 0'), findsOneWidget);
    // The plus opens a new task.
    await t.tap(find.byKey(const ValueKey('desk-tasks-add')));
    await t.pump();
    expect(find.text('New task'), findsWidgets);
    await _close(t);
  });

  testWidgets('the pills stay on one line in the narrowest list', (t) async {
    await _open(t, _Machine('narrow', {'todo': 1}), width: 312);
    final all = t.getRect(find.byKey(const ValueKey('desk-tasks-all')));
    final add = t.getRect(find.byKey(const ValueKey('desk-tasks-add')));
    final search =
        t.getRect(find.byKey(const ValueKey('desk-tasks-search-open')));
    expect(all.center.dy, closeTo(add.center.dy, 1));
    expect(add.right, closeTo(search.right, 0.5),
        reason: 'the pills scroll before the plus is cut off');
    expect(t.takeException(), isNull);
    await _close(t);
  });

  testWidgets(
      'pointing at a row: its time turns into a menu, and after a '
      'pause a card beside the list shows the summary and steps', (t) async {
    final m = _Machine('peek', {'in_progress': 2, 'todo': 1});
    await _open(t, m);
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: const Offset(1000, 800));
    addTearDown(g.removePointer);
    final row = _inList('in_progress task 0');
    await g.moveTo(t.getCenter(row));
    await t.pump();
    expect(find.byKey(const ValueKey('desk-task-more-in_progress-0')),
        findsOneWidget);
    expect(find.byType(TaskPeekCard), findsNothing, reason: 'waits a moment');
    await t.pump(const Duration(milliseconds: 700));
    expect(find.byType(TaskPeekCard), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(TaskPeekCard),
            matching: find.text('What this task is for.')),
        findsOneWidget);
    expect(find.text('2 earlier steps'), findsOneWidget);
    expect(find.text('Step 2'), findsOneWidget);
    expect(find.text('1 more step'), findsOneWidget);
    // The card sits beside the list, never over the row.
    final card = t.getRect(find.byKey(const ValueKey('task-peek')));
    expect(card.left, greaterThanOrEqualTo(340));
    // Moving to the next row moves the card without closing it.
    await g.moveTo(t.getCenter(_inList('todo task 0')));
    await t.pump();
    expect(find.byType(TaskPeekCard), findsOneWidget);
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('todo task 0'), findsNWidgets(2), reason: 'row and card');
    // No steps: the summary alone.
    expect(find.textContaining('earlier step'), findsNothing);
    // Leaving the list puts it away.
    await g.moveTo(const Offset(1000, 800));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(TaskPeekCard), findsNothing);
    // The menu opens the row's actions.
    await g.moveTo(t.getCenter(row));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('desk-task-more-in_progress-0')));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Change status'), findsOneWidget);
    await _close(t);
  });

  testWidgets(
      'reached with Tab a row shows its card too, and Escape puts it '
      'away', (t) async {
    await _open(t, _Machine('keys', {'in_progress': 1}));
    var shown = false;
    for (var i = 0; i < 20 && !shown; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump(const Duration(milliseconds: 700));
      shown = find.byType(TaskPeekCard).evaluate().isNotEmpty;
    }
    expect(shown, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byType(TaskPeekCard), findsNothing);
    await _close(t);
  });
}
