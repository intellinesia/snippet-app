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

// M1: a lone chat has no pane row; its "+" rides the window strip.
Finder _headerAdd() => find.descendant(
    of: find.byKey(const ValueKey('window-strip-chat-tools')),
    matching: find.byKey(const ValueKey('chat-header-add')));

void main() {
  testWidgets('Lead has no "+"; a lone non-lead agent keeps it on the window strip',
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _extra)))!;
    addTearDown(() => daemon.server.close(force: true));

    await mountShell(tester, daemon);
    await tester.tap(find.byKey(const ValueKey('agent-card-snippet')));
    await settle(tester);
    expect(find.byKey(const ValueKey('chat-header-bar')), findsNothing);
    expect(_headerAdd(), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('agents-lead-row')));
    await settle(tester);
    expect(find.byKey(const ValueKey('chat-header-bar')), findsNothing);
    expect(_headerAdd(), findsNothing);
    expect(find.byTooltip('Open a tab'), findsNothing);

    // Let the Lead chat's in-flight loads land before teardown.
    await settle(tester);
    await closeShell(tester);
  });
}
