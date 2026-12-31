import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session_rail.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('http://127.0.0.1:9090', 'tok');
  final diffs = <String>[];
  @override
  Future<GitStatus> gitStatus(String session) async =>
      GitStatus.fromJson({'ok': true, 'branch': 'main', 'files': []});
  @override
  Future<String> turnDiff(String session,
      {required String from, required String to, required String path, String? old}) async {
    diffs.add('$from..$to $path');
    return 'diff --git a/$path b/$path\n--- a/$path\n+++ b/$path\n@@ -1,1 +1,2 @@\n keep\n+added line\n';
  }

  @override
  Future<List<Map<String, dynamic>>> bgList(String session) async => [];
  @override
  Future<List<TaskItem>> tasks({String? status, String? agentId, int? limit}) async => [];
  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => [];
}

Map<String, dynamic> _event(int n, {bool newer = true}) => {
      'kind': 'turn_changes',
      'total_files': n,
      'add': 96603,
      'del': 38037,
      'files': [
        for (var i = 0; i < 12 && i < n; i++)
          {'path': 'lib/screens/a_really_long_file_name_that_keeps_going_$i.dart', 'add': 900 - i, 'del': i},
      ],
      if (newer) 'more': [
        for (var i = 12; i < n; i++) {'path': 'lib/desk/f_$i.dart', 'add': i, 'del': 1},
      ],
      if (newer) 'from': 'a1',
      if (newer) 'to': 'b2',
    };

void main() {
  final opener = FocusNode();

  Future<_Client> panel(WidgetTester t, Map<String, dynamic> event) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 700);
    addTearDown(t.view.reset);
    final client = _Client();
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Column(children: [
          Focus(focusNode: opener, child: const SizedBox(height: 10)),
          Expanded(
            child: SessionRail(
              client: client,
              sessionId: 's1',
              state: HarnessState.fromJson({'status': 'idle', 'workspace': '/w', 'events': [event]}),
              isLead: false,
              profileLabel: 'Default',
              resumeMode: 'ask',
              onModel: () {},
              onWakes: () {},
              onCycleResume: () {},
            ),
          ),
        ]),
      ),
    ));
    await t.pump(const Duration(milliseconds: 50));
    sessionRailOpener = opener;
    sessionRailTurn.value = (event: event, file: null);
    sessionRailPageRequest.value = 'turn';
    sessionRailCollapsed.value = false;
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    return client;
  }

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 11));
    sessionRailCollapsed.value = true;
    sessionRailTurn.value = null;
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets('the panel lists 900 files by folder; a file opens a level deeper and Escape steps back',
      (t) async {
    final c = await panel(t, _event(910));
    expect(find.text('910 files changed'), findsOneWidget);
    expect(find.text('lib/desk'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'f_909');
    await t.pump();
    await t.tap(find.textContaining('f_909.dart', findRichText: true));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(c.diffs, ['a1..b2 lib/desk/f_909.dart']);
    expect(find.text('added line'), findsOneWidget);
    expect(find.text('f_909.dart'), findsWidgets, reason: 'the file heads the panel');
    await press(t, LogicalKeyboardKey.escape);
    expect(find.text('910 files changed'), findsOneWidget, reason: 'back to the list');
    await press(t, LogicalKeyboardKey.escape);
    expect(sessionRailCollapsed.value, isTrue, reason: 'then the panel closes');
    await done(t);
  });

  testWidgets('long names stay on one line in a narrow panel', (t) async {
    await panel(t, _event(20));
    expect(t.takeException(), isNull);
    final name = find.textContaining('a_really_long_file_name', findRichText: true).first;
    expect(t.getSize(name).height, lessThan(24));
    await done(t);
  });

  testWidgets('an older service: the biggest twelve, the rest counted, and a file offers to open',
      (t) async {
    await panel(t, _event(910, newer: false));
    expect(find.textContaining('898 smaller changes aren\u2019t listed'), findsOneWidget);
    await t.tap(find.textContaining('_going_0.dart', findRichText: true));
    await t.pump();
    expect(find.textContaining('keeps no copy'), findsOneWidget);
    await done(t);
  });
}
