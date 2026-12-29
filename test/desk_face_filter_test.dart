import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_tip.dart';
import 'package:snippet/desk/desk_rail.dart';
import 'package:snippet/desk/desk_seam.dart';

import 'support/agent_shell_harness.dart';

// A face in the rail narrows the list; the tabs filter within it, and only
// the face itself or Show all lets go. Lead has no list of its own.

Object? Function(String) _daemon() => (path) => switch (path) {
      '/agents' => [
          agentJson('lead', 'Lead', 'Coordinator'),
          agentJson('snippet', 'Snippet', 'Implementer', profile: 'opus'),
          agentJson('reviewer', 'Rust PR Reviewer', 'Code reviewer'),
        ],
      '/sessions' => [
          {
            'id': 's1',
            'title': 'Snippet work',
            'status': 'idle',
            'agent_id': 'snippet'
          },
          {
            'id': 's2',
            'title': 'Reviewer work',
            'status': 'idle',
            'agent_id': 'reviewer'
          },
        ],
      _ => null,
    };

Finder _row(String key) => find.byKey(ValueKey('desk-row-$key'));

Future<void> _face(WidgetTester tester, String name) async {
  // Faces carry their names in the hover tip.
  await tester.tap(find
      .descendant(
          of: find.byType(DeskRail),
          matching:
              find.byWidgetPredicate((w) => w is DeskTip && w.title == name))
      .first);
  await settle(tester);
}

Future<void> _tab(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(ValueKey('desk-filter-$name')));
  await settle(tester);
}

void main() {
  testWidgets('a picked face stays picked when the tabs change',
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _daemon())))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);
    expect(_row('session:s2'), findsOneWidget);

    await _face(tester, 'Snippet');
    expect(_row('session:s1'), findsOneWidget);
    expect(_row('session:s2'), findsNothing);

    // All used to let go of the face, so every tab after it listed everyone.
    await _tab(tester, 'sessions');
    await _tab(tester, 'all');
    await _tab(tester, 'sessions');
    expect(_row('session:s1'), findsOneWidget);
    expect(_row('session:s2'), findsNothing);

    // The face again lets go.
    await _face(tester, 'Snippet');
    expect(_row('session:s2'), findsOneWidget);
    await closeShell(tester);
  });

  testWidgets("Lead's face leaves no list beside its chat", (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _daemon())))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);

    await _face(tester, 'Lead');
    expect(DeskSeam.instance.scopeEmpty.value, isTrue);
    await _face(tester, 'Snippet');
    expect(DeskSeam.instance.scopeEmpty.value, isFalse);
    await closeShell(tester);
  });
}
