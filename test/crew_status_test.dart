import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/crew_status.dart';
import 'package:snippet/models.dart';
import 'package:snippet/presence.dart';

SessionInfo s(String id,
        {String? agent,
        String? worker,
        String status = 'idle',
        bool run = false,
        int at = 0,
        Map<String, dynamic>? ask,
        Map<String, dynamic>? lanes}) =>
    SessionInfo.fromJson({
      'id': id,
      'title': id,
      'status': run ? 'running' : status,
      'running': run,
      'last_active': at,
      'agent_id': agent,
      'worker_agent_id': worker,
      if (ask != null) 'attention': ask,
      if (lanes != null) 'lanes': lanes,
    });

CoordinationAgent a(String id, {Map<String, dynamic>? presence}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name': id,
      if (presence != null) 'presence': presence,
    });

void main() {
  presenceCases();
  test('newer idle clears only that session’s cached wait', () {
    final store = PresenceStore(null, () => DateTime.utc(2026, 12, 19));
    addTearDown(store.dispose);
    final agent = a('a', presence: {
      'state': 'waiting',
      'session': 'desk-a',
      'since': DateTime.fromMillisecondsSinceEpoch(1000 * 1000, isUtc: true)
          .toIso8601String(),
    });
    CrewState read() => deriveCrew([agent], const [], presence: store).single.state;
    void frame(String session, String state, int since) => store.handle({
          'kind': 'agent_presence',
          'agent': 'a',
          'session': session,
          'state': state,
          'since': since,
        });
    frame('desk-a', 'idle', 1001);
    expect(read(), CrewState.standingBy);
    frame('desk-a', 'waiting', 999);
    expect(read(), CrewState.standingBy);
    frame('task-a', 'waiting', 1000);
    expect(read(), CrewState.needsYou);
  });

  test('typed pending evidence wins over leftover count and presence', () {
    CoordinationAgent agent(List<Map<String, String>> evidence) =>
        CoordinationAgent.fromJson({
          'id': 'a',
          'needs_you': 7,
          'presence': {'state': 'waiting', 'session': 'desk-a'},
          'needs_you_items': evidence,
        });
    final empty = deriveCrew([agent([])], const [], includeAgentNeedsYou: true);
    expect(empty.single.state, CrewState.standingBy);
    final statusOnly = deriveCrew([agent([])], [
      s('stale-session', agent: 'a', status: 'waiting_for_input'),
    ]);
    expect(statusOnly.single.state, CrewState.standingBy);
    final pending = deriveCrew([
      agent([{'kind': 'desk_question', 'event_id': 'question-2'}])
    ], const []);
    expect(pending.single.line, 'Asked you a question');
    expect(pending.single.agent.nextAttention?.eventId, 'question-2');
  });

  test('chat questions do not put an agent in Needs you', () {
    const ask = {
      'kind': 'desk_question',
      'event_id': 'ask',
      'thread_id': 'direct:agent:a|human:local',
    };
    CoordinationAgent withAttention(List<Map<String, String>> items) =>
        CoordinationAgent.fromJson({
          'id': 'a',
          'needs_you': items.length,
          'needs_you_items': items,
        });
    final quiet = withAttention([ask]);
    expect(deriveCrew([quiet], const []).single.state, CrewState.standingBy);
    expect(quiet.needsYouCount, 0);
    expect(quiet.nextAttention, isNull);
    expect(quiet.questionsIn(ask['thread_id']!).single.eventId, 'ask');
    expect(quiet.questionsIn('another-chat'), isEmpty);

    final mixed = withAttention([
      ask,
      {'kind': 'task_review', 'task_id': 'review-me'},
      {'kind': 'approval', 'session_id': 'approve-me'},
    ]);
    expect(deriveCrew([mixed], const []).single.state, CrewState.needsYou);
    expect(mixed.needsYouCount, 2);
    expect(mixed.nextAttention?.taskId, 'review-me');
  });

  test('status is derived from sessions only', () {
    final crew = deriveCrew([
      a('r'),
      a('w'),
      a('i'),
      a('x')
    ], [
      s('s1',
          agent: 'r',
          status: 'waiting_for_input',
          ask: {'type': 'approval', 'text': 'Run it?'}),
      s('s2', worker: 'w', run: true),
      s('s3', agent: 'i'),
      s('s4', status: 'waiting_for_input'),
    ]);
    expect(crew.map((e) => e.state), [
      CrewState.needsYou,
      CrewState.working,
      CrewState.standingBy,
      CrewState.standingBy,
    ]);
    expect(crew[0].line, 'Run it?');
    expect(crew[0].isApproval, isTrue);
    expect(crew[3].lead, isNull);
    expect(crewSummary(crew), '1 waiting on you · 1 active task');
  });

  test('worker wins over owner and needs-you outranks working', () {
    final crew = deriveCrew([
      a('r'),
      a('o')
    ], [
      s('s1', agent: 'o', worker: 'r', run: true),
      s('s2', agent: 'r', status: 'waiting_for_input', at: 5),
    ]);
    expect(crew[0].state, CrewState.needsYou);
    expect(crew[0].sessions.map((x) => x.id), ['s2', 's1']);
    expect(crew[0].extra, 1);
    expect(crew[1].state, CrewState.standingBy);
  });

  test('a running lane counts as working while inactive lanes do not', () {
    final crew = deriveCrew([
      a('w'),
      a('i')
    ], [
      s('lane-live', worker: 'w', lanes: {
        'running': 1,
        'items': [
          {'id': 'lane-1', 'title': 'Review', 'status': 'running'},
        ],
      }),
      s('lane-idle', worker: 'i', lanes: {
        'running': 0,
        'items': [
          {'id': 'lane-2', 'title': 'Old review', 'status': 'completed'},
        ],
      }),
    ]);

    expect(crew[0].state, CrewState.working);
    expect(crew[0].line, 'lane-live');
    expect(crew[1].state, CrewState.standingBy);
  });

  test('running lanes count for their lane worker as well as the owner', () {
    final crew = deriveCrew([
      a('owner'),
      a('lane-worker'),
    ], [
      s('delegated', worker: 'owner', lanes: {
        'running': 1,
        'items': [
          {'id': 'lane-1', 'title': 'Review', 'agent': 'lane-worker'},
        ],
      }),
    ]);

    expect(crew.map((e) => e.state), [CrewState.working, CrewState.working]);
    expect(crew[1].sessions.single.id, 'delegated');
  });

  test('needs-you outranks a running lane', () {
    final crew = deriveCrew([
      a('w')
    ], [
      s('ask-first',
          worker: 'w',
          status: 'waiting_for_input',
          ask: {'type': 'question', 'text': 'Continue?'},
          lanes: {'running': 2, 'items': const []}),
    ]).single;

    expect(crew.state, CrewState.needsYou);
    expect(crew.line, 'Continue?');
  });

  test('working desk presence alone does not count as work', () {
    final now = DateTime.now().toUtc().toIso8601String();
    final agent = a('w', presence: {
      'state': 'working',
      'detail': 'Triaging the desk',
      'session': 'inbox-w',
      'since': now,
    });

    final crew = deriveCrew([agent], [s('old-chat', agent: 'w')]).single;

    expect(crew.state, CrewState.standingBy);
    expect(crew.line, isNot('Triaging the desk'));
  });

  test('presence-only needs-you does not invent an untitled session', () {
    final now = DateTime.now().toUtc().toIso8601String();
    final agent = a('w', presence: {
      'state': 'waiting',
      'detail': 'May I ship it?',
      'session': 'inbox-w',
      'since': now,
    });

    final crew = deriveCrew([agent], const []).single;

    expect(crew.state, CrewState.needsYou);
    expect(crew.line, 'May I ship it?');
  });

  test('idle and stale presence do not count as work', () {
    final now = DateTime.now().toUtc();
    final idle = a('i', presence: {
      'state': 'idle',
      'session': 'inbox-i',
      'since': now.toIso8601String(),
    });
    final stale = a('s', presence: {
      'state': 'working',
      'detail': 'Old work',
      'session': 'inbox-s',
      'since': now.subtract(const Duration(minutes: 11)).toIso8601String(),
    });
    final blocked = a('b', presence: {
      'state': 'blocked',
      'detail': 'Blocked on credentials',
      'session': 'inbox-b',
      'since': now.toIso8601String(),
    });

    final crew = deriveCrew([idle, stale, blocked], const []);

    expect(crew.map((e) => e.state), [
      CrewState.standingBy,
      CrewState.standingBy,
      CrewState.needsYou,
    ]);
  });

  test('waiting desk presence outranks working evidence', () {
    final now = DateTime.now().toUtc().toIso8601String();
    final agent = a('w', presence: {
      'state': 'waiting',
      'detail': 'May I ship it?',
      'session': 'inbox-w',
      'since': now,
    });

    final crew = deriveCrew([agent], [s('run', agent: 'w', run: true)]).single;

    expect(crew.state, CrewState.needsYou);
  });

  test('realtime waiting reaches a desk missing from the session list', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1010 * 1000);
    final presence = PresenceStore(null, () => now)
      ..handle({
        'kind': 'agent_presence',
        'agent': 'w',
        'session': 'inbox-w',
        'state': 'waiting',
        'detail': 'user',
        'since': 1005,
      });

    final crew = deriveCrew([a('w')], const [], presence: presence).single;

    expect(crew.state, CrewState.needsYou);
  });
}

void presenceCases() {
  final now = DateTime.fromMillisecondsSinceEpoch(1010 * 1000);
  PresenceStore store(Map<String, dynamic> f) => PresenceStore(null, () => now)
    ..handle({'kind': 'agent_presence', 'agent': 'w', 'since': 1005, ...f});

  test('tool presence never replaces the session title', () {
    final p = store({'session': 's2', 'state': 'tool', 'detail': 'bash'});
    final e =
        deriveCrew([a('w')], [s('s2', worker: 'w', run: true)], presence: p)
            .single;
    expect(e.line, 's2');
  });

  test('waiting on user presence makes the agent needsYou', () {
    final p = store({'session': 's2', 'state': 'waiting', 'detail': 'user'});
    final e =
        deriveCrew([a('w')], [s('s2', worker: 'w', run: true)], presence: p)
            .single;
    expect(e.state, CrewState.needsYou);
  });

  test('without presence the line is the session title', () {
    final e = deriveCrew([a('w')], [s('s2', worker: 'w', run: true)]).single;
    expect(e.line, 's2');
  });
}
