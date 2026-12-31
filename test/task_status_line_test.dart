import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/chat/model/classify_thread.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_thread_cards.dart';
import 'package:snippet/theme.dart';

Widget _app(Widget child) => MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(16), child: child)));

CoordinationEvent _ev(String id, int seq, Map<String, dynamic> payload) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': 'thread',
      'sequence': seq,
      'actor_kind': 'agent',
      'actor_id': 'acra',
      'idempotency_key': 'k-$id',
      'created_at': DateTime(2026, 12, 31, 13, 10, seq).toIso8601String(),
      'payload': payload,
    });

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets(
        'a task update is a quiet line over the words, ${platform.name}',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      var opened = 0;
      await t.pumpWidget(_app(TaskGoCard(
        status: 'Blocked',
        title: 'Implement approval routing PR-only',
        reason: 'Approval routing is still blocked on one policy decision, '
            'boss. Which expiry pilot should I implement?',
        onOpen: () => opened++,
      )));
      // The title and the words come from their own fields, never joined.
      expect(find.text('Implement approval routing PR-only'), findsOneWidget);
      expect(
          find.textContaining('Approval routing is still blocked',
              findRichText: true),
          findsOneWidget);
      expect(find.textContaining('PR-only. Approval', findRichText: true),
          findsNothing);
      expect(find.text('Blocked'), findsOneWidget);
      // No box, no Task label.
      expect(find.byType(FoldCard), findsNothing);
      expect(find.text('Task'), findsNothing);
      expect(find.byKey(const ValueKey('task-line-mark')), findsOneWidget);
      // The screen reader hears the task, then that it opens.
      expect(
          find.bySemanticsLabel(
              'Task, Blocked, Implement approval routing PR-only. Open the task'),
          findsOneWidget);
      await t.tap(find.byKey(const ValueKey('task-line-title')));
      expect(opened, 1);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('an update with no words is the line alone', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await t.pumpWidget(_app(
        const TaskGoCard(status: 'Done', title: 'Add the expiry pilot flag')));
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('Add the expiry pilot flag'), findsOneWidget);
    expect(find.byType(DecoratedBox), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the line opens with the keyboard and underlines on hover',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    var opened = 0;
    await t.pumpWidget(_app(TaskGoCard(
        status: 'Failed',
        title: 'Backfill reviewer groups',
        onOpen: () => opened++)));
    final title = find.byKey(const ValueKey('task-line-title'));
    TextDecoration? deco() => t.widget<Text>(title).style?.decoration;
    expect(deco(), TextDecoration.none);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(title));
    await t.pump();
    expect(deco(), TextDecoration.underline);
    await mouse.moveTo(const Offset(700, 500));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(deco(), TextDecoration.underline);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(opened, 1);
    debugDefaultTargetPlatformOverride = null;
  });

  test('each status has its own mark and colour', () {
    final looks = {
      for (final s in [
        'Blocked',
        'Needs input',
        'In review',
        'Working',
        'Done',
        'Failed',
        'Cancelled',
        'To do'
      ])
        s: taskStatusLook(s).$1
    };
    expect(looks.values.toSet().length, greaterThanOrEqualTo(6));
  });

  test('close task updates stay in the agent run', () {
    Map<String, dynamic> task(String title, String status) => {
          'body': '',
          'task_result': {
            'title': title,
            'status': status,
            'summary': '',
            'task_id': title,
          },
        };
    final view = classifyThread([
      _ev('m', 1, {'body': 'Checking now.'}),
      _ev('a', 2, task('A', 'blocked')),
      _ev('b', 3, task('B', 'done')),
    ], const ThreadCtx(surface: ThreadSurface.dm, desktop: true));
    expect([for (final i in view.items) i.first], [true, false, false]);
  });
}
