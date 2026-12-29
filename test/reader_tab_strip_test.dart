import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/desk/desk_press.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/screens/shell_window_bar.dart';

import 'support/agent_shell_harness.dart';

Object? _extra(String path) => switch (path) {
      '/agents' => [
          agentJson('lead', 'Lead', 'Orchestrator'),
          agentJson('snippet', 'Snippet', 'Implementer', profile: 'opus'),
        ],
      '/sessions' => [
          for (final id in ['a', 'b', 'c', 'd'])
            {'id': 'p/$id', 'title': 'Session $id', 'status': 'idle'},
        ],
      _ => null,
    };

void main() {
  testWidgets('a click opens a new tab in front; Ctrl reuses the open one',
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _extra)))!;
    addTearDown(() => daemon.server.close(force: true));
    final strip = find.byType(MainTabsStrip);
    Finder row(String id) => find.byKey(ValueKey('desk-row-session:p/$id'));
    // The open sessions in tab order, with the one in front in brackets.
    String tabs() {
      final s = tester.widget<MainTabsStrip>(strip);
      return [
        for (final t in s.tabs)
          t == s.activeTab ? '[${t.sessionId}]' : '${t.sessionId}'
      ].join(' ');
    }

    Future<void> click(String id, {int buttons = 1}) async {
      await tester.tap(row(id), buttons: buttons);
      await settle(tester);
    }

    Future<void> holding(LogicalKeyboardKey key, Future<void> Function() act) async {
      await tester.sendKeyDownEvent(key);
      await act();
      await tester.sendKeyUpEvent(key);
      await settle(tester);
    }

    Future<void> enter(String id) async {
      Focus.of(tester.element(find
              .descendant(
                  of: find.descendant(
                      of: row(id), matching: find.byType(DeskPress)),
                  matching: find.byType(GestureDetector))
              .first))
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
    }

    const ctrl = LogicalKeyboardKey.controlLeft;
    await mountShell(tester, daemon);
    expect(strip, findsNothing);

    await holding(ctrl, () => click('a'));
    expect(strip, findsNothing, reason: 'the start page gave way');

    await click('b');
    expect(tabs(), 'p/a [p/b]');
    await click('a');
    expect(tabs(), '[p/a] p/b', reason: 'open, so it comes forward');
    await holding(ctrl, () => click('b'));
    expect(tabs(), 'p/a [p/b]', reason: 'never a second tab');
    await holding(ctrl, () => click('c'));
    expect(tabs(), 'p/a [p/c]');
    await click('b', buttons: kMiddleMouseButton);
    expect(tabs(), 'p/a p/c [p/b]');

    // A shortcut held down is not a click that asks for this tab.
    await holding(
        ctrl, () => holding(LogicalKeyboardKey.keyJ, () => click('d')));
    expect(tabs(), 'p/a p/c p/b [p/d]');

    final s = tester.widget<MainTabsStrip>(strip);
    for (final t in s.tabs.skip(1).toList()) {
      tester.widget<MainTabsStrip>(strip).onCloseTab(t);
      await settle(tester);
    }
    expect(strip, findsNothing, reason: 'one tab needs no strip');

    await enter('b');
    expect(tabs(), 'p/a [p/b]');
    await holding(ctrl, () => enter('c'));
    expect(tabs(), 'p/a [p/c]');

    // A link in a session's chat follows the same rule.
    void link(String id) => tester
        .widget<SessionScreen>(find.byType(SessionScreen).first)
        .onOpenSession!(id, 'see here', null);
    link('p/b');
    await settle(tester);
    expect(tabs(), 'p/a p/c [p/b]');
    expect(tester.widget<MainTabsStrip>(strip).activeTab!.title, 'Session b');
    await holding(ctrl, () async => link('p/d'));
    expect(tabs(), 'p/a p/c [p/d]');

    await settle(tester);
    await closeShell(tester);
  });

  testWidgets('rail pages and chats open in new tabs too; Ctrl reuses the '
      'open one', (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _extra)))!;
    addTearDown(() => daemon.server.close(force: true));
    List<String> tabs() {
      final s = tester.widget<MainTabsStrip>(find.byType(MainTabsStrip));
      return [
        for (final t in s.tabs) t == s.activeTab ? '[${t.title}]' : t.title
      ];
    }

    Future<void> click(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await settle(tester);
    }

    await mountShell(tester, daemon);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await click('desk-row-session:p/a');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await click('desk-row-session:p/b');
    expect(tabs(), ['Session a', '[Session b]']);
    await click('desk-tool-tasks');
    expect(tabs(), ['Session a', 'Session b', '[Tasks]']);
    await click('desk-tool-artifacts');
    expect(tabs(), ['Session a', 'Session b', 'Tasks', '[Artifacts]']);
    await click('desk-tool-wakes');
    expect(tabs(), hasLength(5));
    await click('desk-tool-tasks');
    expect(tabs(), hasLength(5), reason: 'open, so it comes forward');
    await openFromAgents(tester, 'agent:snippet');
    await settle(tester);
    expect(tabs(), hasLength(6));
    expect(tabs(), contains('[Snippet]'));
    await click('desk-section-sessions');

    await click('desk-row-session:p/b');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await click('desk-tool-prs');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(tabs(), hasLength(6), reason: 'it took the open tab');
    expect(tabs(), isNot(contains('Session b')));
    await settle(tester, 12);
    await closeShell(tester);
  });

  testWidgets('one chat and a rail page are two views, so the strip shows',
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _extra)))!;
    addTearDown(() => daemon.server.close(force: true));
    Future<void> click(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await settle(tester);
    }

    await mountShell(tester, daemon);
    // Ctrl reuses the start page's tab, leaving the chat as the only view.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await click('desk-row-session:p/a');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(find.byType(MainTabsStrip), findsNothing);
    await click('desk-tool-tasks');
    final strip = find.byType(MainTabsStrip);
    expect(strip, findsOneWidget);
    expect([for (final t in tester.widget<MainTabsStrip>(strip).tabs) t.title],
        ['Session a', 'Tasks']);
    await settle(tester, 12);
    await closeShell(tester);
  });
}
