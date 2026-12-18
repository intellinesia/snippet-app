import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/models.dart';
import 'package:snippet/wake_models.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test-token');
  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({'profiles': []});
  @override
  Future<List<GroupSummary>> groups() async => [
        GroupSummary.fromJson({
          'id': 'g1',
          'title': 'Release crew',
          'members': [
            {'kind': 'agent', 'id': 'rook'},
            {'kind': 'human', 'id': 'me'},
          ],
        })
      ];
  @override
  Future<List<MemoryScope>> memoryScopes() async => const [];
  @override
  Future<WakeList> wakes() async => WakeList.fromJson({'wakes': []});
  @override
  Future<AgentReach> agentReach(String agentId) async =>
      AgentReach.fromJson({});
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => const [];
}

final _rook = CoordinationAgent.fromJson({
  'id': 'rook',
  'display_name': 'Rook',
  'handle': 'rook',
  'role': 'Release engineer',
  'status': 'active',
});

final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

Future<void> _pump(WidgetTester t, Widget child) async {
  t.view.devicePixelRatio = 3;
  t.view.physicalSize = const Size(1170, 2532);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: buildAppTheme(), home: child));
  await t.runAsync(() async {
    await CharacterRoster.load();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await t.pump(const Duration(milliseconds: 600));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('Android MkGroup header aligns to the tile edge', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await _pump(
          t,
          Scaffold(
            body: MkGroup(header: 'General', footer: 'Note', children: [
              MkGroupRow(icon: 'bell', label: 'Reach', onTap: () {}),
            ]),
          ));
      final tile = t.getRect(find
          .descendant(
              of: find.byType(MkGroup), matching: find.byType(ColoredBox))
          .first);
      expect(tile.left, 16);
      expect(t.getRect(find.text('General')).left, 16);
      expect(t.getRect(find.text('Note')).left, 16);
      expect(t.getRect(find.text('Reach')).left, 16 + 16 + 40 + 16);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
