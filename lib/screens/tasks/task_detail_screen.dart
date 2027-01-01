import 'dart:convert';

import '../../error_text.dart';
import '../../composer/message_item_strip.dart' show MessageItemInput;
import '../../desk/approval_card.dart' show DeskNeedsButton;
import '../../desk/reader/density.dart' show kInlineIconGap, kTightChat;
import '../../composer/desk_plus_menu.dart' show DeskRoundPlus;
import '../../plain_error.dart';
import '../session_list_row.dart' show diffLabel;
import '../../task_reason.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../chat/fold_card.dart';
import '../../chat/open_cards.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../chat/message_body.dart'
    show ChatMessageBody, ChatMessageWithAttachments;
import '../../composer/chat_composer.dart';
import '../../composer/thread_composer_kit.dart';
import '../../composer/voice_note.dart';
import '../../desk/desk_list.dart' show DeskRetry;
import '../../desk/desk_rows.dart' show DeskCardButton, DeskRaised;
import '../../desk/reader/reader_bubble.dart'
    show ReaderSpeaker, kBubbleRunGap, kBubbleTurnGap;
import '../../desk/reader/reader_header.dart';
import '../../desk/reader/reader_markdown.dart' show readerBody, readerStrong;
import '../../desk/reader/reader_post.dart';
import '../../desk/tasks/desk_tasks_page.dart' show showDeskTask;
import '../../desk/tasks/task_updates.dart';
import '../../desk_prefs.dart';
import '../../desk_tokens.dart';
import '../../drafts.dart';
import '../../media_views.dart' show SentAttachmentMedia, parseSentAttachments;
import '../../composer/composer_attachments.dart';
import '../../desktop_pick.dart' show PickedLocalFile;
import '../../composer/composer_card.dart' show ComposerIconButton;
import '../../swr.dart';
import '../../coordination/coordination_thread_state.dart';
import '../../models.dart';
import '../../platform.dart';
import '../../text_size.dart' show desktopTextScale, scaledChrome;
import '../../theme.dart';
import '../../widgets.dart';
import '../../mochi.dart';
import '../../panel.dart' show presentScreen;
import '../../shell_panel.dart' show openSessionInTab;
import '../mobile_chrome.dart';
import '../agent_records.dart' show BoardLog;
import '../session.dart' show SessionScreen;
import 'task_common.dart' show openTaskDetail, openTasksInTab, taskAge;
import 'task_view.dart' show showWorktreeFacts, taskGroupOrder;
import 'task_rows.dart' show taskHairline, TaskStatusIcon;
import '../../tap_detector.dart';
import 'task_sheet_parts.dart';
import 'task_checklist.dart';
import '../agent_thread_cards.dart' show promptTaskReviewFinding;
import 'task_phone.dart' show priorityWord, taskOwnerAgent;
import '../artifact_viewer.dart' show artifactIcon, openArtifact;
import '../../chat/inline_refs.dart' show refBuilders, refInlineSyntaxes;
import '../../desk/work_mark.dart' show WorkMark, WorkState;

part '../../desk/tasks/desk_task_view.dart';

/// The message box's hint while Send back waits for its note.
const _kSendBackHint = 'What should change? Sending returns the task';

/// One task: its state, its roster, its links, and its own message room.
///
/// The room is the whole point of a task owning a thread. Agents assigned to
/// this task — and the human — read and post here, and nobody on a DIFFERENT
/// task is woken by it, which is what a single global board could not give.
// Desktop desks are neutral: failures and blockers read as words in fg1/fg2,
// never red or amber text; amber is kept for the needs-you dot.
Color get _deskDanger => kMobile ? AppColors.danger : AppColors.fg1;
Color get _deskRun => kMobile ? AppColors.run : AppColors.fg2;

class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({
    super.key,
    required this.client,
    required this.taskId,
    this.onClose,
    this.embedded = false,
    this.pane = false,
    this.full = false,
    this.onFull,
    this.seed,
    this.sessions = const {},
    this.agentNames = const {},
    this.position,
    this.onStep,
    @visibleForTesting this.pickFiles,
  });

  final DaemonClient client;
  final Future<List<PickedLocalFile>> Function()? pickFiles;
  final String taskId;
  final VoidCallback? onClose;
  final bool embedded;
  final bool pane;

  /// Desktop: the full view, with the side column.
  final bool full;

  /// Desktop: switches between the full view and the list beside it.
  final VoidCallback? onFull;

  /// What the list already knows, shown until the task's own copy lands.
  final TaskItem? seed;
  final Map<String, SessionInfo> sessions;
  final Map<String, String> agentNames;

  /// Where this task sits in the list beside it, as (index from 1, count),
  /// for the "1 of 7" and its arrows in the pane header.
  final (int, int)? position;

  /// Steps the list beside the pane to the previous (-1) or next (1) task.
  final ValueChanged<int>? onStep;

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  late TaskItem? task = kMobile ? null : widget.seed;
  late final TaskDetailUpdates _taskUpdates;
  List<TaskAgent> roster = const [];
  TaskLinks links = const TaskLinks();
  late bool loading = task == null;
  String? error;
  bool busy = false;

  CoordinationThreadState? room;
  final _composer = MessageItemInput();
  bool _postingNote = false;
  late final ComposerAttachmentController _attachments =
      ComposerAttachmentController(
    client: widget.client,
    onToast: (msg, {bool danger = false}) {
      if (mounted) toast(context, msg, danger: danger);
    },
    pickFilesOverride: widget.pickFiles,
  )..addListener(_onAttachments);

  void _onAttachments() {
    if (mounted) setState(() {});
  }

  void _update(VoidCallback change) => setState(change);

  String _noteSignature(String? to) {
    final body = _attachments.bodyWith(_composer.text);
    return jsonEncode(
        [to, body, for (final a in _attachments.outgoing(body)) a.toSend()]);
  }

  /// An unsettled note goes back to whoever it was for, under the same key.
  void _restoreRecipient() {
    final held = Drafts.instance.attemptSignature(_kit.draftKey);
    if (held == null) return;
    final to = (jsonDecode(held) as List).first as String?;
    if (_noteSignature(to) == held) addressee = to;
  }

  final _noteFocus = FocusNode(debugLabel: 'task-note');
  // Desktop only.
  final _scroll = ScrollController();
  List<ArtifactInfo> _artifacts = const [];
  Map<String, String> _loadedNames = const {};
  late final VoiceNoteController _voice = VoiceNoteController(
    client: widget.client,
    onToast: (msg, {bool danger = false}) {
      if (mounted) toast(context, msg, danger: danger);
    },
    onConfirmTake: (bytes, name) =>
        _attachments.attachRecordedTake(bytes, name, _voice.uploadTake),
  );
  late final ThreadComposerKit _kit = ThreadComposerKit(
    input: _composer,
    attachments: _attachments,
    voice: _voice,
    draftKey: Drafts.keyFor(widget.client.baseUrl, 'task:${widget.taskId}'),
    onToast: (msg) {
      if (mounted) toast(context, msg);
    },
  );

  Map<String, String> get _names =>
      _loadedNames.isEmpty ? widget.agentNames : _loadedNames;
  Map<String, SessionInfo> get _sessionsById => {
        ...widget.sessions,
        if (session case final s?) s.id: s,
      };

  void _retry() {
    setState(() {
      loading = true;
      error = null;
    });
    unawaited(_load());
  }

  List<TaskTurn> turns = const [];
  List<BoardEntry> log = const [];
  bool logExpanded = false;
  SessionInfo? session;
  String? addressee;
  int _lastSequence = -1;
  Timer? _crewDebounce;
  Revalidator? _crewLive;

  @override
  void initState() {
    super.initState();
    _taskUpdates = TaskDetailUpdates(widget.client, widget.taskId, (fresh) {
      if (mounted && task != null) setState(() => task = fresh);
    });
    if (!kMobile) {
      session = widget.sessions[widget.seed?.sessionId];
    }
    _kit.start();
    _restoreRecipient();
    _load();
  }

  /// The list can learn of a change first, such as a move of several tasks.
  @override
  void didUpdateWidget(TaskDetailScreen old) {
    super.didUpdateWidget(old);
    final listed = widget.seed, shown = task;
    if (kMobile || listed == null || shown == null) return;
    final moved = listed.status != old.seed?.status ||
        listed.updatedAt != old.seed?.updatedAt;
    if (moved &&
        (listed.status != shown.status || listed.updatedAt != shown.updatedAt)) {
      unawaited(_taskUpdates.refresh());
    }
  }

  @override
  void dispose() {
    _taskUpdates.dispose();
    room?.removeListener(_onRoomChanged);
    room?.dispose();
    _kit.dispose();
    _voice.dispose();
    _scroll.dispose();
    _noteFocus.dispose();
    _composer.dispose();
    _attachments.dispose();
    _crewDebounce?.cancel();
    _crewLive?.dispose();
    super.dispose();
  }

  void _onRoomChanged() {
    if (!mounted) return;
    setState(() {});
    final newest = room?.events.lastOrNull?.sequence ?? -1;
    if (newest != _lastSequence) {
      _lastSequence = newest;
      _crewDebounce?.cancel();
      _crewDebounce = Timer(const Duration(milliseconds: 800), _refreshCrew);
    }
  }

  Future<void> _refreshCrew() async {
    try {
      final roster = await widget.client.taskAgents(widget.taskId);
      final turns = await widget.client.taskTurns(widget.taskId);
      final log = await widget.client.taskLog(widget.taskId);
      if (!mounted) return;
      setState(() {
        this.roster = roster;
        this.turns = turns;
        this.log = log;
      });
    } catch (_) {}
  }

  bool get _closed => const {
        TaskStatus.done,
        TaskStatus.failed,
        TaskStatus.cancelled,
      }.contains(task?.status);

  bool _holdsTurn(TaskAgent a) => !_closed && a.active && a.hasSessionLease;

  String _memberLabel(TaskAgent a) {
    if (_closed) return '';
    if (!a.active) return 'left';
    if (a.hasSessionLease) return 'has the turn';
    return (a.workSessionId ?? '').isEmpty ? 'waiting' : 'in the session';
  }

  Future<void> _loadDeskExtras(TaskItem task) async {
    try {
      final agents = await widget.client.coordinationAgents();
      if (!mounted) return;
      setState(() => _loadedNames = {
            for (final a in agents)
              if (a.displayName.trim().isNotEmpty) a.id: a.displayName.trim(),
          });
    } catch (_) {}
    if (task.sessionId.isEmpty) return;
    try {
      final artifacts = await widget.client.artifacts(task.sessionId);
      if (mounted) setState(() => _artifacts = artifacts);
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final task = await _taskUpdates.read();
      if (!kMobile) unawaited(_loadDeskExtras(task));
      final roster = await widget.client.taskAgents(widget.taskId);
      final links = await widget.client.taskLinks(widget.taskId);
      Map<String, String> titles = const {};
      try {
        titles = {for (final x in await widget.client.tasks()) x.id: x.title};
      } catch (_) {}
      SessionInfo? routed;
      try {
        if (task.sessionId.isNotEmpty) {
          final all = await widget.client.sessions();
          routed = all.where((s) => s.id == task.sessionId).firstOrNull;
        }
      } catch (_) {}
      if (!mounted) return;
      this.titles = titles;
      // The room is keyed by the task's own thread id, which the daemon derives
      // from the task — so a client never invents one, and reconnecting lands in
      // the same conversation.
      final room = CoordinationThreadState(
          client: widget.client, threadId: task.threadId)
        ..addListener(_onRoomChanged);
      room.attachLive();
      unawaited(room.refresh());
      unawaited(_refreshCrew());
      _crewLive?.dispose();
      _crewLive = Revalidator(
          client: widget.client,
          on: (e) => e['kind'] == 'agent_board',
          debounce: const Duration(seconds: 2),
          onRevalidate: ({required bool force}) {
            if (turns.lastOrNull?.open ?? false) unawaited(_refreshCrew());
          });
      setState(() {
        this.task = _taskUpdates.latest ?? task;
        this.roster = roster;
        this.links = links;
        this.room = room;
        session = routed ?? session;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = thrownText(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _publish(TaskItem t) {
    final feed = widget.client.swr.entry<List<TaskItem>>('coordination:tasks');
    final data = feed.data;
    if (data == null) return;
    feed.mutate([for (final x in data) x.id == t.id ? t : x]);
  }

  /// Desktop: a finding that did not send.
  String _unsentFinding = '';

  /// Where Send back will return the task once a note is written: set
  /// while the message box asks for it, null otherwise.
  TaskStatus? _sendBackTo;

  Future<void> _setStatus(TaskStatus status,
      {bool sendBack = false, bool asked = false}) async {
    final before = task;
    if (before == null || busy) return;
    if (status == TaskStatus.done && before.checklistCompletionHold != null)
      return;
    if (!sendBack && _sendBackTo != null) setState(() => _sendBackTo = null);
    String? finding;
    // Desktop: a note already written in the composer goes back with it,
    // and so does the note the message box asked for, on either.
    final note = sendBack && (!kMobile || asked) && _attachments.isEmpty
        ? _composer.text.trim()
        : '';
    // With no note and no checklist, ask for the note first: the cursor
    // goes to the message box with a hint, and the task goes back when
    // the note is sent.
    if (sendBack && !before.hasChecklist && note.isEmpty) {
      setState(() => _sendBackTo = status);
      _noteFocus.requestFocus();
      return;
    }
    if (sendBack && before.hasChecklist && note.isNotEmpty) {
      finding = note;
    } else if (sendBack && before.hasChecklist) {
      finding = (await promptTaskReviewFinding(context,
              initial: _unsentFinding))
          ?.trim();
      if (!mounted ||
          before.id != widget.taskId ||
          finding == null ||
          finding.isEmpty) return;
      if (!kMobile) _unsentFinding = finding;
    }
    setState(() => busy = true);
    // A desk edit can invalidate a verdict while we are looking at it.
    // Don't announce completion to the board before the daemon accepts it.
    if (!before.hasChecklist) {
      final moved = before.movedTo(status);
      setState(() => task = moved);
      _publish(moved);
    }
    try {
      final updated =
          await _taskUpdates.setStatus(before, status, finding: finding);
      if (!mounted) return;
      setState(() => task = updated);
      _unsentFinding = '';
      _publish(updated);
      if (note.isNotEmpty) finding == null ? await _send() : _composer.clear();
    } catch (e) {
      if (!mounted) return;
      final current =
          e is TaskVerdictConflict ? _taskUpdates.latest ?? before : before;
      setState(() => task = current);
      _publish(current);
      toast(context, thrownText(e), danger: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _addAgent() async {
    final agents = await widget.client.coordinationAgents();
    if (!mounted) return;
    final onTask = roster.where((r) => r.active).map((r) => r.agentId).toSet();
    // Lead is not a task agent; it coordinates, so it is not
    // offered for membership either.
    final candidates =
        agents.where((a) => !onTask.contains(a.id) && !a.isLead).toList();
    if (candidates.isEmpty) {
      toast(context, 'Every agent is already on this task');
      return;
    }
    final picked = await showAppSheet<String>(
      context,
      title: 'Add an agent',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in candidates)
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => Navigator.of(context).pop(a.id),
                child: Padding(
                  padding:
                      EdgeInsets.symmetric(horizontal: S.s4, vertical: S.s12),
                  child: Row(children: [
                    AppIcon('agent', size: 16, color: AppColors.fg3),
                    SizedBox(width: S.of(10)),
                    Expanded(
                      child: Text(a.humanName,
                          style: sans(13, color: AppColors.fg1)),
                    ),
                  ]),
                ),
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final before = roster;
    setState(() => roster = [
          ...roster,
          TaskAgent.fromJson({
            'task_id': widget.taskId,
            'agent_id': picked,
            'role': 'implementer',
            'status': roster.any((r) => r.active) ? 'waiting' : 'active',
            'added_at': DateTime.now().toUtc().toIso8601String(),
          }),
        ]);
    try {
      await widget.client.addTaskAgent(widget.taskId, picked);
      final updated = await widget.client.taskAgents(widget.taskId);
      if (!mounted) return;
      setState(() => roster = updated);
    } catch (e) {
      if (!mounted) return;
      setState(() => roster = before);
      toast(context, thrownText(e), danger: true);
    }
  }

  Future<void> _transferLeaseTo(TaskAgent target) async {
    final currentActive = roster.firstWhere(
      (a) => a.hasSessionLease && a.active,
      orElse: () => roster.first,
    );
    final confirm = await showAppSheet<bool>(
      context,
      title: 'Pass the turn',
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: S.s8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Pass the turn to ${target.agentId}?\nThey carry on in the same workspace. ${currentActive.agentId} stays in the room and can still talk.',
              style: sans(13, color: AppColors.fg2, height: 1.4),
            ),
            SizedBox(height: S.s16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text('Cancel', style: sans(13, color: AppColors.fg3)),
                ),
                SizedBox(width: S.s8),
                ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text('Pass the turn', style: sans(13)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (confirm != true || !mounted) return;
    final before = roster;
    TaskAgent withStatus(TaskAgent a, String status) => TaskAgent.fromJson({
          'task_id': a.taskId,
          'agent_id': a.agentId,
          'role': a.role,
          'work_session_id': a.workSessionId,
          'scope': a.scope,
          'status': status,
          'added_at': a.addedAt,
          'removed_at': a.removedAt,
        });
    setState(() => roster = [
          for (final a in roster)
            a.agentId == target.agentId
                ? withStatus(a, 'active')
                : a.agentId == currentActive.agentId
                    ? withStatus(a, 'waiting')
                    : a
        ]);
    try {
      await widget.client.transferTaskLease(
        widget.taskId,
        currentActive.agentId,
        target.agentId,
      );
      await _refreshCrew();
    } catch (e) {
      if (!mounted) return;
      setState(() => roster = before);
      toast(context, thrownText(e), danger: true);
    }
  }

  Future<void> _pickAddressee() async {
    final members = roster.where((a) => a.active).map((a) => a.agentId);
    final choice = await showAppSheet<String>(
      context,
      title: 'Who is this for?',
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final (value, label) in [
          ('', _defaultAddressee),
          for (final m in members) (m, m),
          ('lead', 'Lead'),
        ])
          InkWell(
            onTap: () => Navigator.of(context).pop(value),
            child: SizedBox(
              height: 44,
              child: Row(children: [
                if (value.isNotEmpty) ...[
                  AgentMochi(value, size: 18),
                  SizedBox(width: S.of(10)),
                ],
                Expanded(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(14, color: AppColors.fg1)),
                ),
              ]),
            ),
          ),
      ]),
    );
    if (choice == null || !mounted) return;
    setState(() => addressee = choice.isEmpty ? null : choice);
  }

  String get _defaultAddressee {
    final holder =
        roster.where((a) => a.active && a.hasSessionLease).firstOrNull;
    return holder == null || _closed ? 'The room' : holder.agentId;
  }

  Widget _addresseeBar() {
    if (!roster.any((a) => a.active)) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        onTap: _postingNote ? null : _pickAddressee,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: S.s20),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Text('To ${addressee ?? _defaultAddressee}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13, color: AppColors.fg3)),
              ),
              SizedBox(width: S.s4),
              AppIcon('chevron-down', size: 12, color: AppColors.fg3),
            ]),
          ),
        ),
      ),
    );
  }

  String _turnSummary(TaskTurn t) {
    if (t.open) return 'working now';
    String count(int n, String one) =>
        n == 0 ? '' : (n == 1 ? '1 $one' : '$n ${one}s');
    final parts = [
      count(t.files.length, 'file'),
      count(t.commits.length, 'commit')
    ].where((p) => p.isNotEmpty);
    return parts.isEmpty ? 'no changes' : parts.join(' · ');
  }

  Future<void> _showTurn(TaskTurn t) => showAppSheet<void>(
        context,
        title: '${t.agentId}: ${_turnSummary(t)}',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (t.open)
              Text('Files and commits are measured when the turn ends.',
                  style: sans(13, color: AppColors.fg3, height: 1.4)),
            for (final line in [...t.commits, ...t.files])
              Padding(
                padding: EdgeInsets.only(bottom: S.s6),
                child: Text(line, style: codeMono(12, color: AppColors.fg2)),
              ),
            if (t.sessionId.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    final tab = openSessionInTab;
                    if (!kMobile && tab != null) {
                      tab(widget.client, t.sessionId, t.agentId);
                      return;
                    }
                    presentScreen(context,
                        builder: (_, close) => SessionScreen(
                            client: widget.client,
                            sessionId: t.sessionId,
                            title: t.agentId,
                            onMenu: close));
                  },
                  child: Text('Open session',
                      style: sans(13, color: AppColors.accent)),
                ),
              ),
          ],
        ),
      );

  void _openSession(TaskItem t) {
    if (t.sessionId.isEmpty) return;
    final name = (session?.title ?? '').trim();
    final title = name.isEmpty ? 'Session' : name;
    final tab = openSessionInTab;
    if (!kMobile && tab != null) {
      tab(widget.client, t.sessionId, title);
      return;
    }
    presentScreen(context,
        builder: (_, close) => SessionScreen(
            client: widget.client,
            sessionId: t.sessionId,
            title: title,
            onMenu: close));
  }

  String _speakerId(CoordinationEvent e) =>
      e.eventType == 'task.lease_transferred'
          ? (e.payload['from_agent_id']?.toString() ?? e.actorId)
          : e.actorId;

  /// A review verdict reads as one quiet line, not a message bubble.
  String? _verdictLine(CoordinationEvent e) =>
      taskVerdictLine(e, (id) => id, knownTitle: task?.title);

  /// The speaker's name and what the post is doing: who it names, whose turn
  /// it passes, or that it needs an answer.
  Widget _speaker(CoordinationEvent e, double size) {
    final passing = e.eventType == 'task.lease_transferred';
    final name = _speakerId(e);
    final kind = e.payload['kind']?.toString();
    final to = e.addressedTo;
    return Expanded(
      child: Text.rich(
        TextSpan(children: [
          TextSpan(
              text: name,
              style: sans(size, weight: W.label, color: AppColors.fg2)),
          if (passing)
            TextSpan(
                text: ' passed the turn to ${e.payload['to_agent_id'] ?? ''}',
                style: sans(size, color: AppColors.accent))
          else if (to.isNotEmpty)
            TextSpan(
                text: ' to ${to.join(', ')}',
                style: sans(size, color: AppColors.fg3)),
          if (kind == 'question' || kind == 'blocker')
            TextSpan(
                text: ' · $kind',
                style: sans(size,
                    color: kind == 'blocker' ? _deskDanger : AppColors.fg3)),
        ]),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _addressed(CoordinationEvent e, Widget message) {
    if (e.addressedTo.isEmpty) return message;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('To ${e.addressedTo.join(', ')}',
            style: sans(12, color: AppColors.fg3)),
        SizedBox(height: S.s4),
        message,
      ],
    );
  }

  Future<void> _linkTask() async {
    final cached =
        widget.client.swr.entry<List<TaskItem>>('coordination:tasks').data;
    final all = cached ?? await widget.client.tasks();
    if (!mounted) return;
    final other = all.where((t) => t.id != widget.taskId).toList();
    if (other.isEmpty) {
      toast(context, 'No other task to link to');
      return;
    }
    final picked = await showAppSheet<String>(
      context,
      title: 'Blocks which task?',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final t in other)
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => Navigator.of(context).pop(t.id),
                child: Padding(
                  padding:
                      EdgeInsets.symmetric(horizontal: S.s4, vertical: S.s12),
                  child: Text(t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13, color: AppColors.fg1)),
                ),
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    try {
      await widget.client.linkTasks(widget.taskId, picked);
      final updated = await widget.client.taskLinks(widget.taskId);
      if (!mounted) return;
      setState(() => links = updated);
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  Future<void> _send() async {
    if (_postingNote || !_attachments.checkSendable()) return;
    // The note Send back asked for: the task goes back with it.
    final back = _sendBackTo;
    if (back != null) {
      if (_composer.text.trim().isEmpty) return;
      setState(() => _sendBackTo = null);
      await _setStatus(back, sendBack: true, asked: true);
      return;
    }
    if (!kMobile && _voice.isActive) {
      if (_attachments.fileCount >= 8) {
        toast(context, 'Remove a file to add this recording');
        return;
      }
      if (_voice.isRecording) await _voice.stop();
      if (_voice.hasTake &&
          !await _voice.confirmTake((bytes, name) => _attachments
              .attachRecordedTake(bytes, name, _voice.uploadTake))) {
        return;
      }
      if (!mounted) return;
    }
    final typed = _composer.text;
    final text = typed.trim();
    final room = this.room;
    if (_postingNote || room == null || (text.isEmpty && _attachments.isEmpty)) {
      return;
    }
    if (!_attachments.checkSendable()) return;
    final body = _attachments.bodyWith(text);
    if (!_attachments.checkMessage(body)) return;
    final files = _attachments.outgoing(body);
    final to = addressee;
    final draftKey = _kit.draftKey;
    final sentFiles = _attachments.readyDrafts().map((d) => d.id).join('|');
    final signature = _noteSignature(to);
    // Saved before it goes, so a lost answer or a restart cannot post it twice.
    final key = Drafts.instance.attempt(draftKey, signature) ??
        'task-${widget.taskId}-${DateTime.now().microsecondsSinceEpoch}';
    Drafts.instance.keepAttempt(draftKey, signature, key);
    setState(() => _postingNote = true);
    final sent = await room.send(
      to: to == null ? const [] : [to],
      actorKind: 'human',
      actorId: 'local',
      body: body,
      attachments: files,
      idempotencyKey: key,
    );
    if (sent != null) Drafts.instance.settleAttempt(draftKey);
    if (!mounted) {
      final left = Drafts.instance.of(draftKey);
      if (sent != null &&
          left?.text == typed &&
          left!.attachments.map((d) => d.id).join('|') == sentFiles) {
        Drafts.instance.save(draftKey, const Draft(), now: true);
      }
      return;
    }
    setState(() => _postingNote = false);
    if (sent == null) {
      if (room.error != null) toast(context, room.error!, danger: true);
    } else {
      // Keep anything typed while it was on its way.
      final now = _composer.text;
      now.startsWith(typed)
          ? _composer.text = now.substring(typed.length)
          : _composer.clear();
      _attachments.clear();
      setState(() => addressee = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = task;
    if (!kMobile) {
      return Material(color: AppColors.surface1, child: _deskPage(t));
    }
    return Scaffold(
      backgroundColor: AppColors.paneBg,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          _mobileTopBar(t),
          Expanded(
            child: _body(t),
          ),
        ]),
      ),
    );
  }

  Map<String, String> titles = const {};

  TaskNote _note(TaskItem t) => taskNote(
        status: t.status.wire,
        statusReason: t.statusReason,
        waitingOn: t.waitingOn,
        currentStep: t.currentStep,
        supersededBy: t.supersededBy,
        titleOf: (id) => titles[id],
      );

  Widget _body(TaskItem? t) {
    return loading
        ? const DeskPageSkeleton()
        : error != null
            ? Center(
                child: Padding(
                  padding: EdgeInsets.all(S.s24),
                  child: ErrorText(error!,
                      textAlign: TextAlign.center,
                      style: sans(12, color: _deskRun)),
                ),
              )
            : t == null
                ? const EmptyState(icon: 'layers', title: 'Task not found')
                : _mobileBody(t);
  }

  // ---- desktop one-page layout ----

  /// The session only when its repo numbers are this task's own (see
  /// [showWorktreeFacts]); otherwise Branch and Changes stay hidden.
  SessionInfo? _fs(TaskItem t) =>
      showWorktreeFacts(t, session) ? session : null;

  /// The agent's latest turn on this task, if it has had one.
  TaskTurn? _lastTurn(TaskAgent a) =>
      turns.where((t) => t.agentId == a.agentId).lastOrNull;

  /// One status word per agent: a turn that is running reads "working
  /// now", the same words the room and the turn sheet use.
  String _agentLabel(TaskAgent a) {
    final turn = _lastTurn(a);
    if (!_closed && a.active && (turn?.open ?? false)) return 'working now';
    return _memberLabel(a);
  }

  // ---- phone v5 layout ----

  Widget _mobileTopBar(TaskItem? t) => MobileBackBar(
        title: 'Task',
        onBack: widget.onClose ?? () => Navigator.of(context).maybePop(),
        trailing: [
          RoundBtn(
            icon: 'more-horizontal',
            size: 44,
            iconSize: 19,
            tooltip: 'Task actions',
            onTap: t == null ? null : _statusMenu,
          ),
        ],
      );

  /// The status moves the old column picker offered, behind the ⋯ button.
  void _statusMenu() {
    final t = task;
    if (t == null || busy) return;
    final allowed = [
      for (final s in TaskStatus.values)
        if (s == t.status ||
            (s != TaskStatus.inProgress &&
                (s == TaskStatus.todo ||
                    !{TaskStatus.done, TaskStatus.failed, TaskStatus.cancelled}
                        .contains(t.status))))
          s,
    ];
    final size = MediaQuery.sizeOf(context);
    showMenu<TaskStatus>(
      context: context,
      position:
          RelativeRect.fromLTRB(size.width - 56, M.appBarHeight + 8, 16, 0),
      items: [
        for (final s in allowed)
          PopupMenuItem(
            value: s,
            enabled: s != t.status && (s != TaskStatus.done || !t.hasChecklist),
            child: Text(s.label,
                style: sans(15,
                    color: s == t.status ? AppColors.fg3 : AppColors.fg1)),
          ),
      ],
    ).then((s) {
      if (s != null && s != t.status) _setStatus(s);
    });
  }

  Widget _mobileBody(TaskItem t) => Column(children: [
        Expanded(
          child: CustomScrollView(slivers: [
            SliverToBoxAdapter(child: _mobileV5Head(t)),
            SliverToBoxAdapter(child: _mobileV5Groups(t)),
            ..._roomSlivers(),
            SliverToBoxAdapter(child: SizedBox(height: S.s40)),
          ]),
        ),
        _addresseeBar(),
        _composerBar(),
      ]);

  Widget _mobileV5Head(TaskItem t) {
    final age = taskAge(t);
    final inReview = t.status == TaskStatus.inReview;
    return Padding(
      padding: EdgeInsets.fromLTRB(M.gutter, S.s4, M.gutter, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t.title,
            style: sans(17,
                weight: W.strong, height: 22 / 17, color: AppColors.fg1)),
        SizedBox(height: S.s6),
        Row(children: [
          TaskStatusIcon(t.status, size: 16),
          SizedBox(width: S.s8),
          Flexible(
            child: Text(
                [
                  t.status.label,
                  if (t.createdById.isNotEmpty) _name(t.createdById),
                  if (age.isNotEmpty) age,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(14, color: inReview ? _deskRun : AppColors.fg3)),
          ),
        ]),
        if (inReview) ...[
          SizedBox(height: S.of(14)),
          Row(children: [
            Expanded(
                child: _v5Action('Send back',
                    onTap: busy
                        ? null
                        : () =>
                            _setStatus(TaskStatus.inProgress, sendBack: true))),
            SizedBox(width: S.s8),
            Expanded(
                child: _v5Action('Approve',
                    primary: !busy && t.checklistCompletionHold == null,
                    onTap: busy || t.checklistCompletionHold != null
                        ? null
                        : () => _setStatus(TaskStatus.done))),
          ]),
        ],
      ]),
    );
  }

  static String _name(String id) =>
      id.isEmpty ? id : id[0].toUpperCase() + id.substring(1);

  Widget _v5Action(String label, {bool primary = false, VoidCallback? onTap}) =>
      TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Container(
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: primary ? AppColors.accentFill : AppColors.tint2,
              borderRadius: BorderRadius.circular(R.of(8)),
              border: primary ? null : Border.all(color: taskHairline),
            ),
            child: Text(label,
                style: sans(14,
                    weight: W.label,
                    color: primary ? AppColors.accentFg : AppColors.fg1)),
          ),
        ),
      );

  Widget _v5Label(String text) => Padding(
        padding: EdgeInsets.fromLTRB(S.s16, S.of(14), 0, S.s6),
        child: Text(text, style: sans(13, color: AppColors.fg3)),
      );

  Widget _v5Card({required Widget child, EdgeInsets? padding}) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.tint1,
          borderRadius: BorderRadius.circular(R.of(14)),
          border: Border.all(color: taskHairline),
        ),
        padding: padding ?? EdgeInsets.symmetric(horizontal: S.of(14)),
        child: child,
      );

  Widget _mobileV5Groups(TaskItem t) {
    final brief = t.description.trim().isNotEmpty ? t.description : t.plan;
    return Padding(
      padding: EdgeInsets.fromLTRB(M.gutter, 0, M.gutter, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _v5Label('Brief'),
        _v5Card(
          padding: EdgeInsets.fromLTRB(S.of(14), S.s12, S.of(14), S.s12),
          child: brief.trim().isEmpty
              ? Text('No brief yet.', style: sans(15, color: AppColors.fg3))
              : _Description(markdown: brief, size: 13, clamp: true),
        ),
        TaskChecklistSection(t),
        if (_detailRows(t).isNotEmpty) ...[
          _v5Label('Details'),
          _v5Card(
              padding:
                  EdgeInsets.symmetric(horizontal: S.of(14), vertical: S.s8),
              child: Column(children: _detailRows(t))),
        ],
        _v5AgentsLabel(),
        if (roster.isEmpty)
          _v5Card(
            padding:
                EdgeInsets.symmetric(horizontal: S.of(14), vertical: S.s12),
            child: Text('Nobody assigned yet.',
                style: sans(14, color: AppColors.fg3)),
          )
        else
          _v5Card(
              child: Column(children: [
            for (final a in roster) _v5AgentRow(a),
          ])),
        SizedBox(height: S.s8),
        _v5Label('Log'),
        _v5Card(
          padding: EdgeInsets.fromLTRB(S.of(14), S.s8, S.of(14), S.s8),
          child: log.isEmpty
              ? Text('No log entries yet.',
                  style: sans(15, color: AppColors.fg3))
              : Column(children: [
                  SizeEase(
                    child: BoardLog(
                        entries: logExpanded || log.length <= 4
                            ? log
                            : log.sublist(0, 4),
                        showAgent: true),
                  ),
                  if (log.length > 4)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextAction(
                          logExpanded ? 'Show less' : 'Show all ${log.length}',
                          onTap: () =>
                              setState(() => logExpanded = !logExpanded)),
                    ),
                ]),
        ),
      ]),
    );
  }

  Widget _v5AgentsLabel() => Padding(
        padding: EdgeInsets.fromLTRB(S.s16, S.of(14), 0, S.s6),
        child: Row(children: [
          Expanded(
              child: Text('Agents', style: sans(13, color: AppColors.fg3))),
          IconBtn('plus',
              size: 32, iconSize: 16, tooltip: 'Add agent', onTap: _addAgent),
        ]),
      );

  Widget _v5AgentRow(TaskAgent a) => InkWell(
        onTap: (!_closed && a.active && !a.hasSessionLease)
            ? () => _transferLeaseTo(a)
            : null,
        child: SizedBox(
          height: 44,
          child: Row(children: [
            AgentMochi(a.agentId,
                size: 22,
                state: _holdsTurn(a)
                    ? AgentCharacterState.working
                    : AgentCharacterState.idle),
            SizedBox(width: S.s12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_name(a.agentId),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(14,
                          weight: W.label,
                          color: a.active ? AppColors.fg1 : AppColors.fg3)),
                  if (_memberLabel(a).isNotEmpty)
                    Text(_memberLabel(a),
                        style: sans(12, color: AppColors.fg3)),
                ],
              ),
            ),
          ]),
        ),
      );

  List<Widget> _detailRows(TaskItem t) {
    final holder =
        roster.where((a) => a.active && a.hasSessionLease).firstOrNull ??
            roster.where((a) => a.active).firstOrNull;
    final agentId =
        holder?.agentId ?? (t.createdByKind == 'agent' ? t.createdById : '');
    final reviewers = roster
        .where((a) => a.active && a.role.toLowerCase().contains('review'))
        .map((a) => a.agentId)
        .toList();
    final workspace = session?.projectFolder.split('/').last ?? '';
    final seat = [workspace, taskAge(t)].where((s) => s.isNotEmpty).join(' · ');
    final branch = _fs(t)?.branch ?? '';
    final changes = _fs(t)?.shownChanges;
    final files = _changedFiles();
    final changesText = changes != null
        ? '${diffLabel(changes.added, changes.removed) ?? ''}'
            '${changes.files > 0 ? ' · ${changes.files} ${changes.files == 1 ? 'file' : 'files'}' : ''}'
        : files.isEmpty
            ? ''
            : '${files.length} ${files.length == 1 ? 'file' : 'files'}';
    final paths = roster
        .where((a) => a.active && a.scope.trim().isNotEmpty)
        .map((a) => a.scope.trim())
        .toSet()
        .toList();
    final rows = <(String, String)>[
      ('Holder', _name(agentId)),
      ('Review', reviewers.isEmpty ? '' : reviewers.map(_name).join(', ')),
      ('Seat', seat),
      ('Branch', branch.trim()),
      ('Changes', changesText),
      ('Owned paths', paths.join(', ')),
    ];
    final shown = [
      for (final r in rows)
        if (r.$2.trim().isNotEmpty) r
    ];
    return [
      for (var i = 0; i < shown.length; i++)
        _detailRow(shown[i].$1, shown[i].$2,
            last: i == shown.length - 1,
            code: shown[i].$1 == 'Branch' || shown[i].$1 == 'Owned paths'),
    ];
  }

  /// Dim label left, value right (code face for paths), as a tight key list.
  Widget _detailRow(String label, String value,
          {bool last = false, bool code = false}) =>
      Container(
        constraints: const BoxConstraints(minHeight: 26),
        padding: EdgeInsets.symmetric(vertical: S.of(3)),
        child: Row(children: [
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(13, color: AppColors.fg3)),
          SizedBox(width: S.s12),
          Expanded(
            child: Text(value.isEmpty ? '—' : value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: code && value.isNotEmpty
                    ? codeMono(12, color: AppColors.fg3)
                    : sans(13,
                        color: value.isEmpty ? AppColors.fg3 : AppColors.fg1)),
          ),
        ]),
      );

  List<String> _changedFiles() {
    final seen = <String>{};
    final out = <String>[];
    for (final turn in turns) {
      for (final f in turn.files) {
        if (seen.add(f)) out.add(f);
      }
    }
    return out;
  }

  List<Widget> _roomSlivers() {
    final room = this.room;
    if (room == null) return const [];
    final events = [
      for (final e in room.visibleEvents)
        if (taskRoomPost(e)) e
    ];
    if (events.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(top: S.s16),
            child: const EmptyState(
              icon: 'message-text',
              title: 'No messages yet',
              body: 'Agents on this task talk here. You can add a note too.',
            ),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(S.s20, S.of(18), S.s20, S.s12),
        sliver: SliverList.builder(
          itemCount: events.length,
          itemBuilder: (_, i) {
            final e = events[i];
            final mine = e.actorKind == 'human';
            if (e.payload['meta'] case List(isNotEmpty: true)) {
              final verdict = _verdictLine(e);
              final message = ChatMessageWithAttachments(
                client: widget.client,
                body: verdict ?? e.body,
                mine: mine,
                attachments: e.payload['attachments'],
                meta: e.payload['meta'],
                eventId: e.eventId,
                wrapText: mine ? (text) => _noteBubble(e, text) : null,
              );
              return Padding(
                padding: EdgeInsets.only(
                    left: mine ? S.of(48) : 0, bottom: S.of(mine ? 14 : 18)),
                child: Column(
                    crossAxisAlignment: mine
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.start,
                    children: [
                      if (!mine && verdict == null) ...[
                        Row(children: [
                          AgentMochi(_speakerId(e), size: 18),
                          SizedBox(width: S.s8),
                          _speaker(e, 13)
                        ]),
                        SizedBox(height: S.s6),
                      ],
                      message,
                    ]),
              );
            }
            final raw = e.payload['body']?.toString() ?? '';
            final body = hideAttachmentMarkers(raw).trim();
            final field = e.payload['attachments'];
            final align =
                mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
            final media = SentAttachmentMedia.hasAttachments(raw, field: field)
                ? SentAttachmentMedia(
                    client: widget.client,
                    text: raw,
                    attachments: field,
                    crossAxisAlignment: align,
                  )
                : null;
            // Attachments sit above the text, outside its bubble.
            Widget withMedia(Widget text) => media == null
                ? text
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: align,
                    children: [
                      media,
                      if (body.isNotEmpty) ...[SizedBox(height: S.s6), text],
                    ],
                  );
            final verdictLine = _verdictLine(e);
            if (verdictLine != null) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Center(
                  child:
                      Text(verdictLine, style: sans(12, color: AppColors.fg3)),
                ),
              );
            }
            if (body.isEmpty && media == null) return const SizedBox.shrink();
            final md = MarkdownBody(
              data: body,
              selectable: true,
              styleSheet:
                  mine ? markdownStyle(context) : agentMarkdownStyle(context),
              inlineSyntaxes: refInlineSyntaxes,
              builders: {'pre': PreBlockBuilder(), ...refBuilders},
              onTapLink: (txt, href, title) => openMarkdownLink(href, context),
            );
            if (mine) {
              return Padding(
                padding: EdgeInsets.only(left: S.of(48), bottom: S.of(14)),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: withMedia(_noteBubble(e, md)),
                ),
              );
            }
            return Padding(
              padding: EdgeInsets.only(bottom: S.of(18)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    AgentMochi(_speakerId(e), size: 18),
                    SizedBox(width: S.s8),
                    _speaker(e, 13),
                  ]),
                  SizedBox(height: S.s6),
                  withMedia(md),
                ],
              ),
            );
          },
        ),
      ),
    ];
  }

  Widget _noteBubble(CoordinationEvent e, Widget child) => Container(
        padding: EdgeInsets.fromLTRB(S.of(15), S.of(10), S.of(15), S.of(11)),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(R.of(20)),
            topRight: Radius.circular(R.of(20)),
            bottomLeft: Radius.circular(R.of(20)),
            bottomRight: Radius.circular(R.sm),
          ),
        ),
        child: _addressed(e, child),
      );

  Widget _attachButton() => Builder(
        builder: (anchor) => ComposerIconButton('plus',
            tooltip: 'Attach', target: 48, onTap: () {
          if (!_postingNote) {
            unawaited(_attachments.pickFromSheet(context, anchor: anchor));
          }
        }),
      );

  // The picked file sits above the input, as in the chat composers.
  Widget _withAttachmentBar(Widget row) => _attachments.isEmpty
      ? row
      : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
              IgnorePointer(
                ignoring: _postingNote,
                child: _attachments.buildBar(context,
                    input: _composer, onInsertText: _kit.putBackText),
              ),
              row,
            ]);

  Widget _composerBar() => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(S.s12, S.s4, S.s12, S.of(10)),
          child: Container(
            padding: EdgeInsets.fromLTRB(S.s6, S.s4, S.s6, S.s4),
            decoration: BoxDecoration(
              color: AppColors.surface1,
              borderRadius: BorderRadius.circular(R.of(26)),
              boxShadow: [
                BoxShadow(
                    color: AppColors.fg1.withValues(alpha: 0.08),
                    spreadRadius: 1),
              ],
            ),
            child: _withAttachmentBar(Row(children: [
              _attachButton(),
              Expanded(
                child: TextField(
                  controller: _composer,
                  focusNode: _noteFocus,
                  readOnly: _postingNote,
                  minLines: 1,
                  maxLines: 4,
                  onSubmitted: (_) => _send(),
                  style: sans(16, color: AppColors.fg1),
                  cursorColor: AppColors.accent,
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: _sendBackTo != null
                        ? _kSendBackHint
                        : 'Add a note…',
                    hintStyle: sans(16, color: AppColors.fg3),
                  ),
                ),
              ),
              TapDetector(
                onTap: _postingNote || _attachments.isUploading ? null : _send,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                      color: AppColors.accentFill, shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child:
                      AppIcon('arrow-up', size: 16, color: AppColors.accentFg),
                ),
              ),
            ])),
          ),
        ),
      );
}

class _Description extends StatefulWidget {
  const _Description({required this.markdown, this.size, this.clamp = false});

  /// Fold to about two lines with a "Show more" (pane and phone).
  final bool clamp;

  final String markdown;

  /// Body size for a compact card, e.g. the phone Brief; null keeps the
  /// markdown default.
  final double? size;

  @override
  State<_Description> createState() => _DescriptionState();
}

class _DescriptionState extends State<_Description> {
  double get _foldHeight => widget.clamp ? (kMobile ? 42.0 : 44.0) : 260.0;
  bool _expanded = false;

  bool get _long => widget.clamp
      ? widget.markdown.length > 120 ||
          '\n'.allMatches(widget.markdown).isNotEmpty
      : widget.markdown.length > 700 ||
          '\n'.allMatches(widget.markdown).length > 14;

  @override
  Widget build(BuildContext context) {
    final body = MarkdownBody(
      data: widget.markdown,
      selectable: true,
      styleSheet: widget.size == null
          ? markdownStyle(context)
          : markdownStyle(context).copyWith(
              p: sans(widget.size!, height: 1.5, color: AppColors.fg1)),
      inlineSyntaxes: refInlineSyntaxes,
      builders: {'pre': PreBlockBuilder(), ...refBuilders},
      onTapLink: (txt, href, title) => openMarkdownLink(href, context),
    );
    if (!_long) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizeEase(
          child: _expanded
              ? body
              : SizedBox(
                  height: _foldHeight,
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (r) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.7, 1],
                      colors: [Colors.white, Colors.transparent],
                    ).createShader(r),
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: body,
                      ),
                    ),
                  ),
                ),
        ),
        Align(
          alignment: kMobile ? Alignment.center : Alignment.centerLeft,
          child: InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(R.sm),
            child: Container(
              constraints:
                  BoxConstraints(minHeight: kMobile ? M.minTarget : 24),
              padding: EdgeInsets.symmetric(horizontal: kMobile ? S.s8 : 0),
              alignment: kMobile ? Alignment.center : null,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_expanded ? 'Show less' : 'Show more',
                    style: TS.label(AppColors.accent)),
                SizedBox(width: S.s4),
                DisclosureChevron(
                    open: _expanded,
                    down: true,
                    size: 14,
                    color: AppColors.accent),
              ]),
            ),
          ),
        ),
      ],
    );
  }
}
