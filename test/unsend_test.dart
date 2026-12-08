import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:snippet/api.dart';
import 'package:snippet/chat/unsend.dart';
import 'package:snippet/coordination/coordination_thread_state.dart';
import 'package:snippet/direct_notifications.dart';
import 'package:snippet/models.dart';
import 'package:snippet/notification_inbox.dart';
import 'package:snippet/notification_sync.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/swr.dart';

const _thread = 'direct:agent:growth|human:local';

CoordinationEvent _ev(
  String id,
  int seq,
  String actorKind,
  String body, {
  DateTime? at,
  String type = 'direct_message.sent',
  Map<String, dynamic> extra = const {},
}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': _thread,
      'sequence': seq,
      'event_type': type,
      'actor_kind': actorKind,
      'actor_id': actorKind == 'human' ? 'local' : 'growth',
      'idempotency_key': 'k-$id',
      'created_at': (at ?? DateTime.utc(2026, 11, 12, 10, 0, seq))
          .toIso8601String(),
      'payload': {'body': body, ...extra},
    });

const _stamp = {'at': '2026-11-12T10:05:00Z', 'by_kind': 'human', 'by_id': 'local'};

class _FakeClient extends DaemonClient {
  _FakeClient(this.thread) : super('https://daemon.invalid', 'test-token');

  final List<CoordinationEvent> thread;
  final List<String> unsent = [];
  UnsendFailure? failure;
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
  Future<UnsendResult> unsendMessage(String eventId, {String? threadId}) async {
    final f = failure;
    if (f != null) throw f;
    unsent.add(eventId);
    return const UnsendResult();
  }
}

Future<void> _open(WidgetTester t, _FakeClient client,
    {Size size = const Size(390, 844)}) async {
  t.view.physicalSize = size * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: AgentThreadScreen(
        client: client, agentId: 'growth', agentName: 'Growth'),
  ));
  await _frames(t, 12);
}

Future<void> _frames(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('payload parsing', () {
    test('a redacted payload with an unsent stamp is unsent', () {
      final redacted = _ev('e1', 1, 'agent', '', extra: {'unsent': _stamp});
      expect(isUnsentEvent(redacted), isTrue);
      expect(isUnsentEvent(_ev('e2', 2, 'agent', 'hi')), isFalse);
      expect(
          isUnsentEvent(_ev('e3', 3, 'agent', 'hi', extra: {'unsent': null})),
          isFalse);
    });

    test('message_unsent frame parses and matches its thread', () {
      final frame = MessageUnsentFrame.parse({
        'kind': 'message_unsent',
        'event_id': 'e1',
        'thread_id': 'group:g1',
        'event_type': 'group_message',
        'sequence': 4,
        'unsent': _stamp,
        'revoked_notifications': ['n1', '', 3],
      })!;
      expect(frame.eventId, 'e1');
      expect(frame.revokedNotifications, ['n1']);
      expect(frame.concerns('g1'), isTrue);
      expect(frame.concerns('group:g1'), isTrue);
      expect(frame.concerns('g2'), isFalse);
      expect(MessageUnsentFrame.parse({'kind': 'coordination_event'}), isNull);
      expect(MessageUnsentFrame.parse({'kind': 'message_unsent'}), isNull);
    });

    test('revoked ids come from live frames and replay pages', () {
      expect(
          revokedNotificationIds({
            'kind': 'notification_revoked',
            'notification_ids': ['a', 'b'],
            'source_key': 'e1',
          }),
          ['a', 'b']);
      expect(
          revokedNotificationIds({
            'kind': 'message_unsent',
            'revoked_notifications': ['c'],
          }),
          ['c']);
      expect(
          revokedNotificationIds({
            'events': [],
            'revoked': ['d'],
          }),
          ['d']);
      expect(revokedNotificationIds({'events': []}), isEmpty);
      expect(revokedNotificationIds('junk'), isEmpty);
    });

    test('Swr reloads a thread on its own message_unsent frame only', () {
      final frame = {'kind': 'message_unsent', 'thread_id': 'group:g1'};
      expect(Swr.coordinationForThread(frame, 'g1'), isTrue);
      expect(Swr.coordinationForThread(frame, 'g2'), isFalse);
      expect(Swr.coordination(frame), isTrue);
    });
  });

  group('30 minute eligibility', () {
    final now = DateTime.utc(2026, 12, 8, 12);
    test('any channel message inside the window, either author', () {
      final mine = _ev('e1', 1, 'human', 'hi',
          at: now.subtract(const Duration(minutes: 29, seconds: 59)));
      final agent = _ev('e2', 2, 'agent', 'hi',
          at: now.subtract(const Duration(minutes: 1)));
      final post = _ev('e3', 3, 'agent', 'hi',
          type: 'group_message', at: now.subtract(const Duration(minutes: 30)));
      expect(canUnsend(mine, now: now), isTrue);
      expect(canUnsend(agent, now: now), isTrue);
      expect(canUnsend(post, now: now), isTrue);
    });

    test('not after 30 minutes, nor cards, local sends or other types', () {
      final recent = now.subtract(const Duration(minutes: 1));
      expect(
          canUnsend(
              _ev('e1', 1, 'human', 'hi',
                  at: now.subtract(const Duration(minutes: 30, seconds: 1))),
              now: now),
          isFalse);
      expect(
          canUnsend(
              _ev('e2', 2, 'human', '', at: recent, extra: {'reaction': 'ok'}),
              now: now),
          isFalse);
      expect(
          canUnsend(
              _ev('e3', 3, 'agent', 'q', at: recent, extra: {'question': {}}),
              now: now),
          isFalse);
      expect(canUnsend(_ev('local-1', 0, 'human', 'hi', at: recent), now: now),
          isFalse);
      expect(
          canUnsend(_ev('e4', 4, 'human', 'hi', at: recent, type: 'task.message'),
              now: now),
          isFalse);
      expect(
          canUnsend(
              _ev('e5', 5, 'human', '', at: recent, extra: {'unsent': _stamp}),
              now: now),
          isFalse);
      expect(
          canUnsend(_ev('e6', 6, 'human', 'hi', at: recent, extra: {'auto': false}),
              now: now),
          isTrue);
    });
  });

  group('errors', () {
    test('each daemon code reads as one short line', () {
      expect(const UnsendFailure('expired').message,
          'Messages can only be unsent for 30 minutes');
      expect(const UnsendFailure('too_late').message,
          'Messages can only be unsent for 30 minutes');
      expect(const UnsendFailure('already_unsent').message, 'Already unsent');
      expect(const UnsendFailure('already_unsent').settled, isTrue);
      expect(const UnsendFailure('not_unsendable').message,
          'This message can\'t be unsent');
      expect(const UnsendFailure('not_allowed').message,
          'You can\'t unsend this message');
      expect(const UnsendFailure('', status: 403).message,
          'You can\'t unsend this message');
      expect(const UnsendFailure('network').message, 'Couldn\'t unsend message');
      expect(const UnsendFailure('expired').settled, isFalse);
    });

    test('unsendMessage posts to the route and maps errors by code', () async {
      final old = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = old);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final seen = <(String, Map<String, dynamic>)>[];
      server.listen((req) async {
        req.response.persistentConnection = false;
        final body = await utf8.decoder.bind(req).join();
        seen.add((req.uri.path, jsonDecode(body) as Map<String, dynamic>));
        final id = req.uri.pathSegments[2];
        final (status, json) = switch (id) {
          'ok' => (
              200,
              {
                'event': {
                  'event_id': 'ok',
                  'sequence': 3,
                  'payload': {'body': '', 'unsent': _stamp},
                },
                'revoked_notifications': ['n1'],
              }
            ),
          'late' => (409, {'error': 'older than 30 minutes', 'code': 'expired'}),
          'twice' => (409, {'error': 'already', 'code': 'already_unsent'}),
          'card' => (400, {'error': 'card', 'code': 'not_unsendable'}),
          _ => (403, {'error': 'only the user', 'code': 'not_allowed'}),
        };
        req.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(json));
        await req.response.close();
      });
      final client =
          DaemonClient('http://127.0.0.1:${server.port}', 'test-token');

      final ok = await client.unsendMessage('ok', threadId: 'group:g1');
      expect(seen.single.$1, '/coordination/messages/ok/unsend');
      expect(seen.single.$2, {'thread_id': 'group:g1'});
      expect(isUnsentEvent(ok.event!), isTrue);
      expect(ok.revokedNotifications, ['n1']);

      Future<UnsendFailure> fail(String id) async {
        try {
          await client.unsendMessage(id);
        } on UnsendFailure catch (f) {
          return f;
        }
        throw StateError('expected failure');
      }

      expect((await fail('late')).code, 'expired');
      expect((await fail('late')).status, 409);
      expect((await fail('twice')).settled, isTrue);
      expect((await fail('card')).code, 'not_unsendable');
      final denied = await fail('other');
      expect(denied.code, 'not_allowed');
      expect(denied.status, 403);
      expect(seen.last.$2, isEmpty);
    });
  });

  group('hidden rows', () {
    test('withoutUnsent drops redacted rows and ids unsent live', () {
      final events = [
        _ev('a', 1, 'agent', 'one'),
        _ev('b', 2, 'agent', '', extra: {'unsent': _stamp}),
        _ev('c', 3, 'human', 'three'),
      ];
      expect(withoutUnsent(events).map((e) => e.eventId), ['a', 'c']);
      expect(withoutUnsent(events, {'c'}).map((e) => e.eventId), ['a']);
      final clean = [events.first];
      expect(identical(withoutUnsent(clean), clean), isTrue);
    });

    testWidgets('thread state keeps the cursor but hides unsent rows, live too',
        (t) async {
      final client = _RoomClient([
        _ev('a', 1, 'agent', 'one'),
        _ev('b', 2, 'agent', '', extra: {'unsent': _stamp}),
        _ev('c', 3, 'human', 'three'),
      ]);
      final room = CoordinationThreadState(client: client, threadId: _thread);
      await room.refresh();
      expect(room.cursor, 3);
      expect(room.visibleEvents.map((e) => e.eventId), ['a', 'c']);

      room.attachLive();
      var notified = 0;
      room.addListener(() => notified++);
      client.deviceEvents.add({
        'kind': 'message_unsent',
        'event_id': 'a',
        'thread_id': 'direct:other|human:local',
      });
      await t.pump();
      expect(room.visibleEvents.length, 2);
      client.deviceEvents.add(
          {'kind': 'message_unsent', 'event_id': 'a', 'thread_id': _thread});
      await t.pump();
      expect(room.visibleEvents.map((e) => e.eventId), ['c']);
      expect(notified, 1);
      room.dispose();
    });
  });

  group('chat screen', () {
    testWidgets('reload hides an unsent row and its quote text', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final client = _FakeClient([
          // Even if a body survived, an unsent stamp hides it everywhere.
          _ev('m1', 1, 'agent', 'secret plan', extra: {'unsent': _stamp}),
          _ev('m2', 2, 'human', 'my answer', extra: {'reply_to': 'm1'}),
          _ev('m3', 3, 'agent', 'still here'),
        ]);
        await _open(t, client);
        expect(find.textContaining('secret plan'), findsNothing);
        expect(find.text('my answer'), findsOneWidget);
        expect(find.text('Original message deleted'), findsOneWidget);
        expect(find.text('still here'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('a live message_unsent frame removes the row and quote',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final client = _FakeClient([
          _ev('m1', 1, 'agent', 'draft numbers'),
          _ev('m2', 2, 'human', 'thanks', extra: {'reply_to': 'm1'}),
        ]);
        await _open(t, client);
        expect(find.textContaining('draft numbers'), findsWidgets);

        // The reload after the frame brings the redacted copy.
        client.thread[0] = _ev('m1', 1, 'agent', '', extra: {'unsent': _stamp});
        client.deviceEvents.add({
          'kind': 'message_unsent',
          'event_id': 'm1',
          'thread_id': _thread,
          'event_type': 'direct_message.sent',
          'sequence': 1,
          'unsent': _stamp,
          'revoked_notifications': [],
        });
        await _frames(t);
        expect(find.textContaining('draft numbers'), findsNothing);
        expect(find.text('thanks'), findsOneWidget);
        expect(find.text('Original message deleted'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('phone hold offers Unsend inside 30 minutes and removes the row',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final now = DateTime.now().toUtc();
        final client = _FakeClient([
          _ev('old', 1, 'human', 'yesterday note',
              at: now.subtract(const Duration(hours: 1))),
          _ev('new', 2, 'human', 'typo here',
              at: now.subtract(const Duration(minutes: 2))),
        ]);
        await _open(t, client);

        await t.longPress(find.text('yesterday note'));
        await _frames(t);
        expect(find.text('Reply'), findsOneWidget);
        expect(find.text('Unsend'), findsNothing);
        await t.tapAt(const Offset(5, 5));
        await _frames(t);

        await t.longPress(find.text('typo here'));
        await _frames(t);
        await t.tap(find.text('Unsend'));
        await _frames(t);
        expect(find.text('Unsend message?'), findsOneWidget);
        await t.tap(find.text('Unsend').last);
        await _frames(t);
        expect(client.unsent, ['new']);
        expect(find.text('typo here'), findsNothing);
        expect(find.text('yesterday note'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('desktop right-click Unsend surfaces a refusal and keeps the row',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final client = _FakeClient([
          _ev('m1', 1, 'agent', 'agent slip',
              at: DateTime.now().toUtc().subtract(const Duration(minutes: 5))),
        ])
          ..failure = const UnsendFailure('expired', status: 409);
        await _open(t, client, size: const Size(1280, 800));

        final gesture = await t.startGesture(t.getCenter(find.text('agent slip')),
            kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
        await gesture.up();
        await _frames(t);
        await t.tap(find.text('Unsend'));
        await _frames(t);
        await t.tap(find.text('Unsend').last);
        await _frames(t);
        expect(find.text('Messages can only be unsent for 30 minutes'),
            findsOneWidget);
        expect(find.text('agent slip'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 9));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('group thread', () {
    CoordinationEvent post(String id, int seq, String kind, String body,
            {DateTime? at, Map<String, dynamic> extra = const {}}) =>
        CoordinationEvent.fromJson({
          'event_id': id,
          'thread_id': 'group:g1',
          'sequence': seq,
          'event_type': 'group_message',
          'actor_kind': kind,
          'actor_id': kind == 'human' ? 'local' : 'growth',
          'idempotency_key': 'k-$id',
          'created_at': (at ?? DateTime.now().toUtc()).toIso8601String(),
          'payload': {'body': body, ...extra},
        });

    testWidgets('live frame hides a post and its quote; Unsend removes a post',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final client = _GroupClient([
          post('g1', 1, 'agent', 'wrong figures'),
          post('g2', 2, 'human', 'noted', extra: {'in_reply_to': 'g1'}),
          post('g3', 3, 'human', 'double post'),
        ]);
        t.view.physicalSize = const Size(390, 844) * 3;
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
            home: GroupThreadScreen(client: client, group: _groupSummary)));
        await _frames(t, 12);
        expect(find.textContaining('wrong figures'), findsWidgets);

        client.stored[0] =
            post('g1', 1, 'agent', '', extra: {'unsent': _stamp});
        client.deviceEvents.add({
          'kind': 'message_unsent',
          'event_id': 'g1',
          'thread_id': 'group:g1',
          'event_type': 'group_message',
          'sequence': 1,
          'unsent': _stamp,
          'revoked_notifications': [],
        });
        await _frames(t);
        expect(find.textContaining('wrong figures'), findsNothing);
        expect(find.text('noted'), findsOneWidget);
        expect(find.text('Original message deleted'), findsOneWidget);

        await t.longPress(find.text('double post'));
        await _frames(t);
        await t.tap(find.text('Unsend'));
        await _frames(t);
        await t.tap(find.text('Unsend').last);
        await _frames(t);
        expect(client.unsent, [('g3', 'group:g1')]);
        expect(find.text('double post'), findsNothing);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 9));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('notification revocation', () {
    late Database db;
    late NotificationInbox inbox;
    final cancelled = <int>[];
    final scanned = <Set<String>>[];
    const n1 = '00000000-0000-0000-0000-000000000001';
    const n2 = '00000000-0000-0000-0000-000000000002';
    Map<String, dynamic> note(int seq, String id) => {
          'event_id': seq,
          'notification_id': id,
          'created_at': 100,
          'expires_at': 4000000000,
          'kind': 'group_mention',
          'destination': {'type': 'conversation', 'id': 'group:g1'},
        };

    setUp(() async {
      sqfliteFfiInit();
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await db.execute(
          'CREATE TABLE cursors (instance TEXT PRIMARY KEY, cursor INTEGER NOT NULL, created_at INTEGER NOT NULL DEFAULT 0)');
      await db.execute(
          'CREATE TABLE inbox (id TEXT PRIMARY KEY, instance TEXT NOT NULL, event TEXT NOT NULL, created INTEGER NOT NULL, read INTEGER NOT NULL DEFAULT 0)');
      await NotificationInbox.createAlertIds(db);
      inbox = NotificationInbox(db);
      cancelled.clear();
      scanned.clear();
      debugRevokeCancel = (id) async => cancelled.add(id);
      debugRevokeActive = (ids) async => scanned.add(ids);
      foregroundNotifications.drain();
      await inbox.ingest('a', const NotificationCursor(0, 0), {
        'next_cursor': {'created_at': 100, 'event_id': 2},
        'events': [note(1, n1), note(2, n2)],
        'has_more': false,
      });
    });
    tearDown(() async {
      debugRevokeCancel = null;
      debugRevokeActive = null;
      await db.close();
    });

    test('replay revoked ids cancel posted alerts once', () async {
      final alert = await inbox.alertId(n1);
      final page = {
        'events': [],
        'next_cursor': {'created_at': 100, 'event_id': 2},
        'has_more': false,
        'revoked': [n1, '11111111-0000-0000-0000-000000000000'],
      };
      foregroundNotifications.add({'notification_id': n1, 'title': 'x'});
      foregroundNotifications.add({'notification_id': n2, 'title': 'y'});
      await revokeNotifications('a', revokedNotificationIds(page),
          inbox: inbox);
      expect(cancelled, [alert]);
      expect(scanned, [
        {n1}
      ]);
      expect((await inbox.entries()).map((e) => e['id']), [n2]);
      expect(foregroundNotifications.drain().map((p) => p['notification_id']),
          [n2]);

      // Each replay repeats the 24 hour list; handled ids cost nothing more.
      await revokeNotifications('a', revokedNotificationIds(page),
          inbox: inbox);
      expect(cancelled, [alert]);
      expect(scanned.length, 1);
    });

    test('a direct-thread unsend withdraws that chat\'s in-app card',
        () async {
      final shown = <bool Function(Map<String, dynamic>)>[];
      final sub = foregroundNotifications.revoked.listen(shown.add);
      addTearDown(sub.cancel);
      debugDirectCancel = (_) async {};
      addTearDown(() => debugDirectCancel = null);
      Map<String, dynamic> card(String url, String thread) => {
            'url': url,
            'kind': 'direct_message',
            'thread_id': thread,
            'body': 'agent text',
          };
      foregroundNotifications.add(card('a', _thread));
      foregroundNotifications.add(card('a', 'direct:agent:other|human:local'));
      foregroundNotifications.add(card('b', _thread));
      await forgetDirectNotification('a', _thread);
      expect(
          foregroundNotifications
              .drain()
              .map((p) => '${p['url']} ${p['thread_id']}'),
          ['a direct:agent:other|human:local', 'b $_thread']);
      expect(shown.single(card('a', _thread)), isTrue);
    });

    test('another machine\'s ids are left alone', () async {
      await revokeNotifications('b', [n1], inbox: inbox);
      expect(cancelled, isEmpty);
      expect((await inbox.entries()).length, 2);
    });

    test('live notification_revoked and message_unsent frames revoke',
        () async {
      const instance = Instance(name: 'm', url: 'a', token: 't');
      final revoked = <bool Function(Map<String, dynamic>)>[];
      final sub = foregroundNotifications.revoked.listen(revoked.add);
      addTearDown(sub.cancel);
      await receiveRevokedNotifications(
          instance,
          jsonEncode({
            'kind': 'notification_revoked',
            'notification_ids': [n2],
            'source_key': 'e1',
          }),
          inbox: inbox);
      await receiveRevokedNotifications(
          instance,
          {
            'kind': 'message_unsent',
            'event_id': 'e1',
            'revoked_notifications': [n1],
          },
          inbox: inbox);
      expect(revoked.length, 2);
      expect(revoked[0]({'notification_id': n2}), isTrue);
      expect(revoked[0]({'notification_id': n1}), isFalse);
      expect(revoked[1]({'notification_id': n1}), isTrue);
      expect(cancelled.length, 2);
      expect(await inbox.entries(), isEmpty);
    });
  });
}

class _RoomClient extends DaemonClient {
  _RoomClient(this.stored) : super('https://daemon.invalid', 't');
  final List<CoordinationEvent> stored;
  final _hub = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _hub;

  @override
  Future<List<CoordinationEvent>> coordinationEvents(String threadId,
          {int afterSequence = 0, int limit = 100}) async =>
      [for (final e in stored) if (e.sequence > afterSequence) e];
}

final _groupSummary = GroupSummary.fromJson({
  'id': 'group:g1',
  'title': 'Build',
  'members': [
    {'kind': 'human', 'id': 'local'},
    {'kind': 'agent', 'id': 'growth'},
  ],
  'lead': 'growth',
  'created_at': '2026-11-12T00:00:00Z',
});

class _GroupClient extends DaemonClient {
  _GroupClient(this.stored) : super('https://daemon.invalid', 't');
  final List<CoordinationEvent> stored;
  final List<(String, String?)> unsent = [];
  final _hub = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _hub;

  @override
  Future<List<CoordinationEvent>> groupEvents(String id,
          {int after = 0, int limit = 100}) async =>
      [for (final e in stored) if (e.sequence > after) e];

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'growth', 'display_name': 'Growth'}),
      ];

  @override
  Future<UnsendResult> unsendMessage(String eventId, {String? threadId}) async {
    unsent.add((eventId, threadId));
    return const UnsendResult();
  }
}
