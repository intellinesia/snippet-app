import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/tasks/task_detail_screen.dart';
import 'package:snippet/screens/tasks/task_sheet_parts.dart';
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
  final sent = <String>[];
  @override
  Future<CoordinationEvent> postCoordinationMessage(String threadId,
      {required String actorKind,
      required String actorId,
      required String body,
      String? idempotencyKey,
      List<String> to = const [],
      List<MessageAttachment> attachments = const []}) async {
    sent.add(body);
    return CoordinationEvent.fromJson({
      'event_id': 'sent${sent.length}',
      'thread_id': threadId,
      'sequence': 100 + sent.length,
      'event_type': 'message.posted',
      'actor_kind': actorKind,
      'actor_id': actorId,
      'payload': {'body': body},
      'created_at': '2026-12-01T11:00:00Z',
    });
  }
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
      wrap(scale, TaskDetailScreen(key: UniqueKey(), client: c, taskId: 't1')));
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
      phoneTest('page and details w=$w s=$scale', (tester) async {
        await pump(tester, Fake(row('in_review')), w, scale);
        expect(tester.takeException(), isNull);
        final title =
            tester.getTopLeft(find.byKey(const ValueKey('task-page-title')));
        expect(title.dx, 20);
        final stands =
            tester.getTopLeft(find.byKey(const ValueKey('task-standing')));
        expect(stands.dy, greaterThan(title.dy));
        expect(find.byKey(const ValueKey('task-summary')), findsOneWidget);
        // The message box and the review's two answers are always there.
        expect(find.byType(ChatComposer), findsOneWidget);
        final approve = tester.getRect(find.text('Approve'));
        expect(approve.bottom,
            lessThan(tester.getTopLeft(find.byType(ChatComposer)).dy));
        expect(find.text('Send back'), findsOneWidget);

        await tester.ensureVisible(find.byKey(const ValueKey('task-more')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('task-more')));
        await tester.pump();
        expect(find.byType(ChatComposer), findsNothing);
        expect(find.byKey(const ValueKey('task-meta')), findsOneWidget);
        for (final k in ['result-a1', 'blocked-other', 'session-row']) {
          await tester.scrollUntilVisible(find.byKey(ValueKey(k)), 120,
              scrollable: find.byType(Scrollable).first);
          final r = tester.getRect(find.byKey(ValueKey(k)).first);
          expect(r.height, greaterThanOrEqualTo(56), reason: k);
          expect(r.left, 20, reason: k);
          expect(r.width, w - 40, reason: k);
        }
        // Back closes the details, not the page.
        await tester.tap(find.bySemanticsLabel('Back').first);
        await tester.pump();
        expect(find.byType(ChatComposer), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  phoneTest('details show the brief as a message with its notes', (tester) async {
    final c = Fake({
      ...row('in_progress'),
      'current_step': 'Working',
      'brief': {
        'words': 'The badge stays lit.',
        'message_id': 'sm-1',
        // What a follow-up adds joins the list, past what one message may hold.
        'meta': [
          for (var i = 0; i < 9; i++)
            {'id': 'n$i', 'kind': 'note', 'ref': 'sha256:$i.md', 'title': 'Note $i', 'size': 9, 'attach': true}
        ],
      },
    });
    await pump(tester, c, 393, 1);
    // The state is said once.
    expect(find.byKey(const ValueKey('task-now')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('task-more')));
    await tester.pump();
    expect(find.textContaining('The badge stays lit.'), findsOneWidget);
    for (final i in [0, 8]) {
      expect(find.text('Note $i', skipOffstage: false), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('task-agent-notes')), findsNothing);
  });

  phoneTest('a note is sent from the phone and shows in the conversation',
      (tester) async {
    final c = Fake({...row('in_progress'), 'thread_id': 'task:t1'});
    await pump(tester, c, 393, 1);
    await tester.enterText(find.byType(EditableText), 'Try it on a tablet too');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send').last);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(c.sent, ['Try it on a tablet too']);
    expect(find.textContaining('Try it on a tablet too'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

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
      // In review it is Approve, beside Send back.
      final shown = {'todo', 'in_progress'}.contains(st);
      expect(find.byKey(const ValueKey('mark-done')), shown ? findsOneWidget : findsNothing);
      expect(find.text('Brief'), findsNothing);
      expect(find.byType(DraggableScrollableSheet), findsNothing);
    });
  }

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

  test('the summary is the brief up to its first list, without its tier', () {
    String about(String d) =>
        taskAbout(TaskItem.fromJson({...row('todo', desc: d)}));
    expect(about('Tier: standard\n\nFix the **badge**.\nIt stays lit.\n\n- one\n- two'),
        'Fix the badge. It stays lit.');
    expect(about('Tier: complex. Ship it.'), 'Ship it.');
    expect(about('- only a list\n- here'), 'only a list');
  });

  test('exact detail and proof are kept apart from what you read', () {
    final t = TaskItem.fromJson({
      ...row('todo',
          desc: 'Tier: standard\n\nThe badge stays lit.\n\n'
              '## For the agent\n\nSee `badge.dart`.')
    });
    expect(taskBrief(t), 'The badge stays lit.');
    expect(taskForTheAgent(t), 'See `badge.dart`.');
    final chat = TaskItem.fromJson({
      ...row('todo', desc: 'The [badge](meta:b) stays lit.'),
      'description': 'The badge stays lit.\n\n**Badge**\n\nSee `badge.dart`.',
      'brief': {'words': 'The [badge](meta:b) stays lit.', 'message_id': 'sm-1', 'meta': []},
    });
    expect(taskBrief(chat), 'The badge stays lit.');
    expect(taskBriefBody(chat), contains('(meta:b)'));
    expect(taskForTheAgent(chat), '');
    final old = TaskItem.fromJson({...row('todo', desc: 'Fix it.\n\n## Scope\n\nAll')});
    expect(taskBrief(old), 'Fix it.\n\n## Scope\n\nAll');
    expect(taskForTheAgent(old), '');
    expect(taskReportParts('It works.\n\nChecked: 4 tests'),
        ('It works.', 'Checked: 4 tests'));
    expect(taskReportParts('It works.'), ('It works.', ''));
  });

  phoneTest('no amber or red while nothing needs you', (tester) async {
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
  });
}
