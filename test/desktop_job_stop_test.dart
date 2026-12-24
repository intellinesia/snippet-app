import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/processes.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('http://m', 't');
  bool running = true;
  bool killFails = false;
  bool logFails = false;

  @override
  Future<List<Map<String, dynamic>>> bgList(String session) async => [
        {
          'id': 'j',
          'command': 'npm run dev',
          'pid': 7,
          'running': running,
          if (!running) 'status': 'signal',
        }
      ];
  @override
  Future<void> bgKill(String session, String id) async {
    if (killFails) throw Exception('no');
  }

  @override
  Future<String> bgLog(String session, String id, {int tail = 300}) async =>
      logFails ? throw Exception('socket closed') : 'listening on 3000';
}

void main() {
  void desktop(String name, Future<void> Function(WidgetTester, _Client) body) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        final client = _Client();
        try {
          await t.pumpWidget(MaterialApp(
            theme: buildAppTheme(),
            home: ProcessesScreen(client: client, sessionId: 's'),
          ));
          await t.pump();
          await t.pump();
          await body(t, client);
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 20));
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

  Future<void> stop(WidgetTester t) async {
    await t.tap(find.text('Stop'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Stop').last);
    await t.pump(const Duration(milliseconds: 400));
  }

  desktop('a job is stopping until the machine says it has', (t, client) async {
    await stop(t);
    expect(find.text('Stopping'), findsOneWidget);
    expect(find.textContaining('exited'), findsNothing);
    expect(find.text('Stop'), findsNothing);
    client.running = false;
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.text('killed'), findsOneWidget);
  });

  desktop('a failed stop goes back to running, with Stop', (t, client) async {
    client.killFails = true;
    await stop(t);
    await t.pump();
    expect(find.textContaining('running'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  desktop('a log that fails to load is not shown as output', (t, client) async {
    client.logFails = true;
    await t.tap(find.text('Log'));
    await t.pump();
    await t.pump();
    expect(find.text('Could not load the log'), findsOneWidget);
    expect(find.textContaining('socket closed'), findsNothing);
    client.logFails = false;
    await t.tap(find.text('Retry log'));
    await t.pump();
    await t.pump();
    expect(find.text('listening on 3000'), findsOneWidget);
  });
}
