import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/vault_rules.dart';

void main() {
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
