import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/screens/agent_view_mode.dart' as open;
import 'package:snippet/screens/shell_window_bar.dart';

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

void main() {
  testWidgets('a plain click reuses the tab; a middle click brings the strip',
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _extra)))!;
    addTearDown(() => daemon.server.close(force: true));
    final strip = find.byKey(const ValueKey('shell-tab-strip'));
    Finder face(String id) => find.byKey(ValueKey('desk-face-agent:$id'));

    await mountShell(tester, daemon);
    await tester.tap(face('snippet'));
    await settle(tester);
    expect(open.openAgentTab.value, 'snippet');
    expect(strip, findsNothing);

    await tester.tap(face('lead'));
    await settle(tester);
    expect(open.openAgentTab.value, 'lead');
    expect(strip, findsNothing);

    await tester.tap(face('snippet'), buttons: kMiddleMouseButton);
    await settle(tester);
    expect(strip, findsOneWidget);
    expect(tester.widget<MainTabsStrip>(find.byType(MainTabsStrip)).tabs,
        hasLength(2));

    // Let the Lead chat's in-flight loads land before teardown.
    await settle(tester);
    await closeShell(tester);
  });
}
