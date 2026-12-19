import '../session_list_row.dart' show diffLabel;
import '../../task_reason.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../media_views.dart' show SentAttachmentMedia;
import '../../composer/composer_attachments.dart';
import '../../desktop_pick.dart' show PickedLocalFile;
import '../../composer/composer_card.dart' show ComposerIconButton;
import '../../swr.dart';
import '../../coordination/coordination_thread_state.dart';
import '../../glass.dart';
import '../../models.dart';
import '../../platform.dart';
import '../../settings_form.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../../mochi.dart';
import '../../panel.dart' show presentScreen;
import '../../shell_panel.dart' show openSessionInTab;
import '../mobile_chrome.dart';
import '../agent_records.dart' show BoardLog;
import '../session.dart' show SessionScreen;
import 'task_common.dart'
    show statusColor, TaskEmptyNote, TaskNoteLines, taskAge, taskTitleInk;
import 'task_view.dart' show showWorktreeFacts;
import 'task_rows.dart' show taskHairline, TaskStatusIcon;
import '../../tap_detector.dart';
import 'task_sheet_parts.dart';
import 'task_checklist.dart';
import '../agent_thread_cards.dart' show promptTaskReviewFinding;
import 'task_phone.dart' show priorityWord;
import '../../chat/inline_refs.dart' show refBuilders, refInlineSyntaxes;

/// One task: its state, its roster, its links, and its own message room.
///
/// The room is the whole point of a task owning a thread. Agents assigned to
/// this task — and the human — read and post here, and nobody on a DIFFERENT
/// task is woken by it, which is what a single global board could not give.
// Desktop desks are neutral: failures and blockers read as words in fg1/fg2,
// never red or amber text; amber is kept for the needs-you dot.
Color get _deskDanger => kMobile ? AppColors.danger : AppColors.fg1;
Color get _deskRun => kMobile ? AppColors.run : AppColors.fg2;
FontWeight get _deskStrong => kMobile ? FontWeight.w600 : FontWeight.w500;

class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({
    super.key,
    required this.client,
    required this.taskId,
    this.onClose,
    this.embedded = false,
    this.pane = false,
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

  /// Where this task sits in the list beside it, as (index from 1, count),
  /// for the "1 of 7" and its arrows in the pane header.
  final (int, int)? position;

  /// Steps the list beside the pane to the previous (-1) or next (1) task.
  final ValueChanged<int>? onStep;

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  TaskItem? task;
  late final TaskDetailUpdates _taskUpdates;
  List<TaskAgent> roster = const [];
  TaskLinks links = const TaskLinks();
  bool loading = true;
  String? error;
  bool busy = false;

  CoordinationThreadState? room;
  final _composer = TextEditingController();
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

  List<TaskTurn> turns = const [];
  List<BoardEntry> log = const [];
  bool logExpanded = false;
  int _tab = 0;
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
    _load();
  }

  @override
  void dispose() {
    _taskUpdates.dispose();
    room?.removeListener(_onRoomChanged);
    room?.dispose();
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

  Future<void> _load() async {
    try {
      final task = await _taskUpdates.read();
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
        session = routed;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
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

  Future<void> _setStatus(TaskStatus status, {bool sendBack = false}) async {
    final before = task;
    if (before == null || busy) return;
    if (status == TaskStatus.done && before.checklistCompletionHold != null)
      return;
    String? finding;
    if (sendBack && before.hasChecklist) {
      finding = (await promptTaskReviewFinding(context))?.trim();
      if (!mounted ||
          before.id != widget.taskId ||
          finding == null ||
          finding.isEmpty) return;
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
      _publish(updated);
    } catch (e) {
      if (!mounted) return;
      final current =
          e is TaskVerdictConflict ? _taskUpdates.latest ?? before : before;
      setState(() => task = current);
      _publish(current);
      toast(context, '$e', danger: true);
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
      toast(context, '$e', danger: true);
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
        padding: EdgeInsets.symmetric(horizontal: S.s4, vertical: S.s8),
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
      toast(context, '$e', danger: true);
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

  Widget _addresseeBar({double? side}) {
    if (!roster.any((a) => a.active)) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        onTap: _pickAddressee,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: kMobile ? 40 : 28),
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: side ?? (_tabRoot ? 24.0 : S.s20)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Text('To ${addressee ?? _defaultAddressee}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(kMobile ? 13 : 12, color: AppColors.fg3)),
              ),
              SizedBox(width: S.s4),
              AppIcon('chevron-down', size: 12, color: AppColors.fg3),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _turnsSection() {
    if (turns.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: kMobile ? S.of(14) : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (kMobile)
            Padding(
              padding: EdgeInsets.only(bottom: S.s8),
              child: Text('TURNS',
                  style: sans(12,
                      weight: W.label, spacing: 0.7, color: AppColors.fg3)),
            )
          else
            _paneHead('Turns', count: '${turns.length}'),
          for (final turn in turns.reversed) _turnRow(turn),
        ],
      ),
    );
  }

  Widget _logSection() {
    if (log.isEmpty) return const SizedBox.shrink();
    const collapsed = 4;
    final shown = logExpanded || log.length <= collapsed
        ? log
        : log.sublist(0, collapsed);
    return Padding(
      padding: EdgeInsets.only(top: kMobile ? S.of(14) : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (kMobile) ...[
            Text('LOG',
                style: sans(12,
                    weight: W.label, spacing: 0.7, color: AppColors.fg3)),
            SizedBox(height: S.s4),
          ] else
            _paneHead('Log', count: '${log.length}'),
          SizeEase(child: BoardLog(entries: shown, showAgent: true)),
          if (log.length > collapsed)
            TextButton(
              onPressed: () => setState(() => logExpanded = !logExpanded),
              child: Text(logExpanded ? 'Show less' : 'Show all ${log.length}',
                  style: sans(kMobile ? 13 : 12, color: AppColors.accent)),
            ),
        ],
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

  Widget _turnRow(TaskTurn t) {
    return InkWell(
      onTap: () => _showTurn(t),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: kMobile ? 44 : 32),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: S.s6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                AgentMochi(t.agentId, size: kMobile ? 20 : 16),
                SizedBox(width: S.of(10)),
                Expanded(
                  child: Text(t.agentId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(kMobile ? 14 : 13, color: AppColors.fg1)),
                ),
                SizedBox(width: S.s8),
                Text(_turnSummary(t),
                    style: sans(kMobile ? 13 : 12,
                        color: t.open ? AppColors.accent : AppColors.fg3)),
              ]),
            ],
          ),
        ),
      ),
    );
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
  String? _verdictLine(CoordinationEvent e) {
    if (e.eventType != 'task.verdict') return null;
    final verdict = e.payload['verdict']?.toString() ?? '';
    final by = e.payload['by']?.toString() ?? e.actorId;
    final taskId = e.payload['task_id']?.toString() ?? '';
    final who = by == 'human' || by == 'user' || by == 'local' ? 'You' : by;
    return switch (verdict) {
      'approved' => '$who approved $taskId',
      'sent_back' => '$who sent back $taskId',
      _ => null,
    };
  }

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
      if (mounted) toast(context, '$e', danger: true);
    }
  }

  Future<void> _send() async {
    final text = _composer.text.trim();
    final room = this.room;
    if (_postingNote || room == null ||
        (text.isEmpty && _attachments.isEmpty)) return;
    if (_attachments.isUploading) {
      toast(context, 'Please wait for attachments to upload');
      return;
    }
    final body = _attachments.bodyWith(text);
    final files = _attachments.outgoing();
    // Keep the draft intact until it is accepted. A second submit must not
    // clear or restore attachments from the first outstanding send.
    setState(() => _postingNote = true);
    final to = addressee;
    final sent = await room.send(
      to: to == null ? const [] : [to],
      actorKind: 'human',
      actorId: 'local',
      body: body,
      attachments: files,
      // Stable per attempt so a retried send cannot double-post.
      idempotencyKey:
          'task-${widget.taskId}-${DateTime.now().microsecondsSinceEpoch}',
    );
    if (!mounted) return;
    setState(() => _postingNote = false);
    if (sent == null) {
      if (room.error != null) toast(context, room.error!, danger: true);
    } else {
      _composer.clear();
      _attachments.clear();
      setState(() => addressee = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = task;
    return Scaffold(
      backgroundColor: AppColors.paneBg,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          if (!kMobile && widget.pane)
            _paneHeader(t)
          else if (kMobile)
            _mobileTopBar(t)
          else if (widget.embedded)
            Padding(
              padding: EdgeInsets.fromLTRB(S.s6, S.s8, S.of(10), S.s4),
              child: Row(children: [
                IconBtn(
                  'chevron-left',
                  size: 28,
                  iconSize: 15,
                  tooltip: 'Back',
                  onTap: widget.onClose ?? () => Navigator.of(context).pop(),
                ),
                SizedBox(width: S.s4),
                Expanded(
                  child: Text(t?.title ?? 'Task',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13, weight: W.label, color: AppColors.fg1)),
                ),
              ]),
            )
          else
            SnAppBar(
              title: t?.title ?? 'Task',
              compact: true,
              bordered: false,
            ),
          Expanded(
            child: !kMobile && widget.pane ? _paneBody(t) : _body(t),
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

  bool get _tabRoot => !kMobile && ShellPanelRoot.isRoot(context);

  Widget _body(TaskItem? t) {
    return loading
        ? const Center(child: DelayedSpinner(size: 22))
        : error != null
            ? Center(
                child: Padding(
                  padding: EdgeInsets.all(S.s24),
                  child: Text(error!,
                      textAlign: TextAlign.center,
                      style: sans(12, color: _deskRun)),
                ),
              )
            : t == null
                ? const EmptyState(icon: 'layers', title: 'Task not found')
                : kMobile
                    ? _mobileBody(t)
                    : Column(children: [
                        Expanded(
                          child: Stack(children: [
                            CustomScrollView(slivers: [
                              SliverToBoxAdapter(child: _tabBody(t)),
                              SliverToBoxAdapter(
                                  child:
                                      Divider(height: 1, color: taskHairline)),
                              ..._roomSlivers(),
                              const SliverToBoxAdapter(
                                  child: SizedBox(height: 64)),
                            ]),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 16,
                              child: Center(child: _fseg(t)),
                            ),
                          ]),
                        ),
                        _addresseeBar(),
                        _composerBar(),
                      ]);
  }

  // ---- desktop one-page layout ----

  Widget _paneHeader(TaskItem? t) {
    final at = widget.position;
    final step = widget.onStep;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 14, 0),
      child: Row(children: [
        if (widget.embedded && widget.onClose != null) ...[
          IconBtn('chevron-left',
              size: 26, iconSize: 13, tooltip: 'Back', onTap: widget.onClose),
          const SizedBox(width: 4),
        ],
        Text('Tasks', style: sans(12, color: AppColors.fg3)),
        const Spacer(),
        if (at != null && at.$2 > 1) ...[
          Text('${at.$1} of ${at.$2}',
              key: const ValueKey('task-pane-position'),
              style: sans(12, color: AppColors.fg3, tabular: true)),
          const SizedBox(width: 6),
          IconBtn('chevron-left',
              key: const ValueKey('task-pane-prev'),
              size: 26,
              iconSize: 13,
              tooltip: 'Previous task',
              onTap: step == null || at.$1 <= 1 ? null : () => step(-1)),
          IconBtn('chevron-right',
              key: const ValueKey('task-pane-next'),
              size: 26,
              iconSize: 13,
              tooltip: 'Next task',
              onTap: step == null || at.$1 >= at.$2 ? null : () => step(1)),
        ],
      ]),
    );
  }

  /// The session only when its repo numbers are this task's own (see
  /// [showWorktreeFacts]); otherwise Branch and Changes stay hidden.
  SessionInfo? _fs(TaskItem t) =>
      showWorktreeFacts(t, session) ? session : null;

  Widget _paneHead(String label,
          {String? count, String? right, Widget? trailing}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Text(label,
              style: sans(13, weight: _deskStrong, color: taskTitleInk)),
          if (count != null) ...[
            const SizedBox(width: 8),
            Text(count, style: mono(11, color: AppColors.fg3)),
          ],
          const Spacer(),
          if (right != null)
            Text(right, style: sans(11.5, color: AppColors.fg3)),
          if (trailing != null) trailing,
        ]),
      );

  Widget _paneChanged() {
    final files = _changedFiles();
    final commits = [for (final turn in turns) ...turn.commits];
    if (files.isEmpty && commits.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _paneHead('Changed files',
          count: '${files.length}', right: 'measured when each turn ends'),
      for (final f in files)
        SizedBox(
          height: 28,
          child: Row(children: [
            AppIcon('file', size: 13, color: AppColors.fg3),
            const SizedBox(width: 8),
            Expanded(
              child: Text(f,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: codeMono(12, color: AppColors.fg2)),
            ),
          ]),
        ),
      for (final c in commits)
        SizedBox(
          height: 28,
          child: Row(children: [
            AppIcon('git-branch', size: 13, color: AppColors.fg3),
            const SizedBox(width: 8),
            Expanded(
              child: Text(c,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: codeMono(12, color: AppColors.fg3)),
            ),
          ]),
        ),
    ]);
  }

  Widget _paneAgents() => Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _paneHead('Agents',
              count: '${roster.length}',
              trailing: TapDetector(
                onTap: _addAgent,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: AppIcon('plus', size: 14, color: AppColors.fg3),
                ),
              )),
          if (roster.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('Nobody assigned yet.',
                  style: sans(12, color: AppColors.fg3)),
            )
          else
            for (final a in roster)
              InkWell(
                borderRadius: BorderRadius.circular(R.of(6)),
                onTap: (!_closed && a.active && !a.hasSessionLease)
                    ? () => _transferLeaseTo(a)
                    : _lastTurn(a) == null
                        ? null
                        : () => _showTurn(_lastTurn(a)!),
                child: SizedBox(
                  height: 40,
                  child: Row(children: [
                    AgentMochi(a.agentId,
                        size: 18,
                        state: _holdsTurn(a)
                            ? AgentCharacterState.working
                            : AgentCharacterState.idle),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(a.agentId,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sans(13,
                                    color: a.active
                                        ? AppColors.fg1
                                        : AppColors.fg3)),
                            if (_agentSub(a).isNotEmpty)
                              Text(_agentSub(a),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: sans(11.5, color: AppColors.fg3)),
                          ]),
                    ),
                    Text(_agentLabel(a),
                        style: sans(11.5,
                            color:
                                _holdsTurn(a) ? AppColors.fg2 : AppColors.fg3)),
                  ]),
                ),
              ),
        ]),
      );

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

  /// Role and owned paths, then what the last finished turn changed.
  String _agentSub(TaskAgent a) {
    final turn = _lastTurn(a);
    return [
      a.role,
      a.scope,
      if (turn != null && !turn.open) _turnSummary(turn),
    ].where((x) => x.isNotEmpty).join(' · ');
  }

  Widget _paneRelated() => Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _paneHead('Related',
              trailing: TapDetector(
                onTap: _linkTask,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: AppIcon('plus', size: 14, color: AppColors.fg3),
                ),
              )),
          if (links.links.isEmpty && links.blockedBy.isEmpty)
            Text('No linked tasks.', style: sans(12, color: AppColors.fg3))
          else ...[
            for (final blocker in links.blockedBy)
              _linkRow('Blocked by', blocker, _deskDanger),
            for (final l in links.links)
              if (l.kind == TaskLinkKind.relatesTo)
                _linkRow(
                    'Relates to',
                    l.toTaskId == task?.id ? l.fromTaskId : l.toTaskId,
                    AppColors.fg3),
          ],
        ]),
      );

  Widget _paneVerdict() => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: kMobile ? AppColors.surface1 : Grouped.card,
          borderRadius: BorderRadius.circular(kMobile ? R.of(12) : R.of(9)),
          border: Border.all(
              color: kMobile ? AppColors.lineStrong : Grouped.cardBorder),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            AppIcon('eye', size: 14, color: AppColors.accent),
            const SizedBox(width: 8),
            Text('Your verdict',
                style: sans(13, weight: _deskStrong, color: taskTitleInk)),
          ]),
          const SizedBox(height: 6),
          Text(
              'Approving closes the task; sending back requeues it with your notes.',
              style: sans(12.5, height: 1.5, color: AppColors.fg3)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Btn('Send back',
                  small: true,
                  variant: BtnVariant.surface,
                  onTap: busy
                      ? null
                      : () => _setStatus(TaskStatus.todo, sendBack: true)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Btn('Approve',
                  small: true,
                  disabled: busy || task?.checklistCompletionHold != null,
                  onTap: busy ? null : () => _setStatus(TaskStatus.done)),
            ),
          ]),
        ]),
      );

  Widget _paneBody(TaskItem? t) {
    if (loading) return const Center(child: DelayedSpinner(size: 22));
    if (error != null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(S.s24),
          child: Text(error!,
              textAlign: TextAlign.center, style: sans(12, color: _deskRun)),
        ),
      );
    }
    if (t == null) {
      return const EmptyState(icon: 'layers', title: 'Task not found');
    }
    return _pagePaneBody(t);
  }

  /// The page: a large title and short summary, one status line, the steps
  /// with finished ones folded, then the rest, all in one centred column
  /// with the reply box pinned underneath.
  Widget _pagePaneBody(TaskItem t) {
    const measure = 720.0;
    Widget centred(Widget child) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: measure),
            child: child,
          ),
        );
    SliverToBoxAdapter box(Widget child) => SliverToBoxAdapter(
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: centred(child)));
    final talk = (room?.visibleEvents.length ?? 0) > 0;
    return Column(children: [
      Expanded(
        child: CustomScrollView(slivers: [
          box(Padding(
            padding: const EdgeInsets.only(top: 28),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(t.title,
                      key: const ValueKey('task-page-title'),
                      style: sans(24,
                          weight: _deskStrong,
                          spacing: -0.4,
                          height: 1.25,
                          color: taskTitleInk)),
                  const SizedBox(height: 10),
                  ..._pageColumn(t),
                  _paneAgents(),
                  _paneRelated(),
                  _paneDetails(t),
                  if (talk) ...[
                    const SizedBox(height: 18),
                    _paneHead('Conversation',
                        count: '${room?.visibleEvents.length ?? 0}'),
                  ],
                ]),
          )),
          if (talk)
            for (final sl
                in _roomSlivers(pad: const EdgeInsets.only(top: 8, bottom: 12)))
              SliverLayoutBuilder(
                builder: (context, c) => SliverPadding(
                  padding: EdgeInsets.symmetric(
                      horizontal:
                          math.max(32.0, (c.crossAxisExtent - measure) / 2)),
                  sliver: sl,
                ),
              ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
        child: centred(Column(children: [
          _addresseeBar(side: 0),
          _composerBar(side: 0),
        ])),
      ),
    ]);
  }

  /// Summary, one status line ("Working · Updated 2m ago · Open session"),
  /// what it is on now, the steps, then the quieter parts.
  List<Widget> _pageColumn(TaskItem t) {
    final brief = t.description.trim().isNotEmpty ? t.description : t.plan;
    final updated =
        taskWhen(t.updatedAt.isNotEmpty ? t.updatedAt : t.createdAt);
    final note = _note(t);
    final line = note.step ?? note.reason ?? note.replacedBy;
    final word = switch (t.status) {
      TaskStatus.inReview => 'Ready for review',
      _ => t.status.label,
    };
    final color =
        t.status == TaskStatus.blocked ? _deskRun : statusColor(t.status);
    final dim = sans(13, color: AppColors.fg3);
    final updates = [
      for (final e in log)
        if (taskUpdateText(e).isNotEmpty) e,
    ];
    const fold = 6;
    final shown = logExpanded || updates.length <= fold
        ? updates
        : updates.take(fold).toList();
    return [
      if (brief.trim().isNotEmpty) _Description(markdown: brief, clamp: true),
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Wrap(
            key: const ValueKey('task-page-status'),
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(word, style: sans(13, weight: W.label, color: color)),
              Text('  ·  ${priorityWord(t.priority)} priority', style: dim),
              if (updated.isNotEmpty) Text('  ·  Updated $updated', style: dim),
              if (t.sessionId.isNotEmpty) ...[
                Text('  ·  ', style: dim),
                TapDetector(
                  onTap: () => _openSession(t),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Text('Open session',
                        style: sans(13, color: AppColors.fg2).copyWith(
                            decoration: TextDecoration.underline,
                            decorationColor: AppColors.fg3)),
                  ),
                ),
              ],
            ]),
      ),
      if (line != null && line.trim().isNotEmpty) ...[
        const SizedBox(height: 14),
        TaskStatusLine(status: t.status, text: line.trim()),
      ],
      TaskChecklistSection(t, foldEarlier: true),
      if (t.status == TaskStatus.inReview) ...[
        const SizedBox(height: 12),
        _paneVerdict(),
      ],
      const SizedBox(height: 12),
      _paneChanged(),
      if (updates.isNotEmpty) ...[
        const TaskSheetLabel('Updates', top: 20),
        for (final e in shown)
          TaskUpdateLine(text: taskUpdateText(e), when: taskWhen(e.createdAt)),
        if (updates.length > fold)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => logExpanded = !logExpanded),
              child: Text(
                  logExpanded ? 'Show fewer' : 'Show all ${updates.length}',
                  style: sans(12.5, color: AppColors.fg2)),
            ),
          ),
      ],
    ];
  }

  /// The facts that used to sit in a strip, as a quiet list on the side.
  Widget _paneDetails(TaskItem t) {
    final active = roster.where((a) => a.active).toList();
    final branch = (_fs(t)?.branch ?? '').trim();
    final changes = _fs(t)?.shownChanges;
    final workspace = session?.projectFolder.split('/').last ?? '';
    final age = taskAge(t);
    final paths = {
      for (final a in active)
        if (a.scope.trim().isNotEmpty) a.scope.trim()
    }.join(', ');
    final rows = <(String, String)>[
      if (workspace.isNotEmpty) ('Repo', workspace),
      if (branch.isNotEmpty) ('Branch', branch),
      if (changes != null && changes.files <= 300)
        (
          'Changes',
          '${diffLabel(changes.added, changes.removed) ?? ''}'
              '${changes.files > 0 ? ' · ${changes.files} files' : ''}'
        ),
      if (paths.isNotEmpty) ('Owned paths', paths),
      ('Priority', priorityWord(t.priority)),
      if (age.isNotEmpty) ('Started', age == 'now' ? 'just now' : '$age ago'),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _paneHead('Details'),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                  width: 96,
                  child: Text(r.$1, style: sans(12.5, color: AppColors.fg3))),
              Expanded(
                child: Text(r.$2,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12.5, color: AppColors.fg2)),
              ),
            ]),
          ),
      ]),
    );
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

  Widget _tabBody(TaskItem t) => _tabScroll(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: SizedBox(
              width: double.infinity,
              child: switch (_tab) {
                1 => _planTab(t),
                2 => _logTab(),
                3 => _changesTab(),
                _ => _summarySheet(t),
              },
            ),
          ),
        ),
      );

  Widget _tabScroll({required Widget child}) => Padding(
        padding: kMobile
            ? EdgeInsets.fromLTRB(S.s20, S.s8, S.s20, S.s16)
            : EdgeInsets.fromLTRB(
                _tabRoot ? 24.0 : S.s16, S.s12, _tabRoot ? 24.0 : S.s16, S.s12),
        child: child,
      );

  Widget _summarySheet(TaskItem t) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kMobile || (!widget.pane && !_tabRoot)) ...[
            Text(t.title, style: TS.sectionTitle()),
            SizedBox(height: S.s6),
            _byline(t),
            SizedBox(height: S.s16),
          ],
          _keyCard(_keyRows(t)),
          TaskChecklistSection(t),
          if (!kMobile)
            if (_standsCard(t) case final stands?) ...[
              SizedBox(height: S.of(10)),
              stands,
            ],
          if (!kMobile && t.status == TaskStatus.inReview) ...[
            SizedBox(height: S.of(10)),
            _verdictCard(),
          ],
          if (_latestReport() case final report?) ...[
            SizedBox(height: S.of(10)),
            _reportCard(report),
          ],
          if (!kMobile) SizedBox(height: S.of(10)),
          _briefCard(t),
          SizedBox(height: S.of(14)),
          if (kMobile) ...[
            // Column picker. The current state is always shown, so the row
            // reads as the task's position; In progress is never offered, as
            // only a dispatch starts work.
            Container(
              height: kMobile ? 44 : 32,
              padding: kMobile ? EdgeInsets.all(S.s4) : EdgeInsets.zero,
              decoration: kMobile
                  ? BoxDecoration(
                      color: AppColors.surface1,
                      borderRadius: BorderRadius.circular(R.of(22)),
                      boxShadow: [
                        BoxShadow(
                            color: AppColors.fg1.withValues(alpha: 0.08),
                            spreadRadius: 1),
                      ],
                    )
                  : null,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final s in TaskStatus.values)
                    if (s == t.status ||
                        (s != TaskStatus.inProgress &&
                            (s == TaskStatus.todo ||
                                !{
                                  TaskStatus.done,
                                  TaskStatus.failed,
                                  TaskStatus.cancelled
                                }.contains(t.status))))
                      Padding(
                        padding: EdgeInsets.only(right: S.s6),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: busy ||
                                    s == t.status ||
                                    (s == TaskStatus.done && t.hasChecklist)
                                ? null
                                : () => _setStatus(s),
                            borderRadius: BorderRadius.circular(
                                kMobile ? R.of(18) : R.chip),
                            child: Container(
                              padding: EdgeInsets.symmetric(
                                  horizontal: kMobile ? S.of(13) : S.of(10)),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                // Same chip rule as the board's filter bar: the
                                // surface STEP separates, never a hairline.
                                color: s == t.status
                                    ? (kMobile
                                        ? AppColors.surface3
                                        : AppColors.tint2)
                                    : (kMobile
                                        ? Colors.transparent
                                        : AppColors.tint1),
                                borderRadius: BorderRadius.circular(
                                    kMobile ? R.of(18) : R.chip),
                              ),
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (s == t.status) ...[
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                            color: statusColor(s),
                                            shape: BoxShape.circle),
                                      ),
                                      SizedBox(width: S.s6),
                                    ],
                                    Text(s.label,
                                        style: sans(kMobile ? 14 : 12,
                                            weight: s == t.status
                                                ? W.label
                                                : W.body,
                                            color: s == t.status
                                                ? AppColors.fg1
                                                : AppColors.fg3)),
                                  ]),
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ),
            SizedBox(height: S.of(14)),
          ],
          _section('Agents', onAdd: _addAgent),
          if (roster.isEmpty)
            Text('Nobody assigned yet.', style: TS.meta())
          else if (kMobile)
            Column(children: [
              for (final a in roster)
                InkWell(
                  onTap: (!_closed && a.active && !a.hasSessionLease)
                      ? () => _transferLeaseTo(a)
                      : null,
                  child: SizedBox(
                    height: 48,
                    child: Row(children: [
                      AgentMochi(a.agentId,
                          size: 22,
                          state: _holdsTurn(a)
                              ? AgentCharacterState.working
                              : AgentCharacterState.idle),
                      SizedBox(width: S.s12),
                      Expanded(
                        child: Text(a.agentId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(15,
                                color:
                                    a.active ? AppColors.fg1 : AppColors.fg3)),
                      ),
                      Text(_memberLabel(a),
                          style: sans(13,
                              color: _holdsTurn(a)
                                  ? AppColors.accent
                                  : AppColors.fg3)),
                    ]),
                  ),
                ),
            ])
          else
            Container(
              decoration: BoxDecoration(
                color: Grouped.card,
                borderRadius: BorderRadius.circular(R.card),
                border: Border.all(color: Grouped.cardBorder),
              ),
              child: Column(children: [
                for (var i = 0; i < roster.length; i++) ...[
                  if (i > 0)
                    Divider(height: 1, thickness: 1, color: taskHairline),
                  InkWell(
                    borderRadius: BorderRadius.vertical(
                      top: i == 0 ? Radius.circular(R.card) : Radius.zero,
                      bottom: i == roster.length - 1
                          ? Radius.circular(R.card)
                          : Radius.zero,
                    ),
                    onTap: (!_closed &&
                            roster[i].active &&
                            !roster[i].hasSessionLease)
                        ? () => _transferLeaseTo(roster[i])
                        : null,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                          horizontal: S.of(10), vertical: S.s8),
                      child: Row(children: [
                        AgentMochi(roster[i].agentId,
                            size: 18,
                            state: _holdsTurn(roster[i])
                                ? AgentCharacterState.working
                                : AgentCharacterState.idle),
                        SizedBox(width: S.s8),
                        Expanded(
                          child: Text(roster[i].agentId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(13,
                                  color: roster[i].active
                                      ? AppColors.fg1
                                      : AppColors.fg3)),
                        ),
                        Text(
                          _memberLabel(roster[i]),
                          style: sans(12,
                              color: _holdsTurn(roster[i])
                                  ? AppColors.accent
                                  : AppColors.fg3),
                        ),
                      ]),
                    ),
                  ),
                ],
              ]),
            ),
          SizedBox(height: S.of(14)),
          _section('Related', onAdd: _linkTask),
          if (links.links.isEmpty && links.blockedBy.isEmpty)
            Text('No linked tasks.', style: TS.meta())
          else ...[
            // Blockers first: "what is holding this up" is the question the
            // links exist to answer.
            for (final blocker in links.blockedBy)
              _linkRow('Blocked by', blocker, _deskDanger),
            for (final l in links.links)
              if (l.kind == TaskLinkKind.relatesTo)
                _linkRow(
                    'Relates to',
                    l.toTaskId == t.id ? l.fromTaskId : l.toTaskId,
                    AppColors.fg3),
          ],
        ],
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

  BoardEntry? _latestReport() {
    for (final e in log) {
      if (e.kind == 'reported' && e.summary.trim().isNotEmpty) return e;
    }
    return null;
  }

  Widget _byline(TaskItem t) {
    final holder =
        roster.where((a) => a.active && a.hasSessionLease).firstOrNull ??
            roster.where((a) => a.active).firstOrNull;
    final agentId =
        holder?.agentId ?? (t.createdByKind == 'agent' ? t.createdById : '');
    final age = taskAge(t);
    final workspace = session?.projectFolder.split('/').last ?? '';
    return Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (agentId.isNotEmpty)
          Row(mainAxisSize: MainAxisSize.min, children: [
            AgentMochi(agentId, size: 14),
            SizedBox(width: S.of(5)),
            Text(agentId, style: TS.meta()),
          ]),
        if (kMobile) Text(t.status.label, style: TS.meta()),
        if (!kMobile && workspace.isNotEmpty)
          Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon('folder', size: 12, color: AppColors.fg3),
            SizedBox(width: S.s4),
            Text(workspace, style: TS.meta()),
          ]),
        if (!kMobile)
          Text(t.id.length > 8 ? t.id.substring(0, 8) : t.id,
              style: mono(11, color: AppColors.fg3)),
        if (age.isNotEmpty)
          Text(age == 'now' ? 'Updated just now' : 'Updated $age ago',
              style: TS.meta()),
        if (kMobile && workspace.isNotEmpty) Text(workspace, style: TS.meta()),
      ],
    );
  }

  BoxDecoration get _sheetCardDecoration => !kMobile && widget.pane
      ? BoxDecoration(
          color: Grouped.card,
          borderRadius: BorderRadius.circular(R.of(9)),
          border: Border.all(color: Grouped.cardBorder),
        )
      : BoxDecoration(
          color: AppColors.tint1,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: taskHairline),
        );

  Widget _keyRow(String key, Widget value, {bool last = false}) => Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: EdgeInsets.symmetric(vertical: S.s6),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: taskHairline)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 90,
              child: Text(
                key,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TS.label(AppColors.fg3),
              ),
            ),
            SizedBox(width: S.s12),
            Expanded(child: value),
          ],
        ),
      );

  Widget _agentNames(List<TaskAgent> list) => list.isEmpty
      ? Text('—', style: TS.ui(AppColors.fg3))
      : Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            for (final a in list)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AgentMochi(a.agentId, size: 16),
                  SizedBox(width: S.of(5)),
                  Text(
                    a.agentId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TS.ui(AppColors.fg1),
                  ),
                ],
              ),
          ],
        );

  List<Widget> _deskKeyRows(TaskItem t) {
    final active = roster.where((a) => a.active).toList();
    final reviewers =
        active.where((a) => a.role.toLowerCase().contains('review')).toList();
    final holder = active.where((a) => a.hasSessionLease).firstOrNull;
    final branch = (_fs(t)?.branch ?? '').trim();
    final age = taskAge(t);
    final c = statusColor(t.status);
    final rows = <(String, Widget)>[
      (
        'Status',
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: S.s8, vertical: S.of(3)),
            decoration: BoxDecoration(
              color: c.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Text(
                age.isEmpty || age == 'now'
                    ? t.status.label
                    : '${t.status.label} · $age',
                style: sans(12, color: c, tabular: true)),
          ),
        )
      ),
      if (reviewers.isNotEmpty) ('Reviewer', _agentNames(reviewers)),
      if (holder != null)
        (
          'Holder',
          Row(children: [
            _agentNames([holder]),
            if (branch.isNotEmpty) ...[
              SizedBox(width: S.of(10)),
              Flexible(
                child: Text(branch,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mono(11, color: AppColors.fg3)),
              ),
            ],
          ])
        ),
    ];
    return [
      for (var i = 0; i < rows.length; i++)
        _keyRow(rows[i].$1, rows[i].$2, last: i == rows.length - 1),
    ];
  }

  Widget? _standsCard(TaskItem t) {
    final note = _note(t);
    final status = t.status.label.toLowerCase();
    final lines = [
      if (note.reason != null && note.reason!.trim().toLowerCase() != status)
        note.reason!,
      if (note.step != null) note.step!,
      if (note.replacedBy != null) note.replacedBy!,
    ];
    if (lines.isEmpty) return null;
    return Container(
      decoration: _sheetCardDecoration,
      padding: EdgeInsets.fromLTRB(S.of(14), S.of(10), S.of(14), S.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Where it stands', style: TS.label(AppColors.fg1)),
          SizedBox(height: S.s4),
          for (final l in lines) Text(l, style: TS.ui(AppColors.fg2)),
        ],
      ),
    );
  }

  Widget _verdictCard() => Container(
        decoration: _sheetCardDecoration,
        padding: EdgeInsets.fromLTRB(S.of(14), S.of(10), S.of(10), S.of(10)),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Your verdict', style: TS.label(AppColors.fg1)),
                SizedBox(height: S.s2),
                Text(
                    'Approving closes the task; sending back requeues it with your notes.',
                    style: TS.meta()),
              ],
            ),
          ),
          SizedBox(width: S.s12),
          Btn('Send back',
              small: true,
              variant: BtnVariant.secondary,
              onTap: busy
                  ? null
                  : () => _setStatus(TaskStatus.todo, sendBack: true)),
          SizedBox(width: S.s6),
          Btn('Approve',
              small: true,
              disabled: busy || task?.checklistCompletionHold != null,
              onTap: busy ? null : () => _setStatus(TaskStatus.done)),
        ]),
      );

  List<Widget> _keyRows(TaskItem t) {
    if (!kMobile) return _deskKeyRows(t);
    final members = roster.where((a) => a.active).toList();
    final display = members.isEmpty ? roster : members;
    final reviewers =
        display.where((a) => a.role.toLowerCase().contains('review')).toList();
    final branch = _fs(t)?.branch ?? '';
    final changes = _fs(t)?.shownChanges;
    final files = _changedFiles();
    final paths = roster
        .where((a) => a.active && a.scope.trim().isNotEmpty)
        .map((a) => a.scope.trim())
        .toSet()
        .toList();
    final changesText = changes != null
        ? '${diffLabel(changes.added, changes.removed) ?? ''}'
            '${changes.files > 0 ? ' · ${changes.files} ${changes.files == 1 ? 'file' : 'files'}' : ''}'
        : files.isEmpty
            ? ''
            : '${files.length} ${files.length == 1 ? 'file' : 'files'}';
    final rows = <(String, Widget)>[
      (
        'Status',
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t.status.label, style: TS.ui(AppColors.fg1)),
            TaskNoteLines(note: _note(t)),
          ],
        )
      ),
      ('Agents', _agentNames(display)),
      ('Reviewer', _agentNames(reviewers)),
      (
        'Branch',
        branch.trim().isNotEmpty
            ? Text(branch, style: TS.code())
            : Text('—', style: TS.ui(AppColors.fg3))
      ),
      (
        'Changes',
        changesText.isEmpty
            ? Text('—', style: TS.ui(AppColors.fg3))
            : Text(changesText, style: TS.ui(AppColors.fg1))
      ),
      (
        'Owned paths',
        paths.isEmpty
            ? Text('—', style: TS.ui(AppColors.fg3))
            : Text(
                paths.join(', '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TS.ui(AppColors.fg1),
              )
      ),
    ];
    return [
      for (var i = 0; i < rows.length; i++)
        _keyRow(rows[i].$1, rows[i].$2, last: i == rows.length - 1),
    ];
  }

  Widget _keyCard(List<Widget> rows) => Container(
        decoration: _sheetCardDecoration,
        padding: EdgeInsets.symmetric(horizontal: S.of(14)),
        child: Column(children: rows),
      );

  Widget _reportCard(BoardEntry e) => Container(
        decoration: _sheetCardDecoration,
        padding: EdgeInsets.fromLTRB(S.of(14), 0, S.of(14), S.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: S.of(10), bottom: S.s4),
              child: Text('Report', style: TS.label(AppColors.fg1)),
            ),
            BoardLog(entries: [e], showAgent: true),
          ],
        ),
      );

  Widget _briefCard(TaskItem t) {
    final brief = t.description.trim().isNotEmpty ? t.description : t.plan;
    return Container(
      decoration: _sheetCardDecoration,
      padding: EdgeInsets.fromLTRB(S.of(14), 0, S.of(14), S.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: S.of(10), bottom: S.s4),
            child: Text('Brief', style: TS.label(AppColors.fg1)),
          ),
          if (brief.trim().isEmpty)
            Padding(
              padding: EdgeInsets.only(bottom: S.of(10)),
              child: Text('No brief yet.', style: TS.ui(AppColors.fg3)),
            )
          else
            _Description(markdown: brief),
        ],
      ),
    );
  }

  Widget _planTab(TaskItem t) {
    if (turns.isEmpty) {
      return const EmptyState(
        icon: 'task',
        title: 'No turns yet',
        body: 'Agent turns show up here.',
      );
    }
    return _turnsSection();
  }

  Widget _logTab() => log.isEmpty
      ? const EmptyState(
          icon: 'history',
          title: 'No log entries yet',
          body: 'What agents report and note lands here.',
        )
      : _logSection();

  Widget _changesTab() {
    final files = _changedFiles();
    final commits = [for (final turn in turns) ...turn.commits];
    if (files.isEmpty && commits.isEmpty) {
      return const EmptyState(
        icon: 'file-diff',
        title: 'No changes yet',
        body: 'Files and commits appear here as agents finish their turns.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${files.length} ${files.length == 1 ? 'file' : 'files'}'
          '${commits.isEmpty ? '' : ' · ${commits.length} ${commits.length == 1 ? 'commit' : 'commits'}'}',
          style: TS.meta(),
        ),
        SizedBox(height: S.s8),
        for (final f in files)
          Padding(
            padding: EdgeInsets.symmetric(vertical: S.s4),
            child: Row(
              children: [
                AppIcon('file', size: 13, color: AppColors.fg3),
                SizedBox(width: S.s8),
                Expanded(
                  child: Text(
                    f,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: codeMono(12, color: AppColors.fg2),
                  ),
                ),
              ],
            ),
          ),
        for (final c in commits)
          Padding(
            padding: EdgeInsets.symmetric(vertical: S.s4),
            child: Row(
              children: [
                AppIcon('git-branch', size: 13, color: AppColors.fg3),
                SizedBox(width: S.s8),
                Expanded(
                  child: Text(
                    c,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: codeMono(12, color: AppColors.fg3),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _fseg(TaskItem t) => Glass(
        radius: BorderRadius.circular(R.lg),
        child: Padding(
          padding: EdgeInsets.all(S.of(3)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 4; i++) _fsegButton(i, t),
            ],
          ),
        ),
      );

  Widget _fsegButton(int i, TaskItem t) {
    final on = _tab == i;
    final color = on ? AppColors.fg1 : AppColors.fg3;
    final (icon, label) = switch (i) {
      0 => ('layers', 'Summary'),
      1 => ('task', 'Turns'),
      2 => ('history', 'Log'),
      _ => ('file-diff', 'Changes'),
    };
    final count = switch (i) {
      1 => turns.length,
      2 => log.length,
      3 => _changedFiles().length,
      _ => null,
    };
    return Semantics(
      button: true,
      selected: on,
      label: label,
      child: InkWell(
        excludeFromSemantics: true,
        onTap: () => setState(() => _tab = i),
        borderRadius: BorderRadius.circular(R.of(9)),
        child: Container(
          height: 28,
          padding: EdgeInsets.symmetric(horizontal: S.s12),
          decoration: BoxDecoration(
            color: on
                ? (kMobile ? AppColors.surface3 : AppColors.tint2)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(R.of(9)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 13, color: color),
              SizedBox(width: S.s6),
              Text(label, style: TS.label(color)),
              if (count != null) ...[
                SizedBox(width: S.s6),
                Text('$count', style: TS.codeSmall(AppColors.fg3)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(String label, {required VoidCallback onAdd}) => Padding(
        padding: EdgeInsets.only(bottom: S.s8),
        child: Row(children: [
          Text(label.toUpperCase(),
              style: kMobile
                  ? sans(12,
                      weight: W.label, spacing: 0.7, color: AppColors.fg3)
                  : caps(11, color: AppColors.fg3)),
          const Spacer(),
          TapDetector(
            onTap: onAdd,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: kMobile
                  ? EdgeInsets.fromLTRB(S.s12, S.s8, 0, S.s8)
                  : EdgeInsets.all(S.s2),
              child: AppIcon('plus',
                  size: kMobile ? 16 : 14, color: AppColors.fg3),
            ),
          ),
        ]),
      );

  Widget _linkRow(String prefix, String id, Color color) => Padding(
        padding: EdgeInsets.only(bottom: S.s4),
        child: Row(children: [
          Text('$prefix  ', style: sans(11, color: color)),
          Expanded(
            child: Text(id,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mono(11, color: AppColors.fg3)),
          ),
        ]),
      );

  List<Widget> _roomSlivers({EdgeInsets? pad}) {
    final room = this.room;
    if (room == null) return const [];
    final events = room.visibleEvents;
    if (events.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(top: S.s16),
            child: kMobile
                ? const EmptyState(
                    icon: 'message-text',
                    title: 'No messages yet',
                    body:
                        'Agents on this task talk here. You can add a note too.',
                  )
                : const TaskEmptyNote(
                    title: 'No messages yet',
                    body:
                        'Agents on this task talk here. You can add a note too.',
                  ),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: pad ??
            (kMobile
                ? EdgeInsets.fromLTRB(S.s20, S.of(18), S.s20, S.s12)
                : EdgeInsets.all(S.s12)),
        sliver: SliverList.builder(
          itemCount: events.length,
          itemBuilder: (_, i) {
            final e = events[i];
            final mine = e.actorKind == 'human';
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
            if (kMobile) {
              final md = MarkdownBody(
                data: body,
                selectable: true,
                styleSheet:
                    mine ? markdownStyle(context) : agentMarkdownStyle(context),
                inlineSyntaxes: refInlineSyntaxes,
                builders: {'pre': PreBlockBuilder(), ...refBuilders},
                onTapLink: (txt, href, title) =>
                    openMarkdownLink(href, context),
              );
              if (mine) {
                return Padding(
                  padding: EdgeInsets.only(left: S.of(48), bottom: S.of(14)),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: withMedia(Container(
                      padding: EdgeInsets.fromLTRB(
                          S.of(15), S.of(10), S.of(15), S.of(11)),
                      decoration: BoxDecoration(
                        color: AppColors.surface2,
                        borderRadius: kMobile
                            ? BorderRadius.only(
                                topLeft: Radius.circular(R.of(20)),
                                topRight: Radius.circular(R.of(20)),
                                bottomLeft: Radius.circular(R.of(20)),
                                bottomRight: Radius.circular(R.sm),
                              )
                            : BorderRadius.circular(R.of(20)),
                      ),
                      child: _addressed(e, md),
                    )),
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
            }
            if (mine) {
              return Align(
                alignment: Alignment.centerRight,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: withMedia(Container(
                    margin: EdgeInsets.only(bottom: S.of(10)),
                    padding:
                        EdgeInsets.symmetric(horizontal: S.s12, vertical: S.s8),
                    decoration: BoxDecoration(
                      color: AppColors.tint2,
                      borderRadius: BorderRadius.circular(R.card),
                      border: Border.all(color: taskHairline),
                    ),
                    child: _addressed(
                      e,
                      MarkdownBody(
                        data: body,
                        selectable: true,
                        styleSheet: markdownStyle(context),
                        inlineSyntaxes: refInlineSyntaxes,
                        builders: {'pre': PreBlockBuilder(), ...refBuilders},
                        onTapLink: (txt, href, title) =>
                            openMarkdownLink(href, context),
                      ),
                    ),
                  )),
                ),
              );
            }
            return Padding(
              padding: EdgeInsets.only(bottom: S.of(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    AgentMochi(_speakerId(e), size: 18),
                    const SizedBox(width: 10),
                    _speaker(e, 13),
                  ]),
                  SizedBox(height: S.of(5)),
                  withMedia(MarkdownBody(
                    data: body,
                    selectable: true,
                    styleSheet: markdownStyle(context),
                    inlineSyntaxes: refInlineSyntaxes,
                    builders: {'pre': PreBlockBuilder(), ...refBuilders},
                    onTapLink: (txt, href, title) =>
                        openMarkdownLink(href, context),
                  )),
                ],
              ),
            );
          },
        ),
      ),
    ];
  }

  Widget _attachButton() => Builder(
        builder: (anchor) => ComposerIconButton('plus',
            tooltip: 'Attach',
            target: kMobile ? 36 : 26,
            onTap: () {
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
                    onInsertText: (t) => appendToInput(_composer, t)),
              ),
              row,
            ]);

  Widget _composerBar({double? side}) => kMobile
      ? SafeArea(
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
                    readOnly: _postingNote,
                    minLines: 1,
                    maxLines: 4,
                    onSubmitted: (_) => _send(),
                    style: sans(16, color: AppColors.fg1),
                    cursorColor: AppColors.accent,
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      hintText: 'Add a note…',
                      hintStyle: sans(16, color: AppColors.fg3),
                    ),
                  ),
                ),
                TapDetector(
                  onTap: _postingNote ? null : _send,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                        color: AppColors.accentFill, shape: BoxShape.circle),
                    alignment: Alignment.center,
                    child: AppIcon('arrow-up',
                        size: 16, color: AppColors.accentFg),
                  ),
                ),
              ])),
            ),
          ),
        )
      : SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(side ?? (_tabRoot ? 24.0 : S.of(10)),
                S.s6, side ?? (_tabRoot ? 24.0 : S.of(10)), S.of(10)),
            child: Container(
              constraints: const BoxConstraints(minHeight: 36),
              padding: EdgeInsets.fromLTRB(S.s12, S.s4, S.s6, S.s4),
              decoration: BoxDecoration(
                color: Grouped.card,
                borderRadius: BorderRadius.circular(R.card),
                border: Border.all(color: Grouped.cardBorder),
              ),
              child: _withAttachmentBar(Row(children: [
                _attachButton(),
                Expanded(
                  child: TextField(
                    controller: _composer,
                    readOnly: _postingNote,
                    minLines: 1,
                    maxLines: 4,
                    onSubmitted: (_) => _send(),
                    style: sans(13, color: AppColors.fg1),
                    cursorColor: AppColors.accent,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      hintText: 'Add a note…',
                      hintStyle: sans(13, color: AppColors.fg3),
                    ),
                  ),
                ),
                SizedBox(width: S.s6),
                TapDetector(
                  onTap: _postingNote ? null : _send,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                        color: AppColors.accentFill, shape: BoxShape.circle),
                    alignment: Alignment.center,
                    child: AppIcon('arrow-up',
                        size: 13, color: AppColors.accentFg),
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
