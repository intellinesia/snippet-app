import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/reply_focus.dart';
import 'package:snippet/snippet_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/app_popover.dart';
import 'package:snippet/mobile_kit.dart' show MkGroupRow;
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/models.dart';
import 'package:snippet/presence.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/toast.dart';

CoordinationEvent _ev(
  String id,
  int seq,
  String actorKind,
  String body, {
  Map<String, dynamic> extra = const {},
}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': 'thread',
      'sequence': seq,
      'actor_kind': actorKind,
      'actor_id': actorKind == 'human' ? 'local' : 'growth',
      'idempotency_key': 'k-$id',
      'created_at': DateTime(2026, 11, 12, 10, 0, seq).toIso8601String(),
      'payload': {'body': body, ...extra},
    });

class _Client extends DaemonClient {
  _Client(this.page, {this.agents = const [], this.older = const {}})
      : super('https://daemon.invalid', 'test-token');

  DirectThreadPage page;
  List<CoordinationAgent> agents;
  final Map<int, DirectThreadPage> older;
  final beforeRequests = <int>[];
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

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
    if (beforeSequence == null) return page;
    beforeRequests.add(beforeSequence);
    return older[beforeSequence] ?? const DirectThreadPage(events: []);
  }

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => agents;

  @override
  Future<List<InboxEntry>> agentInbox(
    String agentId, {
    String? contains,
    String? kind,
    int? before,
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<void> markAgentThreadRead({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
  }) async {}
}

Future<_Client> _open(
  WidgetTester t,
  DirectThreadPage page, {
  List<CoordinationAgent> agents = const [],
  bool embedded = false,
  VoidCallback? onClose,
  String? focusEventId,
  Map<int, DirectThreadPage> older = const {},
  Size size = const Size(390, 844),
}) async {
  t.view.physicalSize = size * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final client = _Client(page, agents: agents, older: older);
  await t.pumpWidget(
    MaterialApp(
      home: AgentThreadScreen(
        client: client,
        agentId: 'growth',
        agentName: 'Growth',
        embedded: embedded,
        onClose: onClose,
        focusEventId: focusEventId,
      ),
    ),
  );
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  return client;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetToastsForTest();
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets('chat question indicator updates in place on ${platform.name}',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const sameThread = {
        'kind': 'desk_question',
        'event_id': 'ask',
        'thread_id': 'thread',
      };
      const otherThread = {
        'kind': 'desk_question',
        'event_id': 'other',
        'thread_id': 'different-thread',
      };
      CoordinationAgent agent(List<Map<String, String>> questions) =>
          CoordinationAgent.fromJson({
            'id': 'growth',
            'needs_you_items': questions,
          });
      final client = await _open(
        t,
        DirectThreadPage(events: [
          _ev('ask', 1, 'agent', 'Which option?', extra: {'kind': 'question'}),
          _ev('later', 2, 'agent', 'An unrelated update'),
        ]),
        size: platform == TargetPlatform.android
            ? const Size(390, 844)
            : const Size(1100, 800),
        agents: [agent([sameThread, otherThread])],
      );
      final indicator = find.byKey(const ValueKey('chat-open-questions'));
      expect(indicator, findsOneWidget);
      expect(find.text('1 open question'), findsOneWidget);
      expect(find.text('Needs you'), findsNothing);
      await t.tap(indicator);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Which option?'), findsOneWidget);

      client.agents = [
        agent([sameThread, {...sameThread, 'event_id': 'second'}, otherThread]),
      ];
      client.deviceEvents.add({'kind': 'agent_attention'});
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.pump();
      await t.tap(indicator);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final desktop = platform == TargetPlatform.macOS;
      final rows = find.byType(desktop ? AppPopoverRowBody : MkGroupRow);
      expect(rows, findsNWidgets(2));
      if (desktop) {
        final menu = t.getRect(find.byType(AppPopoverSurface));
        expect(menu.width, lessThanOrEqualTo(340));
        expect(menu.bottom, lessThanOrEqualTo(t.getRect(indicator).top));
        // Centred right above the label that opened it.
        expect(menu.center.dx, closeTo(t.getRect(indicator).center.dx, 1));
        // Each row leads with the question, up to two lines.
        expect(t.getSize(rows.first).height, lessThanOrEqualTo(60));
      }
      // Each row leads with the question's own words.
      expect(find.descendant(of: rows.first, matching: find.text('Which option?')),
          findsOneWidget);
      await t.tap(rows.first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(rows, findsNothing);

      client.agents = [agent([otherThread])];
      client.deviceEvents.add({'kind': 'agent_attention'});
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.pump();
      expect(indicator, findsNothing);
      expect(find.text('Which option?'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final found in [true, false]) {
    testWidgets(
      'a DM question link ${found ? 'opens the exact old message' : 'reports missing history'}',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        DirectThreadPage page(int first, int last) => DirectThreadPage(
          events: [
            for (var i = first; i <= last; i++)
              _ev(
                'event-$i',
                i,
                'agent',
                i == 20 ? 'Exact old question' : 'Unrelated message $i',
              ),
          ],
        );
        final client = await _open(
          t,
          page(251, 350),
          older: {251: page(101, 250), 101: page(1, 100)},
          focusEventId: found ? 'event-20' : 'missing-event',
        );
        for (var i = 0; i < 20; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }

        expect(client.beforeRequests, [251, 101]);
        expect(
          find.text('Exact old question').hitTestable(),
          found ? findsOneWidget : findsNothing,
        );
        expect(
          find.text("Can't find the original message in this chat"),
          found ? findsNothing : findsOneWidget,
        );
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  test('DirectThreadPage parses deliveries', () {
    final page = DirectThreadPage.fromJson({
      'events': [
        {
          'event_id': 'e1',
          'payload': {'body': 'hi'},
        },
      ],
      'deliveries': {
        'e1': {'delivered_at': '2026-11-12T10:00:01Z', 'read_at': null},
      },
    });
    expect(page.events.single.eventId, 'e1');
    expect(
      page.deliveries['e1']!.deliveredAt,
      DateTime.parse('2026-11-12T10:00:01Z'),
    );
    expect(page.deliveries['e1']!.readAt, isNull);
  });

  test('DirectThreadPage tolerates missing deliveries', () {
    final page = DirectThreadPage.fromJson({
      'events': [
        {
          'event_id': 'e1',
          'payload': {'body': 'hi'},
        },
      ],
    });
    expect(page.events, hasLength(1));
    expect(page.deliveries, isEmpty);
  });

  test('PresenceStore.chatWord only exposes waits on people', () {
    expect(PresenceStore.chatWord(const Presence(state: 'running')), '');
    expect(
      PresenceStore.chatWord(
        const Presence(state: 'tool', detail: 'Running view_task_board'),
      ),
      '',
    );
    expect(
      PresenceStore.chatWord(const Presence(state: 'waiting')),
      'waiting on you',
    );
    expect(
      PresenceStore.chatWord(const Presence(state: 'waiting', detail: 'user')),
      'waiting on you',
    );
    expect(
      PresenceStore.chatWord(
        const Presence(state: 'waiting', detail: 'lead'),
      ),
      'waiting on lead',
    );
    expect(PresenceStore.chatWord(const Presence(state: 'idle')), '');
    expect(PresenceStore.chatWord(const Presence(state: 'thinking')), '');
  });

  // Variant C drops read ticks; "Seen" under your last bubble replaces them.
  testWidgets('sent-only human bubble shows no tick and no Seen', (t) async {
    await _open(t, DirectThreadPage(events: [_ev('h1', 1, 'human', 'hi')]));
    expect(find.byIcon(SnippetIcons.check), findsNothing);
    expect(find.byIcon(SnippetIcons.checks), findsNothing);
    expect(find.text('Seen'), findsNothing);
    expect(find.text('Delivered'), findsNothing);
    expect(find.textContaining('Read '), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('read run shows one Seen under its last bubble', (t) async {
    await _open(
      t,
      DirectThreadPage(
        events: [
          _ev('h1', 1, 'human', 'first'),
          _ev('h2', 2, 'human', 'second'),
        ],
        deliveries: {
          'h1': MessageDelivery(
            deliveredAt: DateTime(2026, 11, 12, 10, 0, 2),
            readAt: DateTime(2026, 11, 12, 10, 0, 3),
          ),
          'h2': MessageDelivery(deliveredAt: DateTime(2026, 11, 12, 10, 0, 4)),
        },
      ),
    );
    // h2 closes the run but is only delivered, so nothing shows yet.
    expect(find.byIcon(SnippetIcons.checks), findsNothing);
    expect(find.text('Seen'), findsNothing);
    expect(find.text('Delivered'), findsNothing);
    expect(find.textContaining('Read '), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Seen shows once, under your newest message only', (t) async {
    final read = MessageDelivery(
      deliveredAt: DateTime(2026, 11, 12, 10, 0, 2),
      readAt: DateTime(2026, 11, 12, 10, 0, 3),
    );
    await _open(
      t,
      DirectThreadPage(
        events: [
          _ev('h1', 1, 'human', 'first'),
          _ev('a1', 2, 'agent', 'reply'),
          _ev('h2', 3, 'human', 'second'),
          _ev('h3', 4, 'human', 'third'),
        ],
        deliveries: {'h1': read, 'h2': read, 'h3': read},
      ),
    );
    expect(find.byType(SeenFaces), findsOneWidget);
    final face = t.getRect(find.byType(SeenFaces));
    final third = t.getRect(find.text('third'));
    final first = t.getRect(find.text('first'));
    // Under "third", the newest, and not under the earlier run's "first".
    expect(face.top, greaterThan(third.top));
    expect(face.top, greaterThan(first.bottom + 20));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('read human bubble shows Seen, no ticks', (t) async {
    await _open(
      t,
      DirectThreadPage(
        events: [_ev('h1', 1, 'human', 'hi')],
        deliveries: {
          'h1': MessageDelivery(
            deliveredAt: DateTime(2026, 11, 12, 10, 0, 2),
            readAt: DateTime(2026, 11, 12, 10, 0, 3),
          ),
        },
      ),
    );
    expect(find.byIcon(SnippetIcons.checks), findsNothing);
    // The agent's small face under the bubble's corner says it was read.
    expect(find.byType(SeenFaces), findsOneWidget);
    expect(find.text('Seen'), findsNothing);
    expect(find.text('Read 10:00 am'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('message info shows direct delivered and seen detail', (t) async {
    await _open(
      t,
      DirectThreadPage(
        events: [_ev('h1', 1, 'human', 'hi')],
        deliveries: {
          'h1': MessageDelivery(
            deliveredAt: DateTime(2026, 11, 12, 10, 0, 2),
            readAt: DateTime(2026, 11, 12, 10, 0, 3),
          ),
        },
      ),
    );
    await t.longPress(find.text('hi'));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.tap(find.text('Message info'));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Message info'), findsOneWidget);
    expect(
        find.byKey(const ValueKey('message-info-row-Growth')), findsOneWidget);
    expect(find.text('Seen'), findsWidgets);
    expect(find.textContaining('Delivered '), findsOneWidget);
    expect(find.textContaining('Seen '), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('agent bubbles group runs with stamps', (t) async {
    await _open(
      t,
      DirectThreadPage(events: [
        _ev('a1', 1, 'agent', 'hello'),
        _ev('a2', 2, 'agent', 'second'),
      ]),
    );
    expect(find.text('10:00'), findsNothing);
    expect(find.byType(ChatSystemLine), findsOneWidget);
    // The list is reversed, so build order runs newest first.
    ChatBubble of(String text) => t.widget<ChatBubble>(
        find.ancestor(of: find.text(text), matching: find.byType(ChatBubble)));
    expect(of('hello').mine, isFalse);
    expect(of('hello').tail, isFalse);
    expect(of('second').tail, isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a new day is marked by name only, and a long gap is not marked',
      (t) async {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 22, 15);
    final todayMorning = DateTime(now.year, now.month, now.day, 9, 0);
    final todayLater = DateTime(now.year, now.month, now.day, 9, 20);
    CoordinationEvent at(String id, int seq, String kind, DateTime ts) =>
        CoordinationEvent.fromJson({
          'event_id': id,
          'thread_id': 'thread',
          'sequence': seq,
          'actor_kind': kind,
          'actor_id': kind == 'human' ? 'local' : 'growth',
          'idempotency_key': 'k-$id',
          'created_at': ts.toUtc().toIso8601String(),
          'payload': {'body': 'msg $id'},
        });

    await _open(
      t,
      DirectThreadPage(events: [
        at('1', 1, 'agent', yesterday),
        at('2', 2, 'agent', todayMorning),
        at('3', 3, 'agent', todayLater),
      ]),
    );
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d\d:\d\d')), findsNothing);
    final rows = t.widgetList<ChatBubble>(find.byType(ChatBubble)).toList();
    expect(rows, hasLength(3));
    // One agent's messages stay one run within a day, however long between
    // them; the day starts a new one.
    expect([for (final r in rows) r.tail], [true, false, true]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('auto ack renders as a system line', (t) async {
    await _open(
      t,
      DirectThreadPage(
        events: [
          _ev(
            'a1',
            1,
            'agent',
            'Growth has your message and is working on it.',
            extra: {'auto': 'ack'},
          ),
        ],
      ),
    );
    expect(
      find.text('Growth has your message and is working on it.'),
      findsOneWidget,
    );
    expect(find.byType(ChatBubble), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
