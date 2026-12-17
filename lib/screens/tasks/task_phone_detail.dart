import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../models.dart';
import '../../motion_routes.dart';
import '../../panel.dart' show presentScreen;
import '../../tap_detector.dart';
import '../../theme.dart';
import '../../toast_avoid.dart';
import '../../widgets.dart';
import '../../mobile_kit.dart';
import '../../mochi.dart';
import '../agent_messaging.dart' show openAgentThread;
import '../artifact_viewer.dart' show openArtifact;
import '../session.dart' show SessionScreen;
import 'task_phone.dart';

/// Push the phone task detail page (TK-01 detail): a page, not a sheet.
Future<void> openTaskPhoneDetail(
        BuildContext context, DaemonClient client, String taskId) =>
    Navigator.of(context).push<void>(AppPageRoute<void>(
      builder: (_) => TaskPhoneDetail(client: client, taskId: taskId),
    ));

/// Bar A, title, state and priority tags, fact rows, brief, activity, results,
/// session row and a pinned Mark done.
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
  List<BoardEntry> log = const [];
  TaskLinks links = const TaskLinks();
  Map<String, String> titles = const {};
  Map<String, String> agentNames = const {};
  Map<String, SessionInfo> sessions = const {};
  List<ArtifactInfo> results = const [];
  Object? error;
  bool loading = true;
  bool busy = false;
  bool briefOpen = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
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
      final t = await c.getTask(widget.taskId);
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
        task = t;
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

  bool get _canComplete => const {
        TaskStatus.todo,
        TaskStatus.inProgress,
        TaskStatus.inReview,
      }.contains(task?.status);

  Future<void> _setStatus(TaskStatus to, {String? done}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final t = await widget.client.setTaskStatus(widget.taskId, to);
      if (!mounted) return;
      setState(() => task = t);
      if (done != null) toast(context, done);
    } catch (e) {
      if (mounted) {
        toast(context, '$e'.replaceFirst('Exception: ', ''));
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
    if (ok && mounted) await _setStatus(TaskStatus.cancelled);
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
          height: kAndroidLook ? 64 : 52,
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: kAndroidLook ? 4 : MK.headerEdge),
            child: Row(children: [
              MkIconButton(
                  icon: kAndroidLook ? 'arrow-left' : 'chevron-left',
                  label: 'Back',
                  onTap: () => Navigator.of(context).maybePop()),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text('Task',
                      textAlign:
                          kAndroidLook ? TextAlign.start : TextAlign.center,
                      style: kAndroidLook
                          ? sans(22, weight: W.label, color: AppColors.fg1)
                          : sans(16.5,
                              weight: FontWeight.w600, color: AppColors.fg1)),
                ),
              ),
              const SizedBox(width: 8),
              if (task != null)
                Builder(
                  builder: (a) => MkIconButton(
                      icon: 'more-horizontal',
                      label: 'More',
                      onTap: () => _more(a)),
                )
              else
                SizedBox(width: kAndroidLook ? 48 : 44),
            ]),
          ),
        ),
      );

  Widget _stub() {
    if (loading) return const AppLoading(label: 'Loading task');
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

  Widget _tag(Widget? glyph, String word) => Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
            color: AppColors.surface2, borderRadius: BorderRadius.circular(16)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (glyph != null) ...[glyph, const SizedBox(width: 8)],
          Flexible(
            child: Text(word,
                style: sans(13.5, weight: W.label, color: AppColors.fg2)),
          ),
        ]),
      );

  Widget _label(String t) => MkSection(t);

  double get _gutter => kAndroidLook ? 16 : MK.gutter;

  Widget _fact(String label, String name,
          {String? agentId, VoidCallback? onTap}) =>
      MkGroupRow(
        label: label,
        value: name,
        onTap: onTap,
        trailing: agentId != null && agentId.isNotEmpty
            ? ExcludeSemantics(child: AgentMochi(agentId, size: 26))
            : OwnerAvatar(name, size: 26),
      );

  Widget _navRow(String text, VoidCallback onTap, {Key? key, String? icon}) =>
      Semantics(
        button: true,
        label: text,
        excludeSemantics: true,
        child: KeyedSubtree(
          key: key,
          child: MkGroupRow(label: text, icon: icon, onTap: onTap),
        ),
      );

  static String _hhmm(String iso) {
    final at = DateTime.tryParse(iso)?.toLocal();
    if (at == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(at.hour)}:${two(at.minute)}';
  }

  Widget _body(TaskItem t) {
    final owner = taskOwnerAgent(t, sessions, agentNames);
    final creator = t.createdByKind == 'agent'
        ? (agentNames[t.createdById] ??
            (t.createdById.isEmpty
                ? null
                : t.createdById[0].toUpperCase() + t.createdById.substring(1)))
        : (t.createdByKind == 'human' ? 'You' : null);
    final brief = t.description.trim();
    final briefLong = brief.split('\n').length > 8 || brief.length > 480;
    final entries = log.take(8).toList();
    return ListView(
      key: const ValueKey('task-detail-scroll'),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(_gutter, 4, _gutter, 14),
          child: Semantics(
            header: true,
            child: Text(t.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: kAndroidLook
                    ? display(24,
                        weight: FontWeight.w500,
                        height: 1.25,
                        color: AppColors.fg1)
                    : display(24,
                        weight: FontWeight.w600,
                        height: 1.25,
                        color: AppColors.fg1)),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: _gutter),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            _tag(TaskGlyph(t.status, size: 14), taskStateWord(t.status)),
            _tag(null, '${priorityWord(t.priority)} priority'),
          ]),
        ),
        if (owner != null || creator != null) ...[
          // iOS groups bring an 8 margin; Android groups have none.
          SizedBox(height: kAndroidLook ? 12 : 4),
          MkGroup(children: [
            if (owner != null)
              Semantics(
                button: owner.id != null && owner.id != 'lead',
                label: 'Owner',
                child: _fact('Owner', owner.name,
                    agentId: owner.id,
                    onTap: owner.id == null || owner.id == 'lead'
                        ? null
                        : () => openAgentThread(context,
                            client: widget.client,
                            agentId: owner.id!,
                            agentName: owner.name)),
              ),
            if (creator != null)
              _fact('Created by', creator,
                  agentId: t.createdByKind == 'agent' ? t.createdById : null),
          ]),
        ],
        if (brief.isNotEmpty) ...[
          _label('Brief'),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: _gutter),
            child: Text(brief,
                maxLines: briefOpen ? null : 8,
                overflow:
                    briefOpen ? TextOverflow.visible : TextOverflow.ellipsis,
                style: sans(15.5, height: 1.45, color: AppColors.fg1)),
          ),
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
                  height: 48,
                  padding: EdgeInsets.symmetric(horizontal: _gutter),
                  alignment: Alignment.centerLeft,
                  child: Text('More',
                      style: sans(14.5, weight: W.label, color: AppColors.fg2)),
                ),
              ),
            ),
        ],
        if (entries.isNotEmpty) ...[
          _label('Activity'),
          for (final e in entries)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 28),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: _gutter + 1.5),
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                                color: AppColors.fg3, shape: BoxShape.circle)),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 52,
                        child: Text(_hhmm(e.createdAt),
                            style: mono(12, color: AppColors.fg4)),
                      ),
                      Expanded(
                        child: Text(boardEntryText(e, taskTitle: t.title),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: sans(14, height: 1.4, color: AppColors.fg2)),
                      ),
                      SizedBox(width: _gutter),
                    ]),
              ),
            ),
        ],
        if (results.isNotEmpty) ...[
          _label('Results'),
          MkList(children: [
            for (var i = 0; i < results.length; i++)
              _result(t, results[i], owner?.name,
                  last: i == results.length - 1),
          ]),
        ],
        if (t.sessionId.isNotEmpty || links.blockedBy.isNotEmpty) ...[
          const SizedBox(height: 12),
          MkGroup(children: [
            for (final b in links.blockedBy)
              _navRow('Blocked by ${titles[b] ?? b}',
                  () => openTaskPhoneDetail(context, widget.client, b),
                  icon: 'x', key: ValueKey('blocked-$b')),
            if (t.sessionId.isNotEmpty)
              _navRow('Session: ${_sessionTitle()}', _openSession,
                  icon: 'terminal', key: const ValueKey('session-row')),
          ]),
        ],
      ],
    );
  }

  Widget _result(TaskItem t, ArtifactInfo a, String? owner,
      {bool last = false}) {
    final at = a.latest == null
        ? ''
        : shortAgo(
            DateTime.fromMillisecondsSinceEpoch(a.latest!.createdAt * 1000)
                .toUtc()
                .toIso8601String());
    final kind = a.kind == 'canvas'
        ? 'Canvas'
        : (a.kind == 'document' ? 'Document' : 'File');
    final sub = [kind, if (owner != null) owner].join(' · ');
    return Semantics(
      button: true,
      label: '${a.title}, $sub${at.isEmpty ? '' : ', $at'}',
      excludeSemantics: true,
      child: KeyedSubtree(
        key: ValueKey('result-${a.id}'),
        child: MkRow(
          title: a.title,
          subtitle: sub,
          time: at.isEmpty ? null : at,
          divider: !last,
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
                color: AppColors.surface3,
                borderRadius: BorderRadius.circular(12)),
            child: Center(
                child: AppIcon(a.kind == 'canvas' ? 'layout' : 'file-text',
                    size: 19, color: AppColors.fg2)),
          ),
          onTap: () => openArtifact(context,
              client: widget.client,
              session: t.sessionId,
              id: a.id,
              version: a.latest?.n),
        ),
      ),
    );
  }

  Widget _pinned(TaskItem t) {
    final review = t.status == TaskStatus.inReview;
    final label = busy
        ? 'Marking done'
        : (review ? 'Approve and mark done' : 'Mark done');
    final fill = busy
        ? AppColors.surface2
        : review
            ? AppColors.fg1
            : AppColors.surface3;
    final ink = busy
        ? AppColors.fg2
        : review
            ? MK.onPrimary
            : AppColors.fg1;
    return Padding(
      padding: EdgeInsets.fromLTRB(_gutter, 4, _gutter, 16),
      child: Align(
        alignment: Alignment.centerRight,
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
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Container(
                height: MK.pill,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                    color: fill, borderRadius: BorderRadius.circular(20)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (busy)
                    MkMorph(size: 15, color: ink)
                  else
                    AppIcon('check', size: 17, color: ink),
                  const SizedBox(width: 7),
                  Flexible(
                    fit: FlexFit.loose,
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.35,
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: sans(14.5, weight: W.label, color: ink)),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
