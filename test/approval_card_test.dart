import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:snippet/desk/approval_card.dart';
import 'package:snippet/desk/desk_button.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';

// The desktop chat's approval card: what it shows and when it can be answered.

void testWidgets(String name, Future<void> Function(WidgetTester) body) =>
    ft.testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await body(t);
        await t.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

Map<String, dynamic> _ask(String id, String command, {int total = 1}) => {
      'kind': 'approval_request',
      'tool_name': 'bash',
      'request_id': id,
      'summary': command,
      'index': 1,
      'total': total,
    };

const _answered = {
  'kind': 'decision',
  'request': 'approval',
  'outcome': 'approved',
  'via': 'app',
};

Finder _button(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(DeskButton));

void main() {
  late List<Map<String, dynamic>> sent;
  setUp(() => sent = []);

  Future<void> pump(WidgetTester t, List<Map<String, dynamic>> events,
          {String? failed, bool offline = false}) =>
      t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 704,
              child: ApprovalBar(
                  events: events,
                  onSend: sent.add,
                  failed: failed,
                  offline: offline,
                  deskKey: 'session:s'),
            ),
          ),
        ),
      ));

  testWidgets('sending turns both buttons off; a lost answer offers Retry',
      (t) async {
    final events = [_ask('a', 'make deploy')];
    await pump(t, events);
    expect(find.text('make deploy'), findsOneWidget);
    await t.tap(find.text('Approve'));
    await t.pump();
    for (final label in ['Deny', 'Approve']) {
      expect(t.widget<DeskButton>(_button(label)).onTap, isNull);
    }
    await pump(t, events, failed: 'approve');
    expect(find.text("Couldn't send your approval"), findsOneWidget);
    await t.tap(find.text('Retry'));
    expect(sent.map((m) => (m['kind'], m['request_id'])),
        [('approve', 'a'), ('approve', 'a')]);
  });

  testWidgets('nothing can be answered while the connection is down',
      (t) async {
    await pump(t, [_ask('a', 'make deploy')], offline: true);
    expect(find.text('Reconnecting. Your answer has not been sent.'),
        findsOneWidget);
    await t.tap(find.text('Approve'));
    expect(sent, isEmpty);
  });

  testWidgets('a request a newer one replaced has no buttons', (t) async {
    await pump(t, [_ask('a', 'make old')]);
    await pump(t, [_ask('a', 'make old'), _ask('b', 'make new')]);
    expect(find.text('Replaced by a newer request'), findsOneWidget);
    expect(find.text('make old'), findsOneWidget);
    expect(find.byType(DeskButton), findsNothing);
    await t.pump(const Duration(seconds: 5));
    expect(find.text('make new'), findsOneWidget);
    await t.tap(find.text('Approve'));
    expect(sent.single['request_id'], 'b');
  });

  testWidgets('the next of several opens with no button ready to press',
      (t) async {
    await pump(t, [_ask('a', 'make one', total: 2)]);
    expect(find.text('1 of 2'), findsOneWidget);
    Focus.of(t.element(find.text('Approve'))).requestFocus();
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await pump(t, [
      _ask('a', 'make one', total: 2),
      _answered,
      _ask('b', 'make two', total: 2)
    ]);
    await t.pump();
    expect(find.text('make two'), findsOneWidget);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    expect(sent.map((m) => m['request_id']), ['a']);
  });

  testWidgets('holding a key on a focused button does nothing more',
      (t) async {
    await pump(t, [_ask('a', 'make one')]);
    Focus.of(t.element(find.text('Deny'))).requestFocus();
    await t.pump();
    // The press began elsewhere, so only its repeats reach the button.
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    expect(sent, isEmpty);
    await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
  });

  testWidgets('Review puts the keyboard on the card, not on a button',
      (t) async {
    DeskSeam.instance.requestApprovalFocus('session:s');
    await pump(t, [_ask('a', 'make one')]);
    await t.pump();
    await t.pump();
    final at = FocusManager.instance.primaryFocus!.context!;
    expect(at.findAncestorWidgetOfExactType<ApprovalCard>(), isNotNull);
    expect(at.findAncestorWidgetOfExactType<DeskButton>(), isNull);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sent, isEmpty);
  });

  testWidgets('a very long command scrolls and keeps the buttons in view',
      (t) async {
    await pump(t, [
      _ask('a', [for (var i = 0; i < 26; i++) 'echo $i'].join('\n'))
    ]);
    expect(find.text('26 lines. Scroll to read the rest.'), findsOneWidget);
    expect(find.text('Approve').hitTestable(), findsOneWidget);
    expect(t.getSize(find.byType(ApprovalCard)).height, lessThan(320));
  });
}
