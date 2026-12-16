import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/agents_home.dart';
import 'package:snippet/screens/mobile_home/lead_phone.dart';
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

SessionInfo _session(String agent, int agoS,
        {bool running = false, bool delegated = false}) =>
    SessionInfo.fromJson({
      'id': 's-$agent${delegated ? '-d' : ''}',
      'title': '$agent work',
      'agent_id': agent,
      'status': running || delegated ? 'running' : 'idle',
      'running': running || delegated,
      if (delegated) 'owner_agent_id': 'lead',
      if (delegated) 'worker_agent_id': agent,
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


Finder _rowsKeyed(String prefix) => find.byWidgetPredicate((w) =>
    w is MkIndexRow &&
    (w.key as ValueKey?)?.value.toString().startsWith(prefix) == true);

List<String> _rowIds(WidgetTester t, String prefix) => [
      for (final e in _rowsKeyed(prefix).evaluate())
        (e.widget.key! as ValueKey<String>).value.substring(prefix.length)
    ];

void main() {
  const workers = ['ana', 'bo', 'cy', 'di'];

  testWidgets('idle Lead stays first in Recent above more recent workers',
      (tester) async {
    final opened = await _pump(tester, agents: [
      _agent('lead', lead: true),
      for (final w in workers) _agent(w)
    ], sessions: [
      for (final (i, w) in workers.indexed) _session(w, 60 * (i + 1)),
    ]);
    expect(find.text('lead'), findsOneWidget);
    final rows = find.byWidgetPredicate((w) =>
        w is MkIndexRow &&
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
    final opened = await _pump(tester, agents: [
      _agent('lead', lead: true),
      for (final w in more) _agent(w)
    ], sessions: [
      for (final (i, w) in more.indexed)
        _session(w, 600 * (i + 1), running: true),
      _session('lead', 5, running: true),
    ]);
    expect(find.text('lead'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-recent-lead')), findsNothing);
    final ids = _rowIds(tester, 'home-working-');
    expect(ids.first, 'lead');
    expect(ids.length, 4);
    await tester.tap(find.text('lead'));
    expect(opened, ['lead-session']);
    debugDefaultTargetPlatformOverride = null;
  });
  Iterable<String> gridIds(WidgetTester tester) =>
      _rowIds(tester, 'home-working-');

  testWidgets('delegating: the hero card is Lead\'s only surface on All',
      (tester) async {
    final opened = await _pump(tester, agents: [
      _agent('lead', lead: true),
      for (final w in workers) _agent(w)
    ], sessions: [
      _session('ana', 30, delegated: true),
      for (final (i, w) in workers.skip(1).indexed) _session(w, 60 * (i + 2)),
    ]);
    expect(find.byType(LeadHomeCard), findsOneWidget);
    expect(find.byKey(const ValueKey('home-recent-lead')), findsNothing);
    expect(gridIds(tester), isNot(contains('lead')));
    expect(find.text('lead'), findsNothing);
    await tester.tap(find.byType(LeadHomeCard));
    expect(opened, ['lead-session']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'delegating while Lead works: no Lead tile on All, tile on Working',
      (tester) async {
    await _pump(tester, agents: [
      _agent('lead', lead: true),
      for (final w in workers) _agent(w)
    ], sessions: [
      _session('ana', 30, delegated: true),
      _session('lead', 5, running: true),
    ]);
    expect(find.byType(LeadHomeCard), findsOneWidget);
    expect(gridIds(tester), isNot(contains('lead')));
    expect(find.byKey(const ValueKey('home-recent-lead')), findsNothing);
    await tester.tap(find.descendant(
        of: find.byWidgetPredicate((w) => w is MkFilterGroup),
        matching: find.textContaining('Working')));
    await tester.pump();
    expect(find.byType(LeadHomeCard), findsNothing);
    expect(gridIds(tester).first, 'lead');
    debugDefaultTargetPlatformOverride = null;
  });
}
