import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/agent_shell_harness.dart';

Object? _extra(String path) => switch (path) {
      '/agents' => [
          agentJson('lead', 'Lead', 'Orchestrator'),
          agentJson('snippet', 'Snippet', 'Implementer', profile: 'opus'),
        ],
      '/sessions' => [
          {'id': 'lead', 'title': 'Lead', 'status': 'idle'},
        ],
      _ => null,
    };

Finder _headerAdd() => find.descendant(
    of: find.byKey(const ValueKey('chat-header-bar')),
    matching: find.byKey(const ValueKey('chat-header-add')));

Finder _headerTitle(String title) => find.descendant(
    of: find.byKey(const ValueKey('chat-header-pill')),
    matching: find.text(title));

void main() {
  testWidgets('Lead header has no "+"; a non-lead agent keeps it',
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _extra)))!;
    addTearDown(() => daemon.server.close(force: true));

    await mountShell(tester, daemon);
    await tester.tap(find.byKey(const ValueKey('agent-card-snippet')));
    await settle(tester);
    expect(_headerTitle('Snippet'), findsOneWidget);
    expect(_headerAdd(), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('agents-lead-row')));
    await settle(tester);
    expect(_headerTitle('Lead'), findsOneWidget);
    expect(_headerAdd(), findsNothing);
    expect(find.byTooltip('Open a tab'), findsNothing);

    // Let the Lead chat's in-flight loads land before teardown.
    await settle(tester);
    await closeShell(tester);
  });
}
