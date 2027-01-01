import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/tasks/task_phone_detail.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

class Fake extends DaemonClient {
  Fake(this.row, {this.refuse = false, this.entries = const []})
      : super('https://daemon.invalid', 'test-token');
  final DeviceEventHub _hub = DeviceEventHub.local();
  @override
  DeviceEventHub get deviceEvents => _hub;
  Map<String, dynamic> row;
  bool refuse;
  List<CoordinationEvent> said = const [];
  @override
  Future<List<CoordinationEvent>> coordinationEvents(String threadId,
          {int afterSequence = 0, int limit = 100}) async =>
      [for (final e in said) if (e.sequence > afterSequence) e];
  List<Map<String, dynamic>> entries;
  @override
  Future<TaskItem> getTask(String id) async => TaskItem.fromJson(row);
  @override
  Future<List<BoardEntry>> taskLog(String taskId, {int limit = 50}) async =>
      entries.map(BoardEntry.fromJson).toList();
  @override
  Future<TaskLinks> taskLinks(String id) async =>
      const TaskLinks(blockedBy: ['other']);
  @override
  Future<List<TaskItem>> tasks({String? status, String? agentId, int? limit}) async =>
      [TaskItem.fromJson(row), TaskItem.fromJson({'id': 'other', 'title': 'Other task'})];
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async =>
      [CoordinationAgent.fromJson({'id': 'buddy', 'display_name': 'Buddy'})];
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      [SessionInfo.fromJson({'id': 's1', 'folder': '/x/proj', 'agent_id': 'buddy'})];
  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => [
        const ArtifactInfo(id: 'a1', title: 'Plan doc', kind: 'document', caption: '', versions: [
          ArtifactVersion(n: 1, createdAt: 1, entry: '', source: '', url: '')
        ])
      ];
  @override
  Future<TaskItem> setTaskStatus(String id, TaskStatus status) async {
    if (refuse) throw Exception('cannot be moved to done by hand');
    row = {...row, 'status': status.wire};
    return TaskItem.fromJson(row);
  }
}

Map<String, dynamic> row(String status, {String desc = 'Ship it.'}) => {
      'id': 't1',
      'title': 'Re-QA toast principle',
      'status': status,
      'priority': 2,
      'created_by_kind': 'human',
      'created_by_id': 'me',
      'session_id': 's1',
      'description': desc,
    };

Widget wrap(double scale, Widget home) => MaterialApp(
      theme: buildAppTheme(),
      builder: (c, ch) => MediaQuery(
          data: MediaQuery.of(c).copyWith(
              textScaler: TextScaler.linear(scale), disableAnimations: true),
          child: ch!),
      home: home,
    );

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

Future<void> pump(WidgetTester tester, Fake c, double w, double scale) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(w, 852);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
      wrap(scale, TaskPhoneDetail(key: UniqueKey(), client: c, taskId: 't1')));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  phoneTest('updates are what was written, messages too', (tester) async {
    CoordinationEvent said(int n, String type, String body) =>
        CoordinationEvent.fromJson({
          'event_id': 'e$n',
          'thread_id': 'task:t1',
          'sequence': n,
          'event_type': type,
          'actor_kind': 'agent',
          'actor_id': 'buddy',
          'payload': {'body': body},
          'created_at': '2026-12-01T10:0$n:00Z',
        });
    final c = Fake({...row('in_progress'), 'thread_id': 'task:t1'})
      ..said = [
        said(1, 'task.agent_assigned', 'Buddy joined'),
        said(2, 'task.progress', 'Found the cause'),
        said(3, 'coordination_message.posted', 'Should it also cover tablets?'),
      ];
    await pump(tester, c, 393, 1);
    await tester.scrollUntilVisible(find.textContaining('Found the cause'), 120,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Should it also cover tablets?'), findsOneWidget);
    expect(find.textContaining('Buddy joined'), findsNothing);
  });

  for (final w in [360.0, 393.0, 430.0]) {
    for (final scale in [1.0, 1.35, 2.0]) {
      phoneTest('detail w=$w s=$scale', (tester) async {
        await pump(tester, Fake(row('in_review')), w, scale);
        expect(tester.takeException(), isNull);
        // The fake answers every task id with this row, so the blocker
        // row repeats the title; the heading is the first.
        final heading = find.text('Re-QA toast principle').first;
        final title = tester.getTopLeft(heading);
        expect(tester.widget<Text>(heading).style!.fontSize, 26);
        expect(title.dx, 20);
        // One full-width pill pinned at the bottom, like the task sheet.
        final btn = tester.getRect(find.byKey(const ValueKey('mark-done')));
        expect(btn.height, 52);
        expect(btn.left, 16);
        expect(btn.right, w - 16);
        expect(852 - btn.bottom, 12);
        expect(find.text('Approve and mark done'), findsOneWidget);
        // The sheet's sections, in order.
        final stands = tester.getTopLeft(find.text('Where it stands'));
        expect(stands.dy, greaterThan(title.dy));
        expect(find.byKey(const ValueKey('task-summary')), findsOneWidget);
        expect(find.byKey(const ValueKey('task-meta')), findsOneWidget);
        for (final k in ['result-a1', 'session-row', 'blocked-other']) {
          await tester.scrollUntilVisible(find.byKey(ValueKey(k)), 120,
              scrollable: find.byType(Scrollable).first);
          final r = tester.getRect(find.byKey(ValueKey(k)).first);
          expect(r.height, greaterThanOrEqualTo(56), reason: k);
          expect(r.left, 20, reason: k);
          expect(r.width, w - 40, reason: k);
        }
        expect(find.text('Resources'), findsOneWidget);
        expect(find.text('Activity'), findsNothing);
        expect(find.text('Decisions and updates'), findsNothing);
        // body scrolls above the pinned button
        final list = tester.getRect(find.byKey(const ValueKey('task-detail-scroll')));
        expect(list.bottom, lessThanOrEqualTo(btn.top));
      });
    }
  }

  phoneTest('a task that finishes under the prompt is not cancelled',
      (tester) async {
    final c = Fake(row('in_progress'));
    await pump(tester, c, 393, 1);
    await tester.tap(find.byWidgetPredicate(
        (w) => w is AppIcon && w.name == 'more-horizontal'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.tap(find.text('Cancel task'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    c.row = row('done');
    c.deviceEvents.add({
      'kind': 'coordination_event',
      'event': {
        'event_type': 'task.reported',
        'payload': {'task_id': 't1'},
      },
    });
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Cancel task').last);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(c.row['status'], 'done');
    expect(find.text('This task has already finished.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  for (final st in ['todo', 'in_progress', 'in_review', 'blocked', 'done', 'cancelled']) {
    phoneTest('mark done visibility $st', (tester) async {
      await pump(tester, Fake(row(st, desc: '')), 393, 1);
      final shown = {'todo', 'in_progress', 'in_review'}.contains(st);
      expect(find.byKey(const ValueKey('mark-done')), shown ? findsOneWidget : findsNothing);
      expect(find.text('Brief'), findsNothing);
      expect(find.byType(DraggableScrollableSheet), findsNothing);
    });
  }

  phoneTest('mark done is the primary pill in every state', (tester) async {
    Future<(Color, Color)> colours(String status) async {
      await pump(tester, Fake(row(status, desc: '')), 393, 1);
      final container = tester.widget<Container>(find
          .descendant(
              of: find.byKey(const ValueKey('mark-done')),
              matching: find.byType(Container))
          .first);
      final decoration = container.decoration as BoxDecoration;
      final text = tester.widget<Text>(find.descendant(
          of: find.byKey(const ValueKey('mark-done')),
          matching: find.byType(Text)));
      return (decoration.color!, text.style!.color!);
    }

    // The pinned pill is the one primary action in every state, as on the
    // task sheet it follows.
    expect(await colours('in_progress'), (AppColors.fg1, MK.onPrimary));
    expect(await colours('in_review'), (AppColors.fg1, MK.onPrimary));
  });

  phoneTest('mark done completes and refusal toasts', (tester) async {
    final ok = Fake(row('in_progress'));
    await pump(tester, ok, 393, 1);
    await tester.tap(find.byKey(const ValueKey('mark-done')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(ok.row['status'], 'done');
    expect(find.byKey(const ValueKey('mark-done')), findsNothing);
    final no = Fake(row('in_progress'), refuse: true);
    await pump(tester, no, 393, 1);
    await tester.tap(find.byKey(const ValueKey('mark-done')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Cannot be moved to done by hand.'), findsOneWidget);
    expect(find.byKey(const ValueKey('mark-done')), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  phoneTest('updates and the long brief appear when present', (tester) async {
    final c = Fake(row('todo', desc: List.filled(30, 'line').join('\n')), entries: [
      {'id': 1, 'agent_id': 'buddy', 'kind': 'noted', 'summary': 'Picked it up', 'created_at': '2026-11-25T10:00:00Z'}
    ]);
    await pump(tester, c, 393, 1);
    expect(find.text('Updates'), findsOneWidget);
    expect(find.text('Picked it up'), findsOneWidget);
    expect(find.text('Brief'), findsNothing);
    expect(find.byKey(const ValueKey('brief-more')), findsOneWidget);
    final more = tester.getRect(find.byKey(const ValueKey('brief-more')));
    expect(more.height, 44);
    // ignore: avoid_print
    print('brief-more height=${more.height}');
  });

  phoneTest('amber only on the in-review dot, never red', (tester) async {
    Set<Color> pageColours() {
      final out = <Color>{};
      void walk(InlineSpan? s) {
        if (s is! TextSpan) return;
        if (s.style?.color != null) out.add(s.style!.color!);
        s.children?.forEach(walk);
      }
      for (final e in find.byType(Text).evaluate()) {
        final w = e.widget as Text;
        if (w.style?.color != null) out.add(w.style!.color!);
        walk(w.textSpan);
      }
      for (final e in find.byType(Icon).evaluate()) {
        final c = (e.widget as Icon).color;
        if (c != null) out.add(c);
      }
      for (final e in find.byType(AppIcon).evaluate()) {
        final c = (e.widget as AppIcon).color;
        if (c != null) out.add(c);
      }
      for (final e in find.byType(Container).evaluate()) {
        final deco = (e.widget as Container).decoration;
        if (deco is BoxDecoration && deco.color != null) out.add(deco.color!);
      }
      return out;
    }

    for (final st in ['todo', 'done']) {
      await pump(tester, Fake(row(st)), 393, 1);
      final colours = pageColours();
      expect(colours.contains(AppColors.run), isFalse,
          reason: 'amber present on $st detail');
      expect(colours.contains(AppColors.danger), isFalse,
          reason: 'red present on $st detail');
    }
    await pump(tester, Fake(row('in_review')), 393, 1);
    final runDots = find.byWidgetPredicate((x) =>
        x is Container &&
        x.decoration is BoxDecoration &&
        (x.decoration as BoxDecoration).color == AppColors.run &&
        (x.decoration as BoxDecoration).shape == BoxShape.circle);
    expect(runDots, findsOneWidget);
    expect(tester.getSize(runDots), const Size(9, 9));
    final colours = pageColours();
    expect(colours.contains(AppColors.danger), isFalse);
    // ignore: avoid_print
    print('detail in_review runDots=${runDots.evaluate().length} '
        'dot size=${tester.getSize(runDots).width}x${tester.getSize(runDots).height}');
  });
}
