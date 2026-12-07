import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client(this.sessionList) : super('https://daemon.invalid', 'test-token');

  final List<SessionInfo> sessionList;
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      sessionList;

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
      DirectThreadPage(events: [
        CoordinationEvent.fromJson({
          'event_id': 'm1',
          'sequence': 1,
          'actor_kind': 'agent',
          'actor_id': 'divine',
          'idempotency_key': 'm1',
          'created_at': '2026-12-07T10:00:00Z',
          'payload': {'body': 'I am ready to send the update once approved.'},
        }),
      ]);

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'divine', 'display_name': 'Divine'}),
      ];

  @override
  Future<void> markAgentThreadRead({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
  }) async {}
}

SessionInfo _desk({bool ask = true}) => SessionInfo.fromJson({
      'id': 'inbox-divine',
      'agent_id': 'divine',
      'title': 'Divine inbox',
      'status': ask ? 'waiting_for_input' : 'running',
      'running': !ask,
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      if (ask)
        'attention': {
          'type': 'approval',
          'id': '17:2026-12-07',
          'tool': 'bash',
          'text':
              'uses vault secret(s) [TEST_VAULT_KEY] — TEST_VAULT_KEY="\$TEST_VAULT_KEY" snippet tool message.send to=human',
          'command':
              'TEST_VAULT_KEY="\$TEST_VAULT_KEY" snippet tool message.send to=human',
        },
    });

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('live-desk-ask-shot')));
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _pumpScene(
  WidgetTester t,
  _Client client, {
  required bool light,
  required bool desktop,
}) async {
  debugDefaultTargetPlatformOverride =
      desktop ? TargetPlatform.linux : TargetPlatform.android;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize =
      desktop ? const Size(1100, 800) : const Size(393, 852);
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  await t.pumpWidget(RepaintBoundary(
    key: const ValueKey('live-desk-ask-shot'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: AgentThreadScreen(
          client: client, agentId: 'divine', agentName: 'Divine'),
    ),
  ));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('live desk approval captures', (t) async {
    addTearDown(() {
      t.view.reset();
      debugDefaultTargetPlatformOverride = null;
    });
    for (final light in [false, true]) {
      final suffix = light ? 'light' : 'dark';
      await _pumpScene(t, _Client([_desk()]), light: light, desktop: false);
      expect(find.text('Allow once'), findsOneWidget);
      expect(find.text('TEST_VAULT_KEY'), findsWidgets);
      await _shot(t, 'agent-chat-live-desk-approval-393-$suffix');
    }

    await t.pumpWidget(const SizedBox());
    await t.pump();
    await _pumpScene(t, _Client([_desk(ask: false)]),
        light: false, desktop: false);
    expect(find.text('Allow once'), findsNothing);
    await _shot(t, 'agent-chat-no-live-desk-approval-393-dark');

    await t.pumpWidget(const SizedBox());
    await t.pump();
    await _pumpScene(t, _Client([_desk()]), light: false, desktop: true);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Deny'), findsOneWidget);
    await _shot(t, 'agent-chat-live-desk-approval-desktop-dark');
    debugDefaultTargetPlatformOverride = null;
  });
}
