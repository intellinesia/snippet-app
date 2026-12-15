import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/lanes.dart';
import 'package:snippet/shell_panel.dart';

class _FakeDaemon extends DaemonClient {
  _FakeDaemon() : super('https://daemon.invalid', 'test-token');
  final retried = <String>[];
  final cancelled = <String>[];

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'profiles': [
          {'name': 'sonnet', 'provider': 'anthropic', 'model': 'claude-sonnet'},
        ],
      });

  @override
  Future<String> retryLane(String session, String lane) async {
    retried.add(lane);
    return 'lane-new';
  }

  @override
  Future<void> cancelLane(String session, String lane) async {
    cancelled.add(lane);
  }
}

LaneInfo _lane(String id, String title, String status,
        {String? summary,
        String? error,
        String? activity,
        String? agent,
        String? profile,
        Duration? age}) =>
    LaneInfo(
      id: id,
      title: title,
      status: status,
      startedAt: DateTime.now()
          .toUtc()
          .subtract(age ?? Duration.zero)
          .toIso8601String(),
      summary: summary,
      error: error,
      activity: activity,
      agent: agent,
      profile: profile,
    );

final _all = [
  _lane('a', 'Transcript meta redesign', 'completed',
      summary: 'Redesign landed. Tests pass.'),
  _lane('b', 'Toasts and action sheets', 'completed',
      summary: 'Toasts above the composer.'),
  _lane('c', 'Daemon: goal in list', 'running',
      activity: 'cargo test session_stats', age: const Duration(minutes: 6)),
  _lane('d', 'Notch HUD', 'failed',
      error: 'Build failed on macOS. Signing identity missing.'),
  _lane('e', 'Transcript meta (first try)', 'cancelled',
      summary: 'Stopped by Rook.'),
  _lane('f', 'Release note draft', 'running',
      activity: 'Writing CHANGELOG.md',
      agent: 'moss',
      profile: 'sonnet',
      age: const Duration(minutes: 3)),
];

Future<_FakeDaemon> _pump(WidgetTester tester, List<LaneInfo> lanes) async {
  final client = _FakeDaemon();
  await tester.pumpWidget(MaterialApp(
    home: LanesScreen(
      liveLanes: () => lanes,
      client: client,
      sessionId: 'sess-1',
      sessionTitle: 'Sidebar density',
      sessionAgentId: 'snippet',
      sessionAgentName: 'Rook',
    ),
  ));
  await tester.pump();
  return client;
}

void _phone(String name, WidgetTesterCallback body) =>
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await body(tester);
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

LaneInfo lane({String id = 'one', String title = 'Worker',
    String status = 'running', String report = 'Full report'}) => LaneInfo(
  id: id, title: title, status: status,
  startedAt: DateTime.now().toUtc().toIso8601String(),
  handoff: 'Full handoff', report: report, error: 'Full error',
  activity: 'Current activity', summary: 'Full summary',
  activityLog: [LaneActivity.fromJson({
    'text': 'Historical activity', 'kind': 'tool', 'at': '2026-01-01T00:00:00Z',
  })],
);

void main() {
  testWidgets('desktop uses the same grouped layout with a Stop control',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final client = await _pump(tester, _all);
      expect(find.text('Lanes'), findsOneWidget);
      expect(find.text('Rook · 1 needs you'), findsOneWidget);
      expect(find.text('Moss · 1 working'), findsOneWidget);
      expect(find.textContaining('Click a lane'), findsOneWidget);
      expect(find.text('Stop'), findsNWidgets(2));
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(client.retried, ['d']);
      await tester.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  _phone('header names the session; groups lead with its own agent',
      (tester) async {
    await _pump(tester, _all);
    expect(find.text('Lanes'), findsWidgets);
    final own =
        tester.getTopLeft(find.text('Rook · 1 needs you, 1 working')).dy;
    final other = tester.getTopLeft(find.text('Moss · 1 working')).dy;
    expect(own, lessThan(other));
  });

  _phone('rows show activity and elapsed; failures lead their group',
      (tester) async {
    await _pump(tester, _all);
    expect(find.text('cargo test session_stats'), findsOneWidget);
    expect(find.text('6m'), findsOneWidget);
    expect(find.text('3m'), findsOneWidget);
    final failed = tester.getTopLeft(find.text('Notch HUD')).dy;
    final running = tester.getTopLeft(find.text('Daemon: goal in list')).dy;
    expect(failed, lessThan(running));
    expect(find.textContaining('Build failed on macOS.', findRichText: true),
        findsOneWidget);
  });

  testWidgets('the footnote names the hand-off and is omitted for one agent',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await _pump(tester, _all);
      expect(
          find.textContaining(
              'Rook split this work and handed Release note draft to Moss.'),
          findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, _all.sublist(0, 5));
      expect(find.textContaining('split this work'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  _phone('a finished-only group counts done and cancelled', (tester) async {
    await _pump(tester, [_all[0], _all[1], _all[4]]);
    expect(find.text('Rook'), findsWidgets);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Toasts above the composer.'), findsOneWidget);
  });

  _phone('a working row detail stops the lane after a confirmation',
      (tester) async {
    final client = await _pump(tester, _all);
    final draft = find.text('Release note draft').first;
    await tester.ensureVisible(draft);
    await tester.pump();
    await tester.tap(draft);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Stop lane').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Stop this lane?'), findsOneWidget);
    await tester.tap(find.text('Stop lane').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(client.cancelled, ['f']);
  });

  _phone('phone rows meet the 64px target', (tester) async {
    await _pump(tester, _all);
    final row = find.byKey(const ValueKey('lane-row-d'));
    expect(tester.getSize(row).height, greaterThanOrEqualTo(64));
  });

  _phone('a row opens the lane detail', (tester) async {
    await _pump(tester, _all);
    await tester.tap(find.text('Notch HUD'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LaneDetailScreen), findsOneWidget);
  });

  for (final mode in ['mobile', 'hosted desktop', 'nested fallback']) {
    testWidgets('$mode detail navigation, live identity and back', (tester) async {
      debugDefaultTargetPlatformOverride = mode == 'mobile'
          ? TargetPlatform.android : TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      // Phone lanes animate a spinner and the detail ticks every second, so
      // pumpAndSettle never settles; bounded pumps cover the transitions.
      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      var lanes = [lane()];
      var closed = false;
      final rootKey = GlobalKey<NavigatorState>();
      final localKey = GlobalKey<NavigatorState>();
      final request = ShellPanelRequest(
        purpose: ShellPanelPurpose.lanes, id: '', client: null,
        builder: (_, close) => LanesScreen(liveLanes: () => lanes, onClose: close),
      );
      late BuildContext entry;
      await tester.pumpWidget(MaterialApp(
        navigatorKey: rootKey,
        home: Builder(builder: (context) {
          entry = context;
          return const Scaffold(body: Text('Outer home'));
        }),
      ));
      Navigator.of(entry).push(MaterialPageRoute<void>(builder: (_) {
        if (mode == 'hosted desktop') {
          return ShellPanelScope(
            open: (_) async => null,
            child: ShellPanelBody(request: request, onClose: () => closed = true),
          );
        }
        if (mode == 'nested fallback') {
          return Navigator(
            key: localKey,
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) =>
                LanesScreen(liveLanes: () => lanes, onClose: () => closed = true)),
          );
        }
        return LanesScreen(liveLanes: () => lanes);
      }));
      await settle();
      final title = mode == 'hosted desktop' ? 'Delegated lanes' : 'Lanes';
      // Exactly one title: the host's in a panel, the screen's own otherwise.
      expect(find.text(title),
          mode == 'mobile' ? findsWidgets : findsOneWidget);
      expect(find.text('This session · 1 working'), findsOneWidget);
      expect(find.text('In progress · 1'), findsNothing);
      expect(find.text('Handoff'), findsNothing);
      await tester.tap(find.text('Worker'));
      await settle();
      expect(find.byType(LaneDetailScreen), findsOneWidget);
      expect(find.text('Lanes'), findsNothing);
      final detailTexts = mode == 'mobile'
          ? ['Full handoff', 'Current activity', 'Historical activity']
          : [
              'Full handoff',
              'Full report',
              'Full error',
              'Current activity',
              'Historical activity',
            ];
      for (final text in detailTexts) {
        expect(find.text(text), findsWidgets);
      }
      final nested = mode == 'hosted desktop' ? request.navigatorKey : localKey;
      if (mode != 'mobile') {
        expect(nested.currentState!.canPop(), isTrue);
        expect(closed, isFalse);
      }
      lanes = [lane(id: 'other', title: 'Wrong lane'),
        lane(title: 'Updated worker', status: 'failed', report: 'Updated report')];
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Updated worker'), findsWidgets);
      // The phone detail hides the report body for failed lanes.
      expect(find.text('Updated report'),
          mode == 'mobile' ? findsNothing : findsOneWidget);
      expect(find.text('Wrong lane'), findsNothing);
      expect(find.text(mode == 'mobile' ? 'Failed' : 'failed'), findsOneWidget);
      lanes = [];
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Lane unavailable'), findsOneWidget);
      lanes = [lane(title: 'Restored worker', status: 'completed')];
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Restored worker'), findsWidgets);
      if (mode == 'mobile') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip('Back'));
      }
      await settle();
      // Exactly one title: the host's in a panel, the screen's own otherwise.
      expect(find.text(title),
          mode == 'mobile' ? findsWidgets : findsOneWidget);
      expect(
          find.text(mode == 'mobile' ? 'This session' : 'This session · 1 done'),
          findsWidgets);
      expect(find.byType(LaneDetailScreen), findsNothing);
      expect(closed, isFalse);
      if (mode != 'mobile') expect(nested.currentState!.canPop(), isFalse);
      if (mode == 'hosted desktop') {
        expect(find.byTooltip('Back'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
        return;
      }
      if (mode == 'mobile') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip('Back'));
      }
      await settle();
      if (mode == 'mobile') {
        expect(find.text('Outer home'), findsOneWidget);
      } else {
        expect(closed, isTrue);
      }
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
