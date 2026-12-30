import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/agent_shell_harness.dart';

// The rail picks a section: Sessions, Agents or Needs you. Agents lists each
// agent as one plain row; Show sessions in its menu narrows Sessions to that
// agent until the chip lets go.

Object? Function(String) _daemon() => (path) => switch (path) {
      '/agents' => [
          agentJson('lead', 'Lead', 'Coordinator'),
          agentJson('snippet', 'Snippet', 'Implementer', profile: 'opus'),
          agentJson('reviewer', 'Rust PR Reviewer', 'Code reviewer'),
        ],
      '/sessions' => [
          for (final n in [1, 3, 4, 5])
            {
              'id': 's$n',
              'title': 'Snippet work $n',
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

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await settle(tester);
}

void main() {
  testWidgets('the rail picks a section; Agents are plain rows',
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _daemon())))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);
    expect(_row('session:s2'), findsOneWidget);
    expect(find.byKey(const ValueKey('desk-filter-all')), findsNothing);

    await _tap(tester, 'desk-section-agents');
    expect(_row('agent:snippet'), findsOneWidget);
    expect(_row('agent:reviewer'), findsOneWidget);
    expect(_row('session:s2'), findsNothing);
    expect(
        find.byWidgetPredicate((w) =>
            w.key is ValueKey &&
            '${(w.key as ValueKey).value}'.startsWith('desk-nested-')),
        findsNothing);
    expect(find.textContaining('more session'), findsNothing);

    await _tap(tester, 'desk-section-needs');
    expect(_row('agent:snippet'), findsNothing);
    expect(find.text('Nothing needs you'), findsOneWidget);

    await _tap(tester, 'desk-section-sessions');
    expect(_row('session:s1'), findsOneWidget);
    expect(_row('session:s2'), findsOneWidget);
    await closeShell(tester);
  });

  testWidgets("an agent's Show sessions narrows Sessions until its chip lets go",
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _daemon())))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);

    await _tap(tester, 'desk-section-agents');
    final row = tester.getCenter(_row('agent:snippet'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: row);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tapAt(row, buttons: kSecondaryButton);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Show sessions'));
    await settle(tester);
    expect(_row('session:s1'), findsOneWidget);
    expect(_row('session:s2'), findsNothing);
    expect(find.byKey(const ValueKey('desk-face-chip')), findsOneWidget);

    await _tap(tester, 'desk-face-chip');
    expect(_row('session:s2'), findsOneWidget);
    expect(find.byKey(const ValueKey('desk-face-chip')), findsNothing);
    await closeShell(tester);
  });

  testWidgets('an agent whose session waits on you says so on its own row',
      (tester) async {
    final daemon = (await tester.runAsync(() => FakeDaemon.start(
        extra: (path) => switch (path) {
              '/sessions' => [
                  {
                    'id': 's2',
                    'title': 'Reviewer work',
                    'status': 'waiting',
                    'agent_id': 'reviewer',
                    'attention': {'type': 'question', 'text': 'Which branch?'},
                  },
                ],
              _ => _daemon()(path),
            })))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);
    await _tap(tester, 'desk-section-agents');
    expect(
        find.descendant(
            of: _row('agent:reviewer'),
            matching: find.textContaining('Needs')),
        findsOneWidget);
    expect(
        find.descendant(
            of: _row('agent:snippet'), matching: find.textContaining('Needs')),
        findsNothing);
    await closeShell(tester);
  });
}
