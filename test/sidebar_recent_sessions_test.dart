import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/models.dart';
import 'package:snippet/pins.dart';
import 'package:snippet/recent_sessions.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/screens/session_list_row.dart';
import 'package:snippet/screens/session_status_mark.dart';
import 'package:snippet/screens/sessions_inbox.dart';

import 'support/agent_shell_harness.dart';

final _now = DateTime.utc(2026, 12, 3, 12);
int get _nowSecs => _now.millisecondsSinceEpoch ~/ 1000;

Map<String, dynamic> _json(String id,
        {int minsAgo = 5,
        String? title,
        bool settled = false,
        String status = 'idle',
        bool running = false,
        String folder = '/work/demo',
        int? lastActive}) =>
    {
      'id': id,
      'title': title ?? 'Session $id',
      'folder': folder,
      'status': status,
      'running': running,
      'settled': settled,
      'last_active': lastActive ?? _nowSecs - minsAgo * 60,
    };

SessionInfo _s(String id,
        {int minsAgo = 5,
        bool settled = false,
        String folder = '/work/demo',
        int? lastActive}) =>
    SessionInfo.fromJson(_json(id,
        minsAgo: minsAgo,
        settled: settled,
        folder: folder,
        lastActive: lastActive));

List<String> _ids(Iterable<SessionInfo> list) => [for (final s in list) s.id];

int _liveSecs(int minsAgo) =>
    DateTime.now().millisecondsSinceEpoch ~/ 1000 - minsAgo * 60;

Finder _strip() => find.byKey(const ValueKey('sidebar-recent-sessions'));

List<String> _rowTitles(WidgetTester tester) => [
      for (final r
          in tester.widgetList<SessionListRow>(find.byType(SessionListRow)))
        r.session.title,
    ];

void main() {
  group('recentSidebarSessions', () {
    test('excludes Lead, inbox and settled rows', () {
      final out = recentSidebarSessions([
        _s('lead'),
        _s('lead/session.json'),
        _s('inbox/snippet'),
        _s('filed', folder: 'Inbox'),
        _s('parked', settled: true),
        _s('work'),
      ], now: _now);
      expect(_ids(out), ['work']);
    });

    test('orders purely by last activity, newest first', () {
      final out = recentSidebarSessions(
          [_s('b', minsAgo: 30), _s('a', minsAgo: 2), _s('c', minsAgo: 90)],
          now: _now);
      expect(_ids(out), ['a', 'b', 'c']);
    });

    test('keeps only the last 12 hours', () {
      final out = recentSidebarSessions([
        _s('edge', lastActive: _nowSecs - 12 * 3600),
        _s('stale', lastActive: _nowSecs - 12 * 3600 - 1),
        _s('fresh', minsAgo: 1),
      ], now: _now);
      expect(_ids(out), ['fresh', 'edge']);
    });

    test('caps at 20, keeping the newest', () {
      final out = recentSidebarSessions(
          [for (var i = 0; i < 26; i++) _s('s$i', minsAgo: i + 1)],
          now: _now);
      expect(out, hasLength(20));
      expect(out.first.id, 's0');
      expect(out.last.id, 's19');
    });

    test('is empty when nothing qualifies', () {
      expect(
          recentSidebarSessions([_s('old', minsAgo: 13 * 60), _s('lead')],
              now: _now),
          isEmpty);
    });
  });

  group('desktop Agents sidebar strip', () {
    testWidgets('hides when no session qualifies', (tester) async {
      final daemon = (await tester.runAsync(() => FakeDaemon.start(
          extra: (p) => p == '/sessions'
              ? [
                  {
                    ..._json('lead', title: 'Lead'),
                    'last_active': _liveSecs(1)
                  },
                  {..._json('old'), 'last_active': _liveSecs(13 * 60)},
                  {
                    ..._json('parked', settled: true),
                    'last_active': _liveSecs(1)
                  },
                ]
              : null)))!;
      addTearDown(() => daemon.server.close(force: true));
      await mountShell(tester, daemon);
      expect(find.text('Agents'), findsWidgets);
      expect(_strip(), findsNothing);
      expect(find.text('View all'), findsNothing);
      expect(find.byType(SessionListRow), findsNothing);
      await settle(tester);
      await closeShell(tester);
    });

    testWidgets(
        'lists recent sessions by recency; pin and needs-you do not reorder',
        (tester) async {
      final daemon = (await tester.runAsync(() => FakeDaemon.start(
          extra: (p) => p == '/sessions'
              ? [
                  {
                    ..._json('pinned', title: 'Pinned draft'),
                    'last_active': _liveSecs(40)
                  },
                  {
                    ..._json('ask',
                        title: 'Needs an answer', status: 'waiting_for_input'),
                    'last_active': _liveSecs(20)
                  },
                  {
                    ..._json('busy', title: 'Working now', running: true),
                    'last_active': _liveSecs(1)
                  },
                  {
                    ..._json('old', title: 'Yesterday work'),
                    'last_active': _liveSecs(13 * 60)
                  },
                ]
              : null)))!;
      addTearDown(() => daemon.server.close(force: true));
      await tester.runAsync(
          () => Pins.instance.toggle(Pins.session, 'pinned', host: daemon.url));
      await mountShell(tester, daemon);

      expect(_strip(), findsOneWidget);
      expect(find.text('View all'), findsOneWidget);
      expect(_rowTitles(tester),
          ['Working now', 'Needs an answer', 'Pinned draft']);
      final pinned = tester.widget<SessionListRow>(find.ancestor(
          of: find.text('Pinned draft'),
          matching: find.byType(SessionListRow)));
      expect(pinned.pinned, isTrue);
      // Each row carries a quiet status mark, not its agent's face.
      expect(
          find.descendant(
              of: find.byType(SessionListRow),
              matching: find.byType(AgentMochi)),
          findsNothing);
      expect(
          find.descendant(
              of: find.byType(SessionListRow),
              matching: find.byType(SessionStatusMark)),
          findsNWidgets(3));
      // Agents stay above the strip.
      expect(tester.getTopLeft(find.text('Agents').first).dy,
          lessThan(tester.getTopLeft(_strip()).dy));

      // The header collapses the rows like the Agents header does.
      await tester
          .tap(find.descendant(of: _strip(), matching: find.text('Sessions')));
      await settle(tester);
      expect(find.text('Working now').hitTestable(), findsNothing);
      await tester
          .tap(find.descendant(of: _strip(), matching: find.text('Sessions')));
      await settle(tester);
      expect(find.text('Working now').hitTestable(), findsOneWidget);

      // Right-click opens the same session menu as the full list.
      await tester.tap(find.text('Working now'), buttons: kSecondaryButton);
      await settle(tester);
      expect(find.text('Unpin'), findsNothing);
      expect(find.text('Pin'), findsOneWidget);
      expect(find.text('Rename'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.text('Rename'), findsNothing);

      await tester.tap(find.text('Needs an answer'));
      await settle(tester);
      expect(
          find.byWidgetPredicate(
              (w) => w is SessionScreen && w.sessionId == 'ask'),
          findsOneWidget);

      await tester.runAsync(
          () => Pins.instance.toggle(Pins.session, 'pinned', host: daemon.url));
      await settle(tester);
      await closeShell(tester);
    });

    testWidgets('caps at 20 rows and View all opens the full Sessions page',
        (tester) async {
      final daemon = (await tester.runAsync(() => FakeDaemon.start(
          extra: (p) => p == '/sessions'
              ? [
                  for (var i = 0; i < 24; i++)
                    {
                      ..._json('s$i', title: 'Task $i'),
                      'last_active': _liveSecs(i * 10 + 1)
                    },
                ]
              : null)))!;
      addTearDown(() => daemon.server.close(force: true));
      await mountShell(tester, daemon, size: const Size(1440, 2400));

      expect(find.byType(SessionListRow), findsNWidgets(20));
      expect(_rowTitles(tester).first, 'Task 0');
      expect(_rowTitles(tester).last, 'Task 19');
      expect(find.text('Task 20'), findsNothing);

      await tester.tap(find.text('View all'));
      await settle(tester);
      expect(find.byType(SessionsInboxView), findsOneWidget);
      await settle(tester);
      await closeShell(tester);
    });
    for (final scale in [1.35, 2.0]) {
      testWidgets('rows fit without overflow at ${scale}x text',
          (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final daemon = (await tester.runAsync(() => FakeDaemon.start(
            extra: (p) => p == '/sessions'
                ? [
                    {
                      ..._json('busy',
                          title: 'A long session title that must ellipsize',
                          running: true),
                      'branch': 'feature/very-long-branch-name',
                      'last_active': _liveSecs(1)
                    },
                    {
                      ..._json('ask',
                          title: 'Needs an answer',
                          status: 'waiting_for_input'),
                      'last_active': _liveSecs(20)
                    },
                  ]
                : null)))!;
        addTearDown(() => daemon.server.close(force: true));
        await mountShell(tester, daemon);
        expect(find.byType(SessionListRow), findsNWidgets(2));
        expect(tester.takeException(), isNull);
        await settle(tester);
        await closeShell(tester);
      });
    }
  });
}
