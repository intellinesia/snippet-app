import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/screens/sessions_inbox.dart';

import 'support/agent_shell_harness.dart';

// Desktop has no Home page: the footer's needs-you count opens the one ask
// directly, or Sessions on "Needs you" when there are several, and an agent
// that asked you something directly carries an amber dot in the sidebar.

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
  testWidgets('a direct agent ask shows a dot and the count opens that agent',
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
    expect(find.byType(SessionsInboxView), findsNothing,
        reason: 'one ask opens straight to it');
    expect(find.text('Rust PR Reviewer'), findsWidgets);
    // Let the opened chat's in-flight loads land before teardown.
    await settle(tester);
    await closeShell(tester);
  });

  testWidgets('several waiting sessions open Sessions on Needs you',
      (tester) async {
    final daemon = (await tester.runAsync(() => FakeDaemon.start(
        extra: _daemon(sessions: [
      _waiting('s1', 'Approve the migration'),
      _waiting('s2', 'Pick a release name'),
      {'id': 's3', 'title': 'Quiet refactor', 'status': 'idle'},
    ]))))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);

    await tester.tap(find.byKey(const ValueKey('footer-needs-you')));
    await settle(tester);
    expect(find.byType(SessionsInboxView), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(SessionsInboxView),
            matching: find.text('Quiet refactor')),
        findsNothing,
        reason: 'the page opens on the Needs you filter');
    expect(
        find.descendant(
            of: find.byType(SessionsInboxView),
            matching: find.text('Approve the migration')),
        findsOneWidget);
    // Let the opened chat's in-flight loads land before teardown.
    await settle(tester);
    await closeShell(tester);
  });
}
