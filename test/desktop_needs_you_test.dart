import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_list_model.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/notification_text.dart' show ApprovalBrief;
import 'package:snippet/screens/agent_view_mode.dart' as shell;
import 'package:snippet/screens/session.dart' show SessionScreen;
import 'package:snippet/theme.dart';

import 'support/agent_shell_harness.dart';

// Everything that waits on the user is a card in the list, under the Needs you
// filter.

Object? Function(String) _daemon({
  required List<Map<String, dynamic>> sessions,
  int reviewerAsks = 0,
}) =>
    (path) => switch (path) {
          '/agents' => [
              agentJson('snippet', 'Snippet', 'Implementer', profile: 'opus'),
              {
                ...agentJson('reviewer', 'Rust PR Reviewer', 'Code reviewer'),
                if (reviewerAsks > 0) 'needs_you': reviewerAsks,
              },
            ],
          '/sessions' => sessions,
          _ => null,
        };

Map<String, dynamic> _waiting(String id, String title) =>
    {'id': id, 'title': title, 'status': 'waiting_for_input'};

Finder _card(String key) => find.byKey(ValueKey('desk-row-$key'));

Finder _in(String key, String text) =>
    find.descendant(of: _card(key), matching: find.text(text));

void main() {
  testWidgets('an agent that asked has a card that opens its chat',
      (tester) async {
    final daemon = (await tester.runAsync(() => FakeDaemon.start(
        extra: _daemon(sessions: const [], reviewerAsks: 1))))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);

    await tester.tap(find.byKey(const ValueKey('desk-filter-needsYou')));
    await settle(tester);
    expect(_in('agent:reviewer', 'Rust PR Reviewer'), findsOneWidget);
    expect(_card('agent:snippet'), findsNothing);

    await tester.tap(_in('agent:reviewer', 'Answer'));
    await settle(tester);
    expect(shell.openAgentTab.value, 'reviewer');
    // Let the opened chat's in-flight loads land before teardown.
    await settle(tester);
    await closeShell(tester);
  });

  testWidgets('waiting sessions are cards, and an approval opens its session',
      (tester) async {
    final daemon = (await tester.runAsync(() => FakeDaemon.start(
        extra: _daemon(sessions: [
      {
        ..._waiting('s1', 'Approve the migration'),
        'attention': {
          'type': 'approval',
          'tool': 'bash',
          'text': 'Run: flutter build linux',
          'command': 'flutter build linux',
        },
      },
      _waiting('s2', 'Pick a release name'),
      {'id': 's3', 'title': 'Quiet refactor', 'status': 'idle'},
    ]))))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);

    await tester.tap(find.byKey(const ValueKey('desk-filter-needsYou')));
    await settle(tester);
    expect(_in('session:s1', 'flutter build linux'), findsOneWidget);
    expect(_in('session:s1', 'Approve'), findsOneWidget);
    expect(_in('session:s1', 'Review'), findsNothing);
    expect(_card('session:s3'), findsNothing);
    expect(DeskSeam.instance.order.value, hasLength(2));

    await tester.tap(_in('session:s2', 'Open'));
    await settle(tester);
    // Its page is open, so the card has no button of its own.
    expect(_in('session:s2', 'Open'), findsNothing);
    expect(_in('session:s1', 'Approve'), findsOneWidget);
    expect(
        find.byWidgetPredicate((w) => w is SessionScreen && w.sessionId == 's2'),
        findsOneWidget);
    await settle(tester);
    await closeShell(tester);
  });

  testWidgets('a decision that does not arrive keeps the card and offers Retry',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final sent = <bool>[];
    var ok = false;
    const item = DeskItem(
        key: 'session:s1',
        title: 'Approve the migration',
        ask: DeskAsk('Needs your approval', DeskAct.decide,
            approval: ApprovalBrief('make migrate', whole: true)));
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: DeskNeedsCard(
          item: item,
          onOpen: () {},
          onOpenNew: () {},
          onDecide: (approve) async {
            sent.add(approve);
            return ok;
          },
        ),
      ),
    ));
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't send your approval"), findsOneWidget);

    ok = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    // Sent: the buttons stay off until the card goes.
    await tester.tap(find.text('Deny'));
    await tester.pumpAndSettle();
    expect(sent, [true, true]);
    debugDefaultTargetPlatformOverride = null;
  });
}
