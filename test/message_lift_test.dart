import 'package:flutter/foundation.dart';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/chat/message_focus_overlay.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/swr.dart';

CoordinationEvent _ev(
  String id,
  int seq,
  String actorKind,
  String body, {
  String actorId = '',
  Map<String, dynamic> extra = const {},
}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'sequence': seq,
      'actor_kind': actorKind,
      'actor_id': actorId.isEmpty
          ? (actorKind == 'human' ? 'local' : 'growth')
          : actorId,
      'idempotency_key': 'k-$id',
      'created_at': DateTime.utc(2026, 11, 12, 10, 0, seq).toIso8601String(),
      'payload': {'body': body, ...extra},
    });

class _FakeClient extends DaemonClient {
  _FakeClient(this.thread) : super('https://daemon.invalid', 'test-token');

  final List<CoordinationEvent> thread;
  final List<Map<String, String?>> sent = [];
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({'profiles': []});

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      const [];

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
      DirectThreadPage(events: List<CoordinationEvent>.of(thread));

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => const [];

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
    sent.add({
      'to': toAgentId,
      'body': body,
      'reply_to': replyTo,
      'reaction': reaction,
    });
    final ev = _ev(
      'sent-${sent.length}',
      thread.length + 1,
      fromKind,
      body,
      actorId: fromId,
      extra: {
        if (replyTo != null) 'reply_to': replyTo,
        if (reaction != null) ...{'kind': 'reaction', 'reaction': reaction},
      },
    );
    thread.add(ev);
    return ev;
  }
}

const _long = 'Understood: a real sandbox demo, where the tool attacks a target '
    'we create ourselves, with no external targets. Setting that up now.';

Future<void> _open(WidgetTester t, _FakeClient client,
    {EdgeInsets insets = EdgeInsets.zero}) async {
  t.view.physicalSize = const Size(390, 844) * 3;
  t.view.devicePixelRatio = 3;
  t.view.viewInsets = FakeViewPadding(bottom: insets.bottom * 3);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: AgentThreadScreen(
        client: client, agentId: 'growth', agentName: 'Growth'),
  ));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _frames(WidgetTester t, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Finder _inOverlay(String text) => find.descendant(
    of: find.byType(MessageFocusOverlay), matching: find.text(text));
Finder _inList(String text) => find.descendant(
    of: find.byType(AgentThreadScreen), matching: find.text(text));

/// True when nothing between [f] and the screen paints it.
bool _hidden(WidgetTester t, Finder f) {
  for (final o in t.widgetList<Opacity>(
      find.ancestor(of: f, matching: find.byType(Opacity)))) {
    if (o.opacity == 0) return true;
  }
  for (final v in t.widgetList<Visibility>(
      find.ancestor(of: f, matching: find.byType(Visibility)))) {
    if (!v.visible) return true;
  }
  return false;
}

List<CoordinationEvent> _thread({bool quote = true, bool react = false}) => [
      _ev('m1', 1, 'agent', 'Want a polished explainer or a live demo?'),
      _ev('m2', 2, 'human', 'A live demo in a sandbox we build ourselves.',
          extra: {if (quote) 'reply_to': 'm1'}),
      _ev('m3', 3, 'agent', _long, extra: {if (quote) 'reply_to': 'm1'}),
      if (react)
        _ev('r1', 4, 'human', '', extra: {
          'kind': 'reaction',
          'reply_to': 'm3',
          'reaction': 'thumbs_up',
        }),
    ];

Future<void> _check(WidgetTester t, String text, {bool movesAfter = false})
    async {
  final before = t.getRect(_inList(text));
  await t.longPress(_inList(text));
  await _frames(t);
  expect(find.byType(MessageFocusOverlay), findsOneWidget);
  final copy = t.getRect(_inOverlay(text));
  expect((copy.top - before.top).abs(), lessThan(0.5),
      reason: 'lifted copy at ${copy.top}, message at ${before.top}');
  expect((copy.left - before.left).abs(), lessThan(0.5));
  expect(_hidden(t, _inList(text)), isTrue,
      reason: 'the message under the lifted copy should not show');
  if (movesAfter) {
    t.view.viewInsets = FakeViewPadding.zero;
    await _frames(t);
    final now = t.getRect(_inList(text));
    expect(now.top, isNot(closeTo(before.top, 0.5)),
        reason: 'the list should move once the keyboard is gone');
    expect((t.getRect(_inOverlay(text)).top - now.top).abs(), lessThan(0.5),
        reason: 'the lifted copy should stay on the message as the list moves');
  }
  await t.tapAt(const Offset(195, 120));
  // Closing: the message shows again only once the copy is gone.
  await t.pump(const Duration(milliseconds: 30));
  expect(_hidden(t, _inList(text)), isTrue);
  await _frames(t);
  expect(find.byType(MessageFocusOverlay), findsNothing);
  expect(_hidden(t, _inList(text)), isFalse);
  expect(t.takeException(), isNull);
}

final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('an agent reply with a quote lifts in place', (t) async {
    await _open(t, _FakeClient(_thread()));
    await _check(t, _long);
  }, variant: _phone);

  testWidgets('your reply with a quote lifts in place', (t) async {
    await _open(t, _FakeClient(_thread()));
    await _check(t, 'A live demo in a sandbox we build ourselves.');
  }, variant: _phone);

  testWidgets('a message with a reaction lifts in place', (t) async {
    await _open(t, _FakeClient(_thread(quote: false, react: true)));
    await _check(t, _long);
  }, variant: _phone);

  testWidgets('a reaction hanging past the bubble is not cut off', (t) async {
    await _open(t, _FakeClient(_thread(quote: false, react: true)));
    final tuck = find.descendant(
        of: find.byType(AgentThreadScreen),
        matching: find.byType(ReactionTuck));
    Rect badge(Finder where) => t.getRect(find
        .descendant(of: where, matching: find.byType(Positioned))
        .first);
    final before = badge(tuck);
    await t.longPress(_inList(_long));
    await _frames(t);
    final lifted = find.descendant(
        of: find.byType(MessageFocusOverlay),
        matching: find.byType(ReactionTuck));
    final after = badge(lifted);
    expect(after, before, reason: 'the badge sits where it was');
    for (final clip in t.widgetList<ClipRect>(find.ancestor(
        of: lifted, matching: find.byType(ClipRect)))) {
      final box = t.getRect(find.byWidget(clip));
      expect(box.left <= after.left && box.right >= after.right, isTrue,
          reason: 'a clip at $box cuts the badge at $after');
    }
    await t.tapAt(const Offset(195, 120));
    await _frames(t);
  }, variant: _phone);

  testWidgets('closing slides back with no jump', (t) async {
    await _open(t, _FakeClient(_thread()));
    final at = t.getRect(_inList(_long));
    await t.longPress(_inList(_long));
    await _frames(t);
    final held = t.getRect(_inOverlay(_long));
    await t.tapAt(const Offset(195, 120));
    var last = held.top;
    // Each frame of closing moves the copy a little toward the message.
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 16));
      if (find.byType(MessageFocusOverlay).evaluate().isEmpty) break;
      final top = t.getRect(_inOverlay(_long)).top;
      expect((top - last).abs(), lessThan(40), reason: 'a jump at frame $i');
      last = top;
    }
    await _frames(t);
    expect(t.getRect(_inList(_long)), at);
    expect((last - at.top).abs(), lessThan(2),
        reason: 'the copy ends on the message');
  }, variant: _phone);

  testWidgets('a plain message near the top lifts in place', (t) async {
    await _open(t, _FakeClient(_thread(quote: false)));
    await _check(t, 'Want a polished explainer or a live demo?');
  }, variant: _phone);

  testWidgets('the lifted copy follows the message when the list moves',
      (t) async {
    await _open(t, _FakeClient(_thread()),
        insets: const EdgeInsets.only(bottom: 300));
    await _check(t, 'A live demo in a sandbox we build ourselves.',
        movesAfter: true);
  }, variant: _phone);
}
