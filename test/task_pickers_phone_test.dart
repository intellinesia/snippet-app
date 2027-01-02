import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/tasks/task_detail_screen.dart';
import 'package:snippet/screens/tasks/task_phone_new.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test');
  String status = 'done';
  bool agentsUp = false;
  final sent = <TaskStatus>[];
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<TaskItem> getTask(String id) async =>
      TaskItem.fromJson({'id': 't1', 'title': 'Ship it', 'status': status});

  @override
  Future<TaskItem> setTaskStatus(String id, TaskStatus to) async {
    sent.add(to);
    return getTask(id);
  }

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        if (!agentsUp) throw Exception('offline'),
        CoordinationAgent.fromJson({'id': 'rook', 'display_name': 'Rook'}),
      ];

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      const [];
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Widget _app(Widget home) => MaterialApp(theme: buildAppTheme(), home: home);

void main() {
  testWidgets('a task reopened elsewhere is not moved back', (tester) async {
    final client = _Client();
    await tester.pumpWidget(
        _app(TaskDetailScreen(client: client, taskId: 't1')));
    await _settle(tester);
    await tester.tap(find.byWidgetPredicate(
        (w) => w is AppIcon && w.name == 'more-horizontal'));
    await _settle(tester);
    client.status = 'in_progress';
    client.deviceEvents.add({
      'kind': 'coordination_event',
      'event': {
        'event_type': 'task.reported',
        'payload': {'task_id': 't1'},
      },
    });
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Reopen'));
    await _settle(tester);
    expect(client.sent, isEmpty);
    expect(find.text('This task is already open.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the Owner sheet says agents failed and retries',
      (tester) async {
    final client = _Client();
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () => showNewTaskSheet(context, client),
        child: const Text('New'),
      ),
    )));
    await tester.tap(find.text('New'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('row-owner')));
    await _settle(tester);
    client.agentsUp = true;
    await tester.tap(find.text("Couldn't load agents"));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('row-owner')));
    await _settle(tester);
    expect(find.text('Rook'), findsOneWidget);
    expect(find.text("Couldn't load agents"), findsNothing);
  });
}
