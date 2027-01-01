import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../chat/open_cards.dart';
import '../../chat/signal_row.dart' show agentDisplayName;
import '../../coordination/coordination_thread_state.dart';
import '../../desk/tasks/task_updates.dart';
import '../../models.dart';
import '../../motion_routes.dart';
import '../../panel.dart' show presentScreen;
import '../../plain_error.dart';
import '../../tap_detector.dart';
import '../../task_reason.dart';
import '../../theme.dart';
import '../../toast_avoid.dart';
import '../../widgets.dart';
import '../../mobile_kit.dart';
import '../artifact_viewer.dart' show openArtifact;
import '../session.dart' show SessionScreen;
import 'task_phone.dart';
import 'task_sheet_parts.dart';
import 'task_checklist.dart';

/// Push the phone task detail page (TK-01 detail): a page, not a sheet.
Future<void> openTaskPhoneDetail(
        BuildContext context, DaemonClient client, String taskId) =>
    Navigator.of(context).push<void>(AppPageRoute<void>(
      grow: true,
      builder: (_) => TaskPhoneDetail(client: client, taskId: taskId),
    ));

/// A calm task page: the title, a short summary, where it stands, a wavy
/// rule, plain updates with their times, resources, and Mark done pinned at
/// the bottom.
class TaskPhoneDetail extends StatefulWidget {
  const TaskPhoneDetail(
      {super.key, required this.client, required this.taskId});
  final DaemonClient client;
  final String taskId;

  @override
  State<TaskPhoneDetail> createState() => _TaskPhoneDetailState();
}

class _TaskPhoneDetailState extends State<TaskPhoneDetail> {
  TaskItem? task;
  late final TaskDetailUpdates _taskUpdates;
  List<BoardEntry> log = const [];
  CoordinationThreadState? _room;
  TaskLinks links = const TaskLinks();
  Map<String, String> titles = const {};
  Map<String, String> agentNames = const {};
  Map<String, SessionInfo> sessions = const {};
  List<ArtifactInfo> results = const [];
  Object? error;
  bool loading = true;
  bool busy = false;
  bool briefOpen = false;
  bool allUpdates = false;

  @override
  void initState() {
    super.initState();
    _taskUpdates = TaskDetailUpdates(widget.client, widget.taskId, (fresh) {
      if (mounted && task != null) setState(() => task = fresh);
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _taskUpdates.dispose();
    _room?.dispose();
    super.dispose();
  }

  /// What is said on the task, live, as on the desktop page.
  void _openRoom(TaskItem t) {
    if (_room != null || t.threadId.isEmpty) return;
    _room = CoordinationThreadState(client: widget.client, threadId: t.threadId)
      ..addListener(() {
        if (mounted) setState(() {});
      })
      ..attachLive();
    unawaited(_room!.refresh());
  }

  Future<T?> _try<T>(Future<T> f) async {
    try {
      return await f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final c = widget.client;
    try {
      final t = await _taskUpdates.read();
      final r = await Future.wait<Object?>([
        _try(c.taskLog(widget.taskId)),
        _try(c.taskLinks(widget.taskId)),
        _try(c.coordinationAgents()),
        if (t.sessionId.isNotEmpty) _try(c.artifacts(t.sessionId)),
      ]);
      if (!mounted) return;
      final lnk = (r[1] as TaskLinks?) ?? const TaskLinks();
      // Only the blockers' titles are rendered; fetch each one instead of
      // scanning the whole board for a titles map.
      final blocked = lnk.blockedBy;
      final blockerTitles = await Future.wait([
        for (final b in blocked) _try(c.getTask(b).then((x) => x.title)),
      ]);
      if (!mounted) return;
      final agents = (r[2] as List<CoordinationAgent>?) ?? const [];
      setState(() {
        task = _taskUpdates.latest ?? t;
        log = (r[0] as List<BoardEntry>?) ?? const [];
        links = lnk;
        titles = {
          for (var i = 0; i < blocked.length; i++)
            blocked[i]: blockerTitles[i] ?? blocked[i],
        };
        agentNames = {
          for (final a in agents)
            if (a.displayName.trim().isNotEmpty) a.id: a.displayName.trim(),
        };
        results = r.length > 3
            ? ((r[3] as List<ArtifactInfo>?) ?? const <ArtifactInfo>[])
            : const <ArtifactInfo>[];
        error = null;
      });
      _openRoom(t);
      unawaited(_loadSessionRow());
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// The session row and owner name need one SessionInfo; take it from the
  /// shared cache when warm and otherwise fetch the list without holding
  /// the detail's first paint.
  Future<void> _loadSessionRow() async {
    final id = task?.sessionId ?? '';
    if (id.isEmpty) return;
    final known = knownSessions[id];
    if (known != null) {
      if (mounted) setState(() => sessions = {id: known});
      return;
    }
    try {
      final all = await widget.client.sessions();
      if (!mounted) return;
      for (final s in all) {
        if (s.id == id) {
          setState(() => sessions = {id: s});
          return;
        }
      }
    } catch (_) {}
  }

  // A checklist task must be reported by its session before human review.
  // No extra manual completion action for a contract still being worked.
  bool get _canComplete => task?.checklistCompletionHold == null &&
      const {
        TaskStatus.todo,
        TaskStatus.inProgress,
        TaskStatus.inReview,
      }.contains(task?.status);

  Future<void> _setStatus(TaskStatus to, {String? done}) async {
    final before = task;
    if (busy || before == null) return;
    setState(() => busy = true);
    try {
      final t = await _taskUpdates.setStatus(before, to);
      if (!mounted) return;
      setState(() => task = t);
      if (done != null) toast(context, done);
    } catch (e) {
      if (mounted) {
        toast(context, thrownText(e));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _cancel() async {
    final ok = await confirmAction(context,
        title: 'Cancel this task?',
        body: task?.title ?? '',
        confirmLabel: 'Cancel task',
        danger: false);
    if (!ok || !mounted) return;
    // It can finish while the question is up.
    final status = task?.status;
    if (status == TaskStatus.done || status == TaskStatus.cancelled) {
      toast(context, 'This task has already finished.');
      return;
    }
    await _setStatus(TaskStatus.cancelled);
  }

  void _openSession() {
    final id = task?.sessionId ?? '';
    if (id.isEmpty) return;
    final title = _sessionTitle();
    presentScreen(context,
        builder: (_, close) => SessionScreen(
            client: widget.client, sessionId: id, title: title, onMenu: close));
  }

  String _sessionTitle() {
    final s = sessions[task?.sessionId ?? ''];
    final name = taskOwner(task!, sessions, agentNames);
    if (name != null) return name;
    final t = (s?.title ?? '').trim();
    return t.isEmpty ? 'Session' : t;
  }

  Future<void> _more(BuildContext anchor) async {
    final t = task;
    if (t == null) return;
    final closed =
        t.status == TaskStatus.done || t.status == TaskStatus.cancelled;
    // Anchored grouped menu (spec section 8): cancel sits divided at the
    // bottom in danger ink.
    final picked = await showAnchoredMenu<String>(
      context,
      anchor: anchor,
      sections: [
        AnchoredMenuSection(items: [
          const AnchoredMenuItem(value: 'copy', icon: 'link', label: 'Copy link'),
          if (t.sessionId.isNotEmpty)
            const AnchoredMenuItem(
                value: 'session', icon: 'terminal', label: 'Open session'),
          if (closed)
            const AnchoredMenuItem(
                value: 'reopen', icon: 'rotate', label: 'Reopen'),
        ]),
        if (!closed)
          const AnchoredMenuSection(danger: true, items: [
            AnchoredMenuItem(value: 'cancel', icon: 'x', label: 'Cancel task'),
          ]),
      ],
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: 'task:${t.id}'));
        if (mounted) toast(context, 'Link copied');
      case 'session':
        _openSession();
      case 'cancel':
        await _cancel();
      case 'reopen':
        // It can be reopened elsewhere while the menu is up.
        final now = task?.status;
        if (now != TaskStatus.done && now != TaskStatus.cancelled) {
          toast(context, 'This task is already open.');
          return;
        }
        await _setStatus(TaskStatus.todo);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = task;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _bar(),
          Expanded(child: t == null ? _stub() : _body(t)),
          if (t != null && _canComplete) _pinned(t),
        ]),
      ),
    );
  }

  Widget _bar() => ToastAvoid(
        child: SizedBox(
          height: kAndroidLook ? 56 : 48,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: kAndroidLook ? 4 : 12),
            child: Row(children: [
              MkIconButton(
                  icon: kAndroidLook ? 'arrow-left' : 'chevron-left',
                  label: 'Back',
                  onTap: () => Navigator.of(context).maybePop()),
              const Spacer(),
              if (task != null)
                Builder(
                  builder: (a) => MkIconButton(
                      icon: 'more-horizontal',
                      label: 'More',
                      onTap: () => _more(a)),
                ),
            ]),
          ),
        ),
      );

  Widget _stub() {
    if (loading) return const DeskPageSkeleton();
    return EmptyState(
      icon: 'alert-circle',
      title: "Couldn't load this task",
      body: 'Check the connection and try again.',
      action: StateButton('Retry', onTap: () {
        setState(() => loading = true);
        _load();
      }),
    );
  }

  double get _gutter => kAndroidLook ? 20 : 22;

  /// The sentence under "Where it stands".
  String _stands(TaskItem t) {
    final note = taskNote(
      status: t.status.wire,
      statusReason: t.statusReason,
      waitingOn: t.waitingOn,
      currentStep: t.currentStep,
      supersededBy: t.supersededBy,
      titleOf: (id) => titles[id],
    );
    final line = note.step ?? note.reason ?? note.replacedBy;
    if (line != null && line.trim().isNotEmpty) return line.trim();
    return switch (t.status) {
      TaskStatus.inProgress => 'Working on it',
      TaskStatus.todo => 'Not started yet',
      TaskStatus.inReview => 'Ready for your review',
      TaskStatus.blocked => 'Blocked',
      TaskStatus.done => 'Done',
      TaskStatus.failed => 'Failed',
      TaskStatus.cancelled => 'Cancelled',
    };
  }

  Widget _body(TaskItem t) {
    final owner = taskOwnerAgent(t, sessions, agentNames);
    final brief = t.description.trim().isNotEmpty ? t.description.trim() : t.plan.trim();
    final briefLong = brief.split('\n').length > 8 || brief.length > 480;
    final stands = _stands(t);
    final word = taskStateWord(t.status);
    final updated = taskWhen(t.updatedAt.isNotEmpty ? t.updatedAt : t.createdAt);
    final meta = [
      if (owner != null) owner.name,
      '${priorityWord(t.priority).toLowerCase()} priority',
      if (updated.isNotEmpty) 'updated $updated',
    ].join(' · ');
    final updates = taskUpdates(log, _room?.visibleEvents ?? const []);
    const fold = 5;
    final shown =
        allUpdates || updates.length <= fold ? updates : updates.take(fold);
    final hasResources = t.sessionId.isNotEmpty ||
        results.isNotEmpty ||
        links.blockedBy.isNotEmpty;
    return OpenCards(
      chat: t.id,
      child: ListView(
      key: const ValueKey('task-detail-scroll'),
      padding: EdgeInsets.fromLTRB(_gutter, 2, _gutter, 24),
      children: [
        Semantics(
          header: true,
          child: Text(t.title,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: display(26,
                  weight: kAndroidLook ? FontWeight.w500 : FontWeight.w500,
                  height: 1.25,
                  color: AppColors.fg1)),
        ),
        if (brief.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(brief,
              key: const ValueKey('task-summary'),
              maxLines: briefOpen ? null : 8,
              overflow: briefOpen ? TextOverflow.visible : TextOverflow.ellipsis,
              style: sans(16, height: 1.45, color: AppColors.fg1)),
          if (briefLong && !briefOpen)
            Semantics(
              button: true,
              label: 'More',
              excludeSemantics: true,
              child: TapDetector(
                key: const ValueKey('brief-more'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => briefOpen = true),
                child: Container(
                  height: 44,
                  alignment: Alignment.centerLeft,
                  child: Text('More',
                      style: sans(15, color: AppColors.fg2)),
                ),
              ),
            ),
        ],
        Padding(
          padding: EdgeInsets.only(top: briefLong && !briefOpen ? 2 : 12),
          child: Text(meta,
              key: const ValueKey('task-meta'),
              style: sans(14, color: AppColors.fg3)),
        ),
        const TaskSheetLabel('Where it stands'),
        TaskStatusLine(
            status: t.status,
            text: stands,
            sub: stands.toLowerCase() == word.toLowerCase() ? null : word),
        TaskChecklistSection(t),
        if (updates.isNotEmpty) ...[
          const TaskWavyRule(),
          TaskSheetLabel('Updates', top: 22),
          for (final u in shown) _update(t, u),
          if (updates.length > fold)
            Semantics(
              button: true,
              label: allUpdates ? 'Show fewer' : 'Show all ${updates.length}',
              excludeSemantics: true,
              child: TapDetector(
                key: const ValueKey('updates-more'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => allUpdates = !allUpdates),
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.only(left: 36),
                  alignment: Alignment.centerLeft,
                  child: Text(
                      allUpdates ? 'Show fewer' : 'Show all ${updates.length}',
                      style: sans(15, color: AppColors.fg2)),
                ),
              ),
            ),
        ],
        if (hasResources) ...[
          const TaskSheetLabel('Resources'),
          for (final b in links.blockedBy)
            TaskResourceRow(
                key: ValueKey('blocked-$b'),
                icon: 'layers',
                title: titles[b] ?? 'Another task',
                sub: 'Blocks this task',
                onTap: () => openTaskPhoneDetail(context, widget.client, b)),
          if (t.sessionId.isNotEmpty)
            TaskResourceRow(
                key: const ValueKey('session-row'),
                icon: 'terminal',
                title: _sessionTitle(),
                sub: 'Session',
                onTap: _openSession),
          for (final a in results) _result(t, a, owner?.name),
        ],
      ],
    ));
  }

  Widget _update(TaskItem t, TaskPost u) {
    final e = u.event;
    if (e == null) {
      return TaskUpdateLine(
          agentId: u.entry!.agentId,
          text: taskUpdateText(u.entry!),
          when: taskWhen(u.at));
    }
    final verdict = taskVerdictLine(e, (id) => agentDisplayName(id, agentNames),
        knownTitle: t.title);
    return TaskUpdateLine(
        key: ValueKey('update-${e.eventId}'),
        agentId: e.actorKind == 'agent' && verdict == null ? e.actorId : '',
        by: e.actorKind == 'human' && verdict == null ? 'You' : '',
        text: verdict ?? taskPostText(e.body),
        attachments: e.payload['attachments'],
        client: widget.client,
        when: taskWhen(u.at));
  }

  Widget _result(TaskItem t, ArtifactInfo a, String? owner) {
    final at = a.latest == null
        ? ''
        : shortAgo(
            DateTime.fromMillisecondsSinceEpoch(a.latest!.createdAt * 1000)
                .toUtc()
                .toIso8601String());
    final kind = a.kind == 'canvas'
        ? 'Canvas'
        : (a.kind == 'document' ? 'Document' : 'File');
    final sub = [kind, if (owner != null) owner, if (at.isNotEmpty) at]
        .join(' · ');
    return TaskResourceRow(
      key: ValueKey('result-${a.id}'),
      icon: a.kind == 'canvas' ? 'layout' : 'file-text',
      title: a.title,
      sub: sub,
      onTap: () => openArtifact(context,
          client: widget.client,
          session: t.sessionId,
          id: a.id,
          version: a.latest?.n),
    );
  }

  Widget _pinned(TaskItem t) {
    final review = t.status == TaskStatus.inReview;
    final label = busy
        ? 'Marking done'
        : (review ? 'Approve and mark done' : 'Mark done');
    final fill = busy ? AppColors.surface2 : AppColors.fg1;
    final ink = busy ? AppColors.fg2 : MK.onPrimary;
    return Padding(
      padding: EdgeInsets.fromLTRB(_gutter - 4, 8, _gutter - 4, 12),
      child: Semantics(
        button: true,
        enabled: !busy,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          key: const ValueKey('mark-done'),
          behavior: HitTestBehavior.opaque,
          onTap: busy
              ? null
              : () => _setStatus(TaskStatus.done, done: 'Marked done'),
          child: Container(
            height: 52,
            decoration: BoxDecoration(
                color: fill, borderRadius: BorderRadius.circular(26)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (busy) ...[
                MkMorph(size: 15, color: ink),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.35,
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(16.5, color: ink)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
