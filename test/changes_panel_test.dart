import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_lines.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/changes_panel.dart';
import 'package:snippet/screens/session_rail.dart';
import 'package:snippet/theme.dart';

const _patch = '''diff --git a/lib/export.dart b/lib/export.dart
--- a/lib/export.dart
+++ b/lib/export.dart
@@ -18,3 +18,4 @@ x
 var page = 1;
-final batch = one();
+final batch = await store.read(page);
+page++;
 return rows;
@@ -40,1 +41,1 @@
--- old rule
+++ new rule
''';

GitStatus _status(List<String> paths, {bool ok = true}) => GitStatus.fromJson({
      'ok': ok,
      'branch': 'main',
      if (!ok) 'error': 'not a git repository',
      'files': [
        for (final p in paths) {'path': p, 'y': 'M', 'unstaged': true}
      ],
    });

final _edited = <Map<String, dynamic>>[
  {
    'kind': 'tool_call',
    'tool_name': 'change_files',
    'arguments': {
      'changes': [
        {
          'action': 'replace',
          'path': '/w/lib/export.dart',
          'find': 'one();',
          'with': 'all();'
        }
      ]
    }
  },
  {'kind': 'tool_result', 'result': {'status': 'success'}},
];

class _Client extends DaemonClient {
  _Client(this.status) : super('http://127.0.0.1:9090', 'tok');
  Future<GitStatus> Function() status;
  final diffs = <String>[];
  @override
  Future<GitStatus> gitStatus(String session) => status();
  @override
  Future<String> gitDiff(String session,
      {String? file, bool staged = false, bool untracked = false}) async {
    diffs.add('$file');
    return _patch;
  }

  @override
  Future<List<Map<String, dynamic>>> bgList(String session) async => [];
  @override
  Future<List<TaskItem>> tasks(
          {String? status, String? agentId, int? limit}) async =>
      [];
  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => [];
}

void main() {
  final opener = FocusNode();

  Future<void> panel(WidgetTester t, _Client client,
      {List<Map<String, dynamic>> events = const [],
      double width = 520}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 700);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Column(children: [
          Focus(focusNode: opener, child: const SizedBox(height: 10)),
          Expanded(
            child: SessionRail(
              client: client,
              sessionId: 's1',
              state: HarnessState.fromJson(
                  {'status': 'idle', 'workspace': '/w', 'events': events}),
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
    sessionRailPageRequest.value = 'changes';
    sessionRailCollapsed.value = false;
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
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
    debugDefaultTargetPlatformOverride = null;
  }

  String marked(WidgetTester t) => t
      .widgetList<DeskLine>(find.byType(DeskLine))
      .where((l) => l.active)
      .map((l) => l.title)
      .join('|');

  test('a patch keeps new line numbers and its hunks apart', () {
    final rows = parsePatch(_patch);
    expect([
      for (final r in rows) (r.mark, r.line)
    ], [
      (DiffMark.same, 18),
      (DiffMark.removed, null),
      (DiffMark.added, 19),
      (DiffMark.added, 20),
      (DiffMark.same, 21),
      (DiffMark.gap, null),
      (DiffMark.removed, null),
      (DiffMark.added, 41),
    ]);
    expect(rows.last.text, '++ new rule');
  });

  testWidgets('keys go down into a file and back out to the opener',
      (t) async {
    final client = _Client(() async =>
        _status(['test/export_test.dart', 'lib/export.dart', 'lib/store.dart']));
    await panel(t, client);
    expect(find.text('Source'), findsOneWidget);
    expect(find.text('Tests'), findsOneWidget);
    expect(marked(t), 'export.dart');
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(marked(t), 'store.dart');

    await press(t, LogicalKeyboardKey.enter);
    expect(client.diffs.last, 'lib/store.dart');
    expect(find.text('store.dart'), findsOneWidget);
    expect(find.text('page++;'), findsOneWidget);
    expect(find.text('Files'), findsNothing);

    await press(t, LogicalKeyboardKey.escape);
    expect(marked(t), 'store.dart');
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(find.text('lib/store.dart'), findsOneWidget);
    await press(t, LogicalKeyboardKey.arrowLeft);

    expect(sessionRailCollapsed.value, isFalse);
    await press(t, LogicalKeyboardKey.escape);
    expect(sessionRailCollapsed.value, isTrue);
    expect(opener.hasPrimaryFocus, isTrue);
    await done(t);
  });

  testWidgets('Enter held since the search does not open the first file',
      (t) async {
    final client = _Client(() async => _status(['lib/export.dart']));
    await panel(t, client);
    final state = t.state<ChangesPanelState>(find.byType(ChangesPanel));
    expect(
        state.onKey(const KeyRepeatEvent(
            physicalKey: PhysicalKeyboardKey.enter,
            logicalKey: LogicalKeyboardKey.enter,
            timeStamp: Duration.zero)),
        isFalse);
    await t.pump();
    expect(find.byType(DeskLine), findsOneWidget);
    await done(t);
  });

  testWidgets('waits quietly, then retries without closing', (t) async {
    var load = Completer<GitStatus>();
    final client = _Client(() => load.future);
    await panel(t, client);
    expect(find.text('Files'), findsOneWidget);
    expect(find.text('Loading files'), findsNothing);
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('Loading files'), findsOneWidget);

    load.completeError(Exception('offline'));
    await t.pump();
    await t.pump();
    expect(find.textContaining("Couldn't check Git"), findsOneWidget);
    expect(find.text('Retry status'), findsOneWidget);
    load = Completer()..complete(_status(['lib/export.dart']));
    await press(t, LogicalKeyboardKey.enter);
    expect(marked(t), 'export.dart');
    expect(sessionRailCollapsed.value, isFalse);

    // A refresh that fails keeps the last good rows and says how old they are.
    load = Completer()..completeError(Exception('offline'));
    load.future.ignore();
    client.swr.entry<GitStatus>('git:s1').updatedAt =
        DateTime.now().subtract(const Duration(minutes: 10));
    await client.swr
        .entry<GitStatus>('git:s1')
        .revalidate(client.status, force: true);
    await t.pump();
    expect(marked(t), 'export.dart');
    expect(find.text('Updated 10 minutes ago'), findsOneWidget);
    expect(find.text('Retry status'), findsOneWidget);
    await done(t);
  });

  testWidgets('a clean folder has no changes, only earlier activity',
      (t) async {
    final client = _Client(() async => _status([]));
    await panel(t, client);
    expect(find.text('No files have changed in this session.'), findsOneWidget);
    expect(find.text('Diff'), findsNothing);

    await panel(t, client, events: _edited);
    expect(find.text('No current changes.'), findsOneWidget);
    expect(find.text('Earlier activity'), findsOneWidget);
    expect(find.text('Source'), findsNothing);
    expect(find.text('Diff'), findsNothing);
    expect(marked(t), 'export.dart');
    await press(t, LogicalKeyboardKey.enter);
    expect(find.text('all();'), findsOneWidget);
    expect(find.textContaining('not the current diff'), findsOneWidget);
    expect(client.diffs, isEmpty);
    expect(t.state<ChangesPanelState>(find.byType(ChangesPanel)).menu, isEmpty);
    await done(t);
  });

  testWidgets('without Git status, earlier edits are not current changes',
      (t) async {
    var up = false;
    final client = _Client(() async =>
        up ? _status(['lib/now.dart']) : throw Exception('offline'));
    await panel(t, client, events: _edited);
    expect(find.textContaining("Couldn't check Git"), findsOneWidget);
    expect(find.text('Earlier activity'), findsOneWidget);
    expect(marked(t), 'export.dart');

    await press(t, LogicalKeyboardKey.escape);
    sessionRailCollapsed.value = false;
    sessionRailPageRequest.value = 'overview';
    await t.pump(const Duration(milliseconds: 300));
    // The panel slides in, so its right side takes a moment to arrive.
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Not checked'), findsOneWidget);
    expect(find.text('No changes'), findsNothing);
    // The overview lists no files; they live under Changes.
    expect(find.text('Earlier activity'), findsNothing);
    expect(find.text('1 file'), findsNothing);

    up = true;
    await t.tap(find.text('Retry status'));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Not checked'), findsNothing);
    expect(find.text('1 file'), findsOneWidget);
    expect(find.text('Earlier activity'), findsNothing);
    await done(t);
  });

  testWidgets('the narrowest panel fits text at 200%', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final client = _Client(() async =>
        _status(['lib/a_rather_long_file_name_for_a_panel.dart', 'a/b_test.dart']));
    await panel(t, client, width: 300);
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.arrowLeft);
    await press(t, LogicalKeyboardKey.enter);
    expect(t.takeException(), isNull);
    await done(t);
  });
}
