
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/reader/reader_header.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session_rail.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';

class _Counting extends DaemonClient {
  _Counting() : super('http://127.0.0.1:9090', 'tok');
  final calls = <String>[];
  Never _no(String name) {
    calls.add(name);
    throw Exception('offline');
  }

  @override
  Future<GitStatus> gitStatus(String session) async => _no('git');
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      _no('sessions');
  @override
  Future<List<Map<String, dynamic>>> bgList(String session) async => _no('bg');
  @override
  Future<WakeSchedule?> wake(String owner, {String? name}) async => _no('wake');
  @override
  Future<List<TaskItem>> tasks({String? status, String? agentId, int? limit}) async =>
      _no('tasks');
}

Widget _rail(DaemonClient client, String status,
        {bool mc = false, List<Map<String, dynamic>> lanes = const []}) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: SessionRail(
          client: client,
          sessionId: mc ? 'lead' : 'sess-1',
          state: HarnessState.fromJson({'status': status, 'workspace': '/tmp/ws', 'lanes': lanes}),
          isLead: mc,
          profileLabel: 'Default',
          resumeMode: 'ask',
          onModel: () {},
          onWakes: () {},
          onCycleResume: () {},
        ),
      ),
    );

class _Stops extends DaemonClient {
  _Stops() : super('http://127.0.0.1:9090', 'tok');
  final stopped = <String>[];
  @override
  Future<List<Map<String, dynamic>>> bgList(String session) async => [
        {'id': 'j1', 'command': 'npm run dev', 'running': true}
      ];
  @override
  Future<void> bgKill(String session, String id) async {
    stopped.add(id);
    throw Exception('offline');
  }

  @override
  Future<void> cancelLane(String session, String lane) async {
    stopped.add(lane);
    throw Exception('offline');
  }
}

class _Jobs extends DaemonClient {
  _Jobs() : super('http://127.0.0.1:9090', 'tok');
  bool up = false;
  List<Map<String, dynamic>> jobs = const [
    {'id': 'j1', 'command': 'npm run dev', 'running': true}
  ];
  @override
  Future<List<Map<String, dynamic>>> bgList(String session) async =>
      up ? jobs : throw Exception('offline');
}

void main() {
  for (final (label, id, kind) in [
    ('Jobs', 'j1', 'job'),
    ('Lanes', 'l1', 'lane'),
  ]) {
    testWidgets('stopping a $kind asks first and says when it fails',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      final client = _Stops();
      await tester.pumpWidget(_rail(client, 'idle', lanes: [
        {'id': 'l1', 'title': 'Build the page', 'status': 'running'}
      ]));
      await tester.pump(const Duration(milliseconds: 300));
      sessionRailCollapsed.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      Future<void> press(String text) async {
        await tester.tap(find.text(text).last);
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.tap(find.byWidgetPredicate(
          (w) => w is ReaderIconButton && w.icon == 'more-horizontal'));
      await tester.pump(const Duration(milliseconds: 300));
      await press(label);
      await press('Stop');
      expect(find.text('Stop this $kind?'), findsOneWidget);
      await press('Cancel');
      expect(client.stopped, isEmpty);
      await press('Stop');
      await press('Stop');
      expect(client.stopped, [id]);
      expect(find.text("Couldn't stop the $kind. Try again."), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('jobs that did not load are never shown as none',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final client = _Jobs();
    Future<void> frames() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(_rail(client, 'idle'));
    sessionRailCollapsed.value = false;
    sessionRailPageRequest.value = 'jobs';
    await frames();
    expect(find.text("Couldn't load background jobs."), findsOneWidget);
    expect(find.text('No background jobs.'), findsNothing);

    client.up = true;
    await tester.tap(find.text('Retry jobs'));
    await frames();
    expect(find.text('npm run dev'), findsOneWidget);
    expect(find.text('Retry jobs'), findsNothing);

    client.up = false;
    await tester.pumpWidget(_rail(client, 'running'));
    await frames();
    expect(find.text('npm run dev'), findsOneWidget);
    expect(find.textContaining("Couldn't refresh"), findsOneWidget);

    client
      ..up = true
      ..jobs = const [];
    await tester.tap(find.text('Retry jobs'));
    await frames();
    expect(find.text('No background jobs.'), findsOneWidget);
    sessionRailCollapsed.value = true;
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a turn refreshes only the worktree and jobs', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final client = _Counting();
    await tester.pumpWidget(_rail(client, 'idle'));
    await tester.pump();
    expect(client.calls.toSet(), {'git', 'bg', 'tasks'});
    client.calls.clear();
    await tester.pumpWidget(_rail(client, 'running'));
    await tester.pump();
    expect(client.calls, unorderedEquals(['git', 'bg']));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Auto-settle waits for its value, and a failed change stays '
      'with a Retry', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    sessionRailCollapsed.value = false;
    addTearDown(() => sessionRailCollapsed.value = true);
    final asked = <bool>[];
    var saves = false;
    Future<void> show(bool? on) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SessionRail(
            client: _Counting(),
            sessionId: 'sess-1',
            state: HarnessState.fromJson({'status': 'idle'}),
            isLead: false,
            profileLabel: 'Default',
            resumeMode: 'ask',
            onModel: () {},
            onWakes: () {},
            onCycleResume: () {},
            autoSettle: on,
            onAutoSettle: (v) async {
              asked.add(v);
              return saves;
            },
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }

    await show(null);
    expect(find.text('Resume: Ask'), findsOneWidget);
    expect(find.byKey(const ValueKey('set-up-settle')), findsNothing);

    // The chip opens its choices; Off asks for the change.
    await show(true);
    expect(find.text('Settle after 12h'), findsOneWidget);
    await tester.tap(find.text('Settle after 12h'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Off').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text("Couldn't change Auto-settle."), findsOneWidget);

    saves = true;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(asked, [false, false]);
    expect(find.text("Couldn't change Auto-settle."), findsNothing);
    sessionRailCollapsed.value = true;
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
