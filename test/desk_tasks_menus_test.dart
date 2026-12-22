import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_press.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/desk/tasks/desk_tasks_page.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';

class _Fake extends DaemonClient {
  _Fake() : super('http://tasks-menu-test', 't');
  bool agentsUp = true;

  @override
  Future<List<TaskItem>> recentTasks(
          {required String status, required int limit}) async =>
      [
        if (status == 'todo' || status == 'done')
          TaskItem.fromJson({
            'id': status,
            'title': 'A $status task',
            'status': status,
            'updated_at': '2026-11-01T00:00:00Z',
          }),
      ];

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async {
    if (!agentsUp) throw Exception('down');
    return [
      CoordinationAgent.fromJson(
          {'id': 'rev', 'display_name': 'Reviewer', 'handle': 'rev'}),
    ];
  }

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      [];
}

Future<void> _open(WidgetTester t, _Fake client) async {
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
    // The rows beneath carry status names too; the menu is drawn last.
    Finder row(TaskStatus s) => find.text(s.label).last;
    final done = t.getCenter(row(TaskStatus.done));

    await t.tap(row(TaskStatus.todo));
    await _settle(t);
    expect(find.text('Clear filters'), findsOneWidget);
    expect(t.getCenter(row(TaskStatus.done)), done);
    expect(find.text('A done task'), findsNothing);

    await t.tapAt(done);
    await _settle(t);
    expect(find.text('A done task'), findsWidgets);
    expect(find.text('Clear filters'), findsOneWidget);

    await t.tapAt(const Offset(1200, 850));
    await _settle(t);
    expect(find.text('Clear filters'), findsNothing);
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
}
