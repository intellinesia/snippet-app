import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/models.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/screens/mobile_home/quiet_lists.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/sidebar.dart';
import 'package:snippet/screens/tasks/task_phone_list.dart';
import 'package:snippet/screens/tasks/tasks_panel.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

class FakeTasks extends DaemonClient {
  FakeTasks(this.items) : super('https://daemon.invalid', 'test-token');
  final DeviceEventHub _hub = DeviceEventHub.local();
  @override
  DeviceEventHub get deviceEvents => _hub;
  List<Map<String, dynamic>> items;

  @override
  Future<List<TaskItem>> recentTasks(
          {required String status, required int limit}) async =>
      (await tasks()).where((t) => t.status.wire == status).take(limit).toList();
  @override
  Future<List<TaskItem>> tasks(
          {String? status, String? agentId, int? limit}) async =>
      items.map(TaskItem.fromJson).toList();
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [
        SessionInfo.fromJson({'id': 's1', 'folder': '/x/proj', 'agent_id': 'buddy'})
      ];
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async =>
      [CoordinationAgent.fromJson({'id': 'buddy', 'display_name': 'Buddy'})];
}

Map<String, dynamic> task(String id, String status,
        {String kind = 'agent', int priority = 2, String session = 's1', int ageMin = 4}) =>
    {
      'id': id,
      'title': 'Task $id of the coordinator panel',
      'status': status,
      'priority': priority,
      'created_by_kind': kind,
      'created_by_id': kind == 'human' ? 'me' : 'lead',
      'session_id': session,
      'updated_at':
          DateTime.now().subtract(Duration(minutes: ageMin)).toUtc().toIso8601String(),
    };

Widget wrap(double scale, Widget home) => MaterialApp(
      theme: buildAppTheme(),
      builder: (c, ch) => MediaQuery(
          data: MediaQuery.of(c).copyWith(
              textScaler: TextScaler.linear(scale), disableAnimations: true),
          child: ch!),
      home: home,
    );

/// The platform override must be cleared before the test body returns.
void phoneTest(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void main() {
  final rows = <Map<String, dynamic>>[
    task('r1', 'in_review'),
    task('b1', 'blocked', kind: 'human'),
    task('f1', 'failed'),
    task('p1', 'in_progress'),
    task('t1', 'todo', priority: 0),
    for (var i = 0; i < 7; i++) task('d$i', 'done', ageMin: 10 + i),
    task('c1', 'cancelled', ageMin: 30),
    task('anon', 'todo', session: 'zz', priority: 1),
  ];
  for (final w in [360.0, 393.0, 430.0]) {
    for (final scale in [1.0, 1.35, 2.0]) {
      phoneTest('tasks root w=$w s=$scale', (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(w, 852);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
            wrap(scale, Scaffold(body: TasksPanel(client: FakeTasks(rows)))));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);
        final title = tester.getTopLeft(find.text('Tasks').last);
        // Title follows the kit's compact header (size and inset owned there).
        expect(tester.widget<Text>(find.text('Tasks').last).style!.fontSize,
            mkCompactTitle().fontSize);
        expect(title.dx, inInclusiveRange(16, 20));
        // All carries no capsule; search holds it.
        expect(find.bySemanticsLabel(RegExp('^Mine, ')), findsNothing);
        // The composer replaces the New task button.
        final composer =
            tester.getRect(find.bySemanticsLabel('File a task for Lead'));
        expect(composer.height, greaterThanOrEqualTo(48));
        // Quiet index rows, full width, title at the 20 gutter.
        final cards = find.byType(TaskIndexRow);
        expect(cards, findsWidgets);
        for (final e in cards.evaluate()) {
          final r = tester.getRect(find.byElementPredicate((x) => x == e));
          expect(r.width, w);
          expect(r.height, greaterThanOrEqualTo(64));
        }
        // Colour carries the state word only: amber for Needs input, red for
        // Failed, green for Ready for review; no hand glyphs.
        void checkColours() {
          for (final e in find.byType(TaskIndexRow).evaluate()) {
            final row = e.widget as TaskIndexRow;
            final cardFinder = find.byElementPredicate((x) => x == e);
            expect(
                find.descendant(of: cardFinder, matching: find.byType(TaskRing)),
                findsOneWidget);
            for (final a in find
                .descendant(of: cardFinder, matching: find.byType(AppIcon))
                .evaluate()) {
              expect((a.widget as AppIcon).name, isNot('hand'));
            }
            final (word, colour) = taskStateWord(row.task.status);
            final spans = <TextSpan>[];
            for (final t in find
                .descendant(of: cardFinder, matching: find.byType(Text))
                .evaluate()) {
              void walk(InlineSpan? s) {
                if (s is! TextSpan) return;
                spans.add(s);
                s.children?.forEach(walk);
              }
              walk((t.widget as Text).textSpan);
            }
            final coloured = [
              for (final s in spans)
                if (s.style?.color == AppColors.run ||
                    s.style?.color == AppColors.danger)
                  s.text
            ];
            expect(coloured,
                colour == AppColors.run || colour == AppColors.danger
                    ? [word]
                    : isEmpty);
          }
        }
        checkColours();
        // Needs you leads; review and failure sit above In progress.
        expect(find.byKey(const ValueKey('group-Needs you')), findsOneWidget);
        await tester.scrollUntilVisible(
            find.byKey(const ValueKey('group-In progress')), 100,
            scrollable: find.byType(Scrollable).first);
        final doingY = tester
            .getTopLeft(find.byKey(const ValueKey('group-In progress')))
            .dy;
        expect(tester.getRect(find.byKey(const ValueKey('t-r1'))).top,
            lessThan(doingY));
        expect(tester.getRect(find.byKey(const ValueKey('t-f1'))).top,
            lessThan(doingY));
        String meta(String key) => [
              for (final e in find
                  .descendant(
                      of: find.byKey(ValueKey(key)),
                      matching: find.byType(RichText))
                  .evaluate())
                (e.widget as RichText).text.toPlainText()
            ].join('|');
        // The state in words, then what explains it, and the age.
        final r1 = meta('t-r1');
        expect(r1, contains('Ready for review'));
        expect(r1, contains('4m'));
        // The ring leads; the title follows it.
        expect(tester.getTopLeft(find.descendant(
                of: find.byKey(const ValueKey('t-r1')),
                matching: find.textContaining('Task r1'))).dx,
            52);
        await tester.scrollUntilVisible(find.byKey(const ValueKey('t-t1')), 200,
            scrollable: find.byType(Scrollable).first);
        expect(meta('t-t1'), contains('Up next'));
        expect(tester.getTopLeft(find.byKey(const ValueKey('t-t1'))).dy,
            greaterThan(tester.getTopLeft(find.byKey(const ValueKey('t-p1'))).dy));
        // Completed starts folded; its heading opens it.
        await tester.scrollUntilVisible(
            find.byKey(const ValueKey('group-Completed')), 300,
            scrollable: find.byType(Scrollable).first);
        expect(find.byKey(const ValueKey('t-d0')), findsNothing);
        // At large text the heading can sit under the composer dock.
        tester
            .widget<TaskGroupHead>(find.descendant(
                of: find.byKey(const ValueKey('group-Completed')),
                matching: find.byType(TaskGroupHead)))
            .onTap();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.scrollUntilVisible(find.byKey(const ValueKey('t-c1')), 300,
            scrollable: find.byType(Scrollable).first);
        expect(find.byKey(const ValueKey('t-c1')), findsOneWidget);
        checkColours();
        expect(tester.takeException(), isNull);
      });
    }
  }

  phoneTest('MobileHome.tasks wires Sidebar to PhoneTasksRoot, not QuietTasksScreen',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    final client = FakeTasks(rows);
    await tester.pumpWidget(wrap(
      1,
      Scaffold(
        body: Sidebar(
          instances: const [],
          active: null,
          client: client,
          selectedSessionId: null,
          sessions: const [],
          sessionsLoading: false,
          onRefreshSessions: () {},
          onNewSession: () {},
          onSelectInstance: (_) {},
          onOpenLead: () {},
          onOpenSession: (_, __, ___) {},
          onAddInstance: () {},
          onRenameInstance: (_, __) {},
          onRemoveInstance: (_) {},
          onSessionDeleted: (_) {},
          health: {client.baseUrl: true},
          onRefreshHealth: () {},
          mobileHome: MobileHome.tasks,
          onMobileHome: (_) {},
          agent: null,
          onAgent: (_) {},
        ),
      ),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PhoneTasksRoot), findsOneWidget);
    expect(find.byType(QuietTasksScreen), findsNothing);
    expect(find.bySemanticsLabel('File a task for Lead'), findsOneWidget);
    expect(find.byKey(const ValueKey('group-Needs you')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  phoneTest('filters and empties', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap(
        1, Scaffold(body: TasksPanel(client: FakeTasks([task('a', 'todo')])))));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.bySemanticsLabel('Search'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.bySemanticsLabel(RegExp('^Mine, ')));
    await tester.pump();
    expect(find.text('Nothing here'), findsOneWidget);
    expect(find.text('No tasks created by you.'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp('^Agents, ')));
    await tester.pump();
    expect(find.byKey(const ValueKey('t-a')), findsOneWidget);

    await tester.pumpWidget(
        wrap(1, Scaffold(body: TasksPanel(client: FakeTasks([]), key: UniqueKey()))));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('No tasks yet'), findsOneWidget);
    expect(find.byType(MkExtendedFab), findsOneWidget);
    expect(find.text('File a task'), findsOneWidget);
  });
}
