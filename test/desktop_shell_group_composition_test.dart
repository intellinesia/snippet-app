import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_rows.dart';

import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/screens/shell_window_bar.dart';

import 'support/agent_shell_harness.dart';

Object? _groupsExtra(String path) {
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
        'lead': 'snippet',
        'created_at': '2026-11-20T00:00:00Z',
        'last_event_at': '2026-11-25T18:48:00Z',
      },
    ];
  }
  if (path == '/groups/g1/events') {
    return [
      {
        'event_id': 'ge1',
        'thread_id': 'group:g1',
        'partition_key': 'g1',
        'sequence': 1,
        'event_type': 'group_message',
        'actor_kind': 'agent',
        'actor_id': 'snippet',
        'payload_version': 1,
        'payload': {'body': 'Alpha release note'},
        'idempotency_key': 'ge1',
        'created_at': '2026-11-25T18:48:00Z',
      },
    ];
  }
  return null;
}

Future<void> _openGroup(WidgetTester tester) async {
  await openFromAgents(tester, 'group:g1');
  await settle(tester, 8);
}

Future<void> _collapseSidebar(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.keyB);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.keyB);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await settle(tester);
}

void main() {
  testWidgets("opening a group clears its face's unread count", (tester) async {
    var read = false;
    final daemon = await tester.runAsync(() => FakeDaemon.start(extra: (path) {
          final body = _groupsExtra(path);
          if (path == '/groups/g1/events') read = true;
          return path != '/groups'
              ? body
              : [
                  {...(body as List).first as Map, 'unread': read ? 0 : 2}
                ];
        }));
    try {
      await mountShell(tester, daemon!);
      await tester.tap(find.byKey(const ValueKey('desk-section-agents')));
      await settle(tester);
      int unread() => tester
          .widget<DeskListRow>(find.descendant(
              of: find.byKey(const ValueKey('desk-row-group:g1')),
              matching: find.byType(DeskListRow)))
          .item
          .newCount;
      expect(unread(), 2);
      await _openGroup(tester);
      expect(unread(), 0);
    } finally {
      await closeShell(tester);
      await tester.runAsync(() => daemon!.server.close(force: true));
    }
  });

  testWidgets('reopening a group from different tabs focuses the same tab',
      (tester) async {
    final daemon =
        await tester.runAsync(() => FakeDaemon.start(extra: _groupsExtra));
    MainTabsStrip strip() => tester.widget(find.byType(MainTabsStrip));
    try {
      await mountShell(tester, daemon!);
      await _openGroup(tester);
      final opened = strip().tabs.length;

      await openFromAgents(tester, 'agent:snippet');
      await settle(tester);
      final group =
          strip().tabs.firstWhere((t) => t.readout?.request?.id == 'group:g1');
      final other = strip().activeTab!;
      expect(other, isNot(same(group)));
      final count = strip().tabs.length;
      expect(count, opened + 1);

      strip().onActivateTab(other);
      await settle(tester);
      expect(strip().activeTab, same(other));
      await _openGroup(tester);
      expect(strip().tabs, hasLength(count));
      expect(strip().activeTab, same(group));
    } finally {
      await closeShell(tester);
      await tester.runAsync(() => daemon!.server.close(force: true));
    }
  });

  for (final size in const [Size(1440, 900), Size(1024, 700)]) {
    testWidgets(
        'group conversation opens cleanly at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      final daemon = await tester
          .runAsync(() => FakeDaemon.start(extra: _groupsExtra));
      try {
        await mountShell(tester, daemon!, size: size);
        await _openGroup(tester);

        expect(find.byType(GroupThreadScreen), findsOneWidget);
        // XO-03: the members panel is closed until the header opens it.
        expect(find.byType(GroupInfoPanel), findsNothing);
        DeskSeam.instance.toggleSidePanel!();
        await settle(tester);
        expect(find.byType(GroupInfoPanel), findsOneWidget);

        // Opened from the list, the group keeps the list beside it.
        final reader = find.byKey(const ValueKey('shell-panes'));
        final widthBeforeCollapse = tester.getRect(reader).width;
        await _collapseSidebar(tester);
        expect(find.byType(GroupThreadScreen), findsOneWidget);
        expect(tester.getRect(reader).width,
            greaterThan(widthBeforeCollapse + 100),
            reason: 'the Ctrl+B collapse must actually remove the sidebar width');
        expect(tester.takeException(), isNull);
        // Let the group's in-flight loads land before teardown.
        await settle(tester);
      } finally {
        await closeShell(tester);
        await tester.runAsync(() => daemon!.server.close(force: true));
      }
    });
  }
}
