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

  test('policy consent binds the exact destination and never follows redirects',
      () async {
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <(String, String, Map<String, dynamic>)>[];
    const name = 'SAMPLE_SECRET';
    const rules = ['Allow checking this service status.'];
    var redirect = false, mismatch = false, stale = false, legacy = false;
    server.listen((r) async {
      final raw = await utf8.decoder.bind(r).join();
      final body = raw.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(raw) as Map<String, dynamic>;
      calls.add((r.method, r.uri.path, body));
      expect(r.uri.queryParameters['token'], 'paired');
      if (redirect) {
        r.response.statusCode = 307;
        r.response.headers.set('location', '/unexpected');
      } else if (stale) {
        r.response.statusCode = 409;
      } else {
        final scope = body['evaluation'];
        r.response.write(jsonEncode({
          'name': name,
          'revision': 'changed',
          'mode': scope == null ? 'preview_only' : 'evaluated',
          'rules': rules,
          'vault_live_enabled': false,
          'live_supported': true,
          'live': null,
          'live_providers': ['google'],
          if (!legacy) 'policy_supported': true,
          if (!legacy)
            'evaluation': mismatch && scope != null
                ? {...scope as Map, 'url': 'https://unexpected.example/status'}
                : scope,
        }));
      }
      await r.response.close();
    });
    final origin = 'http://127.0.0.1:${server.port}';
    final client = DaemonClient(origin, 'paired');
    const scope =
        VaultRuleEvaluation('google', 'https://api.example.com/status');
    await expectLater(
      client.saveVaultPolicy(name, 'r0', rules, scope),
      throwsStateError,
    );
    await expectLater(
      DaemonClient('http://192.0.2.1', 'paired')
          .saveVaultPolicy(name, 'r0', rules, scope, shareContext: true),
      throwsStateError,
    );
    await expectLater(
      DaemonClient(origin, '')
          .saveVaultPolicy(name, 'r0', rules, scope, shareContext: true),
      throwsStateError,
    );
    expect(calls, isEmpty);
    final saved = await client.saveVaultPolicy(name, 'r0', rules, scope,
        shareContext: true);
    expect(saved.evaluation?.url, scope.url);
    expect(saved.evaluation?.provider, 'google');
    expect(saved.vaultLiveEnabled, isFalse);
    expect(calls.single.$1, 'PUT');
    expect(calls.single.$2, '/vault/rules');
    expect(calls.single.$3, {
      'name': name,
      'revision': 'r0',
      'rules': rules,
      'evaluation': {
        'provider': 'google',
        'url': scope.url,
        'share_context': true,
      },
    });
    final manual = await client.saveVaultPolicy(name, 'r1', rules, null);
    expect(manual.evaluation, isNull);
    expect(calls.last.$3, {
      'name': name,
      'revision': 'r1',
      'rules': rules,
      'evaluation': null,
    });
    mismatch = true;
    await expectLater(
      client.saveVaultPolicy(name, 'r2', rules, scope, shareContext: true),
      throwsStateError,
    );
    mismatch = false;
    stale = true;
    await expectLater(client.saveVaultPolicy(name, 'r1', rules, null),
        throwsA(isA<VaultRuleConflict>()));
    stale = false;
    redirect = true;
    await expectLater(
        client.saveVaultPolicy(name, 'r2', rules, null), throwsStateError);
    await expectLater(client.vaultRules(name), throwsStateError);
    expect(calls.map((call) => call.$2), List.filled(6, '/vault/rules'));

    redirect = false;
    legacy = true;
    expect((await client.vaultRules(name))?.policySupported, isFalse);
    final revoked = await client.revokeLegacyVaultScope(name, 'old');
    expect(revoked.live, isNull);
    expect(revoked.rules, rules);
    expect(calls.last.$2, '/vault/rules/live');
    expect(calls.last.$3, {'name': name, 'revision': 'old', 'live': null});
  });

  test('scope parsing rejects an unsupported or ambiguous authority', () {
    Map<String, dynamic> wire(Object? scope) => {
          'name': 'SAMPLE',
          'rules': ['Status only.'],
          'mode': scope == null ? 'preview_only' : 'evaluated',
          'revision': 'r',
          'policy_supported': true,
          'evaluation': scope,
          'live_supported': true,
          'live_providers': ['google'],
        };
    final valid = {
      'provider': 'google',
      'url': 'https://api.example.com/status',
      'share_context': true,
    };
    expect(VaultRuleDocument.fromJson('SAMPLE', wire(valid)).evaluation?.url,
        valid['url']);
    for (final invalid in [
      {...wire(valid), 'mode': 'preview_only'},
      {...wire(valid), 'policy_supported': false},
      {...wire(valid), 'live': {}},
      {...wire(valid), 'rules': []},
      wire({...valid, 'share_context': false}),
      wire({...valid, 'provider': 'not-a-known-classifier'}),
      wire({...valid, 'url': 'https://api.example.com/status?query=no'}),
    ]) {
      expect(() => VaultRuleDocument.fromJson('SAMPLE', invalid),
          throwsFormatException);
    }
    for (final bad in [
      'http://api.example.com/status',
      'https://api.example.com',
      'https://api.example.com:443/status',
      'https://local@api.example.com/status',
      'https://127.0.0.1/status',
      'https://[::1]/status',
      'https://api.example.com/path/../status',
      'https://api.example.com//status',
      'https://api.example.com/status#fragment',
      'https://api.example.com/status?query=no',
    ]) {
      expect(validVaultHttpsUrl(bad), isFalse, reason: bad);
    }
  });
}
