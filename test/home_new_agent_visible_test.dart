import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/agents_home.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/theme.dart';

CoordinationAgent _agent(String id, {String? name, bool lead = false}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name': name ?? id,
      'handle': id,
      'status': 'active',
      if (lead) 'kind': 'lead',
    });

final _nowS = DateTime.now().millisecondsSinceEpoch ~/ 1000;

SessionInfo _session(String agent, int agoS) => SessionInfo.fromJson({
      'id': 's-$agent',
      'title': '$agent work',
      'agent_id': agent,
      'status': 'idle',
      'running': false,
      'last_active': _nowS - agoS,
    });

Future<List<String>> _pump(WidgetTester tester,
    {required List<SessionInfo> sessions,
    required List<CoordinationAgent> agents}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(393, 1600);
  addTearDown(tester.view.reset);
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  final opened = <String>[];
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: QuietHomeScreen(
        sessions: sessions,
        agents: agents,
        onOpenSession: (_) {},
        onOpenSessions: () {},
        onSettings: () {},
        onSearch: () {},
        onOpenAgent: (a) => opened.add(a.id),
        onOpenLead: () => opened.add('lead-session'),
      ),
    ),
  ));
  await tester.pump();
  return opened;
}

List<String> _recentIds(WidgetTester tester) => [
      for (final e in find
          .byWidgetPredicate((w) =>
              w is MkIndexRow &&
              (w.key as ValueKey?)
                      ?.value
                      .toString()
                      .startsWith('home-recent-') ==
                  true)
          .evaluate())
        (e.widget.key! as ValueKey<String>).value.substring(12)
    ];

void main() {
  const older = ['ana', 'bo', 'cy'];

  testWidgets('a new zero-activity agent shows on the first All view',
      (tester) async {
    // The boss case: Lead, three older idle workers, then Divine created
    // with no sessions, messages or desk presence yet.
    final opened = await _pump(tester, agents: [
      _agent('lead', lead: true),
      for (final w in older) _agent(w),
      _agent('video-director', name: 'Divine'),
    ], sessions: [
      for (final (i, w) in older.indexed) _session(w, 3600 * (i + 1)),
    ]);
    expect(find.text('Divine'), findsOneWidget);
    // The new agent leads the workers (no Lead row on the phone); the oldest
    // active worker moves behind the in-place expander.
    expect(_recentIds(tester), ['video-director', 'ana', 'bo']);
    await tester.tap(find.text('Divine'));
    expect(opened, ['video-director']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('rows past the cut expand in place, none are unreachable',
      (tester) async {
    await _pump(tester, agents: [
      _agent('lead', lead: true),
      for (final w in older) _agent(w),
      _agent('video-director', name: 'Divine'),
    ], sessions: [
      for (final (i, w) in older.indexed) _session(w, 3600 * (i + 1)),
    ]);
    expect(find.text('cy'), findsNothing);
    final more = find.byKey(const ValueKey('home-recent-more'));
    expect(more, findsOneWidget);
    expect(find.text('Show 1 more'), findsOneWidget);
    expect(tester.getSize(more).height, greaterThanOrEqualTo(48));
    await tester.tap(more);
    await tester.pump();
    expect(_recentIds(tester), ['video-director', 'ana', 'bo', 'cy']);
    // The link eases out, then is gone.
    await tester.pump(const Duration(milliseconds: 600));
    expect(more, findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('several new agents keep directory order and stay stable',
      (tester) async {
    final agents = [
      _agent('lead', lead: true),
      _agent('ana'),
      _agent('shop', name: 'Shop'),
      _agent('video-director', name: 'Divine'),
      _agent('bo'),
    ];
    final sessions = [_session('ana', 60), _session('bo', 7200)];
    await _pump(tester, agents: agents, sessions: sessions);
    expect(_recentIds(tester), ['shop', 'video-director', 'ana']);
    await _pump(tester, agents: agents, sessions: sessions);
    expect(_recentIds(tester), ['shop', 'video-director', 'ana']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('three or fewer workers show no expander', (tester) async {
    await _pump(tester, agents: [
      _agent('lead', lead: true),
      _agent('ana'),
      _agent('video-director', name: 'Divine'),
    ], sessions: [
      _session('ana', 60),
    ]);
    expect(_recentIds(tester), ['video-director', 'ana']);
    expect(find.byKey(const ValueKey('home-recent-more')), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
