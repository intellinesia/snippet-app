import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_list_model.dart';
import 'package:snippet/models.dart';

final _now = DateTime(2026, 12, 18, 15); // a Friday
int _at(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

SessionInfo _s(String id,
        {DateTime? at,
        String status = 'idle',
        String? agent,
        String by = 'human',
        bool settled = false,
        Map<String, dynamic>? attention}) =>
    SessionInfo.fromJson({
      'id': id,
      'title': id,
      'status': status,
      'folder': '/w/repo',
      'last_active': _at(at ?? _now),
      if (agent != null) 'agent_id': agent,
      'managed_by': by,
      if (settled) 'settled': true,
      if (attention != null) 'attention': attention,
    });

CoordinationAgent _a(String id,
        {String? said, List<Map<String, dynamic>>? asks, int needs = 0}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name': id.toUpperCase(),
      'handle': id,
      'kind': id == 'lead' ? 'lead' : 'agent',
      if (asks != null) 'needs_you_items': asks,
      if (needs > 0) 'needs_you': needs,
    }).withLastMessage(said == null
        ? null
        : AgentLastMessage(text: said, fromUser: false, at: _now));

GroupSummary _g(String id, List<String> agents) => GroupSummary.fromJson({
      'id': id,
      'title': 'Group $id',
      'members': [
        for (final a in agents) {'kind': 'agent', 'id': a}
      ],
      'last_event_at': _now.toUtc().toIso8601String(),
      'last_message': {
        'from_kind': 'agent',
        'from_id': agents.first,
        'body': 'hello'
      },
    });

List<String> _keys(Iterable<DeskItem> items) => [for (final i in items) i.key];

void main() {
  test('a finished session not looked at yet reads as unread until opened', () {
    SessionInfo done(bool back) => SessionInfo.fromJson(
        {'id': 'd', 'title': 'd', 'folder': '/w', 'came_back': back});
    final fresh = deskItems(sessions: [done(true)]).single;
    expect((fresh.unread, fresh.unreadWords), (true, 'Unread'));
    expect(deskItems(sessions: [done(true).markSeen()]).single.unread, isFalse);
    expect(deskItems(sessions: [done(false)]).single.unreadWords, '');
  });

  test('sections run needs you, pinned, working, then by day, each item once',
      () {
    final items = deskItems(
      sessions: [
        _s('old', at: DateTime(2026, 9, 14)),
        _s('lastYear', at: DateTime(2025, 12, 30)),
        _s('monday', at: DateTime(2026, 12, 14, 9)),
        _s('yesterday', at: DateTime(2026, 12, 17, 23, 59)),
        _s('today', at: DateTime(2026, 12, 18, 0, 1)),
        _s('busy', status: 'running'),
        _s('ask', status: 'waiting_for_input'),
        _s('pinnedAndBusy', status: 'running'),
      ],
      pinnedAt: (i) => i is SessionInfo && i.id == 'pinnedAndBusy' ? 1 : null,
    );
    expect({
      for (final s in deskSections(items, _now))
        s.label: [for (final i in s.items) i.title]
    }, {
      'Needs you': ['ask'],
      'Pinned': ['pinnedAndBusy'],
      'Working': ['busy'],
      'Earlier today': ['today'],
      'Yesterday': ['yesterday'],
      'Monday': ['monday'],
      '14 September': ['old'],
      '30 December 2025': ['lastYear'],
    });
  });

  test('pinned entries run by last activity, not by when they were pinned', () {
    final items = deskItems(
      sessions: [
        _s('older', at: DateTime(2026, 12, 14)),
        _s('newer', at: DateTime(2026, 12, 17)),
      ],
      pinnedAt: (i) => (i as SessionInfo).id == 'older' ? 2 : 1,
    );
    final pinned = deskSections(items, _now).single;
    expect(pinned.label, 'Pinned');
    expect([for (final i in pinned.items) i.title], ['newer', 'older']);
  });

  test('filters split chats from sessions, and Running and Mine narrow them',
      () {
    final items = deskItems(
      sessions: [
        _s('mine'),
        _s('theirs', by: 'agent', status: 'running'),
        _s('parked', settled: true),
        _s('lead'),
      ],
      agents: [_a('duke', said: 'done'), _a('silent')],
      groups: [
        _g('g', ['duke'])
      ],
    );
    List<String> keys(DeskFilter f,
            [DeskSessionsOnly o = DeskSessionsOnly.every]) =>
        _keys(deskFiltered(items, filter: f, only: o));
    expect(keys(DeskFilter.all), ['session:mine', 'session:theirs']);
    // Every agent is listed under Agents, with or without a chat yet.
    expect(keys(DeskFilter.chats), ['group:g', 'agent:duke', 'agent:silent']);
    expect(keys(DeskFilter.sessions),
        ['session:mine', 'session:theirs', 'session:parked']);
    expect(keys(DeskFilter.sessions, DeskSessionsOnly.running),
        ['session:theirs']);
    expect(keys(DeskFilter.sessions, DeskSessionsOnly.mine),
        ['session:mine', 'session:parked']);
    expect(items.firstWhere((i) => i.group != null).preview, 'DUKE: hello');
  });

  test('a face keeps its own sessions, and its chat under Chats', () {
    final items = deskItems(
      sessions: [_s('d', agent: 'duke'), _s('a', agent: 'acra'), _s('x')],
      agents: [_a('duke', said: 'hi'), _a('acra', said: 'hi')],
      groups: [
        _g('g', ['duke', 'acra'])
      ],
    );
    expect(_keys(deskFiltered(items, face: 'agent:duke')), ['session:d']);
    expect(_keys(deskFiltered(items, face: 'group:g')),
        ['session:d', 'session:a']);
    expect(
        _keys(deskFiltered(items,
            filter: DeskFilter.chats, face: 'agent:duke')),
        ['agent:duke']);
  });

  test("an agent's desk and settled sessions are never listed", () {
    expect([
      for (final s in [
        _s('w/open', agent: 'divine'),
        _s('w/parked', agent: 'divine', settled: true),
        _s('inbox-divine', agent: 'divine'),
        _s('lead'),
      ])
        if (deskListed(s)) s.id
    ], ['w/open']);
  });

  test('an ask shows once, on the session, group or chat it belongs to', () {
    final items = deskItems(
      sessions: [
        _s('s', status: 'waiting_for_input', agent: 'duke'),
        _s('quiet', status: 'waiting_for_input', agent: 'acra'),
      ],
      agents: [
        _a('duke', asks: [
          {'kind': 'session_question', 'session_id': 's'}
        ]),
        _a('acra', asks: [
          {'kind': 'task_review', 'task_id': 't'},
          {'kind': 'session_question', 'thread_id': 'g'},
        ]),
        _a('old', needs: 2),
      ],
      groups: [
        _g('g', ['acra'])
      ],
    );
    final needs = deskFiltered(items, filter: DeskFilter.needsYou);
    expect({
      for (final i in needs) i.key: i.ask!.act
    }, {
      'session:s': DeskAct.open,
      'group:g': DeskAct.answer,
      'agent:acra': DeskAct.review,
      'agent:old': DeskAct.answer,
    });
  });

  test('an ask is only called a question when it is one', () {
    String reason(Map<String, dynamic>? attention) => deskSessionAsk(
        _s('s', attention: attention, status: 'waiting_for_input')).reason;
    expect(reason({'type': 'approval', 'text': 'Run: ls', 'command': 'ls'}),
        'Needs your approval');
    expect(reason({'type': 'approval', 'text': 'Edit a.dart'}),
        'Needs your approval');
    expect(reason({'type': 'question', 'text': 'Which?'}),
        'Asked you a question');
    expect(reason(null), 'Waiting for you');
  });

  test('the list decides an approval only when it can show all of it', () {
    DeskAct act(Map<String, dynamic>? attention, {String status = 'idle'}) =>
        deskSessionAsk(_s('s', attention: attention, status: status)).act;
    expect(
        act({
          'type': 'approval',
          'tool': 'bash',
          'text': 'Run: ls',
          'command': 'ls'
        }),
        DeskAct.decide);
    for (final (text, command, tool) in [
      ('git push…', 'git push…', 'bash'),
      ('uses vault secret(s) [TOKEN] — gh pr list', 'gh pr list', 'bash'),
      ('⚠ new custom tool `ship` — runs: ./ship', './ship', 'ship'),
      ('example.com', '', 'web'),
    ]) {
      expect(
          act({
            'type': 'approval',
            'tool': tool,
            'text': text,
            if (command.isNotEmpty) 'command': command,
          }),
          DeskAct.review,
          reason: text);
    }
    expect(act({'type': 'approval'}), DeskAct.review);
    expect(act({'type': 'question', 'text': 'Which?'}), DeskAct.answer);
    expect(act(null, status: 'in_review'), DeskAct.review);
    expect(act(null, status: 'failed'), DeskAct.open);
  });

  test('held rows keep their place through a refresh', () {
    DeskItem i(String key, [String preview = '']) =>
        DeskItem(key: key, title: key, preview: preview);
    final held = [
      DeskSection('Working', [i('a'), i('b')]),
      DeskSection('Yesterday', [i('c'), i('d')]),
    ];
    final fresh = [
      DeskSection('Needs you', [i('n')], needsYou: true),
      DeskSection('Working', [i('c'), i('new'), i('b')]),
      DeskSection('Earlier today', [i('a', 'done')]),
    ];
    final now = deskHeldSections(held, fresh);
    expect([
      for (final s in now) (s.label, [for (final x in s.items) x.key].join(' '))
    ], [
      ('Needs you', 'n'),
      ('Working', 'new a b'),
      ('Yesterday', 'c'),
    ]);
    expect(now[1].items[1].preview, 'done');
  });
}
