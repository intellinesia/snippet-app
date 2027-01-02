import 'dart:convert';

import '../../canvas/canvas_link.dart' show parseCanvasRef;
import '../../clock.dart';
import '../../envelope.dart' show stripHarnessEnvelopes;
import '../../models.dart' show LaneInfo;
import '../../needs_you.dart' show modelErrorIsLatest;
import '../message_items.dart' show hasAttachedItem;
import '../../notification_text.dart'
    show ApprovalSummary, fullApprovalCommand;
import '../../screens/lead/lead_state.dart';
import '../../screens/session_coordination_cards.dart' show LaneNote;
import '../../platform.dart' show kMobile;
import '../system_notice.dart' show SystemNotice, isHiddenNotice;
import '../../tool_activity.dart';
import 'envelopes.dart';
import 'session_view.dart';
import 'transcript_item.dart';

export 'session_view.dart';
export 'transcript_item.dart';

/// Classifies raw session events into transcript rows, with no widgets and no
/// screen state. Mirrors `_transcript` in `screens/session_transcript.dart`,
/// which it replaces in migration step 3.
SessionView classifySession(List<Map<String, dynamic>> events, SessionCtx ctx) {
  final items = <TranscriptItem>[];
  final finishedRuns = <ToolRunItem>[];
  ToolRunItem? liveRun;
  ToolRunItem? dock;

  final newestArtifact = <String, int>{};
  for (final e in events) {
    if (e['kind'] != 'artifact_presented') continue;
    final id = _s(e['id']);
    final v = (e['version'] as num?)?.toInt() ?? 1;
    if (v >= (newestArtifact[id] ?? 0)) newestArtifact[id] = v;
  }

  // Run machine: idle -> pending (call, no result yet) -> open (entries) ->
  // closed by the next visible row or the end of events.
  Map<String, dynamic>? pending;
  String? pendingKey;
  int? pendingIdx;
  final run = <RunEntry>[];
  String? runStartKey;
  int? runFirst;
  var curIdx = 0;
  List<({String path, String caption})>? openFiles;
  var openFilesAt = -1;
  DateTime? lastDay;

  void addEntry(RunEntry entry, String key) {
    runStartKey ??= key;
    runFirst ??= curIdx;
    run.add(entry);
  }

  void flushPending(String fallbackKey) {
    final p = pending;
    if (p == null) return;
    final k = pendingKey ?? fallbackKey;
    addEntry(
        StepEntry(
            k,
            ToolStep(
                tool: _s(p['tool_name']),
                args: p['arguments'],
                startMs: eventMs(p))),
        k);
    pending = null;
    pendingKey = null;
  }

  final marks = <String, StepMark>{};

  void endTools(String fallbackKey, {bool stopped = false}) {
    flushPending(fallbackKey);
    if (run.isEmpty) return;
    for (var i = 0; i < run.length; i++) {
      final e = run[i];
      if (e is! StepEntry) continue;
      final mark = stopped && e.step.running ? StepMark.stopped : marks[e.key];
      if (mark == null) continue;
      run[i] = StepEntry(
          e.key,
          e.step.marked(mark,
              endMs: stopped ? eventMs(events[curIdx]) : null));
    }
    final first = runFirst ?? curIdx;
    final tail = curIdx >= events.length;
    final hasSteps = run.any((e) => e is StepEntry);
    // A phone run of watch lines alone is never live; it has no dock.
    final live = ctx.sessionRunning && tail && (!ctx.phone || hasSteps);
    int? startMs;
    for (var i = first - 1; i >= 0 && startMs == null; i--) {
      startMs = eventMs(events[i]);
    }
    final item = ToolRunItem(
      'transcript-tools-${runStartKey ?? fallbackKey}',
      first,
      entries: List.of(run),
      live: live,
      docked: ctx.phone && hasSteps && live,
      took: transcriptRunDuration(events, first, curIdx),
      startMs: startMs,
      stopped: stopped,
    );
    if (item.docked) {
      dock = item;
    } else {
      items.add(item);
    }
    if (!ctx.phone && hasSteps) {
      if (live) {
        liveRun = item;
      } else {
        finishedRuns.add(item);
      }
    }
    run.clear();
    runStartKey = null;
    runFirst = null;
  }

  // Only visible rows close the open run; anything that renders nothing must
  // skip this, or consecutive tool calls fragment into singletons.
  void add(TranscriptItem item) {
    endTools(item.key);
    items.add(item);
  }

  final superseded = supersededAmbientTurns([
    for (final e in events)
      if (e['kind'] == 'user_input' || e['kind'] == 'steer') _s(e['text']),
  ]);
  final quietWakes = quietWakeRuns(events);
  final taskLines = taskReportLines(events);
  // A task's one line already shows its newest state.
  final staleStalls = supersededStalls(events)
      .difference({...taskLines.latest.keys, ...taskLines.earlier});

  // tool_call -> tool_result pairing. A result right after its call stays
  // out of [resultOf] and joins through `pending`.
  final pairs = pairToolEvents(events);
  final resultOf = {
    for (final p in pairs.entries)
      if (p.value > p.key + 1) p.key: p.value,
  };
  final pairedResults = resultOf.values.toSet();
  if (!ctx.phone) {
    void mark(Map<String, dynamic> request, StepMark mark) {
      final call = approvalCall(events, request, pairs);
      if (call != null) marks['event-${ctx.transcriptStart + call}'] = mark;
    }

    for (final (i, e) in events.indexed) {
      if (e['kind'] != 'decision' ||
          e['request'] != 'approval' ||
          e['outcome'] != 'denied') {
        continue;
      }
      final id = e['request_id'];
      final request = events.take(i).lastWhere(
          (r) =>
              r['kind'] == 'approval_request' &&
              (id == null || r['request_id'] == null || r['request_id'] == id),
          orElse: () => const {});
      if (request.isNotEmpty) mark(request, StepMark.denied);
    }
    final approval = ctx.approval;
    // A session that waits on your approval reports waiting_for_input, not
    // running; its held step still reads as waiting, not as lost.
    if (approval != null) {
      mark(approval, StepMark.waiting);
    }
  }

  for (var idx = 0; idx < events.length; idx++) {
    curIdx = idx;
    final e = events[idx];
    final key = 'transcript-event-${ctx.transcriptStart + idx}';
    final abs = 'event-${ctx.transcriptStart + idx}';
    final quietRun = quietWakes[idx];
    if (quietRun != null) {
      add(QuietWakesItem(key, idx, quietRun));
      idx = quietRun.end;
      continue;
    }
    switch (_s(e['kind'])) {
      case 'tool_call':
        flushPending(key);
        final name = _s(e['tool_name']);
        if (isSpeakTool(name)) {
          final args = e['arguments'];
          final spoken = args is Map ? _s(args['text']).trim() : '';
          // A skipped speak was never said, so its text never shows.
          if (callSkipped(events, pairs, idx)) break;
          if (spoken.isNotEmpty) {
            add(SpeakItem(key, idx,
                text: spoken,
                expecting: args is Map ? _s(args['expecting']) : ''));
          }
          break;
        }
        // Meta tools render through their own events; a wake the agent set
        // shows above the composer while it waits.
        if (isMetaTool(name) || isWakeTool(name)) break;
        final paired = resultOf[idx];
        if (paired != null) {
          final r = events[paired];
          final shared = _sharedItem(key, idx, name, r['result']);
          if (shared != null) {
            add(shared);
            break;
          }
          addEntry(
              StepEntry(
                  abs,
                  ToolStep(
                      tool: name,
                      args: e['arguments'],
                      result: r['result'],
                      startMs: eventMs(e),
                      endMs: eventMs(r))),
              abs);
          break;
        }
        pending = e;
        pendingKey = abs;
        pendingIdx = idx;
      case 'tool_result':
        if (pairedResults.contains(idx)) break;
        // Only the call the pair map gives this result may take it; any
        // other result is an orphan and leaves the pending call open.
        if (pending != null && pairs[pendingIdx] != idx) flushPending(key);
        final p = pending;
        final shared =
            _sharedItem(key, idx, _s((p ?? e)['tool_name']), e['result']);
        if (shared != null) {
          pending = null;
          pendingKey = null;
          add(shared);
        } else if (p != null) {
          final k = pendingKey ?? abs;
          addEntry(
              StepEntry(
                  k,
                  ToolStep(
                      tool: _s(p['tool_name']),
                      args: p['arguments'],
                      result: e['result'],
                      startMs: eventMs(p),
                      endMs: eventMs(e))),
              k);
          pending = null;
          pendingKey = null;
        } else {
          final name = _s(e['tool_name']);
          if (isMetaTool(name) || isWakeTool(name) || isSpeakTool(name)) {
            break;
          }
          addEntry(
              StepEntry(abs, ToolStep(tool: name, result: e['result'])), abs);
        }
      case 'user_input' || 'steer':
        final text = _s(e['text']);
        // The question card already shows its answer.
        if (looksLikeQuestionAnswer(text)) break;
        final envelope = parseEnvelope(text);
        if (envelope != null) {
          // A task keeps one line, where its newest report landed.
          if (taskLines.earlier.contains(idx)) break;
          final newest = taskLines.latest[idx];
          final item = _envelopeItem(
              newest == null
                  ? envelope
                  : (kind: EnvelopeKind.mission, parsed: newest),
              key,
              idx,
              events,
              ctx,
              staleStalls,
              superseded);
          if (item != null) add(item);
          break;
        }
        final visibleText = stripHarnessEnvelopes(text);
        if (visibleText.isEmpty && !hasAttachedItem(e['meta'])) break;
        final when = eventTime(e);
        if (when != null && (lastDay == null || !_sameDay(lastDay, when))) {
          lastDay = when;
          add(DayItem('$key-day', idx, when));
        }
        // A desk "now:" status ping is harness bookkeeping, not something the
        // user said; show it as a quiet aside instead of a user bubble.
        add(isDeskStatusPing(visibleText)
            ? AgentReplyItem(key, idx, visibleText, quiet: true)
            : UserTurnItem(key, idx, visibleText,
                attachments: e['attachments'],
                meta: e['meta'],
                messageId: e['message_id'] as String?));
      case 'assistant_text':
        var reply = _s(e['text']).trim();
        if (idx + 1 < events.length &&
            events[idx + 1]['kind'] == 'model_error' &&
            _s(events[idx + 1]['message']).trim() == reply) {
          break;
        }
        // A reply that repeats what was spoken aloud this turn drops the echo.
        for (var j = idx - 1; j >= 0; j--) {
          final jk = _s(events[j]['kind']);
          if (jk == 'user_input' || jk == 'steer') break;
          // Skipped speech was never said, so a matching reply stays.
          if (jk == 'tool_call' &&
              isSpeakTool(_s(events[j]['tool_name'])) &&
              !callSkipped(events, pairs, j)) {
            final args = events[j]['arguments'];
            final spoken = args is Map ? _s(args['text']).trim() : '';
            if (spoken.isNotEmpty) {
              if (reply == spoken) {
                reply = '';
                break;
              } else if (reply.startsWith(spoken)) {
                reply = reply.substring(spoken.length).trimLeft();
              }
            }
          }
        }
        if (reply.isEmpty) break;
        // The provider's "you've hit your limit" line is not the agent
        // talking. When a limit card or switch line follows it says the same
        // thing, so the line goes; otherwise it is one quiet note, not a
        // reply, and a repeat of it right after is dropped.
        if (isProviderLimitLine(reply)) {
          if (limitEventFollows(events, idx)) break;
          final last = items.isEmpty ? null : items.last;
          if (last is NoticeItem &&
              last.kind == NoticeKind.limit &&
              last.text == reply) {
            break;
          }
          add(NoticeItem(key, idx, NoticeKind.limit, reply, icon: 'clock'));
          break;
        }
        add(AgentReplyItem(key, idx, reply, quiet: e['quiet'] == true));
      case 'agent_message':
        final voiceNote = e['outbound'] == true
            ? null
            : voiceClassifierNote(_s(e['agent_id']), _s(e['body']));
        if (voiceNote != null) {
          add(NoticeItem(key, idx, NoticeKind.voiceClassifier, voiceNote));
          break;
        }
        final from = _s(e['agent_id']);
        if (!from.startsWith('lane ')) {
          add(AgentMessageItem(key, idx,
              agentId: from,
              body: _s(e['body']),
              outbound: e['outbound'] == true,
              at: e['at'] ?? e['created_at']));
          break;
        }
        final notes = <LaneNote>[];
        Map<String, dynamic>? reply;
        if (e['outbound'] == true) {
          reply = e;
        } else {
          var j = idx;
          while (j < events.length &&
              events[j]['kind'] == 'agent_message' &&
              _s(events[j]['agent_id']) == from &&
              events[j]['outbound'] != true) {
            notes.add(LaneNote(
                body: _s(events[j]['body']),
                at: events[j]['at'] ?? events[j]['created_at']));
            j++;
          }
          idx = j - 1;
          if (j < events.length &&
              events[j]['kind'] == 'agent_message' &&
              _s(events[j]['agent_id']) == from &&
              events[j]['outbound'] == true) {
            reply = events[j];
            idx = j;
          }
        }
        // The daemon names lanes `lane «title»`; older events use the id.
        var laneId = from.substring(5).trim();
        if (laneId.length > 1 &&
            laneId.startsWith('«') &&
            laneId.endsWith('»')) {
          laneId = laneId.substring(1, laneId.length - 1).trim();
        }
        LaneInfo? lane;
        for (final l in ctx.lanes) {
          if (l.id == laneId || l.title.trim() == laneId) lane = l;
        }
        final given = lane?.title.trim() ?? '';
        add(LaneThreadItem(key, curIdx,
            laneId: laneId,
            title: given.isNotEmpty ? given : laneId,
            notes: notes,
            waiting: reply == null &&
                notes.isNotEmpty &&
                notes.last.body.contains('?') &&
                lane?.status == 'running',
            reply: reply == null ? null : _s(reply['body']),
            replyAt: reply?['at'] ?? reply?['created_at'],
            lane: lane));
      case 'model_error':
        final msg = _s(e['message']).trim();
        var count = 1;
        var look = idx + 1;
        while (look < events.length) {
          final nk = _s(events[look]['kind']);
          if (nk == 'assistant_text' &&
              _s(events[look]['text']).trim() == msg) {
            look++;
            continue;
          }
          if (nk == 'model_error' &&
              _s(events[look]['message']).trim() == msg) {
            count++;
            idx = look;
            look++;
            continue;
          }
          break;
        }
        // Only the latest stop still needs the user; older ones were got
        // past, and once got past they are no longer worth a row.
        final latest = modelErrorIsLatest(events, idx);
        if (!latest) break;
        add(ErrorRunItem(key, curIdx,
            message: msg, count: count, latest: latest));
      case 'profile_switched':
        add(SignalItem(key, idx, SignalKind.profileSwitched, e));
      case 'session_handoff':
        // The switch itself shows what came along, so the wait before it
        // need not.
        if (e['pending'] == true &&
            e['meta'] != null &&
            events.skip(idx + 1).any((later) =>
                later['kind'] == 'session_handoff' && later['id'] == e['id'])) {
          break;
        }
        add(SignalItem(key, idx, SignalKind.handoff, e));
      case 'task_dispatched':
        add(SignalItem(key, idx, SignalKind.taskDispatched, e));
      case 'limit_wait':
        // While it lasts it shows above the composer; afterwards it is past.
        break;
      case 'limit_reached':
        const later = {
          'profile_switched',
          'limit_wait',
          'user_input',
          'steer',
          'assistant_text',
        };
        final settled =
            events.skip(idx + 1).any((x) => later.contains(x['kind']));
        // Handled by moving to another profile: the switch line that follows
        // ("Opus hit its limit · now on Astra") already says it all.
        if (settled && switchedAwayFrom(events, idx, _s(e['profile']))) break;
        add(LimitItem(key, idx,
            profile: _s(e['profile']),
            resetsAt: (e['resets_at'] as num?)?.toInt() ?? 0,
            options: [
              for (final o in (e['options'] as List? ?? const [])) '$o'
            ],
            settled: settled));
      case 'invalid_tool_call':
        // A bad call the agent then got past is one quiet line on desktop;
        // the phone leaves it out.
        if (agentActsAfter(events, idx)) {
          if (!kMobile) {
            add(NoticeItem(key, idx, NoticeKind.invalidCall,
                'A tool call came back malformed and was tried again',
                icon: 'code'));
          }
          break;
        }
        add(NoticeItem(key, idx, NoticeKind.invalidCall, _s(e['error']),
            error: true, label: 'Invalid call · ${_s(e['tool_name'])}'));
      case 'system_decision':
        final step = _s(e['step']);
        // Watch lines are part of the work, so they join the open run.
        if (const {'watch_added', 'watch_removed', 'file_watch'}
            .contains(step)) {
          flushPending(key);
          addEntry(
              WatchEntry('watch-$key',
                  step: step,
                  reasoning: _s(e['reasoning']),
                  at: e['at'] ?? e['created_at']),
              key);
          break;
        }
        if (step == 'interrupted') {
          if (ctx.phone) break;
          flushPending(key);
          if (run.isNotEmpty) {
            endTools(key, stopped: true);
          } else if (items.lastOrNull case final last
              when last is! SystemLineItem || last.step != 'interrupted') {
            // Stopped while writing, so there is no work to mark.
            add(SystemLineItem(key, idx, step: step, reasoning: ''));
          }
          break;
        }
        if (isRestartNote(_s(e['reasoning']))) {
          // One line per run of restart notices.
          var prev = idx - 1;
          while (prev >= 0 &&
              const {'model_error', 'status'}.contains(events[prev]['kind'])) {
            prev--;
          }
          if (prev >= 0 &&
              events[prev]['kind'] == 'system_decision' &&
              isRestartNote(_s(events[prev]['reasoning']))) {
            break;
          }
          if (agentActsAfter(events, idx)) break;
          add(NoticeItem(key, idx, NoticeKind.restart,
              'Snippet restarted mid-turn; the next message picks it up'));
          break;
        }
        add(SystemLineItem(key, idx,
            step: step,
            reasoning: _s(e['reasoning']),
            at: e['at'] ?? e['created_at']));
      case 'turn_changes':
        if (ctx.leadSession) break;
        add(TurnChangesItem(key, idx, e));
      case 'file_presented':
        final file = (path: _s(e['path']), caption: _s(e['caption']));
        final group = openFiles;
        if (group != null && openFilesAt == items.length) {
          group.add(file);
          break;
        }
        final files = [file];
        openFiles = files;
        add(PresentedFilesItem(key, idx, files));
        openFilesAt = items.length;
      case 'artifact_presented':
        final id = _s(e['id']);
        final version = (e['version'] as num?)?.toInt() ?? 1;
        add(ArtifactItem(key, idx,
            id: id,
            version: version,
            title: _s(e['title']),
            kind: _s(e['artifact_kind']),
            caption: _s(e['caption']),
            newest: version == newestArtifact[id],
            display: e['display'] as String?));
      case 'user_question':
        String? answer;
        for (var j = idx + 1; j < events.length; j++) {
          final n = events[j];
          if (n['kind'] == 'user_question') break;
          if (n['kind'] == 'user_input' || n['kind'] == 'steer') {
            final t = _s(n['text']);
            if (t.trim().isNotEmpty) {
              answer = t;
              break;
            }
          }
        }
        // The open question lives in the answer bar until it is answered.
        final laterQuestion =
            events.skip(idx + 1).any((n) => n['kind'] == 'user_question');
        if (answer == null && !laterQuestion && ctx.questionOpen) break;
        add(QuestionRecordItem(key, idx, e, answer: answer));
      case 'decision':
        final line = decisionDenialLine(e);
        if (line != null && line.isNotEmpty) {
          add(NoticeItem(key, idx, NoticeKind.denied, line));
        }
      // lane_* live in the header pill, approval_request in the approval bar.
      default:
        break;
    }
  }
  curIdx = events.length;
  endTools('transcript-tools-tail');
  // Coordination notices go last: the newest thing to happen to this agent.
  for (var i = 0; i < ctx.agentEvents.length; i++) {
    final ev = ctx.agentEvents[i];
    final key = ev['event']?.toString() == 'dispatch'
        ? 'agent-dispatch-$i-${ev['assignment']}'
        : 'agent-message-$i-${ev['thread']}';
    items.add(AgentEventItem(key, i, ev));
  }
  // A stop that is the newest thing in the chat sits above the composer;
  // once the agent or the user moves on it leaves the chat entirely.
  final above = <TranscriptItem>[];
  items.removeWhere((i) {
    switch (i) {
      case ErrorRunItem e:
        if (e.latest) above.add(e);
        return true;
      case LimitItem l:
        if (!l.settled && !chatMovedOn(events, l.index)) above.add(l);
        return true;
      case NoticeItem n
          when n.kind == NoticeKind.restart ||
              n.kind == NoticeKind.limit ||
              n.kind == NoticeKind.invalidCall:
        if (!chatMovedOn(events, n.index)) above.add(n);
        return true;
      case SystemLineItem l when l.step == 'runtime_reseeded':
        if (!chatMovedOn(events, l.index)) above.add(l);
        return true;
      default:
        return false;
    }
  });
  // Only the newest stop: it says where things stand now.
  if (above.length > 1) above.removeRange(0, above.length - 1);
  return SessionView(
      items: items,
      liveRun: liveRun,
      finishedRuns: finishedRuns,
      dock: dock,
      above: above,
      pendingWake: pendingWakeOf(events),
      limitWait: limitWaitOf(events));
}

/// The call [request] asks about, or null when it is a lane's or cannot be told
/// apart from the calls running beside it.
int? approvalCall(List<Map<String, dynamic>> events,
    Map<String, dynamic> request, Map<int, int> pairs) {
  final at = events.indexOf(request);
  final summary = _s(request['summary']);
  if (at < 1 || ApprovalSummary.parse(summary).lane != null) return null;
  final open = <int>[];
  for (var i = at - 1; i >= 0; i--) {
    final e = events[i];
    if (e['kind'] == 'user_input') break;
    if (e['kind'] != 'tool_call' || e['tool_name'] != request['tool_name']) {
      continue;
    }
    if ((pairs[i] ?? events.length) < at) continue;
    if (fullApprovalCommand([e, request], request, summary) != null) return i;
    open.add(i);
  }
  final args = open.length == 1 ? events[open.single]['arguments'] : null;
  // A command that does not match belongs to someone else.
  return args is Map && args['command'] == null && args['changes'] == null
      ? open.single
      : null;
}

/// Someone spoke or acted after [idx]: the agent replied or called a tool,
/// or the user wrote. A provider's own limit line is not the agent moving on.
bool chatMovedOn(List<Map<String, dynamic>> events, int idx) {
  for (var j = idx + 1; j < events.length; j++) {
    final e = events[j];
    switch (_s(e['kind'])) {
      case 'assistant_text':
        if (!isProviderLimitLine(_s(e['text']))) return true;
      case 'tool_call' || 'user_input' || 'steer':
        return true;
    }
  }
  return false;
}

/// The agent replied or called a tool after [idx].
bool agentActsAfter(List<Map<String, dynamic>> events, int idx) {
  for (var j = idx + 1; j < events.length; j++) {
    final k = _s(events[j]['kind']);
    if (k == 'assistant_text' || k == 'tool_call') return true;
  }
  return false;
}

/// The newest wake the agent set itself, if no wake has fired since.
PendingWake? pendingWakeOf(List<Map<String, dynamic>> events) {
  for (var j = events.length - 1; j >= 0; j--) {
    final e = events[j];
    final k = _s(e['kind']);
    if ((k == 'user_input' || k == 'steer') &&
        parseWakeNote(_s(e['text'])) != null) {
      return null;
    }
    if (k == 'tool_call' && isWakeTool(_s(e['tool_name']))) {
      final args = e['arguments'];
      if (args is! Map) continue;
      if (_s(args['cancel']).isNotEmpty) return null;
      final delay = _wakeDelay(args);
      // The same tool lists wakes when it is given no delay.
      if (delay == null) continue;
      final set = e['at_ms'];
      return PendingWake(_s(args['note']).trim(),
          dueAt: set is num ? set ~/ 1000 + delay : 0);
    }
  }
  return null;
}

/// Seconds from the call to its wake, or null when it set none.
int? _wakeDelay(Map args) => switch (args) {
      {'in_seconds': final num s} => s.toInt(),
      {'in_minutes': final num m} => m.toInt() * 60,
      {'delay_seconds': final num s} => s.toInt(),
      _ => null,
    };

/// The session is parked on a profile's reset: a limit wait with nothing
/// after it.
LimitWait? limitWaitOf(List<Map<String, dynamic>> events) {
  for (var j = events.length - 1; j >= 0; j--) {
    final e = events[j];
    final k = _s(e['kind']);
    if (k == 'limit_wait') {
      return LimitWait(
          _s(e['profile']), (e['resets_at'] as num?)?.toInt() ?? 0);
    }
    if (const {
      'assistant_text',
      'tool_call',
      'user_input',
      'steer',
      'profile_switched',
      'limit_reached',
      'model_error',
    }.contains(k)) {
      return null;
    }
  }
  return null;
}

TranscriptItem? _envelopeItem(
  Envelope envelope,
  String key,
  int idx,
  List<Map<String, dynamic>> events,
  SessionCtx ctx,
  Set<int> staleStalls,
  Set<String> superseded,
) {
  final parsed = envelope.parsed;
  switch (envelope.kind) {
    case EnvelopeKind.mission:
      if (staleStalls.contains(idx)) {
        return NoticeItem(key, idx, NoticeKind.stalledMission,
            'Stalled, later updated: ${(parsed as MissionEnvelope).title}',
            icon: 'alert-triangle');
      }
    case EnvelopeKind.direct:
      final direct = parsed as DirectMessage;
      // Your own plain message reads as your bubble, not a card.
      if (direct.fromLabel == 'you' &&
          !direct.isReply &&
          !direct.urgent &&
          parseTaskOffer(direct.body) == null &&
          direct.body.trim().isNotEmpty) {
        return UserTurnItem(key, idx, direct.body.trim(), direct: true);
      }
    // Housekeeping that means nothing once it has passed stays out of the
    // stream: the wake an agent set itself (a pending one shows above the
    // composer instead), a watch's new lines (the reply that follows says
    // what mattered), and the background voice notes.
    case EnvelopeKind.wakeNote || EnvelopeKind.watch:
      return null;
    // An agent's reaction sent to another agent: a note to that agent, with
    // nothing for the person. It leaves no line, gap or count behind.
    case EnvelopeKind.systemNotice when isHiddenNotice(parsed as SystemNotice):
      return null;
    case EnvelopeKind.ambientResume ||
          EnvelopeKind.ambientAlert ||
          EnvelopeKind.ambientCheckIn:
      return null;
    case EnvelopeKind.routingNote:
      final prevSwitched =
          idx > 0 && events[idx - 1]['kind'] == 'profile_switched';
      if (prevSwitched) return null;
      return NoticeItem(key, idx, NoticeKind.routing, parsed as String,
          icon: 'transfer');
    case EnvelopeKind.ambientTurn:
      final turn = parsed as AmbientTurn;
      if (turn.ids.isNotEmpty && turn.ids.every(superseded.contains)) {
        return null;
      }
      return AmbientTurnItem(key, idx, turn);
    default:
      break;
  }
  return EnvelopeItem(key, idx, kind: envelope.kind, parsed: parsed);
}

TranscriptItem? _sharedItem(
    String key, int idx, String tool, dynamic result) {
  if (toolBaseName(tool) != 'share_artifact') return null;
  dynamic decoded = result;
  if (result is String) {
    try {
      decoded = jsonDecode(result);
    } catch (_) {
      return null;
    }
  }
  final data = ToolStep(tool: tool, result: decoded).data;
  final canvas = data?['canvas'];
  if (canvas is Map) {
    final ref = parseCanvasRef(_s(data?['link'] ?? canvas['link']));
    if (ref == null) return null;
    return SharedCanvasItem(key, idx,
        title: _s(canvas['title']), ref: ref, eventId: _s(data?['event_id']));
  }
  final artifact = data?['artifact'];
  if (artifact is! Map || _s(artifact['id']).isEmpty) return null;
  return SharedArtifactItem(key, idx,
      session: _s(artifact['session']),
      id: _s(artifact['id']),
      version: (artifact['version'] as num?)?.toInt() ?? 1,
      title: _s(artifact['title']),
      kind: _s(artifact['kind']),
      url: _s(artifact['url']),
      to: _s(data?['to']),
      eventId: _s(data?['event_id']));
}

/// The desk's periodic `now:` status steer: slots, open events, work sessions
/// and the active-session list with message previews. It is transport state
/// for the agent, so the transcript shows it dimmed rather than as a user turn.
bool isDeskStatusPing(String text) {
  final t = text.trimLeft();
  return t.startsWith('now:') && t.contains('active_sessions');
}

String _s(dynamic v) => v?.toString() ?? '';

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool isSpeakTool(String n) => n == 'speak' || n.endsWith('__speak');

bool isMetaTool(String raw) => switch (toolBaseName(raw)) {
      'ask_user' ||
      'delegate_task' ||
      'cancel_delegated_task' ||
      'monitor' ||
      'present_file' =>
        true,
      _ => false,
    };

/// Setting a wake: shown above the composer while it waits, never as a row.
bool isWakeTool(String raw) =>
    const {'schedule_wake', 'schedule_followup'}.contains(toolBaseName(raw));

bool isRestartNote(String s) => s.trim().startsWith('Snippet restarted while');

bool looksLikeQuestionAnswer(String text) {
  final t = text.trim();
  if (t.isEmpty) return false;
  if (t == 'user skipped the question') return true;
  return t.contains('\n→ ') || t.startsWith('→ ');
}

int? eventMs(Map<String, dynamic> e) {
  final v = e['at_ms'];
  return v is num ? v.toInt() : null;
}

DateTime? eventTime(Map<String, dynamic> e) {
  final ms = eventMs(e);
  if (ms != null && ms > 0) return DateTime.fromMillisecondsSinceEpoch(ms);
  final raw = e['at'] ?? e['created_at'];
  if (raw is num && raw > 0) {
    return DateTime.fromMillisecondsSinceEpoch(
        raw > 100000000000 ? raw.toInt() : (raw * 1000).toInt());
  }
  if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw)?.toLocal();
  return null;
}

/// Time from the message before a run (events `[from, to)`) to the reply that
/// ends it, from `at_ms` stamps; null when unstamped or under a second.
Duration? transcriptRunDuration(
    List<Map<String, dynamic>> events, int from, int to) {
  int? start;
  for (var i = from - 1; i >= 0 && start == null; i--) {
    start = eventMs(events[i]);
  }
  int? end;
  if (to < events.length && events[to]['kind'] == 'assistant_text') {
    end = eventMs(events[to]);
  }
  for (var i = to - 1; i >= from && end == null; i--) {
    end = eventMs(events[i]);
  }
  if (start == null || end == null || end - start < 1000) return null;
  return Duration(milliseconds: end - start);
}

/// "Lead denied · cmd · 9:20" for a denial by an agent; null for anything a
/// human or a rule decided, which needs no line.
String? decisionDenialLine(Map<String, dynamic> e) {
  final outcome = _s(e['outcome']).trim();
  if (outcome.isEmpty) return null;
  final byRaw = _s(e['by']).trim();
  final humanActor = byRaw.isEmpty || byRaw == 'human' || byRaw == 'user';
  final automatic = byRaw == 'rule' || _s(e['via']).trim() == 'rule';
  if (outcome != 'denied' || humanActor || automatic) return null;
  final actor = byRaw == 'lead' ? 'Lead' : byRaw;
  final at = (e['at'] as num?)?.toInt() ?? 0;
  var time = '';
  if (at > 0) {
    final dt = DateTime.fromMillisecondsSinceEpoch(at * 1000).toLocal();
    time = wallClock(dt);
  }
  final rawSummary = _s(e['summary']).trim();
  final summary = rawSummary.isEmpty
      ? _s(e['tool_name']).trim()
      : ApprovalSummary.parse(rawSummary)
          .shownCommand
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
  return [
    '$actor denied',
    if (summary.isNotEmpty) summary,
    if (time.isNotEmpty) time,
  ].join(' · ');
}

final _providerLimit = RegExp(
    r"^(?:you(?:'|\u2019)ve|you have) (?:hit|reached) (?:your|the) .{0,40}limit",
    caseSensitive: false);

/// A provider's own short notice that the account hit a usage limit, such as
/// "You've hit your 5-hour limit · resets 1:30pm (UTC)".
bool isProviderLimitLine(String text) =>
    text.length < 160 && !text.contains('\n') && _providerLimit.hasMatch(text);

/// A limit card, switch, wait or limit error comes after [idx] in the same
/// turn (before the next message from the user).
bool limitEventFollows(List<Map<String, dynamic>> events, int idx) {
  for (var j = idx + 1; j < events.length; j++) {
    final k = _s(events[j]['kind']);
    if (k == 'user_input' || k == 'steer') return false;
    if (k == 'limit_reached' || k == 'profile_switched' || k == 'limit_wait') {
      return true;
    }
    if (k == 'model_error' &&
        RegExp(r'limit|quota', caseSensitive: false)
            .hasMatch(_s(events[j]['message']))) {
      return true;
    }
  }
  return false;
}

/// The session moved off [profile] after the limit at [idx], before the
/// user wrote again.
bool switchedAwayFrom(
    List<Map<String, dynamic>> events, int idx, String profile) {
  final p = profile.trim().toLowerCase();
  if (p.isEmpty) return false;
  for (var j = idx + 1; j < events.length; j++) {
    final e = events[j];
    final k = _s(e['kind']);
    if (k == 'user_input' || k == 'steer') return false;
    if (k == 'profile_switched' && _s(e['from']).trim().toLowerCase() == p) {
      return true;
    }
  }
  return false;
}
