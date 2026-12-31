import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/artifact_stack.dart' show PhoneArtifactRow;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/screens/agent_thread_cards.dart';
import 'package:snippet/screens/artifact_viewer.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/screens/tasks/task_detail_screen.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/transcript.dart';
import 'package:snippet/widgets.dart';

CoordinationEvent _ev(
  int n,
  String kind,
  String body, [
  Map<String, dynamic> extra = const {},
]) =>
    CoordinationEvent.fromJson({
      'event_id': 'e$n',
      'sequence': n,
      'actor_kind': kind,
      'idempotency_key': 'k$n',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'payload': {'body': body, ...extra},
    });

class _VerdictCall {
  _VerdictCall(this.taskId, this.verdict, this.findings, this.revision);
  final int? revision;
  final String taskId;
  final String verdict;
  final List<String> findings;
}

class _Client extends DaemonClient {
  _Client(
    this.thread, {
    this.artifactList = const [],
    Map<String, TaskItem>? tasksById,
  })  : tasksMap = tasksById ?? {},
        super('https://daemon.invalid', 'test-token');
  List<CoordinationEvent> thread;
  final List<ArtifactInfo> artifactList;
  final Map<String, TaskItem> tasksMap;
  List<SessionInfo> sessionList = const [];
  final Map<String, int> getTaskCalls = {};
  final List<_VerdictCall> verdicts = [];
  Object? verdictError;
  int sessionsCalls = 0;
  int threadPageCalls = 0;
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async {
    sessionsCalls++;
    return sessionList;
  }

  @override
  Future<List<CoordinationEvent>> agentThread({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int limit = 100,
  }) async =>
      thread;

  @override
  Future<DirectThreadPage> agentThreadPage({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int? beforeSequence,
    bool latest = false,
    int limit = 100,
  }) async {
    threadPageCalls++;
    return DirectThreadPage(events: thread);
  }

  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => artifactList;

  @override
  Future<TaskItem> getTask(String id) async {
    getTaskCalls[id] = (getTaskCalls[id] ?? 0) + 1;
    final t = tasksMap[id];
    if (t == null) throw Exception('no task $id');
    return t;
  }

  @override
  Future<TaskStatus> submitTaskVerdict(
    String taskId,
    String verdict, [
    List<String> findings = const [],
    int? checklistRevision,
  ]) async {
    verdicts.add(_VerdictCall(taskId, verdict, findings, checklistRevision));
    final err = verdictError;
    if (err != null) throw err;
    final next =
        verdict == 'approve' ? TaskStatus.done : TaskStatus.inProgress;
    final cur = tasksMap[taskId];
    if (cur != null) {
      tasksMap[taskId] = cur.movedTo(next);
    }
    return next;
  }
}

Future< _Client> _open(
  WidgetTester t,
  List<CoordinationEvent> thread, {
  List<ArtifactInfo> artifacts = const [],
  Map<String, TaskItem>? tasksById,
  _Client? client,
}) async {
  t.view.physicalSize = const Size(390, 844) * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final c = client ??
      _Client(thread, artifactList: artifacts, tasksById: tasksById);
  await t.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: AgentThreadScreen(
        client: c,
        agentId: 'growth',
        agentName: 'Growth',
      ),
    ),
  );
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  return c;
}

SessionInfo _deskSession(Map<String, dynamic> attention,
        {String status = 'waiting_for_input'}) =>
    SessionInfo.fromJson({
      'id': 'inbox-growth',
      'agent_id': 'growth',
      'title': 'Growth inbox',
      'status': status,
      'running': status == 'running',
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      if (attention.isNotEmpty) 'attention': attention,
    });

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('daemonRelativeUrl resolves relative path with base URL and token', () {
    final client = DaemonClient('https://daemon.invalid:8443', 'sec-tok');
    expect(
      daemonRelativeUrl(client, '/artifacts/s/abc/memo.m4a'),
      'https://daemon.invalid:8443/artifacts/s/abc/memo.m4a?token=sec-tok',
    );
    expect(
      daemonRelativeUrl(client, '/artifacts/raw?sig=xyz'),
      'https://daemon.invalid:8443/artifacts/raw?sig=xyz&token=sec-tok',
    );
  });

  testWidgets('audio payload renders a voice note over one line of its transcript',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await _open(t, [
      _ev(1, 'agent', 'Voice transcript fallback', {
        'attachment': {
          'kind': 'audio',
          'url': '/artifacts/s/signed-123/memo.m4a',
          'duration_ms': 5000,
          'transcript': 'Here is my quick voice update.',
        },
      }),
    ]);

    expect(find.byType(AudioTranscriptCard), findsNothing);
    expect(find.byType(VoiceNote), findsOneWidget);
    // The words close to one line under the player.
    expect(find.text('Here is my quick voice update.'), findsOneWidget);
    expect(find.text('0:05'), findsOneWidget);
    expect(find.bySemanticsLabel('Play voice note'), findsOneWidget);
    expect(find.byType(ChatBubble), findsNothing);
    final note = t.widget<VoiceNote>(find.byType(VoiceNote));
    expect(
      note.url,
      'https://daemon.invalid/artifacts/s/signed-123/memo.m4a?token=test-token',
    );
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'artifact payload shows as a phone tile and opens the viewer',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const info = ArtifactInfo(
      id: 'art-7',
      title: 'Harness Map',
      kind: 'markdown',
      caption: 'System overview',
      versions: [
        ArtifactVersion(
          n: 2,
          createdAt: 1700000000,
          entry: 'index.md',
          source: '/tmp/index.md',
          url: '/artifacts/s/sig/index.md',
        ),
      ],
    );
    await _open(
      t,
      [
        _ev(1, 'agent', 'Shared artifact', {
          'artifact': {
            'session': 'sess-1',
            'id': 'art-7',
            'title': 'Harness Map',
            'version': 2,
            'url': '/artifacts/s/sig/index.md',
            'kind': 'markdown',
          },
        }),
      ],
      artifacts: const [info],
    );

    // The phone shows it as one tile at full width, the document's name in
    // a small label on it.
    expect(find.byType(PhoneArtifactRow), findsOneWidget);
    expect(find.text('Harness Map'), findsOneWidget);
    expect(find.byType(ChatBubble), findsNothing);

    await t.tap(find.text('Harness Map'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(ArtifactViewer), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'question payload lists choices read-only and marks answer when present',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await _open(t, [
      _ev(1, 'agent', 'Pick a strategy', {
        'question': {
          'text': 'Which deployment target should we use?',
          'kind': 'single_choice',
          'choices': [
            {
              'value': 'staging',
              'label': 'Staging cluster',
              'description': 'Safe preview environment',
            },
            {
              'value': 'prod',
              'label': 'Production cluster',
              'description': 'Live traffic',
            },
          ],
        },
        'answer': 'staging',
      }),
    ]);

    expect(find.text('Which deployment target should we use?'), findsOneWidget);
    expect(find.text('Staging cluster'), findsOneWidget);
    expect(find.text('Safe preview environment'), findsOneWidget);
    expect(find.text('Production cluster'), findsOneWidget);
    expect(find.text('Chosen'), findsOneWidget);
    expect(find.text('Question \u00b7 Answered'), findsOneWidget);
    expect(find.byType(ChatBubble), findsNothing);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'approval and tool activity payloads render compact and expandable cards',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await _open(t, [
      _ev(1, 'agent', 'Approval needed', {
        'approval': {
          'command': 'git status --short',
          'summary': 'Check working tree',
          'status': 'approved',
        },
      }),
      _ev(2, 'agent', 'Tools ran', {
        'tool_activity': [
          {'name': 'read_file', 'summary': 'lib/models.dart', 'status': 'ok'},
          {'name': 'bash', 'summary': 'flutter analyze', 'status': 'ok'},
          {
            'name': 'change_files',
            'summary': 'lib/widgets.dart',
            'status': 'ok'
          },
        ],
      }),
    ]);

    expect(find.text('git status --short'), findsOneWidget);
    expect(find.text('Ran a command'), findsOneWidget);
    expect(find.text('Approved'), findsOneWidget);

    expect(
      find.textContaining('Growth · 3 tool calls · 3 completed',
          findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Show'), findsOneWidget);
    expect(find.byType(DenseToolRow), findsNothing);

    await t.tap(find.text('Show'));
    await t.pump();
    expect(find.byType(DenseToolRow), findsNWidgets(3));
    expect(find.textContaining('Read lib/models.dart', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('flutter analyze', findRichText: true),
        findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('agent DM keeps ordinary quotes distinct from drafts and unavailable parents', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await _open(t, [
        _ev(1, 'agent', '> Fatal: build failed', {'reply_to': 'outside-page'}),
        _ev(2, 'agent', '> This can go in your reply.', {'is_draft': true}),
      ]);
      expect(find.text('Draft message'), findsOneWidget);
      expect(find.text('Use draft'), findsOneWidget);
      expect(find.text('Post to group'), findsNothing);
      expect(find.text('Original message unavailable'), findsOneWidget);
      expect(find.text('Original message deleted'), findsNothing);
      await t.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('unsuccessful edits never count as completed work', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await _open(t, [_ev(1, 'agent', 'Tools', {'tool_activity': [
        {'name': 'change_files', 'status': 'failed'},
        {'name': 'change_files', 'status': 'running'},
        {'name': 'change_files', 'status': 'error', 'error': {'code': 'policy_rejected'}},
        {'name': 'change_files'},
      ]})]);
      expect(find.textContaining('1 failed, 1 pending, 1 skipped, 1 without a result', findRichText: true), findsOneWidget);
      expect(find.textContaining('edited', findRichText: true), findsNothing);
      await t.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('plain body uses a user bubble and an agent bubble',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await _open(t, [
      _ev(1, 'human', 'Can you check the logs?'),
      _ev(2, 'agent', 'All clear, no errors found.'),
    ]);

    // Variant C: both sides bubble; the agent's sits left, yours right.
    expect(find.byType(ChatBubble), findsNWidgets(2));
    expect(find.text('Can you check the logs?'), findsOneWidget);
    expect(find.text('All clear, no errors found.'), findsOneWidget);
    final mine = t.widget<ChatBubble>(find.ancestor(
        of: find.text('Can you check the logs?'),
        matching: find.byType(ChatBubble)));
    expect(mine.mine, isTrue);
    final theirs = t.widget<ChatBubble>(find.ancestor(
        of: find.text('All clear, no errors found.'),
        matching: find.byType(ChatBubble)));
    expect(theirs.mine, isFalse);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'task card renders only on latest event for taskId, approves and hides buttons',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final task = TaskItem.fromJson({
      'id': 't-100',
      'title': 'XDR+ISE demo: fix TTS acronyms',
      'description': 'Fix voiceover pronunciation',
      'status': 'in_review',
      'created_at': DateTime.now()
          .toUtc()
          .subtract(const Duration(hours: 30))
          .toIso8601String(),
      'updated_at': DateTime.now()
          .toUtc()
          .subtract(const Duration(hours: 30))
          .toIso8601String(),
    });
    final client = await _open(
      t,
      [
        _ev(1, 'agent', 'Started working on it.', {'about_task': 't-100'}),
        _ev(2, 'agent', 'v5 delivered: ISE spoken as Ice.',
            {'about_task': 't-100'}),
      ],
      tasksById: {'t-100': task},
    );

    // Earlier event is an agent bubble; the latest is the task's line with
    // the agent's words in their own bubble under it.
    expect(find.byType(ChatBubble), findsNWidgets(2));
    expect(find.text('Started working on it.'), findsOneWidget);
    expect(find.text('v5 delivered: ISE spoken as Ice.'), findsOneWidget);
    expect(find.text('XDR+ISE demo: fix TTS acronyms'), findsOneWidget);
    expect(find.text('In review'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Send back'), findsOneWidget);
    expect(client.getTaskCalls['t-100'], 1);

    await t.tap(find.text('Approve'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));

    expect(client.verdicts, hasLength(1));
    expect(client.verdicts.single.taskId, 't-100');
    expect(client.verdicts.single.verdict, 'approve');
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Send back'), findsNothing);
    expect(find.text('Done'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'task card send back opens sheet, submits changes, and shows 409 inline',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final task = TaskItem.fromJson({
      'id': 't-101',
      'title': 'Refine onboarding copy',
      'checklist': {
        'revision': 9,
        'items': [{'id': 'copy', 'text': 'Edit copy', 'status': 'done'}],
      },
      'status': 'in_review',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    final client = _Client(
      [
        _ev(1, 'agent', 'Ready for review.', {'task_id': 't-101'}),
      ],
      tasksById: {'t-101': task},
    )..verdictError =
        const TaskVerdictConflict('task `t-101` is done, not in_review');

    await _open(t, client.thread, client: client);

    expect(find.text('Refine onboarding copy'), findsOneWidget);
    await t.tap(find.text('Send back'));
    await t.pumpAndSettle();

    // A desk edit arrives while the review sheet is open: the card reloads,
    // but the proposed verdict must still refer to the reviewer's snapshot.
    client.tasksMap['t-101'] = TaskItem.fromJson({
      'id': 't-101',
      'title': 'Refine onboarding copy',
      'status': 'in_review',
      'checklist': {
        'revision': 10,
        'items': [{'id': 'extra', 'text': 'Check links', 'status': 'pending'}],
      }
    });
    client.deviceEvents.add({
      'kind': 'coordination_event',
      'event': {
        'event_type': 'task.checklist_updated',
        'payload': {'task_id': 't-101'},
      }
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    await t.pump();
    expect(find.text('Check links'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'Fix typo in paragraph 2');
    await t.pump();
    await t.tap(find.text('Send back').last);
    await t.pumpAndSettle();

    expect(client.verdicts, hasLength(1));
    expect(client.verdicts.single.verdict, 'changes');
    expect(client.verdicts.single.findings, ['Fix typo in paragraph 2']);
    expect(client.verdicts.single.revision, 9);
    expect(find.text('task `t-101` is done, not in_review'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop keeps the finding when sending back fails', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final client = _Client(
      [
        _ev(1, 'agent', 'Ready for review.', {'task_id': 't-102'}),
      ],
      tasksById: {
        't-102': TaskItem.fromJson(
            {'id': 't-102', 'title': 'Tidy copy', 'status': 'in_review'})
      },
    )..verdictError = Exception('offline');
    await _open(t, client.thread, client: client);

    await t.tap(find.text('Send back'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Fix the title');
    await t.pump();
    await t.tap(find.text('Send back').last);
    await t.pumpAndSettle();
    expect(find.text("Couldn't send it back. Your note is kept."),
        findsOneWidget);

    client.verdictError = const TaskVerdictConflict('stale');
    await t.tap(find.text('Send back'));
    await t.pumpAndSettle();
    expect(find.text('Fix the title'), findsOneWidget);
    await t.tap(find.text('Send back').last);
    await t.pumpAndSettle();
    // The task moved on, so nothing is sent again until you decide.
    expect(client.verdicts, hasLength(2));
    expect(find.text('This task changed. Check it, then decide again.'),
        findsOneWidget);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('opening the newest card keeps its top still', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final code = [for (var i = 0; i < 30; i++) 'line$i();'].join('\n');
    await _open(t, [
      for (var i = 1; i < 12; i++) _ev(i, 'agent', 'Message $i.\n\nMore.', {}),
      _ev(12, 'agent', '```dart\n$code\n```', {}),
    ]);
    final card = find.byType(FoldCard).last;
    final top = t.getTopLeft(card).dy;
    await t.tapAt(t.getTopLeft(card) + const Offset(60, 20));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 30));
      expect(t.getTopLeft(card).dy, closeTo(top, 1), reason: 'frame $i');
    }
    expect(t.getSize(card).height, greaterThan(400));
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('missing task falls back to rendering event as bubble',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await _open(t, [
      _ev(1, 'agent', 'Fallback message body', {'about_task': 'missing-id'}),
    ]);

    expect(find.byType(ChatBubble), findsOneWidget);
    expect(find.text('Fallback message body'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  test('agentThreadEventCard dispatches payload keys in spec priority order',
      () {
    final client = DaemonClient('https://daemon.invalid', 'tok');
    final ev = _ev(1, 'agent', 'text', {
      'attachment': {'kind': 'audio', 'url': '/artifacts/a.m4a'},
      'artifact': {'id': 'x', 'title': 'Art'},
      'question': {'text': 'Q?'},
      'approval': {'summary': 'S', 'status': 'pending'},
      'tool_activity': [
        {'name': 'bash', 'summary': 'ls', 'status': 'ok'},
      ],
    });
    final card = agentThreadEventCard(ev, client: client, agentId: 'growth');
    expect(card, isA<VoiceNote>());
  });

  testWidgets('desk-forwarded approval names its session and offers decisions',
      (tester) async {
    final e = _ev(1, 'agent', 'Run cargo test', {
      'kind': 'approval',
      'auto': 'approval',
      'context': 'Needs the full suite before the PR.',
      'approval': {
        'session': 's1',
        'session_title': 'Fix login',
        'task_id': 't1',
        'task_title': 'Auth cleanup',
        'tool': 'bash',
        'summary': 'cargo test',
        'approval_id': '3:2026-11-13',
      },
    });
    final card = agentThreadEventCard(e,
        client: _Client(const []), agentId: 'builder');
    expect(card, isA<DeskApprovalCard>());
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: card!)));
    expect(find.text('Waiting for approval · t1 · Auth cleanup · Fix login'),
        findsOneWidget);
    expect(find.text('Needs the full suite before the PR.'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Deny'), findsOneWidget);
  });

  testWidgets('a desktop approval card shows the whole command, or Review',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    Future<void> pump(String command) => tester.pumpWidget(MaterialApp(
            home: Scaffold(
                body: SingleChildScrollView(
          child: agentThreadEventCard(
              _ev(1, 'agent', 'Run', {
                'kind': 'approval',
                'approval': {
                  'session': 's1',
                  'tool': 'bash',
                  'summary': 'git add',
                  'command': command,
                  'approval_id': '3:x',
                },
              }),
              client: _Client(const []),
              agentId: 'builder'),
        ))));
    final lines = [for (var i = 0; i < 20; i++) 'git add file$i'].join('\n');
    await pump(lines);
    expect(find.text('Approve'), findsOneWidget);
    expect(tester.widget<SelectableText>(find.byType(SelectableText)).maxLines,
        isNull);

    await pump('$lines…');
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Review'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  group('live desk asks', () {
    testWidgets(
        'desk approval is docked in agent chat and approves its inbox session',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final ch = _WsChannel();
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        Timer(const Duration(milliseconds: 10),
            () => ch.incoming.add('{"wire":"snapshot"}'));
        return ch;
      };
      addTearDown(() => DaemonClient.wsConnector = null);
      final client = _Client(const [])
        ..sessionList = [
          _deskSession({
            'type': 'approval',
            'tool': 'bash',
            'text':
                'uses vault secret(s) [TEST_VAULT_KEY] — TEST_VAULT_KEY="\$TEST_VAULT_KEY" snippet tool message.send to=human',
            'command':
                'TEST_VAULT_KEY="\$TEST_VAULT_KEY" snippet tool message.send to=human',
          }),
        ];
      await _open(t, const [], client: client);

      expect(find.text('Approve'), findsOneWidget);
      expect(find.text('Deny'), findsOneWidget);
      expect(find.text('TEST_VAULT_KEY'), findsWidgets);
      final allowY = t.getTopLeft(find.text('Approve')).dy;
      final composerY = t.getTopLeft(find.byType(TextField).last).dy;
      expect(allowY, lessThan(composerY));

      await t.tap(find.text('Approve'));
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(seconds: 2));
      final sent = jsonDecode(ch.sent.single as String) as Map;
      expect(sent['kind'], 'approve');
      expect(sent['via'], 'desk');
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a relayed pending desk approval is not duplicated', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final thread = [
        _ev(1, 'agent', 'Run flutter test', {
          'approval': {
            'session': 'inbox-growth',
            'tool': 'bash',
            'summary': 'flutter test',
            'approval_id': '9:2026-12-07',
          },
        }),
      ];
      final client = _Client(thread)
        ..sessionList = [
          _deskSession({
            'type': 'approval',
            'id': '9:2026-12-07',
            'tool': 'bash',
            'text': 'flutter test',
          }),
        ];
      await _open(t, thread, client: client);

      expect(find.text('Approve'), findsOneWidget);
      expect(find.text('Deny'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a stale relayed approval does not hide a newer live ask',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final thread = [
        _ev(1, 'agent', 'Run flutter test', {
          'approval': {
            'session': 'inbox-growth',
            'tool': 'bash',
            'summary': 'flutter test',
            'approval_id': '8:2026-12-07',
          },
        }),
      ];
      final client = _Client(thread)
        ..sessionList = [
          _deskSession({
            'type': 'approval',
            'id': '9:2026-12-07',
            'tool': 'bash',
            'text': 'flutter test',
          }),
        ];
      await _open(t, thread, client: client);

      expect(find.text('Approve'), findsNWidgets(2));
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('simple desk question answers in agent chat', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final ch = _WsChannel();
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        Timer(const Duration(milliseconds: 10),
            () => ch.incoming.add('{"wire":"snapshot"}'));
        return ch;
      };
      addTearDown(() => DaemonClient.wsConnector = null);
      final client = _Client(const [])
        ..sessionList = [
          _deskSession({
            'type': 'question',
            'text': 'Which deployment target?',
            'choices': [
              {'label': 'Staging', 'value': 'staging'},
              {'label': 'Production', 'value': 'prod'},
            ],
          }),
        ];
      await _open(t, const [], client: client);

      expect(find.text('Which deployment target?'), findsOneWidget);
      await t.tap(find.text('Staging'));
      await t.pump();
      await t.tap(find.text('Answer Staging'));
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(seconds: 2));
      final sent = jsonDecode(ch.sent.single as String) as Map;
      expect(sent['kind'], 'answer');
      expect(sent['value'],
          'Which deployment target?\n→ Staging');
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('multi-question desk ask deep-links instead of partial actions',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final client = _Client(const [])
        ..sessionList = [
          _deskSession({
            'type': 'question',
            'text': 'Which deployment target?',
            'more': 1,
          }),
        ];
      await _open(t, const [], client: client);

      expect(find.text('Answer in the desk session'), findsOneWidget);
      expect(find.text('Open desk'), findsOneWidget);
      expect(find.textContaining('+1 more question in the desk session'),
          findsOneWidget);
      expect(find.text('Send'), findsNothing);
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('resolved desk ask disappears after session refresh', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final client = _Client(const [])
        ..sessionList = [
          _deskSession({'type': 'approval', 'tool': 'bash', 'text': 'flutter test'}),
        ];
      await _open(t, const [], client: client);
      expect(find.text('Approve'), findsOneWidget);
      final calls = client.sessionsCalls;

      client.sessionList = [
        _deskSession(const {}, status: 'running'),
      ];
      client.deviceEvents.add({
        'kind': 'session',
        'session': 'inbox-growth',
        'status': 'running',
      });
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();

      expect(client.sessionsCalls, greaterThan(calls));
      expect(find.text('Approve'), findsNothing);
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  });

  testWidgets('in-review desk state without an ask is not docked', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client(const [])
      ..sessionList = [
        _deskSession(const {}, status: 'in_review'),
      ];
    await _open(t, const [], client: client);

    expect(find.text('Approve'), findsNothing);
    expect(find.text('Open desk'), findsNothing);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'task_result renders in direct agent thread and goes to its task',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await _open(t, [
      _ev(1, 'agent', 'Done', {
        'task_result': {
          'task_id': 't-1',
          'title': 'Index docs',
          'status': 'done',
          'summary': 'Indexed **42** pages.',
          'session_id': 'sess-idx',
        },
      }),
      _ev(2, 'agent', 'Blocked', {
        'task_result': {
          'task_id': 't-2',
          'title': 'Push release',
          'status': 'blocked',
          'summary': 'Needs signing key.',
          'session_id': 'sess-rel',
        },
      }),
      _ev(3, 'agent', 'Failed', {
        'task_result': {
          'task_id': 't-3',
          'title': 'Run suite',
          'status': 'failed',
          'summary': '2 assertions failed.',
          'session_id': 'sess-fail',
        },
      }),
    ]);

    expect(find.byType(TaskResultCard), findsNWidgets(3));
    expect(find.textContaining('Index docs'), findsOneWidget);
    expect(find.textContaining('Push release'), findsOneWidget);
    expect(find.textContaining('Run suite'), findsOneWidget);

    expect(find.textContaining('Done'), findsOneWidget);
    expect(find.textContaining('Blocked'), findsOneWidget);
    expect(find.textContaining('Failed'), findsOneWidget);

    await t.tap(find.textContaining('Push release'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(t.widget<TaskDetailScreen>(find.byType(TaskDetailScreen)).taskId,
        't-2');

    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  group('DeskApprovalCard outcomes', () {
    CoordinationEvent approvalEv({
      String eventId = 'e-app',
      String threadId = 'dm:human:local:agent:builder',
      Map<String, dynamic>? outcome,
    }) =>
        CoordinationEvent.fromJson({
          'event_id': eventId,
          'thread_id': threadId,
          'sequence': 1,
          'actor_kind': 'agent',
          'actor_id': 'builder',
          'idempotency_key': 'k-$eventId',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'payload': {
            'body': 'Run cargo test',
            'approval': {
              'session': 's1',
              'session_title': 'Fix login',
              'task_id': 't1',
              'task_title': 'Auth cleanup',
              'tool': 'bash',
              'summary': 'cargo test',
              'approval_id': '3:2026-11-13',
              if (outcome != null) 'outcome': outcome,
            },
          },
        });

    testWidgets('live card renders buttons without network probe and updates optimistically per widget',
        (t) async {
      final ch = _WsChannel();
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        Timer(const Duration(milliseconds: 10),
            () => ch.incoming.add('{"wire":"snapshot"}'));
        return ch;
      };
      addTearDown(() => DaemonClient.wsConnector = null);

      final client = _Client(const []);
      final e1 = approvalEv(eventId: 'e-app-1');
      final e2 = approvalEv(eventId: 'e-app-2');
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Column(
            children: [
              DeskApprovalCard(
                key: const ValueKey('c1'),
                event: e1,
                approval: e1.payload['approval'] as Map,
                client: client,
              ),
              DeskApprovalCard(
                key: const ValueKey('c2'),
                event: e2,
                approval: e2.payload['approval'] as Map,
                client: client,
              ),
            ],
          ),
        ),
      ));
      await t.pump();

      expect(client.sessionsCalls, 0);
      expect(find.text('Approve'), findsNWidgets(2));
      expect(find.text('Deny'), findsNWidgets(2));

      await t.tap(find.descendant(
        of: find.byKey(const ValueKey('c1')),
        matching: find.text('Approve'),
      ));
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(seconds: 2));

      final sent = jsonDecode(ch.sent.single as String) as Map;
      expect(sent['kind'], 'approve');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('c1')),
          matching: find.textContaining('Approved'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('c2')),
          matching: find.text('Approve'),
        ),
        findsOneWidget,
      );
    });

    for (final c in [
      (state: 'approved', label: 'Approved'),
      (state: 'denied', label: 'Declined'),
      (state: 'outdated', label: 'No longer waiting on this'),
    ]) {
      testWidgets('renders stored outcome ${c.state} with no network call',
          (t) async {
        final client = _Client(const []);
        final ev = approvalEv(
          outcome: {'state': c.state, 'at': '2026-11-15T12:00:00Z'},
        );
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: DeskApprovalCard(
              event: ev,
              approval: ev.payload['approval'] as Map,
              client: client,
            ),
          ),
        ));
        await t.pump();

        expect(client.sessionsCalls, 0);
        expect(find.textContaining(c.label), findsOneWidget);
        expect(find.text('Approve'), findsNothing);
        expect(find.text('Deny'), findsNothing);
      });
    }

    testWidgets(
        'AgentThreadScreen refreshes on coordination_event_updated for its thread',
        (t) async {
      final live = approvalEv(threadId: 'dm:human:local:agent:builder');
      final resolved = approvalEv(
        threadId: 'dm:human:local:agent:builder',
        outcome: {'state': 'approved', 'at': '2026-11-15T12:00:00Z'},
      );
      final client = await _open(t, [live]);
      final before = client.threadPageCalls;

      expect(find.text('Approve'), findsOneWidget);
      expect(find.textContaining('Approved'), findsNothing);

      client.thread = [resolved];
      client.deviceEvents.add({
        'kind': 'coordination_event_updated',
        'thread_id': 'dm:human:local:agent:other',
        'event_id': 'e-app',
      });
      await t.pump(const Duration(milliseconds: 400));
      expect(client.threadPageCalls, before);
      expect(find.text('Approve'), findsOneWidget);

      client.deviceEvents.add({
        'kind': 'coordination_event_updated',
        'thread_id': 'dm:human:local:agent:builder',
        'event_id': 'e-app',
      });
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();

      expect(client.threadPageCalls, before + 1);
      expect(find.textContaining('Approved'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets(
      'desk approval renders daemon decision after restart without static map and legacy rejected uses Denied',
      (t) async {
    final approvedEv = _ev(1, 'agent', 'Run cargo test', {
      'kind': 'approval',
      'approval': {
        'session': 's1',
        'tool': 'bash',
        'summary': 'cargo test',
        'approval_id': '3:2026-11-16',
      },
      'decision': {
        'kind': 'decision',
        'request': 'approval',
        'request_id': '3:2026-11-16',
        'outcome': 'approved',
        'by': 'human',
        'via': 'desk',
        'at': 1763250000,
      },
    });
    final deniedEv = _ev(2, 'agent', 'Push', {
      'kind': 'approval',
      'approval': {
        'session': 's1',
        'tool': 'bash',
        'summary': 'git push --force',
        'approval_id': '4:2026-11-16',
      },
      'decision': {
        'kind': 'decision',
        'request': 'approval',
        'request_id': '4:2026-11-16',
        'outcome': 'denied',
        'by': 'human',
        'via': 'app',
        'at': 1763250005,
      },
    });
    final outdatedEv = _ev(3, 'agent', 'Old', {
      'kind': 'approval',
      'approval': {
        'session': 's1',
        'tool': 'bash',
        'summary': 'rm -rf /tmp/x',
        'approval_id': '5:2026-11-16',
      },
      'decision': {
        'kind': 'decision',
        'request': 'approval',
        'request_id': '5:2026-11-16',
        'outcome': 'outdated',
        'by': 'human',
        'via': 'app',
        'at': 1763250010,
      },
    });
    final legacyDenied = _ev(4, 'agent', 'Legacy', {
      'approval': {
        'summary': 'Run rm',
        'status': 'denied',
      },
    });

    final client = _Client(const []);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ListView(
          children: [
            agentThreadEventCard(approvedEv, client: client, agentId: 'builder')!,
            agentThreadEventCard(deniedEv, client: client, agentId: 'builder')!,
            agentThreadEventCard(outdatedEv, client: client, agentId: 'builder')!,
            agentThreadEventCard(legacyDenied, client: client, agentId: 'builder')!,
          ],
        ),
      ),
    ));

    expect(find.textContaining('Approved'), findsOneWidget);
    expect(find.textContaining('Declined'), findsNWidgets(2));
    expect(find.text('No longer waiting on this'), findsOneWidget);
    expect(find.textContaining('Rejected'), findsNothing);
    expect(find.text('Approve'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}

class _WsChannel extends StreamChannelMixin implements WebSocketChannel {
  final incoming = StreamController<dynamic>.broadcast();
  final sent = <dynamic>[];
  @override
  Stream get stream => incoming.stream;
  @override
  late final WebSocketSink sink = _WsSink(this);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _WsSink implements WebSocketSink {
  _WsSink(this.ch);
  final _WsChannel ch;
  @override
  void add(dynamic data) {
    if (data != '{"kind":"ping"}') ch.sent.add(data);
  }
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async {}
  @override
  Future get done => Future.value();
}
