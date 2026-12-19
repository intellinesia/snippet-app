import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/needs_you_popover.dart';

import 'support/agent_shell_harness.dart';

// Desktop has no Home page: the footer's needs-you count opens a popover with
// every ask, who it is from and its actions, and an agent that asked you
// something directly carries an amber dot in the sidebar.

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

void main() {
  testWidgets('a direct agent ask shows a dot and the popover opens that agent',
      (tester) async {
    final daemon = (await tester.runAsync(() => FakeDaemon.start(
        extra: _daemon(sessions: const [], reviewerAsks: 1))))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);

    expect(find.byKey(const ValueKey('agent-ask-dot')), findsOneWidget);
    expect(find.byTooltip('Home'), findsNothing,
        reason: 'desktop has no Home place any more');

    await tester.tap(find.byKey(const ValueKey('footer-needs-you')));
    await settle(tester);
    final list = find.byType(NeedsYouList);
    expect(list, findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('1 thing needs you')),
        findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('Rust PR Reviewer')),
        findsOneWidget);

    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('needs-you-agent-reviewer')),
        matching: find.byKey(const ValueKey('needs-you-open'))));
    await settle(tester);
    expect(find.byType(NeedsYouList), findsNothing,
        reason: 'opening an ask closes the popover');
    expect(find.text('Rust PR Reviewer'), findsWidgets);
    // Let the opened chat's in-flight loads land before teardown.
    await settle(tester);
    await closeShell(tester);
  });

  testWidgets('several waiting sessions list in the popover with their actions',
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

    await tester.tap(find.byKey(const ValueKey('footer-needs-you')));
    await settle(tester);
    final list = find.byType(NeedsYouList);
    expect(list, findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('2 things need you')),
        findsOneWidget);
    expect(
        find.descendant(of: list, matching: find.text('Approve the migration')),
        findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('Pick a release name')),
        findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('Quiet refactor')),
        findsNothing,
        reason: 'only what waits on you is listed');
    final approval = find.byKey(const ValueKey('needs-you-session-s1'));
    expect(
        find.descendant(
            of: approval, matching: find.byKey(const ValueKey('needs-you-approve'))),
        findsOneWidget);
    expect(
        find.descendant(
            of: approval, matching: find.byKey(const ValueKey('needs-you-deny'))),
        findsOneWidget);

    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('needs-you-session-s2')),
        matching: find.byKey(const ValueKey('needs-you-open'))));
    await settle(tester);
    expect(find.byType(NeedsYouList), findsNothing);
    expect(find.text('Pick a release name'), findsWidgets,
        reason: 'Open goes to that session');
    // Let the opened chat's in-flight loads land before teardown.
    await settle(tester);
    await closeShell(tester);
  });
}
