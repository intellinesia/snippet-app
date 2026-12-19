import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/open_threads/open_thread.dart';

Map<String, dynamic> _thread({String state = 'open', int version = 3}) => {
      'id': 'lt-1',
      'owner': 'scout',
      'title': 'Ship the doc',
      'origin_message': 'm-1',
      'thread_id': 'group:g1',
      'state': state,
      'phase': 'scheduled',
      'next_check_at': '2026-12-16T09:00:00Z',
      'checks': 1,
      'chases': 0,
      'version': version,
      'cycle': 2,
      'snoozes': 0,
      'action_requested': false,
      'completion_note': 'desk only',
      'allowed': ['do', 'later', 'drop'],
    };

void main() {
  test('a chase card only represents the exact outstanding version and room', () {
    final thread = OpenThread.fromJson({
      'id': 'f',
      'state': 'asked',
      'cycle': 2,
      'version': 9,
      'asked_message': 'ask-2',
      'asked_thread': 'dm-desk',
      'thread_id': 'group:original',
    });
    const current = ChaseItem(id: 'f', cycle: 2, version: 9, title: 'Test');
    const old = ChaseItem(id: 'f', cycle: 1, version: 8, title: 'Test');
    expect(thread.isCurrentChase(current, 'ask-2', 'dm-desk'), isTrue);
    expect(thread.isCurrentChase(current, 'ask-2', 'group:original'), isFalse);
    expect(thread.isCurrentChase(old, 'ask-2', 'dm-desk'), isFalse);
  });

  test('open thread and page parse; the desk note is not kept', () {
    final page = OpenThreadPage.fromJson({
      'items': [_thread()],
      'next_cursor': 'a|b',
      'counts': {'open': 2, 'asked': 1},
    });
    final t = page.items.single;
    expect(t.version, 3);
    expect(t.cycle, 2);
    expect(t.allowed, ['do', 'later', 'drop']);
    expect(t.can('revive'), isFalse);
    expect(page.nextCursor, 'a|b');
    expect(page.counts.total, 3);
    expect(OpenThreadPage.fromJson({'items': []}).nextCursor, isNull);
  });

  test('agents carry loose end counts', () {
    final a = CoordinationAgent.fromJson({
      'id': 'scout',
      'display_name': 'Scout',
      'loose_ends': {'open': 2, 'asked': 1}
    });
    expect([a.looseOpen, a.looseAsked], [2, 1]);
    expect(CoordinationAgent.fromJson({'id': 'x'}).looseOpen, 0);
  });

  test('chaseItems needs open_threads v1', () {
    CoordinationEvent ev(Map<String, dynamic> p) => CoordinationEvent.fromJson(
        {'event_id': 'e1', 'thread_id': 't', 'payload': p});
    final items = chaseItems(ev({
      'attention_post': true,
      'open_threads': {
        'v': 1,
        'items': [
          {
            'id': 'lt-1',
            'cycle': 2,
            'version': 3,
            'origin_message': 'm-1',
            'title': 'Ship',
            'thread_id': 'group:g1'
          },
          {'title': 'no id'},
        ]
      }
    }))!;
    expect(items.single.id, 'lt-1');
    expect(items.single.version, 3);
    expect(
        chaseItems(ev({
          'open_threads': {'v': 2, 'items': []}
        })),
        isNull);
    expect(chaseItems(ev({'body': 'hi'})), isNull);
  });

  test('request keys are reused only for the same pending decision', () {
    final keys = RequestKeys();
    final a = keys.take('lt-1', 'later|3');
    expect(keys.take('lt-1', 'later|3'), a);
    expect(keys.take('lt-1', 'drop|3'), isNot(a));
    keys.settle('lt-1');
    expect(keys.holds('lt-1'), isFalse);
  });

  test('owner candidates are read from the ambiguity message', () {
    expect(
        OpenThreadError.ownersIn(
            'message_id is ambiguous; pass owner from ["a", "b"]'),
        ['a', 'b']);
    expect(OpenThreadError.ownersIn('has no eligible origin'), isEmpty);
  });

  group('client', () {
    late HttpServer server;
    late DaemonClient client;
    final bodies = <Map<String, dynamic>>[];
    final paths = <String>[];
    var status = 200;
    Object reply = {};

    setUp(() async {
      HttpOverrides.global = null;
      bodies.clear();
      paths.clear();
      status = 200;
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((req) async {
        paths.add('${req.method} ${req.uri.path}?${req.uri.query}');
        final raw = await utf8.decoder.bind(req).join();
        bodies.add(raw.isEmpty ? {} : jsonDecode(raw) as Map<String, dynamic>);
        req.response.statusCode = status;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(reply));
        await req.response.close();
      });
      client = DaemonClient('http://127.0.0.1:${server.port}', 'tok');
    });

    tearDown(() => server.close(force: true));

    test('list actions send version and cycle only; card taps name the post',
        () async {
      reply = _thread();
      await client.decideOpenThread('lt-1',
          action: 'later', version: 3, cycle: 2, requestKey: 'k1', until: '1d');
      await client.decideOpenThread('lt-1',
          action: 'do',
          version: 3,
          cycle: 2,
          requestKey: 'k2',
          askedMessage: 'e9',
          threadId: 'group:g1',
          postedVersion: 3);
      expect(paths.first, 'POST /loose-ends/lt-1?token=tok');
      expect(bodies[0], {
        'action': 'later',
        'version': 3,
        'cycle': 2,
        'request_key': 'k1',
        'source': 'list',
        'until': '1d',
      });
      expect(bodies[1]['source'], 'card');
      expect(bodies[1]['asked_message'], 'e9');
      expect(bodies[1]['thread_id'], 'group:g1');
      expect(bodies[1]['posted_version'], 3);
    });

    test('409 carries the refreshed item', () async {
      status = 409;
      reply = {'error': 'stale', 'item': _thread(state: 'dropped', version: 4)};
      try {
        await client.decideOpenThread('lt-1',
            action: 'do', version: 3, cycle: 2, requestKey: 'k');
        fail('expected a conflict');
      } on OpenThreadConflict catch (c) {
        expect(c.item!.state, 'dropped');
        expect(c.item!.version, 4);
      }
    });

    test('track and list build their requests; ambiguity lists owners',
        () async {
      reply = _thread();
      await client.trackOpenThread('m-1', owner: 'scout', requestKey: 'rk');
      expect(bodies.last,
          {'message_id': 'm-1', 'owner': 'scout', 'request_key': 'rk'});
      reply = {
        'items': [],
        'next_cursor': null,
        'counts': {'open': 0, 'asked': 0}
      };
      await client.openThreads(owner: 'scout', state: 'open', limit: 20);
      expect(paths.last,
          'GET /loose-ends?token=tok&owner=scout&state=open&limit=20');
      status = 400;
      reply = {'error': 'message_id is ambiguous; pass owner from ["a", "b"]'};
      try {
        await client.trackOpenThread('m-2');
        fail('expected an error');
      } on OpenThreadError catch (e) {
        expect(e.ambiguous, isTrue);
        expect(e.owners, ['a', 'b']);
      }
    });
  });
}
