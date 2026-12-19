import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/vault_rules.dart';

void main() {
  test('global switch uses a revision-bound paired write; unknown is not off',
      () async {
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    var status = 404;
    server.listen((r) async {
      requests.add(r.uri.path);
      expect(r.uri.path, '/vault/live-approvals');
      expect(r.uri.queryParameters['token'], 'paired');
      r.response.statusCode = status;
      if (status == 200) {
        if (r.method == 'PUT') {
          expect(jsonDecode(await utf8.decoder.bind(r).join()),
              {'enabled': false, 'revision': 'r1'});
        }
        r.response.write(jsonEncode({
          'enabled': r.method == 'GET',
          'revision': r.method == 'GET' ? 'r1' : 'r2'
        }));
      } else if (status == 307) {
        r.response.headers.set('location', '/wrong');
      }
      await r.response.close();
    });
    final origin = 'http://127.0.0.1:${server.port}';
    final c = DaemonClient(origin, 'paired');
    expect(await c.vaultLiveControl(), isNull);
    status = 200;
    final first = (await c.vaultLiveControl())!;
    expect(first.enabled, isTrue);
    expect(
        (await c.setVaultLiveControl(first.revision, false)).enabled, isFalse);
    status = 409;
    await expectLater(
        c.setVaultLiveControl('r1', true), throwsA(isA<VaultRuleConflict>()));
    status = 307;
    await expectLater(c.vaultLiveControl(), throwsStateError);
    await expectLater(c.setVaultLiveControl('r1', true), throwsStateError);
    expect(requests, hasLength(6));
    await expectLater(
        DaemonClient('http://192.0.2.1', 'paired')
            .setVaultLiveControl('r1', true),
        throwsStateError);
    await expectLater(DaemonClient(origin, '').setVaultLiveControl('r1', true),
        throwsStateError);
    expect(requests, hasLength(6));
  });
  test(
    'live consent reaches only the paired revision; no redirects or credentials in payload',
    () async {
      final old = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = old);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final calls = <Map<String, dynamic>>[];
      final paths = <String>[];
      var redirect = false;
      server.listen((r) async {
        paths.add(r.uri.path);
        final j = jsonDecode(await utf8.decoder.bind(r).join())
            as Map<String, dynamic>;
        calls.add(j);
        if (redirect) {
          r.response.statusCode = 307;
          r.response.headers.set('location', '/untrusted');
        } else if (j['revision'] != 'first') {
          r.response.statusCode = 409;
        } else {
          r.response.headers.contentType = ContentType.json;
          r.response.write(
            jsonEncode({
              'name': j['name'],
              'revision': 'second',
              'mode': 'scoped_live',
              'rules': ['Repository status only.'],
              'providers': ['local'],
              'live_supported': true,
              'live_providers': ['google'],
              'live': {
                'provider': 'google',
                'agent': 'duke',
                'repository': 'example/project',
              },
            }),
          );
        }
        await r.response.close();
      });
      final c = DaemonClient('http://127.0.0.1:${server.port}', 'fictional');
      const scope = VaultLiveScope('google', 'duke', 'example/project');
      await expectLater(
        c.setVaultLiveScope('SAMPLE', 'first', scope),
        throwsStateError,
      );
      final result = await c.setVaultLiveScope(
        'SAMPLE',
        'first',
        scope,
        shareContext: true,
      );
      expect(result.live?.repository, 'example/project');
      expect(calls.single, {
        'name': 'SAMPLE',
        'revision': 'first',
        'live': {
          'agent': 'duke',
          'repository': 'example/project',
          'provider': 'google',
          'share_context': true,
        },
      });
      await expectLater(
        c.setVaultLiveScope('SAMPLE', 'stale', null),
        throwsA(isA<VaultRuleConflict>()),
      );
      redirect = true;
      await expectLater(
        c.setVaultLiveScope('SAMPLE', 'first', null),
        throwsStateError,
      );
      expect(paths, List.filled(3, '/vault/rules/live'));
      for (final c in [
        DaemonClient('http://192.0.2.1', 'fake'),
        DaemonClient('http://127.0.0.1:${server.port}', ''),
      ]) {
        await expectLater(
          c.setVaultLiveScope('SAMPLE', 'first', scope, shareContext: true),
          throwsStateError,
        );
      }
      expect(calls, hasLength(3));
    },
  );
  test(
      'paired client handles revision changes without granting or loading a value',
      () async {
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    const name = 'SAMPLE_SECRET';
    var rev = 'r1';
    var rules = <String>[];
    final seen = <String>[];
    Map<String, dynamic>? preview;
    server.listen((r) async {
      final path = '${r.method} ${r.uri.path}';
      seen.add(path);
      final body = await utf8.decoder.bind(r).join();
      final j = body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(body) as Map<String, dynamic>;
      r.response.headers.contentType = ContentType.json;
      final doc = {
        'mode': 'preview_only',
        'name': name,
        'providers': ['local'],
        'rules': rules,
        'revision': rev
      };
      if (path == 'GET /vault/rules' && r.uri.queryParameters['name'] == name) {
        r.response.write(jsonEncode(doc));
      } else if (path == 'PUT /vault/rules' &&
          j['revision'] == rev &&
          j['name'] == name) {
        rules = List<String>.from(j['rules']);
        rev = 'r2';
        r.response.write(jsonEncode({...doc, 'rules': rules, 'revision': rev}));
      } else if (path == 'POST /vault/rules/preview' &&
          j['revision'] == rev &&
          j['name'] == name) {
        preview = j;
        r.response.write(jsonEncode({
          'mode': 'preview_only',
          'revision': rev,
          'decision': 'ask',
          'reason': 'No match.'
        }));
      } else {
        r.response.statusCode = path == 'PUT /vault/rules' ? 409 : 404;
      }
      await r.response.close();
    });
    final client = DaemonClient('http://127.0.0.1:${server.port}', 'fictional');
    expect(await client.vaultRules('ABSENT'), isNull);
    final original = (await client.vaultRules(name))!;
    final changed = await client
        .saveVaultRules(name, original.revision, ['Ask before publishing.']);
    expect(changed.rules, ['Ask before publishing.']);
    expect(
        (await client.previewVaultRules(
                name, changed.revision, 'read_status', 'local'))
            .matches,
        isFalse);
    expect(preview, {
      'name': name,
      'revision': 'r2',
      'intent': 'read_status',
      'provider': 'local',
      'share_rule_text': false
    });
    await expectLater(client.saveVaultRules(name, original.revision, []),
        throwsA(isA<VaultRuleConflict>()));
    expect(seen, [
      'GET /vault/rules',
      'GET /vault/rules',
      'PUT /vault/rules',
      'POST /vault/rules/preview',
      'PUT /vault/rules'
    ]);
  });
}
