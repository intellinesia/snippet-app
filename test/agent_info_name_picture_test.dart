// The phone agent info page always offers Name and Picture, even when the
// chat that opened it had no agent record yet.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';

final _agent = CoordinationAgent.fromJson({
  'id': 'scout',
  'display_name': 'Scout',
  'status': 'active',
  'profile': 'swe-2.1',
});

class _Fake extends DaemonClient {
  _Fake() : super('https://daemon.invalid', 'test-token');
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [_agent];
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('Name and Picture lead the agent page ($platform)', (t) async {
      debugDefaultTargetPlatformOverride = platform;
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 2;
      t.view.physicalSize = const Size(412, 1400) * 2;
      addTearDown(t.view.reset);
      try {
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: AgentInfoPanel(
              client: _Fake(), agentId: 'scout', name: 'Scout'),
        ));
        for (var i = 0; i < 6; i++) {
          await t.runAsync(
              () => Future.delayed(const Duration(milliseconds: 20)));
          await t.pump(const Duration(milliseconds: 100));
        }
        final name = find.text('Name');
        final picture = find.text('Picture');
        expect(name, findsOneWidget);
        expect(picture, findsOneWidget);
        expect(find.text('Pause agent'), findsOneWidget);
        expect(find.text('Delete agent'), findsOneWidget);
        // Name first, Picture right under it, both above the models row.
        final models = t.getRect(find.text('Models and context'));
        expect(t.getRect(name).top, lessThan(t.getRect(picture).top));
        expect(t.getRect(picture).top, lessThan(models.top));
        expect(find.text('Nickname'), findsNothing);
        expect(find.text('Appearance'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
