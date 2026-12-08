import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/response_cache.dart';

void main() {
  test('shell-sized sessions response is cached for the next cold start',
      () async {
    final oldOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = oldOverrides);
    SharedPreferences.setMockInitialValues({});
    await ResponseCache.instance.init();
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      req.response.persistentConnection = false;
      req.response.headers.contentType = ContentType.json;
      final limit = req.uri.queryParameters['limit'];
      req.response.write(jsonEncode([
        {
          'id': 's-$limit',
          'title': 'Cached chat',
          'status': limit == '60' ? 'running' : 'idle',
          'last_active': 1765000000,
        }
      ]));
      req.response.close();
    });
    final client =
        DaemonClient('http://127.0.0.1:${server.port}', 'tok');

    final fresh = await client.sessions(limit: 60);
    expect(fresh.single.id, 's-60');
    final cached = client.cachedHomeSessions();
    expect(cached, isNotNull);
    expect(cached!.single.id, 's-60');
    expect(cached.single.status, 'running');

    await client.sessions(limit: 20);
    final stillHome = client.cachedHomeSessions();
    expect(stillHome!.single.id, 's-60');
    expect(stillHome.single.status, 'running');
  });

  test('large response cache writes are throttled after the first write',
      () async {
    SharedPreferences.setMockInitialValues({});
    await ResponseCache.instance.init();
    final prefs = await SharedPreferences.getInstance();
    const key = 'session-home-throttle-test';

    ResponseCache.instance
        .put(key, 'one', persistAfter: const Duration(milliseconds: 40));
    expect(prefs.getString('rc:$key'), 'one');
    ResponseCache.instance
        .put(key, 'two', persistAfter: const Duration(milliseconds: 40));
    expect(prefs.getString('rc:$key'), 'one');
    await Future<void>.delayed(const Duration(milliseconds: 70));
    expect(prefs.getString('rc:$key'), 'two');
  });
}
