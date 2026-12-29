import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/composer/composer_card.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/toast.dart';

CoordinationEvent _ev(String id, int seq, String kind, String body,
        {String key = ''}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': 'thread',
      'sequence': seq,
      'actor_kind': kind,
      'actor_id': kind == 'human' ? 'local' : 'growth',
      'idempotency_key': key.isEmpty ? 'k-$id' : key,
      'created_at': DateTime.utc(2026, 11, 12, 10, 0, seq).toIso8601String(),
      'payload': {'body': body},
    });

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test-token');

  DirectThreadPage page = DirectThreadPage(
      events: [_ev('a1', 1, 'agent', 'earlier message')], deliveries: const {});
  final _hub = DeviceEventHub.local();
  Future<void> Function()? beforeSend;
  final sentKeys = <String?>[];

  @override
  DeviceEventHub get deviceEvents => _hub;

  @override
  Future<DirectThreadPage> agentThreadPage({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int? beforeSequence,
    bool latest = false,
    int limit = 100,
  }) async =>
      page;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => const [];

  @override
  Future<List<InboxEntry>> agentInbox(String agentId,
          {String? contains,
          String? kind,
          int? before,
          int limit = 50}) async =>
      const [];

  @override
  Future<void> markAgentThreadRead(
      {required String peerId,
      String actorKind = 'human',
      String actorId = 'local'}) async {}

  // The server answers with its own event id and a different idempotency key.
  @override
  Future<CoordinationEvent> sendAgentMessage({
    required String toAgentId,
    required String body,
    String fromKind = 'human',
    String fromId = 'local',
    String? idempotencyKey,
    String? originSession,
    String? replyTo,
    String? reaction,
    bool remove = false,
    List<MessageAttachment> attachments = const [],
  }) async {
    sentKeys.add(idempotencyKey);
    await beforeSend?.call();
    final next = page.events.last.sequence + 1;
    final ev = _ev('srv-$next', next, 'human', body, key: 'server-chose-this');
    page = DirectThreadPage(events: [...page.events, ev], deliveries: const {});
    return ev;
  }
}

Future<void> _open(WidgetTester t, _Client client) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  t.view.physicalSize = const Size(390, 844) * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: AgentThreadScreen(
        client: client,
        agentId: 'growth',
        agentName: 'Growth',
      ),
    ),
  );
  await _pump(t);
}

Future<void> _pump(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

// The local bubble and the server's copy must be one widget, or the send looks
// like the thread reloaded.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetToastsForTest();
  });

  testWidgets('a sent message keeps its row when the server confirms it',
      (t) async {
    final client = _Client();
    await _open(t, client);
    await t.enterText(find.byType(TextField), 'hello there');
    await t.pump();
    await t.tap(find.byType(ComposerSendButton));
    await t.pump(const Duration(milliseconds: 50));
    final bubble = find.text('hello there', findRichText: true);
    expect(bubble, findsOneWidget);
    final before = t.element(bubble);
    for (var i = 0; i < 15; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(bubble, findsOneWidget);
    final same = identical(before, t.element(bubble));
    debugDefaultTargetPlatformOverride = null;
    expect(same, isTrue,
        reason: 'the bubble was rebuilt from scratch when confirmed');
  });

  testWidgets('same-text history cannot consume a pending direct send', (
    t,
  ) async {
    final reply = Completer<void>();
    final client = _Client()
      ..page = DirectThreadPage(events: [_ev('old', 1, 'human', 'Yes')])
      ..beforeSend = () => reply.future;
    await _open(t, client);
    await t.enterText(find.byType(TextField), 'Yes');
    await t.pump();
    await t.tap(find.byType(ComposerSendButton));
    await _pump(t);

    client.deviceEvents.add({'kind': 'session_decision'});
    await _pump(t);
    expect(find.text('Yes', findRichText: true), findsNWidgets(2));

    // The response bridges an older daemon's rewritten key to the locally
    // rendered row; exactly one confirmation replaces the second bubble.
    reply.complete();
    await _pump(t);
    expect(find.text('Yes', findRichText: true), findsNWidgets(2));
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('retrying a timed-out direct message keeps its request key', (
    t,
  ) async {
    var first = true;
    final client = _Client()
      ..beforeSend = () async {
        if (first) {
          first = false;
          throw TimeoutException('response lost');
        }
      };
    await _open(t, client);
    await t.enterText(find.byType(TextField), 'Please ship');
    await t.pump();
    await t.tap(find.byType(ComposerSendButton));
    await _pump(t);

    // The message stays on screen, marked not sent, and the box is free.
    final draft = t.widget<TextField>(find.byType(TextField));
    expect(draft.controller!.text, isEmpty);
    expect(find.byKey(const ValueKey('not-sent-line')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('not-sent-retry')));
    await _pump(t);
    expect(find.byKey(const ValueKey('not-sent-line')), findsNothing);

    expect(client.sentKeys, hasLength(2));
    expect(client.sentKeys.first, isNotEmpty);
    expect(client.sentKeys.last, client.sentKeys.first);
    expect(find.text('Please ship', findRichText: true), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}

