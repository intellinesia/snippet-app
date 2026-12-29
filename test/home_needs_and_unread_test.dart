import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/direct_notifications.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/notification_sync.dart' show notificationAppForeground;
import 'package:snippet/pins.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/theme.dart';

CoordinationAgent _agent(String id,
        {bool lead = false,
        int needsYou = 0,
        List<Map>? items,
        Map? presence}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name': id,
      'handle': id,
      'status': 'active',
      if (lead) 'kind': 'lead',
      'needs_you': needsYou,
      if (items != null) 'needs_you_items': items,
      if (presence != null) 'presence': presence,
    });

SessionInfo _session(String id, String agent, String status,
        {Map<String, dynamic>? attention}) =>
    SessionInfo.fromJson({
      'id': id,
      'agent_id': agent,
      'title': 'Task for $agent',
      'status': status,
      'running': status == 'running',
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 300,
      if (attention != null) 'attention': attention,
    });

// The live Shop Shop shape: an open desk ask, presence waiting, an idle
// session and no session-level question.
final _shop = _agent('shop-shop', needsYou: 1, presence: {
  'state': 'waiting',
  'detail': 'user',
  'since': DateTime.now().toUtc().toIso8601String()
});
final _agents = [
  _agent('lead', lead: true),
  _shop,
  _agent('asker'),
  _agent('ana'),
  _agent('runner'),
];
final _sessions = [
  _session('s-shop', 'shop-shop', 'idle'),
  _session('s-ask', 'asker', 'waiting_for_input',
      attention: {'type': 'question', 'text': 'Ship it?'}),
  _session('s-ana', 'ana', 'idle'),
  _session('s-run', 'runner', 'running'),
];

Future<void> _pump(WidgetTester t,
    {Map<String, int> unread = const {},
    String? pinHost,
    List<CoordinationAgent>? agents}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(393, 2400);
  addTearDown(t.view.reset);
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
        body: QuietHomeScreen(
      sessions: _sessions,
      agents: agents ?? _agents,
      unread: unread,
      pinHost: pinHost,
      onOpenSession: (_) {},
      onOpenSessions: () {},
      onSettings: () {},
      onSearch: () {},
      onOpenAgent: (_) {},
    )),
  ));
  await t.pump(const Duration(milliseconds: 100));
}

Future<void> _filter(WidgetTester t, HomeFilter f) async {
  t
      .widget<MkFilterGroup<HomeFilter>>(find.byType(MkFilterGroup<HomeFilter>))
      .onSelect(f);
  await t.pump();
}

void _spec(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (t) async {
    try {
      await body(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

const _needsShop = ValueKey('home-needs-shop-shop');

class _Fake extends DaemonClient {
  _Fake() : super('http://box:1', 'tok');
  List<DirectThreadSummary> threads = [];
  final Map<String, CoordinationEvent> last = {};
  final Set<String> pushOff = {};
  bool reachUnavailable = false;
  int pages = 0;

  @override
  Future<List<DirectThreadSummary>> directThreads(
          {String actorKind = 'human', String actorId = 'local'}) async =>
      threads;

  @override
  Future<AgentReach> agentReach(String agentId) async {
    if (reachUnavailable) throw StateError('offline');
    return AgentReach(policy: const {}, channels: {
      'push':
          ReachChannel(enabled: !pushOff.contains(agentId), quietHours: false)
    });
  }

  @override
  Future<DirectThreadPage> agentThreadPage({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int? beforeSequence,
    bool latest = false,
    int limit = 100,
  }) async {
    pages++;
    final e = last[peerId];
    return DirectThreadPage(events: [if (e != null) e]);
  }
}

DirectThreadSummary _thread(String peer, int unread, int seq) =>
    DirectThreadSummary.fromJson({
      'thread_id': directThreadIdFor(peer),
      'title': peer == 'ana' ? 'Ana' : peer,
      'peer_kind': 'agent',
      'peer_id': peer,
      'unread': unread,
      'last_sequence': seq,
      'created_at': '',
    });

CoordinationEvent _event(String peer, String actorKind, String body) =>
    CoordinationEvent.fromJson({
      'thread_id': directThreadIdFor(peer),
      'event_type': 'direct_message.sent',
      'actor_kind': actorKind,
      'actor_id': actorKind == 'human' ? 'local' : peer,
      'payload': {'body': body},
    });


Finder _rowsKeyed(String prefix) => find.byWidgetPredicate((w) =>
    w is MkIndexRow &&
    (w.key as ValueKey?)?.value.toString().startsWith(prefix) == true);

List<String> _rowIds(WidgetTester t, String prefix) => [
      for (final e in _rowsKeyed(prefix).evaluate())
        (e.widget.key! as ValueKey<String>).value.substring(prefix.length)
    ];

void main() {
  group('Home Needs you: agent-level asks', () {
    _spec('Shop Shop shows on All and Needs you, once', (t) async {
      await _pump(t);
      expect(find.byKey(_needsShop), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(_needsShop),
              matching: find.textContaining('Needs you', findRichText: true)),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(_needsShop),
              matching: find.text('Asked you a question')),
          findsNothing);
      // Never also listed under Recent.
      expect(find.byKey(const ValueKey('home-recent-shop-shop')), findsNothing);
      // The session ask keeps its card and gets no second row.
      expect(find.byType(MkAskCard), findsOneWidget);
      expect(find.byKey(const ValueKey('home-needs-asker')), findsNothing);
      // Chip counts the card and the row.
      final chip = t
          .widget<MkFilterGroup<HomeFilter>>(
              find.byType(MkFilterGroup<HomeFilter>))
          .options
          .firstWhere((o) => o.value == HomeFilter.needs);
      expect(chip.count, 2);

      await _filter(t, HomeFilter.needs);
      expect(find.byKey(_needsShop), findsOneWidget);
      expect(find.byType(MkAskCard), findsOneWidget);
      expect(find.text('Nothing needs you'), findsNothing);

      await _filter(t, HomeFilter.working);
      expect(find.byKey(_needsShop), findsNothing);
      expect(find.byType(MkAskCard), findsNothing);
      expect(_rowsKeyed('home-working-'), findsOneWidget);

      await _filter(t, HomeFilter.pinned);
      expect(find.byKey(_needsShop), findsNothing);
      expect(find.text('Nothing pinned yet'), findsOneWidget);

      // An empty filter offers the way back to everything.
      await t.tap(find.byKey(const ValueKey('empty-show-all')));
      await t.pump();
      expect(
          t
              .widget<MkFilterGroup<HomeFilter>>(
                  find.byType(MkFilterGroup<HomeFilter>))
              .selected,
          HomeFilter.all);
      expect(find.byKey(_needsShop), findsOneWidget);
    });

    _spec('a pinned needs-you agent appears under Pinned', (t) async {
      SharedPreferences.setMockInitialValues({});
      await Pins.instance.load();
      await Pins.instance.toggle(Pins.agent, 'shop-shop', host: 'box');
      addTearDown(
          () => Pins.instance.toggle(Pins.agent, 'shop-shop', host: 'box'));
      await _pump(t, pinHost: 'box');
      await _filter(t, HomeFilter.pinned);
      expect(find.text('Pinned  1'), findsOneWidget);
      expect(find.text('shop-shop'), findsOneWidget);
    });
  });

  group('Unread badges', () {
    _spec('rows, tiles and needs rows show counts; Lead never does', (t) async {
      await _pump(t,
          unread: {'ana': 3, 'runner': 120, 'shop-shop': 1, 'lead': 5});
      Text badgeText(String id) => t.widget<Text>(find.descendant(
          of: find.byKey(ValueKey('home-unread-$id')),
          matching: find.byType(Text)));
      expect(badgeText('ana').data, '3');
      expect(badgeText('shop-shop').data, '1');
      expect(find.byKey(const ValueKey('home-unread-lead')), findsNothing);
      final tile = _rowsKeyed('home-working-');
      expect(find.descendant(of: tile, matching: find.text('99+')),
          findsOneWidget);
      // Lead asking for something is a Needs row, still without a badge.
      await _pump(t, agents: [
        _agent('lead', lead: true, needsYou: 1, items: [
          {'kind': 'loose_end', 'loose_end_id': 'le-1'}
        ]),
        ..._agents.skip(1),
      ], unread: {
        'lead': 5
      });
      expect(find.byKey(const ValueKey('home-needs-lead')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-unread-lead')), findsNothing);
      // No badge for zero.
      await _pump(t, unread: {'ana': 0});
      expect(find.byType(MkUnreadBadge), findsNothing);
    });
  });

  group('direct_notifications', () {
    test('thread ids and frame filter', () {
      expect(
          directThreadIdFor('shop-shop'), 'direct:agent:shop-shop|human:local');
      Map frame(String thread, [String type = 'direct_message.sent']) => {
            'kind': 'coordination_event',
            'event': {'event_type': type, 'thread_id': thread},
          };
      expect(isDirectMessageFrame(frame(directThreadIdFor('ana'))), isTrue);
      expect(isDirectMessageFrame(frame('direct:agent:a|agent:b')), isFalse);
      expect(isDirectMessageFrame(frame('group:x')), isFalse);
      expect(
          isDirectMessageFrame(frame(directThreadIdFor('ana'), 'task.created')),
          isFalse);
      expect(directNotificationId('u', 't'), isNegative);
    });

    test('notification ids are stable across launches', () {
      var h = 0x811c9dc5;
      for (final c in 'direct|u|t'.codeUnits) {
        h = ((h ^ c) * 0x01000193) & 0xffffffff;
      }
      expect(directNotificationId('u', 't'), -(h & 0x3fffffff) - 1);
    });

    group('sync', () {
      late _Fake c;
      late List<(int, String, String, String)> posted;
      late List<int> cancelled;
      const inst = Instance(name: 'box', url: 'http://box:1', token: 'tok');
      Future<Map<String, int>> seen() async {
        final p = await SharedPreferences.getInstance();
        return (jsonDecode(p.getString('direct_notified:${inst.url}')!) as Map)
            .map((k, v) => MapEntry('$k', v as int));
      }

      setUp(() {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        notificationAppForeground = false;
        visibleNotificationThread.value = null;
        c = _Fake();
        posted = [];
        cancelled = [];
        debugDirectNotify = (id, title, body, payload) async =>
            posted.add((id, title, body, payload));
        debugDirectCancel = (id) async => cancelled.add(id);
      });
      tearDown(() {
        debugDefaultTargetPlatformOverride = null;
        debugDirectNotify = null;
        debugDirectCancel = null;
      });

      test('first run seeds without a burst, then notifies once per message',
          () async {
        SharedPreferences.setMockInitialValues({'notif_enabled': true});
        c.threads = [_thread('ana', 2, 10), _thread('lead', 5, 40)];
        c.last['ana'] = _event('ana', 'agent', 'Old news');
        await syncDirectMessages(inst, client: c);
        expect(posted, isEmpty);
        // Lead is counted but never notifies here: its session does that.
        expect(directUnread.value, {'ana': 2, 'lead': 5});
        expect(await seen(), {directThreadIdFor('ana'): 10});

        c.threads = [_thread('ana', 3, 11)];
        c.last['ana'] = _event('ana', 'agent', 'Build is green');
        await syncDirectMessages(inst, client: c);
        expect(posted, hasLength(1));
        final (id, title, body, payload) = posted.single;
        expect(id, directNotificationId(inst.url, directThreadIdFor('ana')));
        expect(title, 'Ana');
        expect(body, 'Build is green');
        final dest = (jsonDecode(payload) as Map)['destination'] as Map;
        expect(dest, {'type': 'conversation', 'id': directThreadIdFor('ana')});

        // Same sequence again (WorkManager, reconnect): no repeat.
        await syncDirectMessages(inst, client: c, background: true);
        expect(posted, hasLength(1));

        // Read elsewhere: cleared and forgotten.
        c.threads = [_thread('ana', 0, 11)];
        await syncDirectMessages(inst, client: c);
        expect(cancelled, [id]);
        expect(await seen(), isEmpty);
      });

      test('skips own messages, the open chat, Reach off and the in-app gate',
          () async {
        SharedPreferences.setMockInitialValues({
          'notif_enabled': true,
          'direct_notified:${inst.url}': '{}',
        });
        c.threads = [_thread('ana', 1, 5)];
        c.last['ana'] = _event('ana', 'human', 'my own words');
        await syncDirectMessages(inst, client: c);
        expect(posted, isEmpty);

        notificationAppForeground = true;
        visibleNotificationThread.value = directThreadIdFor('ana');
        c.threads = [_thread('ana', 1, 6)];
        c.last['ana'] = _event('ana', 'agent', 'hi');
        final before = c.pages;
        await syncDirectMessages(inst, client: c);
        expect(posted, isEmpty);
        expect(c.pages, before);

        notificationAppForeground = false;
        visibleNotificationThread.value = null;
        c.pushOff.add('ana');
        c.threads = [_thread('ana', 1, 7)];
        await syncDirectMessages(inst, client: c);
        expect(posted, isEmpty);

        c.pushOff.clear();
        final p = await SharedPreferences.getInstance();
        await p.setBool('notif_enabled', false);
        c.threads = [_thread('ana', 1, 8)];
        await syncDirectMessages(inst, client: c);
        expect(posted, isEmpty);

        await p.setBool('notif_enabled', true);
        c.threads = [_thread('ana', 1, 9)];
        await syncDirectMessages(inst, client: c);
        expect(posted, hasLength(1));
        expect(posted.single.$2, 'Ana');
      });

      test('unavailable Reach defers notification without consuming it',
          () async {
        SharedPreferences.setMockInitialValues(
            {'notif_enabled': true, 'direct_notified:${inst.url}': '{}'});
        c.threads = [_thread('ana', 1, 6)];
        c.last['ana'] = _event('ana', 'agent', 'New message');
        c.reachUnavailable = true;
        await syncDirectMessages(inst, client: c, background: true);
        expect(posted, isEmpty);
        expect(c.pages, 0);
        expect(await seen(), isEmpty);
        c.reachUnavailable = false;
        await syncDirectMessages(inst, client: c, background: true);
        await syncDirectMessages(inst, client: c, background: true);
        expect(posted, hasLength(1));
      });

      test('background runs leave the on-screen counts alone', () async {
        SharedPreferences.setMockInitialValues({});
        directUnread.value = const {'ana': 1};
        c.threads = [_thread('ana', 4, 3)];
        await syncDirectMessages(inst, client: c, background: true);
        expect(directUnread.value, {'ana': 1});
      });

      test('reading a chat clears its count and notification', () async {
        directUnread.value = const {'ana': 2, 'runner': 1};
        await clearDirectUnread(inst.url, 'ana');
        expect(directUnread.value, {'ana': 0, 'runner': 1});
        expect(cancelled,
            [directNotificationId(inst.url, directThreadIdFor('ana'))]);
      });
    });
  });
}
