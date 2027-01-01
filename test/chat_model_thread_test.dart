import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/canvas_ask_card.dart';
import 'package:snippet/chat/model/classify_thread.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/models.dart';
import 'package:snippet/open_threads/chase_card.dart';
import 'package:snippet/screens/agent_questions_card.dart';
import 'package:snippet/screens/agent_thread_cards.dart';

// Fixtures for the thread classifier, derived from today's filters and card
// pick in agent_messaging.dart, group_messaging.dart and agent_thread_cards.

var _seq = 0;
CoordinationEvent _ev(
  Map<String, dynamic> payload, {
  String actorKind = 'agent',
  String actorId = 'astra',
  String eventType = 'message',
  String id = '',
  int minute = 0,
}) {
  _seq++;
  return CoordinationEvent.fromJson({
    'event_id': id.isEmpty ? 'e$_seq' : id,
    'sequence': _seq,
    'event_type': eventType,
    'actor_kind': actorKind,
    'actor_id': actorId,
    'payload': payload,
    'created_at': DateTime.utc(2026, 12, 15, 9, minute).toIso8601String(),
  });
}

final _human = _ev({'body': 'hi'}, actorKind: 'human', actorId: 'local');
final _reaction = _ev({'reaction': '+1', 'target': 'e1'},
    actorKind: 'human', actorId: 'local');
final _ack = _ev({'body': 'Got it', 'auto': 'ack'});
final _protocol = _ev({'body': '<desk_events>x</desk_events>'});
final _echo = _ev({'body': 'q\n→ a', 'auto': 'answer'},
    actorKind: 'human', actorId: 'local');
final _question = _ev({
  'body': 'q',
  'question': {'text': 'Which?'}
});
final _questions = _ev({
  'question': {
    'questions': [
      {'question': 'A?'}
    ]
  }
});
final _deskApproval = _ev({
  'approval': {'session': 's1', 'approval_id': 'ap1', 'summary': 'rm'}
});
final _approval = _ev({
  'approval': {'summary': 'rm'}
});
final _taskResult = _ev({
  'task_result': {'status': 'done', 'summary': 'ok'}
});
final _tools = _ev({
  'tool_activity': [
    {'tool': 'bash'}
  ]
});
final _artifact = _ev({
  'artifact': {'id': 'a1', 'title': 'Plan'}
});
final _audio = _ev({
  'attachment': {'kind': 'audio', 'url': '/a.m4a'}
});
final _canvas = _ev({
  'body': 'pick',
  'canvas_id': 'c1',
  'prompt': 'Choose',
  'options': ['a', 'b']
});
final _taskOld = _ev({'body': 'started', 'task_id': 't1'}, minute: 1);
final _taskNew = _ev({'body': 'progress', 'task_id': 't1'}, minute: 2);
final _forwarded = _ev({
  'body': 'see this',
  'forwarded_from': {
    'text': 'original words',
    'actor_kind': 'human',
    'thread_id': 'group:x'
  }
}, minute: 3);
final _choices = _ev({
  'body': 'pick one',
  'choices': ['yes', 'no']
}, minute: 4);
final _verdict = _ev({'verdict': 'approved', 'by': 'human', 'task_id': 't2'},
    eventType: 'task.verdict', minute: 5);
final _lease = _ev({'from_agent_id': 'astra', 'to_agent_id': 'acra'},
    eventType: 'task.lease_transferred', minute: 6);
final _chase = _ev({
  'body': 'Still open from earlier:',
  'attention_post': true,
  'open_threads': {
    'v': 1,
    'items': [
      {'id': 'lt-1', 'cycle': 1, 'version': 2, 'title': 'Ship the doc'}
    ]
  }
}, minute: 7);
final _plainA = _ev({'body': 'one'}, minute: 30);
final _plainB = _ev({'body': 'two'}, minute: 31);

final _all = [
  _human, _reaction, _ack, _protocol, _echo, _question, _questions, //
  _deskApproval, _approval, _taskResult, _tools, _artifact, _audio, _canvas,
  _taskOld, _taskNew, _forwarded, _choices, _verdict, _lease, _plainA,
  _plainB,
];

String _name(String id) => id.toUpperCase();

void main() {
  _runsAcrossTime();
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('verdict shows its title and reason, not internal ids', () {
    final event = _ev({
      'verdict': 'sent_back',
      'by': 'human',
      'task_title': 'Upload',
      'reason': 'Missing receipt',
      'task_id': 't-123'
    }, eventType: 'task.verdict');
    expect(threadSystemText(event, _name),
        'You sent back Upload: Missing receipt');
    final old = _ev({
      'verdict': 'sent_back',
      'by': 'human',
      'findings_count': 2,
      'task_id': 't-123'
    }, eventType: 'task.verdict');
    expect(threadSystemText(old, _name),
        'You sent back the task: 2 review findings');
  });

  test('card precedence', () {
    ThreadCardKind? k(CoordinationEvent e, {bool desktop = true}) =>
        threadCardKind(e, events: _all, desktop: desktop);
    expect(k(_human), isNull);
    expect(k(_question), ThreadCardKind.question);
    expect(k(_questions), ThreadCardKind.questions);
    expect(k(_deskApproval), ThreadCardKind.deskApproval);
    expect(k(_approval), ThreadCardKind.approval);
    expect(k(_taskResult), ThreadCardKind.taskResult);
    expect(k(_tools), ThreadCardKind.toolActivity);
    expect(k(_artifact), ThreadCardKind.artifact);
    expect(k(_audio), ThreadCardKind.audio);
    expect(k(_canvas), ThreadCardKind.canvasAsk);
    expect(k(_canvas, desktop: false), isNull);
    expect(k(_taskOld), isNull);
    expect(k(_taskNew), ThreadCardKind.taskThread);
    expect(k(_chase), ThreadCardKind.openThreads);
    // Earlier payload keys win over later ones.
    final both = _ev({
      'artifact': {'id': 'a'},
      'question': {'text': 'q'},
      'task_result': {'status': 'done'},
    });
    expect(k(both), ThreadCardKind.artifact);
  });

  for (final desktop in [true, false]) {
    test(
        'card pick matches agentThreadEventCard '
        '(${desktop ? 'desktop' : 'phone'})', () {
      debugDefaultTargetPlatformOverride =
          desktop ? TargetPlatform.linux : TargetPlatform.android;
      final client = DaemonClient('http://127.0.0.1:9090', 'tok');
      const typed = {
        ThreadCardKind.canvasAsk: CanvasAskCard,
        ThreadCardKind.questions: AgentQuestionsCard,
        ThreadCardKind.deskApproval: DeskApprovalCard,
        ThreadCardKind.taskResult: TaskResultCard,
        ThreadCardKind.openThreads: OpenThreadChaseCard,
      };
      for (final e in [..._all, _chase]) {
        if (e.actorKind == 'human') continue;
        final card = agentThreadEventCard(e,
            client: client, agentId: 'astra', events: _all);
        final kind = threadCardKind(e, events: _all, desktop: desktop);
        expect(card != null, kind != null, reason: e.payload.toString());
        final want = typed[kind];
        if (want != null) expect(card.runtimeType, want);
        if (kind == ThreadCardKind.toolActivity) {
          expect(card.runtimeType.toString(), '_ToolActivityCard');
        }
        if (kind == ThreadCardKind.taskThread) {
          expect(card.runtimeType.toString(), '_TaskThreadCard');
        }
      }
    });
  }

  test('DM rows: acks are system lines; echoes, verdicts and passed turns hide', () {
    final view = classifyThread(
        _all, const ThreadCtx(surface: ThreadSurface.dm, desktop: true));
    expect(view.items.map((i) => i.event), [
      _human, _ack, _question, _questions, _deskApproval, _approval, //
      _taskResult, _tools, _artifact, _audio, _canvas, _taskOld, _taskNew,
      _forwarded, _choices, _plainA, _plainB,
    ]);
    expect(view.items.map((i) => i.kind), [
      ThreadItemKind.plain,
      ThreadItemKind.system,
      for (var i = 0; i < 9; i++) ThreadItemKind.card,
      ThreadItemKind.plain,
      ThreadItemKind.card,
      ThreadItemKind.forwarded,
      ThreadItemKind.choice,
      ThreadItemKind.plain,
      ThreadItemKind.plain,
    ]);
    final system = {
      for (final i in view.items.whereType<ThreadSystemLine>()) i.event: i.text
    };
    expect(system, {_ack: 'Got it'});
    expect(view.indexOf(_ack.eventId), 1);
    expect(view.indexOf(_forwarded.eventId), 13);
  });

  test('group rows: system lines, and empty bodies hide', () {
    final view = classifyThread(
        _all,
        const ThreadCtx(
            surface: ThreadSurface.group, desktop: true, agentName: _name));
    final items = view.items;
    expect(items.map((i) => i.event), [
      _human, _ack, _question, _questions, _deskApproval, _approval, //
      _taskResult, _tools, _artifact, _audio, _canvas, _taskOld, _taskNew,
      _forwarded, _choices, _plainA, _plainB,
    ]);
    final system = {
      for (final i in items.whereType<ThreadSystemLine>()) i.event: i.text
    };
    expect(system, {_ack: 'Got it'});
  });

  test('a verdict after an update leaves the task its line', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final done = _ev({'verdict': 'approved', 'by': 'human', 'task_id': 't1'},
        eventType: 'task.verdict', minute: 3);
    final view = classifyThread([_taskOld, _taskNew, done],
        const ThreadCtx(surface: ThreadSurface.group, desktop: true));
    expect([for (final i in view.items) i.kind],
        [ThreadItemKind.plain, ThreadItemKind.card]);
    expect(
        agentThreadEventCard(_taskNew,
            client: DaemonClient('http://127.0.0.1:9090', 'tok'),
            agentId: 'astra',
            events: [_taskOld, _taskNew, done]),
        isNotNull);
  });

  test('runs: same sender within five minutes, broken by cards and choices',
      () {
    final view = classifyThread(
        [_forwarded, _choices, _plainA, _plainB, _human],
        const ThreadCtx(surface: ThreadSurface.dm, desktop: true));
    expect(view.items.map((i) => (i.first, i.last)), [
      (true, true),
      (true, true),
      (true, false),
      (false, true),
      (true, true),
    ]);
    expect(
        view.items.map((i) => i.gapBefore), [false, false, true, false, true]);
  });

  test('forwarded quote is structured; body text stays plain', () {
    final view = classifyThread([_forwarded],
        const ThreadCtx(surface: ThreadSurface.dm, desktop: true));
    final m = view.items.single as ThreadMessage;
    expect(m.text, 'see this');
    expect((m.forwarded!.from, m.forwarded!.place, m.forwarded!.text),
        ('you', 'group', 'original words'));
    expect(_forwarded.body, startsWith('*Forwarded from you in a group*'));
    final typed = _ev({'body': '*Forwarded from x*\n\n> y'});
    final plain = classifyThread(
        [typed], const ThreadCtx(surface: ThreadSurface.dm, desktop: true));
    expect(plain.items.single.kind, ThreadItemKind.plain);
  });

  test('step status agrees with the failure predicate', () {
    final steps = [
      const ToolStep(tool: 'bash', args: {'command': 'ls'}),
      const ToolStep(
          tool: 'bash', args: {'command': 'ls'}, result: {'exit_code': 0}),
      const ToolStep(
          tool: 'bash', args: {'command': 'ls'}, result: {'exit_code': 2}),
      const ToolStep(tool: 'read_file', result: {'status': 'error'}),
      const ToolStep(tool: 'bash', args: {
        'command': 'flutter test | tail'
      }, result: {
        'exit_code': 0,
        'stdout': '00:04 +3 -1: Some tests failed.'
      }),
    ];
    for (final s in steps) {
      expect(stepStatus(s) == StepStatus.failed, stepFailed(s));
    }
    expect(steps.map((s) => stepStatus(s)), [
      StepStatus.running,
      StepStatus.done,
      StepStatus.failed,
      StepStatus.failed,
      StepStatus.failed,
    ]);
    expect(stepStatus(steps.first, live: false), StepStatus.pending);
  });

  test('artifacts in a row from one agent: one stack, name and time once', () {
    final a = [
      for (final (i, k) in ['image', 'html', 'markdown'].indexed)
        _ev({
          'artifact': {'id': 'art$i', 'title': 'A$i', 'kind': k, 'version': 1}
        }, minute: 1)
    ];
    final text = _ev({'body': 'Here they are.'}, minute: 2);
    final lone = _ev({
      'artifact': {'id': 'art9', 'title': 'Last', 'kind': 'code'}
    }, minute: 2);
    final view = classifyThread([...a, text, lone],
        const ThreadCtx(surface: ThreadSurface.dm, desktop: true));
    // A picture or page stays in the sender's run: one name and time.
    expect([for (final i in view.items) i.first], [true, false, false, false, false]);
    expect(view.stacks[a.first.eventId], a);
    expect(view.stacks[lone.eventId], [lone]);
    expect(view.inStack(a[1]), isTrue);
    expect(view.inStack(text), isFalse);
    // The phone groups them the same way, as one row of tiles.
    final phone = classifyThread([...a],
        const ThreadCtx(surface: ThreadSurface.dm, desktop: false));
    expect(phone.stacks[a.first.eventId], a);
  });

  test('in a group, one agent\'s artifacts sent as separate messages are one '
      'stack under one name, time and face', () {
    final a = [
      for (final (i, k) in ['image', 'markdown', 'html'].indexed)
        _ev({
          'body': '',
          'artifact': {'id': 'g$i', 'title': 'G$i', 'kind': k, 'version': 1}
        }, eventType: 'group_message', actorId: 'sashy', minute: 13)
    ];
    final text = _ev({'body': 'Please pick one.'},
        eventType: 'group_message', actorId: 'sashy', minute: 14);
    final view = classifyThread([...a, text],
        const ThreadCtx(surface: ThreadSurface.group, desktop: true));
    expect([for (final i in view.items) i.first], [true, false, false, false]);
    expect(view.stacks[a.first.eventId], a);
  });
}

// One speaker's messages are one run, however long between them, and a
// quiet line folded into the round icons does not break it.
void _runsAcrossTime() {
  test('one agent\u2019s messages stay one run across time and quiet lines', () {
    final events = [
      _ev({'body': 'Understood.'}, actorId: 'acra', minute: 0),
      _ev({'body': 'Duke joined the chat', 'kind': 'system'},
          actorId: 'duke', minute: 2),
      _ev({'body': 'Here is the contract.'}, actorId: 'acra', minute: 5),
      _ev({'body': 'Progress, not done yet.'}, actorId: 'acra', minute: 25),
      _ev({'body': 'Thanks'}, actorKind: 'human', actorId: 'local', minute: 26),
      _ev({'body': 'On it.'}, actorId: 'acra', minute: 27),
    ];
    final view = classifyThread(
        events, const ThreadCtx(surface: ThreadSurface.group, desktop: true));
    final firsts = [
      for (final i in view.items)
        if (i is ThreadMessage) (i.text, i.first)
    ];
    expect(firsts, [
      ('Understood.', true),
      ('Here is the contract.', false),
      ('Progress, not done yet.', false),
      ('Thanks', true),
      ('On it.', true),
    ]);
  });
}
