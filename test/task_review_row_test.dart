import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';
import 'package:snippet/toast.dart' show resetToastsForTest;

import 'task_checklist_test.dart' show ChecklistDaemon, showDetail;

class _ReviewDaemon extends ChecklistDaemon {
  _ReviewDaemon({this.fail = false}) {
    status = 'in_review';
  }
  final bool fail;
  final moves = <TaskStatus>[];
  @override
  Future<TaskItem> setTaskStatus(String id, TaskStatus to) async {
    moves.add(to);
    if (fail) throw Exception('The service is offline');
    status = to.wire;
    return getTask(id);
  }
}

// The review row starts on the page's text edge like the working line: the
// mark under the title's first letter, the words after it, and Approve and
// Send back do what they say.
void main() {
  Finder mark() => find.byKey(const ValueKey('task-review-mark'));
  Finder words() => find.byKey(const ValueKey('task-review-words'));
  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    // A toast left up would keep its host in this test's overlay.
    resetToastsForTest();
    debugDefaultTargetPlatformOverride = null;
  }

  for (final width in [1100.0, 960.0, 860.0, 700.0, 520.0]) {
    testWidgets('the mark starts on the text edge at ${width.round()} wide',
        (t) async {
      await showDetail(t, _ReviewDaemon(), phone: false, width: width);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final title = t.getTopLeft(find.text('Prepare the release'));
      final m = t.getRect(mark());
      final w = t.getRect(words());
      expect(m.left, moreOrLessEquals(title.dx, epsilon: 1));
      expect(w.left, greaterThan(m.right));
      // On the first line's centre.
      expect(m.center.dy, moreOrLessEquals(w.top + 10, epsilon: 1));
      // Beside the ask the hint fits on its line; otherwise it takes a line
      // of its own, so no lone word wraps under it.
      final ask = t.getRect(find.text('Ready for your review'));
      final hint = t.getRect(find.byKey(const ValueKey('task-review-hint')));
      if (hint.top == ask.top) {
        expect(hint.height, moreOrLessEquals(20, epsilon: .5));
      } else {
        expect(hint.left, moreOrLessEquals(ask.left, epsilon: .5));
      }
      expect(find.text('Approve'), findsOneWidget);
      expect(find.text('Send back'), findsOneWidget);
      await done(t);
    });
  }

  testWidgets('Approve closes the task and the row goes', (t) async {
    final d = _ReviewDaemon();
    await showDetail(t, d, phone: false);
    await t.pumpAndSettle();
    await t.tap(find.text('Approve'));
    await t.pumpAndSettle();
    expect(d.moves, [TaskStatus.done]);
    expect(mark(), findsNothing);
    await done(t);
  });

  testWidgets('Send back asks for a note first, then returns it with the note',
      (t) async {
    final d = _ReviewDaemon();
    await showDetail(t, d, phone: false);
    await t.pumpAndSettle();
    await t.tap(find.text('Send back'));
    await t.pumpAndSettle();
    // Nothing moves yet: the message box asks what should change.
    expect(d.moves, isEmpty);
    expect(mark(), findsOneWidget);
    expect(find.text('What should change? Sending returns the task'),
        findsOneWidget);
    final box = find.byType(EditableText).last;
    expect(t.widget<EditableText>(box).focusNode.hasFocus, isTrue);
    // Sending with nothing typed does nothing.
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(d.moves, isEmpty);
    await t.enterText(box, 'The icons are still blurry at 2x.');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(d.moves, [TaskStatus.todo]);
    expect(mark(), findsNothing);
    // This test has no room to post the note in, so it stays as a draft:
    // clear it, so the next test starts empty.
    await t.enterText(box, '');
    await t.pump(const Duration(seconds: 1));
    await done(t);
  });

  testWidgets('with a note already typed, Send back returns it at once',
      (t) async {
    final d = _ReviewDaemon();
    await showDetail(t, d, phone: false);
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText).last, 'Rename the flag.');
    await t.tap(find.text('Send back'));
    await t.pumpAndSettle();
    expect(d.moves, [TaskStatus.todo]);
    expect(mark(), findsNothing);
    await t.enterText(find.byType(EditableText).last, '');
    await t.pump(const Duration(seconds: 1));
    await done(t);
  });

  testWidgets('Approve after Send back asked drops the ask', (t) async {
    final d = _ReviewDaemon();
    await showDetail(t, d, phone: false);
    await t.pumpAndSettle();
    await t.tap(find.text('Send back'));
    await t.pumpAndSettle();
    await t.tap(find.text('Approve', findRichText: true).first);
    await t.pumpAndSettle();
    expect(d.moves, [TaskStatus.done]);
    expect(find.text('What should change? Sending returns the task'),
        findsNothing);
    await done(t);
  });

  testWidgets('when it fails the row stays and says why', (t) async {
    final d = _ReviewDaemon(fail: true);
    await showDetail(t, d, phone: false);
    await t.pumpAndSettle();
    await t.tap(find.text('Approve'));
    await t.pumpAndSettle();
    expect(d.moves, [TaskStatus.done]);
    expect(mark(), findsOneWidget);
    expect(find.textContaining('offline'), findsWidgets);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    await done(t);
  });
}
