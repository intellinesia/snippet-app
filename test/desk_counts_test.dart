import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_rows.dart';

import 'support/agent_shell_harness.dart';

Object? _daemon(String path) {
  if (path != '/sessions') return null;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return [
    for (final (id, status, owner, settled) in const [
      ('busy', 'running', 'snippet', false),
      ('quiet', 'idle', 'snippet', false),
      ('shared', 'idle', 'reviewer', false),
      ('parked', 'idle', 'snippet', true),
      ('inbox-snippet', 'idle', 'snippet', false),
    ])
      {
        'id': id,
        'title': 'Session $id',
        'status': status,
        'last_active': now - 60,
        'agent_id': owner,
        if (id == 'shared') 'owner_agent_id': 'snippet',
        if (settled) 'settled': true,
      },
  ];
}

void main() {
  testWidgets('session counts match the rows the list shows', (tester) async {
    final daemon =
        await tester.runAsync(() => FakeDaemon.start(extra: _daemon));
    int rows() => find.byType(DeskListRow).evaluate().length;
    try {
      await mountShell(tester, daemon!);
      expect(rows(), 3, reason: 'the settled session waits for Settled too');
      await tester.tap(find.byKey(const ValueKey('desk-filter-sessions')));
      await settle(tester);
      await tester.tap(find.text('Settled too').last);
      await settle(tester);
      expect(rows(), 4, reason: 'the settled session is listed here');
      expect(find.text('Settled too'), findsOneWidget,
          reason: 'the heading says which sessions show');

      // Agents nests each agent's open sessions: the shared one under both.
      await tester.tap(find.byKey(const ValueKey('desk-section-agents')));
      await settle(tester, 10);
      expect(
          find.byWidgetPredicate((w) =>
              w.key is ValueKey &&
              '${(w.key as ValueKey).value}'.startsWith('desk-nested-')),
          findsNWidgets(4));
    } finally {
      await closeShell(tester);
      await tester.runAsync(() => daemon!.server.close(force: true));
    }
  });
}
