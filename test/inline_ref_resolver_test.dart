import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/inline_refs.dart';
import 'package:snippet/models.dart';

const _task = '1a2b3c4d-0000-4000-8000-00000000abcd';
const _session = '8b9248d5-aaaa';

Map<String, Object?> _ok(String ref, String kind, String title,
        {bool archived = false, Map<String, Object?>? target}) =>
    {
      'ref': ref,
      'kind': kind,
      'canonical': ref.replaceFirst('task:task:', 'task:'),
      'status': 'ok',
      'title': title,
      'archived': archived,
      'target': target ?? {'id': ref},
      'error': null,
    };

Map<String, Object?> _bad(
        String ref, String? kind, String status, String code) =>
    {
      'ref': ref,
      'kind': kind,
      'canonical': null,
      'status': status,
      'title': null,
      'archived': false,
      'target': null,
      'error': {'code': code, 'message': 'x'},
    };

void main() {
  late HttpServer server;
  final posts = <List<String>>[];
  final gets = <String>[];
  var resolveHits = 0;
  var resolveStatus = 200;
  final answers = <String, Map<String, Object?>>{};

  Map<String, Object?> answer(String ref) =>
      answers[ref] ??
      _bad(ref, ref.split(':').first, 'unavailable', 'not_found');

  setUp(() async {
    HttpOverrides.global = null;
    posts.clear();
    gets.clear();
    resolveHits = 0;
    answers.clear();
    resolveStatus = 200;
    knownSessions.clear();
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      final res = req.response..headers.contentType = ContentType.json;
      if (req.uri.path == '/references/resolve') {
        resolveHits++;
        if (resolveStatus != 200) {
          res.statusCode = resolveStatus;
          res.write(jsonEncode({'error': 'nope'}));
        } else if (req.method == 'POST') {
          final refs =
              ((jsonDecode(body) as Map)['refs'] as List).cast<String>();
          posts.add(refs);
          res.write(jsonEncode({
            'results': [for (final r in refs) answer(r)]
          }));
        } else {
          final ref = req.uri.queryParameters['ref']!;
          gets.add(ref);
          res.write(jsonEncode(answer(ref)));
        }
      } else if (req.uri.path == '/agents') {
        gets.add('/agents');
        res.write(jsonEncode([
          {'id': 'acra', 'display_name': 'Acra (legacy)'}
        ]));
      } else {
        res.statusCode = 404;
        res.write('{}');
      }
      await res.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    knownSessions.clear();
  });

  DaemonClient client() =>
      DaemonClient('http://127.0.0.1:${server.port}', 'test');

  InlineRef ref(String href) => parseInlineRef(href)!;

  group('DaemonClient references API', () {
    test('batch keeps input order and maps every field', () async {
      answers['task:$_task'] = _ok('task:$_task', 'task', 'Ship it',
          target: {'task_id': _task, 'status': 'todo'});
      answers['thread:group:g1'] =
          _ok('thread:group:g1', 'thread', 'Old group', archived: true);
      final rs = await client().resolveReferences(
          ['thread:group:g1', 'agent:ghost', 'task:$_task', 'bogus']);
      expect(rs.map((r) => (r.ref, r.status)).toList(), [
        ('thread:group:g1', 'ok'),
        ('agent:ghost', 'unavailable'),
        ('task:$_task', 'ok'),
        ('bogus', 'unavailable'),
      ]);
      expect((rs[0].title, rs[0].archived, rs[0].kind),
          ('Old group', true, 'thread'));
      expect(rs[2].target?['status'], 'todo');
      expect(rs[1].errorCode, 'not_found');
      expect(rs[1].title, isNull);
    });

    test('single GET resolves one ref', () async {
      answers['agent:acra'] = _ok('agent:acra', 'agent', 'Acra');
      final r = await client().resolveReference('agent:acra');
      expect((r.ok, r.title), (true, 'Acra'));
      expect(gets, ['agent:acra']);
    });

    test('older daemons surface as unsupported', () async {
      resolveStatus = 404;
      expect(client().resolveReferences(['agent:acra']),
          throwsA(isA<ReferenceResolverUnsupported>()));
      expect(client().resolveReference('agent:acra'),
          throwsA(isA<ReferenceResolverUnsupported>()));
    });
  });

  group('DaemonRefResolver', () {
    test('chips in one frame share one deduplicated batch', () async {
      answers['task:$_task'] = _ok('task:$_task', 'task', 'Ship it');
      answers['agent:acra'] = _ok('agent:acra', 'agent', 'Acra');
      answers['canvas:b/f1@3'] = _ok('canvas:b/f1@3', 'canvas', 'Hero v3',
          target: {'canvas_id': 'b', 'frame_id': 'f1', 'rev': 3});
      final r = DaemonRefResolver.forClient(client());
      final infos = await Future.wait([
        r.resolve(ref('agent:acra')),
        r.resolve(ref('task:$_task')),
        r.resolve(ref('agent:acra')),
        r.resolve(ref('canvas:b/f1@3')),
      ]);
      expect(posts, [
        ['agent:acra', 'task:$_task', 'canvas:b/f1@3']
      ]);
      expect(infos.map((i) => i?.title).toList(),
          ['Acra', 'Ship it', 'Acra', 'Hero v3']);
      expect(infos[3]!.canonical, 'canvas:b/f1@3');
      expect(infos[3]!.target?['rev'], 3);
    });

    test('more than 100 refs split into chunks', () async {
      final r = DaemonRefResolver.forClient(client());
      await Future.wait(
          [for (var i = 0; i < 150; i++) r.resolve(ref('agent:a$i'))]);
      expect(posts.map((p) => p.length).toList(), [100, 50]);
    });

    test('missing, invalid and hidden direct threads are unavailable',
        () async {
      answers['thread:direct:human:local|agent:secret'] = _bad(
          'thread:direct:human:local|agent:secret',
          'thread',
          'unavailable',
          'not_found');
      answers['artifact:s1/x'] =
          _bad('artifact:s1/x', 'artifact', 'invalid', 'malformed_ref');
      final r = DaemonRefResolver.forClient(client());
      final hidden =
          await r.resolve(ref('thread:direct:human:local|agent:secret'));
      final gone = await r.resolve(ref('artifact:s1/gone'));
      final bad = await r.resolve(ref('artifact:s1/x'));
      for (final i in [hidden, gone, bad]) {
        expect(i!.missing, isTrue);
        expect(i.title, isNull);
        expect(i.target, isNull);
      }
    });

    test('lane and inbox sessions the resolver skips stay openable', () async {
      const lane = 'session:x1/conversations/c1/lanes/lane-ab12';
      knownSessions['inbox-acra'] =
          SessionInfo.fromJson({'id': 'inbox-acra', 'title': 'Acra desk'});
      final r = DaemonRefResolver.forClient(client());
      final [laneInfo, inbox] = await Future.wait(
          [r.resolve(ref(lane)), r.resolve(ref('session:inbox-acra'))]);
      expect(laneInfo, isNull);
      expect((inbox!.missing, inbox.title), (false, 'Acra desk'));
      expect(posts, [
        [lane, 'session:inbox-acra']
      ]);
    });

    test('archived targets stay openable with their title', () async {
      answers['thread:group:g1'] =
          _ok('thread:group:g1', 'thread', 'Old group', archived: true);
      final i = await DaemonRefResolver.forClient(client())
          .resolve(ref('thread:group:g1'));
      expect((i!.missing, i.archived, i.title), (false, true, 'Old group'));
    });

    test('session titles resolve without the session list loaded', () async {
      answers['session:$_session'] =
          _ok('session:$_session', 'session', 'Wire inline chips');
      expect(knownSessions, isEmpty);
      final i = await DaemonRefResolver.forClient(client())
          .resolve(ref('session:$_session'));
      expect(i!.title, 'Wire inline chips');
    });

    test('internal errors and wrong kinds are unknown and not cached',
        () async {
      answers['agent:acra'] =
          _bad('agent:acra', 'agent', 'unavailable', 'internal');
      answers['task:$_task'] = _ok('task:$_task', 'session', 'Wrong');
      final r = DaemonRefResolver.forClient(client());
      expect(await r.resolve(ref('agent:acra')), isNull);
      expect(await r.resolve(ref('task:$_task')), isNull);
      answers['agent:acra'] = _ok('agent:acra', 'agent', 'Acra');
      expect((await r.resolve(ref('agent:acra')))!.title, 'Acra');
      expect(posts.length, 3);
    });

    test('results are cached per client, never across clients', () async {
      answers['agent:acra'] = _ok('agent:acra', 'agent', 'Acra');
      final a = client();
      await DaemonRefResolver.forClient(a).resolve(ref('agent:acra'));
      await DaemonRefResolver.forClient(a).resolve(ref('agent:acra'));
      expect(posts.length, 1);
      await DaemonRefResolver.forClient(client()).resolve(ref('agent:acra'));
      expect(posts.length, 2);
      expect(
          identical(DaemonRefResolver.forClient(a),
              DaemonRefResolver.forClient(client())),
          isFalse);
    });

    test('older daemons fall back to per-kind lookups and stop asking',
        () async {
      resolveStatus = 404;
      knownSessions[_session] =
          SessionInfo.fromJson({'id': _session, 'title': 'Known session'});
      final r = DaemonRefResolver.forClient(client());
      expect(
          (await r.resolve(ref('session:$_session')))!.title, 'Known session');
      expect((await r.resolve(ref('agent:acra')))!.title, 'Acra (legacy)');
      // Only the first ref tried the resolver.
      expect(resolveHits, 1);
      expect(gets, ['/agents']);
    });

    test('a failed batch falls back without marking the daemon old', () async {
      resolveStatus = 500;
      final r = DaemonRefResolver.forClient(client());
      expect((await r.resolve(ref('agent:acra')))!.title, 'Acra (legacy)');
      resolveStatus = 200;
      answers['task:$_task'] = _ok('task:$_task', 'task', 'Ship it');
      expect((await r.resolve(ref('task:$_task')))!.title, 'Ship it');
      expect(posts, [
        ['task:$_task']
      ]);
    });
  });
}
