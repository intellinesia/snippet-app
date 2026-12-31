import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_list.dart';
import 'package:snippet/desk/desk_rows.dart';

import 'support/agent_shell_harness.dart';

Object? _daemon(String path) {
  final now = DateTime.now().toUtc();
  if (path == '/groups') {
    return [
      {
        'id': 'g1',
        'title': 'App Redesign',
        'members': [
          {'kind': 'human', 'id': 'local'},
          {'kind': 'agent', 'id': 'snippet'},
          {'kind': 'agent', 'id': 'reviewer'},
        ],
        'last_event_at':
            now.subtract(const Duration(hours: 50)).toIso8601String(),
        'last_message': {
          'from_kind': 'agent',
          'from_id': 'snippet',
          'body': 'Release notes are ready'
        },
      },
    ];
  }
  if (path == '/agents') {
    return [
      for (final (id, name, hours) in const [
        ('lead', 'Lead', 27),
        ('snippet', 'Snippet', 28),
      ])
        {
          ...agentJson(id, name, 'Implementer'),
          'last_message': {
            'text': 'On it',
            'from_kind': 'agent',
            'at': now.subtract(Duration(hours: hours)).toIso8601String(),
          },
        },
    ];
  }
  if (path == '/sessions') {
    return [
      for (final (id, title, hours) in const [
        ('s1', 'Fix upload retry', 1),
        ('s2', 'Tidy the settings page', 26),
      ])
        {
          'id': id,
          'title': title,
          'status': 'idle',
          'last_active': now
                  .subtract(Duration(hours: hours))
                  .millisecondsSinceEpoch ~/
              1000,
          'result_summary': 'All checks passed',
        },
    ];
  }
  return null;
}

Finder _row(String title) => find.ancestor(
    of: find.descendant(of: find.byType(DeskList), matching: find.text(title)),
    matching: find.byType(DeskListRow));

double _y(WidgetTester t, String title) => t.getTopLeft(_row(title)).dy;

void main() {
  testWidgets('any row pins from its menu and unpins back to its place',
      (tester) async {
    final daemon =
        await tester.runAsync(() => FakeDaemon.start(extra: _daemon));
    try {
      await mountShell(tester, daemon!);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      Future<void> press(String title, String label) async {
        // The pointer stays on the row, which must not hold it in place.
        await mouse.moveTo(tester.getCenter(_row(title)));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tapAt(tester.getCenter(_row(title)),
            buttons: kSecondaryButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text(label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      expect(find.text('Pinned'), findsNothing);
      for (final title in ['App Redesign', 'Snippet', 'Lead']) {
        expect(_row(title), findsNothing, reason: 'All is sessions only');
      }
      expect(_y(tester, 'Fix upload retry'),
          lessThan(_y(tester, 'Tidy the settings page')));
      await press('Tidy the settings page', 'Pin');
      expect(find.text('Pinned'), findsOneWidget);
      expect(_y(tester, 'Tidy the settings page'),
          lessThan(_y(tester, 'Fix upload retry')));

      Future<void> filter(String name) async {
        await tester.tap(find.byKey(ValueKey(switch (name) {
          'chats' => 'desk-section-agents',
          'all' => 'desk-section-sessions',
          _ => 'desk-filter-$name',
        })));
        await tester.pump(const Duration(milliseconds: 300));
      }

      await filter('chats');
      expect(find.text('Pinned'), findsNothing);
      expect(_y(tester, 'Lead'), lessThan(_y(tester, 'App Redesign')));
      await press('App Redesign', 'Pin');
      await press('Snippet', 'Pin');
      expect(find.text('Pinned'), findsOneWidget);
      expect(_y(tester, 'Snippet'), lessThan(_y(tester, 'App Redesign')),
          reason: 'the most recently active pin comes first');
      expect(_y(tester, 'App Redesign'), lessThan(_y(tester, 'Lead')));
      await press('App Redesign', 'Unpin');
      await press('Snippet', 'Unpin');
      expect(find.text('Pinned'), findsNothing);
      expect(_y(tester, 'Lead'), lessThan(_y(tester, 'App Redesign')));

      await filter('all');
      await press('Tidy the settings page', 'Unpin');
      expect(find.text('Pinned'), findsNothing);
      expect(_y(tester, 'Fix upload retry'),
          lessThan(_y(tester, 'Tidy the settings page')));
      expect(tester.takeException(), isNull);
      // Let in-flight loads land before teardown.
      await settle(tester);
    } finally {
      await closeShell(tester);
      await tester.runAsync(() => daemon!.server.close(force: true));
    }
  });
}
