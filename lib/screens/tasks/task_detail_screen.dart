import 'dart:convert';

import '../../error_text.dart';
import '../../composer/message_item_strip.dart' show MessageItemInput;
import '../../desk/approval_card.dart' show DeskNeedsButton;
import '../../desk/reader/density.dart' show kInlineIconGap, kTightChat, kTranscriptEnd, kTranscriptSide;
import '../../composer/desk_plus_menu.dart' show DeskRoundPlus;
import '../../plain_error.dart';
import '../session_list_row.dart' show diffLabel;
import '../../task_reason.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import '../../chat/chat_style.dart';
import '../../chat/group_post.dart' show GroupPostHeader;
import '../../message_reactions.dart';
import '../../mobile_kit.dart';
import '../../clock.dart' show wallClock;
import '../../toast_avoid.dart';
import '../../chat/open_cards.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../glass.dart';
import '../../chat/message_body.dart'
    show ChatMessageBody, ChatMessageWithAttachments;
import '../../composer/chat_composer.dart';
import '../../composer/thread_composer_kit.dart';
import '../../composer/voice_note.dart';
import '../../desk/desk_list.dart' show DeskRetry;
import '../../desk/desk_rows.dart' show DeskCardButton, DeskRaised;
import '../../desk/desk_status_row.dart' show DeskStatusGlyph;
import '../../desk/reader/reader_bubble.dart'
    show ReaderBubble, kBubbleRunGap, kBubbleTurnGap;
import '../../desk/reader/reader_header.dart';
import '../../desk/reader/reader_markdown.dart' show readerStrong;
import '../../desk/tasks/desk_tasks_page.dart' show showDeskTask;
import '../../desk/tasks/task_updates.dart';
import '../../desk_prefs.dart';
import '../../desk_tokens.dart';
import '../../drafts.dart';
import '../../composer/composer_attachments.dart';
import '../../desktop_pick.dart' show PickedLocalFile;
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
import '../session.dart' show SessionScreen;
import 'task_common.dart' show openTaskDetail, openTasksInTab;
import 'task_view.dart' show showWorktreeFacts, taskGroupOrder;
import '../../tap_detector.dart';
import 'task_sheet_parts.dart';
import 'task_checklist.dart';
import '../agent_thread_cards.dart'
    show promptTaskReviewFinding, taskStatusLook;
import 'task_phone.dart' show priorityWord, taskOwnerAgent;
import '../artifact_viewer.dart' show artifactIcon, openArtifact;
import '../../desk/work_mark.dart' show WorkMark, WorkState;

part '../../desk/tasks/desk_task_view.dart';
part '../../desk/tasks/task_talk.dart';
part 'task_phone_view.dart';

/// The message box's hint while Send back waits for its note.
const _kSendBackHint = 'What should change? Sending returns the task';

/// One task: its state, its roster, its links, and its own message room.
///
/// The room is the whole point of a task owning a thread. Agents assigned to
/// this task — and the human — read and post here, and nobody on a DIFFERENT
/// task is woken by it, which is what a single global board could not give.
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

  /// The brief in the head, and what the details hold, opened.
  bool _briefOpen = false;
  bool _details = false;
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
    final c = widget.client;
    Future<void> read<T>(Future<T> from, void Function(T) keep) async {
      try {
        final got = await from;
        if (mounted) setState(() => keep(got));
      } catch (_) {}
    }

    await Future.wait([
      read(c.taskAgents(widget.taskId), (v) => roster = v),
      read(c.taskTurns(widget.taskId), (v) => turns = v),
      read(c.taskLog(widget.taskId), (v) => log = v),
    ]);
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
    final TaskItem read;
    try {
      read = await _taskUpdates.read();
    } catch (e) {
      if (mounted) {
        setState(() {
          error = thrownText(e);
          loading = false;
        });
      }
      return;
    }
    if (!mounted) return;
    // The room is keyed by the task's own thread id, which the daemon derives
    // from the task, so a client never invents one, and reconnecting lands in
    // the same conversation.
    room?.dispose();
    final talk =
        CoordinationThreadState(client: widget.client, threadId: read.threadId)
          ..addListener(_onRoomChanged)
          ..attachLive();
    unawaited(talk.refresh());
    unawaited(_refreshCrew());
    unawaited(_loadDeskExtras(read));
    unawaited(_loadRelated(read));
    _crewLive?.dispose();
    _crewLive = Revalidator(
        client: widget.client,
        on: (e) => e['kind'] == 'agent_board',
        debounce: const Duration(seconds: 2),
        onRevalidate: ({required bool force}) {
          if (turns.lastOrNull?.open ?? false) unawaited(_refreshCrew());
        });
    setState(() {
      task = _taskUpdates.latest ?? read;
      room = talk;
      error = null;
      loading = false;
    });
  }

  /// What the task links to, its titles, and its session: the page reads
  /// without them, so each fills in when it arrives.
  Future<void> _loadRelated(TaskItem task) async {
    Future<T?> quietly<T>(Future<T> f) async {
      try {
        return await f;
      } catch (_) {
        return null;
      }
    }

    final found = await Future.wait<Object?>([
      quietly(widget.client.taskLinks(widget.taskId)),
      if (task.sessionId.isNotEmpty) quietly(widget.client.sessions()),
    ]);
    if (!mounted) return;
    final linked = found[0] as TaskLinks?;
    final sessions = found.length > 1 ? found[1] as List<SessionInfo>? : null;
    setState(() {
      links = linked ?? links;
      session =
          sessions?.where((s) => s.id == task.sessionId).firstOrNull ?? session;
    });
    if (links.blockedBy.isEmpty &&
        links.links.isEmpty &&
        (task.supersededBy ?? '').isEmpty) return;
    final all = await quietly(widget.client.tasks());
    if (!mounted || all == null) return;
    setState(() => titles = {for (final x in all) x.id: x.title});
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
          ('', 'Whoever has it now'),
          for (final m in members) (m, _agentName(m)),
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
    return holder == null || _closed
        ? 'whoever has it now'
        : _agentName(holder.agentId);
  }

  Widget _addresseeBar() {
    // With one agent there is nobody to choose between.
    if (roster.where((a) => a.active).length < 2) {
      return const SizedBox.shrink();
    }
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
                child: Text(
                    'To ${addressee == null ? _defaultAddressee : _agentName(addressee!)}',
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
    return kMobile
        ? _phonePage(t)
        : Material(color: AppColors.surface1, child: _deskPage(t));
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
}
