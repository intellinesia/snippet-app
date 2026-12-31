import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session_handoff.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test');
  bool up = false;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        if (!up) throw Exception('offline'),
        CoordinationAgent.fromJson(
            {'id': 'rook', 'display_name': 'Rook', 'status': 'active'}),
      ];

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      const [];
}

void main() {
  for (final spec in [false, true]) {
    testWidgets('a failed agent list can be retried (page: $spec)',
        (tester) async {
      final client = _Client();
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SessionHandOffPanel(
                client: client, sessionId: 's1', spec: spec),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      client.up = true;
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Rook'), findsOneWidget);
    });
  }
}
