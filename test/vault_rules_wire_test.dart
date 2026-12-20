import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/vault_rules.dart';

void main() {
  test(
    'runtime rule save binds one secret, provider and destination or returns to manual',
    () async {
      final old = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = old);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final calls = <Map<String, dynamic>>[];
      bool wrongAck = false, redirect = false;
      server.listen((req) async {
        expect(req.method, 'PUT');
        expect(req.uri.path, '/vault/rules');
        final j =
            jsonDecode(await utf8.decoder.bind(req).join())
                as Map<String, dynamic>;
        calls.add(j);
        if (redirect) {
          req.response.statusCode = 307;
          req.response.headers.set('Location', '/other');
        } else if (j['revision'] == 'stale') {
          req.response.statusCode = 409;
        } else {
          final binding = j['runtime'];
          req.response.write(
            jsonEncode({
              'name': j['name'],
              'revision': 'updated',
              'rules': j['rules'],
              'providers': ['local'],
              'runtime_supported': true,
              'live_supported': true,
              'live_providers': ['google'],
              'runtime_services': ['apify'],
              'live': binding?['preserve_scope'] == true
                  ? {
                      'agent': 'duke',
                      'repository': wrongAck ? 'other/repo' : 'org/project',
                      'provider': 'google',
                    }
                  : null,
              'mode': binding?['preserve_scope'] == true
                  ? 'scoped_live'
                  : binding == null
                  ? 'preview_only'
                  : 'runtime_rules',
              'runtime': binding == null || binding['preserve_scope'] == true
                  ? null
                  : {
                      'service': binding['service'],
                      'provider': wrongAck ? 'jev' : binding['provider'],
                    },
            }),
          );
        }
        await req.response.close();
      });
      final origin = 'http://127.0.0.1:${server.port}';
      final c = DaemonClient(origin, 'paired');
      const binding = VaultRuntimeBinding('google', 'apify');
      const words = ['Allow checking my latest Apify run status.'];
      final doc = await c.saveRuntimeVaultRules('A', 'old', words, binding);
      expect(doc.runtime?.service, 'apify');
      expect(calls.single, {
        'name': 'A',
        'revision': 'old',
        'rules': words,
        'runtime': {
          'provider': 'google',
          'service': 'apify',
          'share_context': true,
        },
      });
      expect(
        (await c.saveRuntimeVaultRules('A', 'updated', words, null)).runtime,
        isNull,
      );
      expect(calls.last.containsKey('runtime'), isTrue);
      expect(calls.last['runtime'], isNull);
      const legacy = VaultLiveScope('google', 'duke', 'org/project');
      final kept = await c.saveRuntimeVaultRules(
        'S',
        'legacy',
        words,
        null,
        preserveScope: legacy,
      );
      expect(kept.live?.repository, 'org/project');
      expect(calls.last['runtime'], {
        'preserve_scope': true,
        'share_context': true,
      });
      wrongAck = true;
      await expectLater(
        c.saveRuntimeVaultRules('A', 'old', words, binding),
        throwsStateError,
      );
      await expectLater(
        c.saveRuntimeVaultRules('A', 'stale', words, binding),
        throwsA(isA<VaultRuleConflict>()),
      );
      await expectLater(
        c.saveRuntimeVaultRules(
          'S',
          'legacy',
          words,
          null,
          preserveScope: legacy,
        ),
        throwsStateError,
      );
      await expectLater(
        c.saveRuntimeVaultRules(
          'S',
          'new',
          words,
          const VaultRuntimeBinding('google', 'github'),
        ),
        throwsStateError,
      );
      redirect = true;
      await expectLater(
        c.saveRuntimeVaultRules('A', 'old', words, binding),
        throwsStateError,
      );
      for (final invalid in [
        DaemonClient(origin, ''),
        DaemonClient('http://192.0.2.1', 'paired'),
      ]) {
        await expectLater(
          invalid.saveRuntimeVaultRules('A', 'old', words, binding),
          throwsStateError,
        );
      }
      expect(calls, hasLength(7));
    },
  );
  test(
    'global switch uses a revision-bound paired write; unknown is not off',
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
            expect(jsonDecode(await utf8.decoder.bind(r).join()), {
              'enabled': false,
              'revision': 'r1',
            });
          }
          r.response.write(
            jsonEncode({
              'enabled': r.method == 'GET',
              'revision': r.method == 'GET' ? 'r1' : 'r2',
            }),
          );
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
        (await c.setVaultLiveControl(first.revision, false)).enabled,
        isFalse,
      );
      status = 409;
      await expectLater(
        c.setVaultLiveControl('r1', true),
        throwsA(isA<VaultRuleConflict>()),
      );
      status = 307;
      await expectLater(c.vaultLiveControl(), throwsStateError);
      await expectLater(c.setVaultLiveControl('r1', true), throwsStateError);
      expect(requests, hasLength(6));
      await expectLater(
        DaemonClient(
          'http://192.0.2.1',
          'paired',
        ).setVaultLiveControl('r1', true),
        throwsStateError,
      );
      await expectLater(
        DaemonClient(origin, '').setVaultLiveControl('r1', true),
        throwsStateError,
      );
      expect(requests, hasLength(6));
    },
  );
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
        final j =
            jsonDecode(await utf8.decoder.bind(r).join())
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
    'a legacy response remains manual and conflicting binding modes are rejected',
    () {
      final legacy = {
        'name': 'APIFY_TOKEN',
        'revision': 'r1',
        'rules': ['Read only.'],
        'providers': ['local'],
        'mode': 'preview_only',
      };
      final d = VaultRuleDocument.fromJson('APIFY_TOKEN', legacy);
      expect(d.runtimeSupported, isFalse);
      expect(d.runtime, isNull);
      expect(
        () => VaultRuleDocument.fromJson('APIFY_TOKEN', {
          ...legacy,
          'mode': 'runtime_rules',
          'runtime': {'service': 'apify', 'provider': 'jev'},
        }),
        throwsFormatException,
      );
      expect(
        () => VaultRuleDocument.fromJson('ANOTHER', legacy),
        throwsFormatException,
      );
    },
  );
}
