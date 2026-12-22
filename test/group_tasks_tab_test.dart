import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/screens/sidebar.dart' show SidebarState;
import 'package:snippet/screens/tasks/task_board.dart';
import 'package:snippet/screens/tasks/task_common.dart';
import 'package:snippet/screens/tasks/tasks_panel.dart';

import 'support/agent_shell_harness.dart';

Object? _extra(String path) {
  if (path == '/groups') {
    return [
      {
        'id': 'g1',
        'title': 'App Redesign',
        'members': [
          {'kind': 'human', 'id': 'local'},
          {'kind': 'agent', 'id': 'snippet'},
          {'kind': 'agent', 'id': 'reviewer'},
        ],
        'lead': 'snippet',
        'created_at': '2026-11-20T00:00:00Z',
        'last_event_at': '2026-11-25T18:48:00Z',
      },
    ];
  }
  if (path == '/groups/g1/events' || path == '/tasks') return [];
  return null;
}

Finder get _infoTasksRow => find.descendant(
    of: find.byType(GroupInfoPanel), matching: find.text('Tasks'));

Future<void> _openGroupInfo(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('desk-face-group:g1')));
  await settle(tester, 8);
  expect(find.byType(GroupThreadScreen), findsOneWidget);
  DeskSeam.instance.toggleSidePanel!();
  await settle(tester);
  expect(find.byType(GroupInfoPanel), findsOneWidget);
}

void _expectShellBoard() {
  expect(find.byType(TaskBoard), findsOneWidget,
      reason: 'group-info Tasks must focus the shell Tasks tab');
  expect(find.byType(TaskBoard, skipOffstage: false), findsOneWidget,
      reason: 'one top-level Tasks tab, never a duplicate');
  expect(find.byType(TasksPanel, skipOffstage: false), findsNothing,
      reason: 'Tasks must not be pushed into the group panel navigator');
  expect(find.byType(GroupThreadScreen), findsNothing,
      reason: 'the group tab is left for the Tasks tab');
  expect(find.byType(GroupInfoPanel), findsNothing);
}

void main() {
  testWidgets('desktop group-info Tasks creates the top-level Tasks tab',
      (tester) async {
    final daemon =
        await tester.runAsync(() => FakeDaemon.start(extra: _extra));
    try {
      await mountShell(tester, daemon!);
      expect(find.byType(TaskBoard, skipOffstage: false), findsNothing);
      await _openGroupInfo(tester);
      await tester.tap(_infoTasksRow);
      await settle(tester);
      _expectShellBoard();
      // The mouse's back button returns to the group conversation.
      final back = await tester.startGesture(const Offset(700, 400),
          kind: PointerDeviceKind.mouse, buttons: kBackMouseButton);
      await back.up();
      await settle(tester);
      expect(find.byType(GroupThreadScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Let the board's in-flight loads land before teardown.
      await settle(tester);
    } finally {
      await closeShell(tester);
      await tester.runAsync(() => daemon!.server.close(force: true));
    }
  });

  testWidgets('desktop group-info Tasks focuses an existing Tasks tab',
      (tester) async {
    final daemon =
        await tester.runAsync(() => FakeDaemon.start(extra: _extra));
    try {
      await mountShell(tester, daemon!);
      await tester.tap(find.byKey(const ValueKey('desk-tool-tasks')));
      await settle(tester);
      expect(find.byType(TaskBoard), findsOneWidget);
      await _openGroupInfo(tester);
      expect(find.byType(TaskBoard), findsNothing);
      await tester.tap(_infoTasksRow);
      await settle(tester);
      _expectShellBoard();
      expect(tester.takeException(), isNull);
      // Let the board's in-flight loads land before teardown.
      await settle(tester);
    } finally {
      await closeShell(tester);
      await tester.runAsync(() => daemon!.server.close(force: true));
    }
  });

  testWidgets('All sessions leaves a full-window page for the inbox list',
      (tester) async {
    final daemon =
        await tester.runAsync(() => FakeDaemon.start(extra: _extra));
    try {
      await mountShell(tester, daemon!);
      await tester.tap(find.byKey(const ValueKey('desk-face-group:g1')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('desk-tool-artifacts')));
      await settle(tester);
      expect(find.byType(GroupThreadScreen), findsNothing);
      SidebarState.showAllSessions();
      await settle(tester);
      expect(find.byType(GroupThreadScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('desk-filter-sessions')).hitTestable(),
          findsOneWidget);
      // Let the in-flight loads land before teardown.
      await settle(tester, 12);
    } finally {
      await closeShell(tester);
      await tester.runAsync(() => daemon!.server.close(force: true));
    }
  });

  testWidgets('phone keeps the pushed, group-filtered Tasks page',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var shellCalls = 0;
    // Even if a hook leaked, a phone must push its own page.
    openTasksInTab = () => shellCalls++;
    addTearDown(() {
      openTasksInTab = null;
      debugDefaultTargetPlatformOverride = null;
    });
    final daemon =
        await tester.runAsync(() => FakeDaemon.start(extra: _extra));
    addTearDown(() => tester.runAsync(() => daemon!.server.close(force: true)));
    final client = DaemonClient(daemon!.url, 'tok');
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              openTasksPage(context, client, agentIds: {'snippet'}),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
    final panel = tester.widget<TasksPanel>(find.byType(TasksPanel));
    expect(panel.agentIds, {'snippet'});
    expect(shellCalls, 0);
    await settle(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    debugDefaultTargetPlatformOverride = null;
  });
}
