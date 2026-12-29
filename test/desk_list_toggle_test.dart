import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_list.dart';

import 'support/agent_shell_harness.dart';

Object? _extra(String path) {
  if (path == '/agents') {
    return [
      agentJson('snippet', 'Snippet', 'Implementer'),
      agentJson('idle', 'Idle', 'Writer'),
    ];
  }
  if (path == '/sessions') {
    return [
      {
        'id': 's1',
        'title': 'Fix upload retry',
        'status': 'idle',
        'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'agent_id': 'snippet',
        'owner': {'agent_id': 'snippet'},
      },
    ];
  }
  return null;
}

Finder get _list => find.byType(DeskList);
Finder get _toggle => find.byKey(const ValueKey('reader-list-toggle'));

Future<void> _face(WidgetTester t, String id) async {
  await openFromAgents(t, 'agent:$id');
  await settle(t, 8);
}

Future<void> _tapToggle(WidgetTester t) async {
  await t.tap(_toggle.first);
  await settle(t);
}

void main() {
  testWidgets('the header hides and shows the list; a chat keeps it open',
      (t) async {
    final daemon = await t.runAsync(() => FakeDaemon.start(extra: _extra));
    try {
      await mountShell(t, daemon!);
      expect(_list, findsOneWidget);

      // Picked from the list, a chat with no sessions leaves the list open.
      await _face(t, 'idle');
      expect(_list, findsOneWidget);
      expect(_toggle, findsOneWidget);

      await _tapToggle(t);
      expect(_list, findsNothing);
      await _tapToggle(t);
      expect(_list, findsOneWidget);

      // Closed by hand, it stays closed while chats change.
      await _tapToggle(t);
      expect(_list, findsNothing);
      await _tapToggle(t);
      await _face(t, 'snippet');
      expect(_list, findsOneWidget);
    } finally {
      await closeShell(t);
      await t.runAsync(() => daemon!.server.close(force: true));
    }
  });
}
