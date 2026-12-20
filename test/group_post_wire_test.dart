import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';

void main() {
  test('the group post wire request carries the caller’s retry key', () async {
    // This wire fixture uses a real loopback server, not Flutter's widget
    // binding's default client that returns HTTP 400 for every request.
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <Map<String, dynamic>>[];
    server.listen((req) async {
      requests.add(
          jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>);
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'event_id': 'saved-post',
          'event_type': 'group_message',
          'actor_kind': 'human',
          'payload': {'body': 'hello'},
        }));
      await req.response.close();
    });
    final client = DaemonClient('http://127.0.0.1:${server.port}', 'test');
    final saved = await client.postGroup(
      'g1',
      body: 'hello',
      idempotencyKey: 'reused-on-timeout',
    );
    expect(saved.eventId, 'saved-post');
    await client.postGroup('g1', body: 'hello');
    expect(requests, [
      {'body': 'hello', 'idempotency_key': 'reused-on-timeout'},
      {'body': 'hello'},
    ]);
  });
}
