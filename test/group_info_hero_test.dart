import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/agent_cluster.dart';
import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/models.dart';
import 'package:snippet/widgets.dart';

import 'hm_pump.dart';

class _C extends DaemonClient {
  _C() : super('http://127.0.0.1:9', 'tok');
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        for (final i in ['a1', 'a2'])
          CoordinationAgent.fromJson(
              {'id': i, 'display_name': 'Agent $i', 'handle': i}),
      ];
}

GroupSummary _group(List<String> agents) => GroupSummary.fromJson({
      'id': 'g1',
      'title': 'Harness Improvements',
      'created_at': '2026-11-30T10:00:00Z',
      'members': [
        {'kind': 'human', 'id': 'me'},
        for (final a in agents) {'kind': 'agent', 'id': a},
      ],
    });

Finder get _hero => find.byKey(const ValueKey('group-info-hero'));

Finder _inHero(Finder f) => find.descendant(of: _hero, matching: f);

void main() {
  for (final w in hmWidths) {
    for (final s in hmScales) {
      hmSpec('multi-agent hero is the group face and count at $w x $s',
          (t) async {
        await hmPump(
            t, GroupInfoPanel(client: _C(), group: _group(['a1', 'a2'])), w, s,
            h: 1400);
        await t.pump(const Duration(milliseconds: 200));
        hmExpectTargets(t);
        final cluster = _inHero(find.byType(AgentCluster));
        expect(cluster, findsOneWidget);
        expect(t.widget<AgentMochi>(_inHero(find.byType(AgentMochi))).agentId,
            'a1');
        expect(_inHero(find.text('3')), findsOneWidget);
        expect(
            _inHero(find
                .byWidgetPredicate((x) => x is AppIcon && x.name == 'users')),
            findsNothing);
        final r = t.getRect(cluster);
        expect(r.size, const Size(64, 64));
        expect(r.center.dx, closeTo(w / 2, 0.01));
        // The badge's text stays inside its disc at any text scale.
        final badge = t.getRect(_inHero(find.text('3')));
        expect(badge.right, lessThanOrEqualTo(w));
        expect(badge.height, lessThanOrEqualTo(20));
        expect(find.bySemanticsLabel('Add member'), findsOneWidget);
      });
    }
  }

  hmSpec('one agent shows its own face without a badge', (t) async {
    await hmPump(t, GroupInfoPanel(client: _C(), group: _group(['a1'])), 393, 1,
        h: 1400);
    await t.pump(const Duration(milliseconds: 200));
    expect(t.widget<AgentDisc>(_inHero(find.byType(AgentDisc))).id, 'a1');
    expect(_inHero(find.text('2')), findsNothing);
  });

  hmSpec('no known agent keeps the people glyph', (t) async {
    await hmPump(t, GroupInfoPanel(client: _C(), group: _group([])), 393, 1,
        h: 1400);
    await t.pump(const Duration(milliseconds: 200));
    expect(_inHero(find.byType(AgentMochi)), findsNothing);
    expect(
        _inHero(
            find.byWidgetPredicate((x) => x is AppIcon && x.name == 'users')),
        findsOneWidget);
  });
}
