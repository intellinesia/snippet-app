import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/chat/lane_lines.dart' show LaneNotesFold;

// Quiet lines one after another in a chat fold into one line.

CoordinationEvent _ev(String id, int seq, String kind, Map<String, dynamic> p,
        {String actor = 'snippet', String thread = 'thread', int min = 0}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': thread,
      'sequence': seq,
      'actor_kind': kind,
      'actor_id': kind == 'human' ? 'local' : actor,
      'idempotency_key': 'k-$id',
      'created_at':
          DateTime(2026, 12, 31, 13, 10 + min, seq).toIso8601String(),
      'payload': p,
    });

List<CoordinationEvent> _events(String thread) => [
      _ev('m1', 1, 'human', {'body': 'Where are we on approval routing?'},
          thread: thread),
      _ev('m2', 2, 'agent', {'body': 'Checking the PR-only path now.'},
          thread: thread, min: 1),
      _ev('s1', 3, 'agent', {'body': 'Duke joined the chat', 'kind': 'system'},
          thread: thread, min: 2),
      _ev('s2', 4, 'agent', {'body': 'Acra restarted and is back', 'kind': 'system'},
          thread: thread, min: 2),
      _ev('s3', 5, 'agent', {'body': 'Acra passed the turn to Duke', 'kind': 'handoff'},
          thread: thread, min: 3),
      _ev('m3', 6, 'agent', {'body': 'The PR-only path works for every repo but one.'},
          thread: thread, min: 4),
      _ev('s4', 7, 'agent', {'body': 'Duke left the chat', 'kind': 'system'},
          thread: thread, min: 5),
      _ev('m4', 8, 'human', {'body': 'Which one?'}, thread: thread, min: 6),
    ];

class _Client extends DaemonClient {
  _Client(this.direct, this.group) : super('https://daemon.invalid', 't');
  final List<CoordinationEvent> direct;
  final List<CoordinationEvent> group;
  final _hub = DeviceEventHub.local();
  @override
  DeviceEventHub get deviceEvents => _hub;
  @override
  Future<DirectThreadPage> agentThreadPage({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int? beforeSequence,
    bool latest = false,
    int limit = 100,
  }) async =>
      DirectThreadPage(events: direct);
  @override
  Future<List<CoordinationEvent>> groupEvents(String id,
          {int after = 0, int limit = 100}) async =>
      group;
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'snippet', 'display_name': 'Acra'}),
        CoordinationAgent.fromJson({'id': 'duke', 'display_name': 'Duke'}),
      ];
  @override
  Future<List<InboxEntry>> agentInbox(String agentId,
          {String? contains, String? kind, int? before, int limit = 50}) async =>
      const [];
  @override
  Future<void> markAgentThreadRead(
      {required String peerId,
      String actorKind = 'human',
      String actorId = 'local'}) async {}
}

GroupSummary get _group => GroupSummary.fromJson({
      'id': 'group:g1',
      'title': 'Approvals',
      'members': [
        {'kind': 'human', 'id': 'local'},
        {'kind': 'agent', 'id': 'snippet'},
        {'kind': 'agent', 'id': 'duke'},
      ],
      'lead': 'snippet',
      'created_at': '2026-12-01T00:00:00Z',
    });

Future<void> _pump(WidgetTester t, Widget child, {required bool desk}) async {
  debugDefaultTargetPlatformOverride =
      desk ? TargetPlatform.macOS : TargetPlatform.iOS;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = desk ? const Size(1200, 1600) : const Size(393, 1600);
  await t.pumpWidget(MaterialApp(theme: buildAppTheme(), home: child));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  SharedPreferences.setMockInitialValues({});
  for (final desk in [true, false]) {
    for (final group in [true, false]) {
      testWidgets(
          'quiet lines fold in a ${group ? 'group' : 'DM'} on '
          '${desk ? 'desktop' : 'the phone'}', (t) async {
        addTearDown(t.view.reset);
        final c = _Client(_events('thread'), _events('group:g1'));
        await _pump(
            t,
            group
                ? GroupThreadScreen(client: c, group: _group)
                : AgentThreadScreen(
                    client: c, agentId: 'snippet', agentName: 'Acra'),
            desk: desk);
        // Three in a row are one line; the one on its own shows as itself.
        expect(find.byType(LaneNotesFold), findsOneWidget);
        expect(find.textContaining('3 updates', findRichText: true),
            findsOneWidget);
        expect(find.text('Duke joined the chat'), findsNothing);
        expect(find.text('Duke left the chat'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('lane-fold-words')));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        for (final line in [
          'Duke joined the chat',
          'Acra restarted and is back',
          'Acra passed the turn to Duke',
        ]) {
          expect(find.text(line), findsOneWidget, reason: line);
        }
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
