import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/theme.dart';

final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
SessionInfo _ask() => SessionInfo.fromJson({
      'id': 's-ana',
      'title': 'ana work',
      'agent_id': 'ana',
      'status': 'waiting',
      'running': false,
      'last_active': _now - 10,
      'attention': {
        'type': 'approval',
        'text': 'Run flutter test',
        'tool': 'bash',
        'command': 'flutter test',
      },
    });

/// Answering an approval on the Agents home takes the card away at once,
/// before the server's update, and brings it back if the answer fails.
void main() {
  for (final sent in [true, false]) {
    testWidgets('Go ahead ${sent ? 'hides the card' : 'that fails restores it'}',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(393, 900);
      addTearDown(t.view.reset);
      final answer = Completer<bool>();
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: QuietHomeScreen(
            sessions: [_ask()],
            agents: [
              CoordinationAgent.fromJson({
                'id': 'ana',
                'display_name': 'Ana',
                'handle': 'ana',
                'status': 'active'
              }),
            ],
            onOpenSession: (_) {},
            onOpenSessions: () {},
            onSettings: () {},
            onSearch: () {},
            onDecide: (s, ok) => answer.future,
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Go ahead'), findsOneWidget);
      await t.tap(find.text('Go ahead'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('Go ahead'), findsNothing);
      answer.complete(sent);
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('Go ahead'), sent ? findsNothing : findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
