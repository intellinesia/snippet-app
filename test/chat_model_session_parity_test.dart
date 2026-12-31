import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/activity_dock.dart'
    show ActivityDock, ActivityPill;
import 'package:snippet/chat/model/classify_session.dart';
import 'package:snippet/chat/model/envelopes.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/desk/reader/work_log.dart' show RunTag, kStepsRight;
import 'package:snippet/chat/run_glass.dart' show PhoneRunTag;
import 'package:snippet/chat/lane_lines.dart' show LaneNotesFold;
import 'package:snippet/media_views.dart' show MediaKind, mediaKindOf;
import 'package:snippet/screens/artifact_viewer.dart' show artifactShowsInline;
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// Parity: the pure classifier must produce the same rows, in the same order,
// with the same keys, as the widget-layer `_transcript` it will replace.

const _day1 = 1765000000000; // ms
const _day2 = _day1 + 86400000;

Map<String, dynamic> _in(String text, {int? at}) =>
    {'kind': 'user_input', 'text': text, if (at != null) 'at_ms': at};
Map<String, dynamic> _reply(String text, {int? at}) =>
    {'kind': 'assistant_text', 'text': text, if (at != null) 'at_ms': at};
Map<String, dynamic> _wake(String time) => _in(
    '<automated_wake time="Thu 05 Nov $time (UTC+05:30)" last_wake="1h ago">'
    '\n<body>\n</body>\n</automated_wake>');
Map<String, dynamic> _call(String tool,
        [Map<String, dynamic>? args, int? at]) =>
    {
      'kind': 'tool_call',
      'tool_name': tool,
      if (args != null) 'arguments': args,
      if (at != null) 'at_ms': at
    };
Map<String, dynamic> _result(String tool, dynamic result, [int? at]) => {
      'kind': 'tool_result',
      'tool_name': tool,
      'result': result,
      if (at != null) 'at_ms': at
    };
Map<String, dynamic> _decision(String step, [String reasoning = '']) =>
    {'kind': 'system_decision', 'step': step, 'reasoning': reasoning};

String _report(String status, {String id = 'task-9'}) =>
    '<mission_task_report task_id="$id" title="Quarry" status="$status">\n'
    '<summary>\nsummary\n</summary>\n</mission_task_report>';

/// One stream touching every event kind and envelope the transcript routes.
List<Map<String, dynamic>> everyKind() => [
      _wake('09:58'),
      _reply('Nothing new, boss.'),
      _wake('10:58'),
      _reply('Still quiet, boss. Nothing needs you.'),
      _in('go', at: _day1),
      _call('speak', {'text': 'Hello aloud'}),
      _reply('Hello aloud'),
      _call('bash', {'command': 'ls'}, _day1 + 1000),
      _call('read_file', {'path': 'a.txt'}, _day1 + 2000),
      _result('read_file', {'content': 'x'}, _day1 + 2500),
      _result('bash', {'exit_code': 1, 'stdout': ''}, _day1 + 3000),
      _decision('watch_added', 'tail logs'),
      _call('ask_user', {'question': 'q'}),
      _reply('Done reading.', at: _day1 + 9000),
      _call('share_artifact', {'id': 'a1'}),
      _result('share_artifact', {
        'data': {
          'artifact': {'id': 'art-1', 'title': 'Plan', 'kind': 'markdown'},
          'to': 'astra',
        }
      }),
      _call('share_artifact', {'artifact_id': 'canvas:board-1'}),
      _result('share_artifact', {
        'data': {
          'canvas': {
            'id': 'board-1',
            'title': 'Board',
            'link': 'canvas:board-1',
          },
          'link': 'canvas:board-1',
          'to': 'astra',
        }
      }),
      _in(_report('stalled')),
      _in(_report('done')),
      _in('<autonomous_round>\n<body>\n## Do now\n- x\n</body>\n'
          '</autonomous_round>'),
      _in('<worker_question task_id="t1" task="Build">'
          '<question>Which?</question></worker_question>'),
      _in('<coordination_board_message thread_id="th" from_id="astra" '
          'from_kind="agent"><body>board hi</body>'
          '</coordination_board_message>'),
      _in('<direct_message thread_id="d" from="local" from_kind="human">'
          '<body>hi there</body></direct_message>'),
      _in('<direct_message thread_id="d" from="astra" from_kind="agent">'
          '<body>agent dm</body></direct_message>'),
      _in('<group_message thread_id="group:g" title="G" from="agent:astra">'
          '<body>group hi</body></group_message>'),
      _in('<agent_reply thread_id="d" from="agent:astra">'
          '<body>reply</body></agent_reply>'),
      _in('<watch name="logs"><body>line one</body></watch>'),
      _in('<wake><wake_note>check build</wake_note></wake>'),
      _in('<parent_message><body>from parent</body></parent_message>'),
      _in('<ambient_resume/>'),
      {'kind': 'profile_switched', 'from': 'opus', 'to': 'sonnet'},
      _in('<routing>Resumed.</routing>'),
      _in('<routing>Resumed again.</routing>'),
      _in('<ambient_context_alert>x</ambient_context_alert>'),
      _in('<ambient_check_in>x</ambient_check_in>'),
      _in('<ambient_turn device="mac" ids="u1">turn on the lights'
          '</ambient_turn>'),
      _in('<coordination_assignment assignment_id="as1" agent_id="astra">'
          '<scope>s</scope></coordination_assignment>'),
      _in('<session_stopped session="s1" title="Build" status="idle" /> · '
          '<last_said>All done</last_said>'),
      _in('→ yes'),
      _in('later message', at: _day2),
      {'kind': 'agent_message', 'agent_id': 'voice classifier', 'body': 'hm'},
      {'kind': 'agent_message', 'agent_id': 'lane «Build»', 'body': 'n1'},
      {'kind': 'agent_message', 'agent_id': 'lane «Build»', 'body': 'ok?'},
      {
        'kind': 'agent_message',
        'agent_id': 'lane «Build»',
        'body': 'yes',
        'outbound': true
      },
      {'kind': 'agent_message', 'agent_id': 'astra', 'body': 'hello'},
      {'kind': 'model_error', 'message': 'boom'},
      _reply('boom'),
      {'kind': 'model_error', 'message': 'boom'},
      {'kind': 'limit_wait', 'profile': 'opus', 'resets_at': 0},
      {'kind': 'limit_reached', 'profile': 'opus', 'resets_at': 0},
      {'kind': 'task_dispatched', 'by': 'agent:lead', 'title': 'Ship'},
      {'kind': 'session_handoff', 'from': 'a', 'to': 'b'},
      {'kind': 'invalid_tool_call', 'tool_name': 'bash', 'error': 'bad'},
      _decision('interrupted'),
      _decision('note', 'Snippet restarted while working'),
      {'kind': 'status'},
      _decision('note', 'Snippet restarted while working'),
      _decision('routed', 'picked a profile'),
      {'kind': 'turn_changes', 'files': []},
      {'kind': 'file_presented', 'path': '/tmp/a.md', 'caption': 'A'},
      {'kind': 'file_presented', 'path': '/tmp/b.md', 'caption': 'B'},
      {
        'kind': 'artifact_presented',
        'id': 'r1',
        'version': 1,
        'title': 'Report',
        'artifact_kind': 'markdown'
      },
      {
        'kind': 'artifact_presented',
        'id': 'r1',
        'version': 2,
        'title': 'Report',
        'artifact_kind': 'markdown'
      },
      {'kind': 'lane_spawned', 'id': 'l1'},
      {'kind': 'approval_request', 'id': 'ap1'},
      {
        'kind': 'user_question',
        'questions': [
          {'question': 'Pick one?'}
        ]
      },
      _in('the answer'),
      {
        'kind': 'decision',
        'outcome': 'denied',
        'by': 'lead',
        'tool_name': 'bash'
      },
      _call('glob', {'pattern': '*'}),
      _decision('file_watch', 'watching'),
      _call('bash', {'command': 'cargo test'}),
    ];

/// Widget type names that render each item today.
Set<String> _widgetsFor(TranscriptItem item, {required bool phone}) =>
    switch (item) {
      QuietWakesItem() => {'QuietWakesRow'},
      SpeakItem() => {'SpeakCard'},
      SharedArtifactItem() => {'SharedArtifactLine'},
      SharedCanvasItem() => {'CanvasLinkCard'},
      // Phone: circles on their own line, or nothing when the run only
      // holds a step waiting on your answer, which the ask itself shows.
      ToolRunItem(:final steps) => phone && steps.isNotEmpty
          ? steps.every((s) => s.running)
              ? {'SizedBox'}
              : {'ActivityPill', 'PhoneRunTag'}
          : {'CollapsedActivity', 'RunTag'},
      EnvelopeItem(:final kind) => {
          switch (kind) {
            EnvelopeKind.mission => 'MissionEnvelopeCard',
            EnvelopeKind.autonomousRound => 'AutonomousRoundCard',
            EnvelopeKind.workerQuestion => 'WorkerQuestionCard',
            EnvelopeKind.board => 'BoardMessageCard',
            EnvelopeKind.direct ||
            EnvelopeKind.coordinationReply =>
              'DirectMessageCard',
            EnvelopeKind.group => 'GroupMessageCard',
            EnvelopeKind.watch => 'WatchEnvelopeCard',
            EnvelopeKind.wakeNote => 'WakeNoteCard',
            EnvelopeKind.parent => 'ParentMessageCard',
            EnvelopeKind.assignment => 'AssignmentCard',
            EnvelopeKind.systemNotice => 'SystemNoticeLine',
            _ => 'unexpected envelope item',
          }
        },
      AmbientTurnItem() => {'AmbientTurnCard', 'LeadUserBubble'},
      UserTurnItem() => phone ? {'Bubble', 'LeadUserBubble'} : {'ReaderBubble'},
      DayItem() => {phone ? '_PhoneDayLine' : 'ChatDayDivider'},
      AgentReplyItem(:final quiet) => {
          quiet
              ? 'QuietAside'
              : phone
                  ? 'Bubble'
                  : 'ChatMessageWithAttachments'
        },
      LaneThreadItem() => {'LaneMessageCard'},
      AgentMessageItem() => {'AgentMessageCard', 'NoteTag'},
      ErrorRunItem(:final latest) =>
        latest
            ? {'QuietNeedsYou', 'TranscriptStateCard'}
            : {'QuietRecoveredLine'},
      SignalItem(:final kind) =>
        kind == SignalKind.handoff ? {'HandoffNotice'} : {'SignalRow'},
      LimitItem() => {'LimitCard'},
      NoticeItem() => {'NoteLine', 'EventLine', 'TranscriptStateCard'},
      SystemLineItem() => {'SystemRow', 'TranscriptStateCard'},
      TurnChangesItem() => {'TurnChangesCard'},
      PresentedFilesItem() => {'PresentedFiles', 'PictureStack'},
      ArtifactItem(:final newest, :final kind, :final display) =>
        newest && artifactShowsInline(kind, display)
            ? {'ArtifactInline'}
            : {'ArtifactRow'},
      QuestionRecordItem() => {'_QuestionRecord'},
      AgentEventItem() => {'AgentEventRow'},
    };

bool _rowKey(String k) =>
    k.startsWith('transcript-event-') || k.startsWith('transcript-tools-');

void main() {
  final events = everyKind();

  test('the fixture reaches every item type and envelope kind', () {
    final types = <Type>{};
    final envelopes = <EnvelopeKind>{};
    final notices = <NoticeKind>{};
    for (final phone in [true, false]) {
      final view = classifySession(
          events, SessionCtx(sessionId: 'worker', phone: phone));
      // Stops that are the newest thing sit above the composer.
      for (final i in [...view.items, ...view.above]) {
        types.add(i.runtimeType);
        if (i is EnvelopeItem) envelopes.add(i.kind);
        if (i is NoticeItem) notices.add(i.kind);
      }
    }
    expect(
        types,
        containsAll(<Type>[
          QuietWakesItem, SpeakItem, SharedArtifactItem, SharedCanvasItem, //
          ToolRunItem,
          EnvelopeItem, AmbientTurnItem, UserTurnItem, DayItem,
          // ErrorRunItem, LimitItem: the fixture got past them, so they hide.
          AgentReplyItem, LaneThreadItem, AgentMessageItem,
          SignalItem, NoticeItem, SystemLineItem, TurnChangesItem,
          PresentedFilesItem, ArtifactItem, QuestionRecordItem,
        ]));
    expect(
        envelopes,
        EnvelopeKind.values.toSet().difference({
          // These render as notes or ambient turns, not envelope cards.
          EnvelopeKind.ambientResume, EnvelopeKind.routingNote,
          EnvelopeKind.ambientAlert, EnvelopeKind.ambientCheckIn,
          EnvelopeKind.ambientTurn,
          // Housekeeping that means nothing once past: no row at all.
          EnvelopeKind.wakeNote, EnvelopeKind.watch,
        }));
    // The background voice notes, and a bad call or a restart the agent
    // then got past, no longer take a row.
    expect(notices, {
      NoticeKind.stalledMission, NoticeKind.routing, //
      NoticeKind.voiceClassifier, NoticeKind.denied,
    });
  });

  test('runs: pairing, watch lines, meta tools and the cut-off tail', () {
    final view = classifySession(
        events, const SessionCtx(sessionId: 'worker', phone: false));
    final runs = view.items.whereType<ToolRunItem>().toList();
    expect(runs, hasLength(2));
    final first = runs.first;
    expect(first.key, 'transcript-tools-event-7');
    expect(first.entries.map((e) => e.key),
        ['event-7', 'event-8', 'watch-transcript-event-11']);
    expect([for (final s in first.steps) first.statusOf(s)],
        [StepStatus.failed, StepStatus.done]);
    expect(first.took, const Duration(seconds: 9));
    final tail = runs.last;
    expect(tail.live, isFalse);
    expect([for (final s in tail.steps) tail.statusOf(s)],
        [StepStatus.pending, StepStatus.pending]);
    expect([for (final s in tail.steps) stepKind(s)],
        [StepKind.search, StepKind.command]);
    expect(view.finishedRuns.map((r) => r.key), runs.map((r) => r.key));
    expect(view.liveRun, isNull);
    final files = view.items.whereType<PresentedFilesItem>().single;
    expect(files.files.map((f) => f.path), ['/tmp/a.md', '/tmp/b.md']);
    // The model errors were got past, so they no longer take a row.
    expect(view.items.whereType<ErrorRunItem>(), isEmpty);

    final running = classifySession(
        events,
        const SessionCtx(
            sessionId: 'worker', phone: false, sessionRunning: true));
    expect(running.liveRun?.key, tail.key);
    expect(running.liveRun!.statusOf(running.liveRun!.steps.last),
        StepStatus.running);
    final phone = classifySession(
        events,
        const SessionCtx(
            sessionId: 'worker', phone: true, sessionRunning: true));
    expect(phone.dock?.key, tail.key);
    expect(phone.items.any((i) => i.key == tail.key), isFalse);
    expect(phone.liveRun, isNull);
  });

  for (final (desktop, status, session) in [
    (true, 'idle', 'worker'),
    (true, 'running', 'worker'),
    (false, 'idle', 'worker'),
    (false, 'running', 'worker'),
    (false, 'idle', 'lead'),
    (true, 'idle', 'lead'),
  ]) {
    testWidgets(
        'classifySession matches the rendered transcript '
        '(${desktop ? 'desktop' : 'phone'}, $status, $session)',
        (tester) async {
      debugDefaultTargetPlatformOverride =
          desktop ? TargetPlatform.linux : TargetPlatform.android;
      final phone = !desktop;
      final socket = _Socket();
      DaemonClient.wsConnector =
          (uri, {connectTimeout, pingInterval}) => socket;
      addTearDown(() => DaemonClient.wsConnector = null);
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      // Tall enough that the list builds every row.
      tester.view.physicalSize =
          desktop ? const Size(1440, 40000) : const Size(390, 40000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: SessionScreen(
          client: DaemonClient('http://127.0.0.1:9090', 'tok'),
          sessionId: session,
          title: 'Worker',
          onMenu: () {},
        ),
      ));
      await tester.pump(const Duration(milliseconds: 400));
      socket.controller.add(jsonEncode({
        'wire': 'snapshot',
        'status': status,
        'workspace': '/tmp/w',
        'event_offset': 0,
        'events': events,
      }));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }

      final rendered = <String, Element>{};
      for (final el in find
          .byWidgetPredicate((w) =>
              w is KeyedSubtree &&
              w.key is ValueKey<String> &&
              _rowKey((w.key as ValueKey<String>).value))
          .evaluate()) {
        rendered.putIfAbsent(
            ((el.widget as KeyedSubtree).key as ValueKey<String>).value,
            () => el);
      }

      final view = classifySession(
          events,
          SessionCtx(
              sessionId: session,
              phone: phone,
              sessionRunning: status == 'running'));
      // A finished run that led to a message sits at the message's right,
      // so it has no row of its own on desktop.
      // It sits by the message it led to, or else the one before it.
      bool tagged(TranscriptItem r) =>
          kStepsRight &&
          r is ToolRunItem &&
          !r.live &&
          !r.docked &&
          r.steps.isNotEmpty &&
          !r.steps.any((s) =>
              s.mark == StepMark.waiting ||
              (s.args is Map && (s.args as Map)['to'] == 'human'));
      final host = <int, int>{}; // run index -> message index
      final taken = <int>{};
      bool said(int m) {
        if (m < 0 || m >= view.items.length || taken.contains(m)) return false;
        final it = view.items[m];
        return it is AgentReplyItem && !it.quiet;
      }

      for (var i = 0; i + 1 < view.items.length; i++) {
        if (tagged(view.items[i]) && said(i + 1)) {
          host[i] = i + 1;
          taken.add(i + 1);
        }
      }
      for (var i = 1; i < view.items.length; i++) {
        if (tagged(view.items[i]) && !host.containsKey(i) && said(i - 1)) {
          host[i] = i - 1;
          taken.add(i - 1);
        }
      }
      // Messages with other agents sit at the right of a message as faces;
      // only a group with no message beside it keeps a row of its own.
      bool note(int i) {
        final it = view.items[i];
        return kStepsRight &&
            ((it is AgentMessageItem && !it.agentId.startsWith('lane ')) ||
                (it is EnvelopeItem &&
                    (it.kind == EnvelopeKind.board ||
                        it.kind == EnvelopeKind.direct ||
                        it.kind == EnvelopeKind.coordinationReply)));
      }

      // Desktop: artifacts and pictures shown one after another are one
      // stack on the first one's row.
      bool part(int i) {
        if ((!phone && !kStepsRight) || i < 0) return false;
        final it = view.items[i];
        if (it is ArtifactItem) return true;
        if (it is! PresentedFilesItem || it.files.isEmpty) return false;
        // The phone takes pictures only; desktop takes several files too.
        return phone
            ? it.files.every((f) => mediaKindOf(f.path) == MediaKind.image)
            : it.files.length > 1 ||
                mediaKindOf(it.files.first.path) == MediaKind.image;
      }

      // Phone: a run whose step is held for your answer shows in the ask,
      // with no row of its own.
      bool held(int i) {
        final it = view.items[i];
        return phone &&
            it is ToolRunItem &&
            !it.live &&
            it.steps.every((s) => s.running);
      }

      // Quiet rows between two messages fold into one line: the fold sits on
      // the first one's row, and the rest have no row of their own.
      bool folds(Element e) => find
          .descendant(
              of: find.byElementPredicate((x) => x == e),
              matching: find.byType(LaneNotesFold))
          .evaluate()
          .isNotEmpty;
      final folded = <int>{};
      final foldHeads = <int>{};
      {
        var inFold = false;
        for (var i = 0; i < view.items.length; i++) {
          final it = view.items[i];
          final row = rendered[it.key];
          if (row != null) {
            inFold = folds(row);
            if (inFold) foldHeads.add(i);
            continue;
          }
          final quiet = it is LaneThreadItem ||
              it is SignalItem ||
              it is NoticeItem ||
              it is SystemLineItem ||
              it is QuietWakesItem ||
              it is AgentEventItem ||
              it is ToolRunItem ||
              // Words between agents with no message beside them.
              it is AgentMessageItem ||
              it is EnvelopeItem;
          if (inFold && quiet) folded.add(i);
        }
      }

      bool beside(int i) =>
          folded.contains(i) ||
          held(i) ||
          host.containsKey(i) ||
          (part(i) && part(i - 1)) ||
          (note(i) && !rendered.containsKey(view.items[i].key));

      // The transcript list is reversed, newest at the bottom.
      expect(rendered.keys.toList().reversed.toList(), [
        for (var i = 0; i < view.items.length; i++)
          if (!beside(i)) view.items[i].key
      ]);
      for (var i = 0; i < view.items.length; i++) {
        // Stacked artifacts are inside the first one's stack, not a tag.
        if (!beside(i) || held(i) || folded.contains(i) || !host.containsKey(i) && part(i)) {
          continue;
        }
        expect(
            find.descendant(
                of: find.byElementPredicate(
                    (e) => e == rendered[view.items[host[i]!].key]),
                matching: find.byType(phone ? PhoneRunTag : RunTag)),
            findsOneWidget);
      }

      for (final item in [
        for (var i = 0; i < view.items.length; i++)
          if (!beside(i)) view.items[i]
      ]) {
        final names = <String>{};
        void visit(Element e) {
          names.add(e.widget.runtimeType.toString());
          e.visitChildren(visit);
        }

        rendered[item.key]!.visitChildren(visit);
        if (names.contains('LaneNotesFold')) continue;
        // Words between agents may stand alone as their faces at the right.
        if (kStepsRight &&
            names.contains(phone ? 'PhoneRunTag' : 'NoteTag')) {
          continue;
        }
        if (names.contains('ArtifactStack') ||
            names.contains('PhoneArtifactRow')) {
          continue;
        }
        expect(names.intersection(_widgetsFor(item, phone: phone)), isNotEmpty,
            reason: '${item.key} (${item.runtimeType}) rendered as none of '
                '${_widgetsFor(item, phone: phone)}');
        if (item is ToolRunItem) {
          final w = rendered[item.key]!;
          final collapsed = find.descendant(
              of: find.byElementPredicate((e) => e == w),
              matching: find.byType(CollapsedActivity));
          if (collapsed.evaluate().isNotEmpty) {
            final c = tester.widget<CollapsedActivity>(collapsed.first);
            expect(c.rows.length, item.entries.length);
            expect(c.running, item.live);
          } else if (!phone) {
            final tag = tester.widget<RunTag>(find.descendant(
                of: find.byElementPredicate((e) => e == w),
                matching: find.byType(RunTag)));
            expect(tag.steps.length, item.steps.length);
          } else {
            final within = find.descendant(
                of: find.byElementPredicate((e) => e == w),
                matching: find.byType(PhoneRunTag));
            if (within.evaluate().isNotEmpty) {
              expect(tester.widget<PhoneRunTag>(within).steps.length,
                  item.steps.length);
            } else if (!item.steps.every((s) => s.running)) {
              final p = tester.widget<ActivityPill>(find.descendant(
                  of: find.byElementPredicate((e) => e == w),
                  matching: find.byType(ActivityPill)));
              expect(p.steps.length, item.steps.length);
            }
          }
        }
      }
      expect(
          find.byType(ActivityDock).evaluate().isNotEmpty, view.dock != null);
      // Let the disk cache's save timer fire before teardown.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  final controller = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => controller.stream;
  @override
  late final WebSocketSink sink = _Sink(controller.sink);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _Sink implements WebSocketSink {
  final StreamSink _sink;
  _Sink(this._sink);
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => _sink.close();
  @override
  Future get done => _sink.done;
}
