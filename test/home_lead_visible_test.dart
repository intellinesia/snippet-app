import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/agents_home.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/theme.dart';

CoordinationAgent _agent(String id, {bool lead = false}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name': id,
      'handle': id,
      'status': 'active',
      if (lead) 'kind': 'lead',
    });

final _nowS = DateTime.now().millisecondsSinceEpoch ~/ 1000;

SessionInfo _session(String agent, int agoS, {bool running = false}) =>
    SessionInfo.fromJson({
      'id': 's-$agent',
      'title': '$agent work',
      'agent_id': agent,
      'status': running ? 'running' : 'idle',
      'running': running,
      'last_active': _nowS - agoS,
    });

Future<List<String>> _pump(WidgetTester tester,
    {required List<SessionInfo> sessions,
    required List<CoordinationAgent> agents}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(393, 1400);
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

void main() {
  const workers = ['ana', 'bo', 'cy', 'di'];

  testWidgets('idle Lead stays first in Recent above more recent workers',
      (tester) async {
    final opened = await _pump(tester,
        agents: [_agent('lead', lead: true), for (final w in workers) _agent(w)],
        sessions: [
          for (final (i, w) in workers.indexed) _session(w, 60 * (i + 1)),
        ]);
    expect(find.text('lead'), findsOneWidget);
    final rows = find.byWidgetPredicate((w) =>
        w is MarkRow &&
        (w.key as ValueKey?)?.value.toString().startsWith('home-recent-') ==
            true);
    final ids = [
      for (final e in rows.evaluate())
        (e.widget.key! as ValueKey<String>).value.substring(12)
    ];
    // Lead first, then the three most recent workers; the oldest drops off.
    expect(ids, ['lead', 'ana', 'bo', 'cy']);
    await tester.tap(find.text('lead'));
    expect(opened, ['lead-session']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('working Lead is the first Working tile past the four-tile cut',
      (tester) async {
    final more = [...workers, 'ed', 'fi'];
    final opened = await _pump(tester,
        agents: [_agent('lead', lead: true), for (final w in more) _agent(w)],
        sessions: [
          for (final (i, w) in more.indexed)
            _session(w, 600 * (i + 1), running: true),
          _session('lead', 5, running: true),
        ]);
    expect(find.text('lead'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-recent-lead')), findsNothing);
    final grid = find.byType(AgentGrid);
    expect(grid, findsOneWidget);
    final cards = tester.widget<AgentGrid>(grid).cards;
    expect(cards.first.agent.id, 'lead');
    expect(cards.length, 4);
    await tester.tap(find.text('lead'));
    expect(opened, ['lead-session']);
    debugDefaultTargetPlatformOverride = null;
  });
}
