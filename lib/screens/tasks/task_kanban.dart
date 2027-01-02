import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../mochi.dart';
import '../../models.dart';
import '../../plain_error.dart';
import '../../platform.dart';
import '../../settings_form.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../list_search_field.dart';
import 'task_common.dart';
import 'task_list.dart' show TaskLoadMore;
import 'task_rows.dart' show TaskStatusIcon;
import '../../tap_detector.dart';
import '../../fill_decoration.dart';
import 'task_sheet_parts.dart' show taskBrief;

/// Desktop task board: four status columns with filter chips and drag/drop.
///
/// Working takes no drops because only a dispatch binds the session allowed to
/// report progress. Moves show at once and revert if the daemon refuses them.
class TaskKanban extends StatefulWidget {
  const TaskKanban({super.key, required this.client, this.viewToggle});

  final DaemonClient client;

  /// Desktop Board/List switch drawn in the header.
  final Widget? viewToggle;

  @override
  State<TaskKanban> createState() => _TaskKanbanState();
}

enum _KanbanColumn {
  needsYou(
    'Needs you',
    [TaskStatus.inReview, TaskStatus.blocked, TaskStatus.failed],
    TaskStatus.inReview,
  ),
  working('Working', [TaskStatus.inProgress], null),
  queued('Queued', [TaskStatus.todo], TaskStatus.todo),
  done('Done', [TaskStatus.done, TaskStatus.cancelled], TaskStatus.done);

  const _KanbanColumn(this.label, this.statuses, this.dropStatus);

  final String label;
  final List<TaskStatus> statuses;
  final TaskStatus? dropStatus;

  String get title =>
      !kMobile && this == _KanbanColumn.queued ? 'Up next' : label;

  /// Desktop reads left to right as the work flows; the phone keeps its order.
  static List<_KanbanColumn> get ordered =>
      kMobile ? values : const [queued, working, needsYou, done];

  Color get dotColor => switch (this) {
        _KanbanColumn.needsYou => AppColors.run,
        _KanbanColumn.working => AppColors.fg2,
        _KanbanColumn.queued => AppColors.fg3,
        _KanbanColumn.done => kMobile ? AppColors.ok : AppColors.fg3,
      };
}

class _TaskKanbanState extends State<TaskKanban> {
  late TaskFeed _feed = TaskFeed(widget.client, onChange: _sync);
  final _search = TextEditingController();
  final _scroll = ScrollController();

  String _query = '';
  Map<String, String> _sessionFolders = const {};
  Map<String, String> _agentNames = const {};
  TaskItem? _dragging;
  double _columnWidth = 200;

  @override
  void initState() {
    super.initState();
    _loadContext();
  }

  @override
  void didUpdateWidget(covariant TaskKanban oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _feed.dispose();
      _feed = TaskFeed(widget.client, onChange: _sync);
      _sessionFolders = const {};
      _agentNames = const {};
      _loadContext();
    }
  }

  void _loadContext() {
    unawaited(_loadFolders());
    unawaited(_loadAgents());
  }

  Future<void> _loadFolders() async {
    try {
      final sessions = await widget.client.sessions();
      if (!mounted) return;
      final map = <String, String>{};
      for (final s in sessions) {
        final name = _folderName(s.projectFolder);
        if (name.isNotEmpty) map[s.id] = name;
      }
      setState(() => _sessionFolders = map);
    } catch (_) {}
  }

  Future<void> _loadAgents() async {
    try {
      final agents = await widget.client.coordinationAgents();
      if (!mounted) return;
      final map = <String, String>{};
      for (final a in agents) {
        final name = a.displayName.trim();
        if (name.isNotEmpty) map[a.id] = name;
      }
      setState(() => _agentNames = map);
    } catch (_) {}
  }

  static final _hashSeg = RegExp(r'^[0-9a-f]{8,}$');

  static String _folderName(String path) {
    // Worktree checkouts end in a hash segment; name them by the parent.
    final parts = path
        .split('/')
        .where((p) => p.isNotEmpty && !_hashSeg.hasMatch(p))
        .toList();
    return parts.isEmpty ? '' : parts.last;
  }

  void _sync() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _feed.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (await showCreateTask(context, widget.client)) await _feed.refresh();
  }

  Future<void> _open(TaskItem task) async {
    await openTaskDetail(context, widget.client, task.id);
    if (mounted) await _feed.refresh();
  }

  static bool _finished(TaskStatus s) =>
      s == TaskStatus.done ||
      s == TaskStatus.failed ||
      s == TaskStatus.cancelled;

  static bool _accepts(_KanbanColumn column, TaskItem task) {
    final target = column.dropStatus;
    if (target == null || (target == TaskStatus.done && task.hasChecklist)) return false;
    if (column.statuses.contains(task.status)) return false;
    return !_finished(task.status) || target == TaskStatus.todo;
  }

  Future<void> _move(TaskItem task, TaskStatus to) async {
    HapticFeedback.selectionClick();
    _feed.replace(task.movedTo(to));
    try {
      _feed.replace(await widget.client.setTaskStatus(task.id, to));
    } catch (e) {
      if (!mounted) return;
      toast(context, 'Could not move “${task.title}”: ${thrownText(e)}', danger: true);
      await _feed.refresh();
    }
  }

  List<TaskItem> _filteredTasks() {
    return _feed.tasks.where((t) => taskMatches(t, _query)).toList();
  }

  List<TaskItem> _itemsFor(_KanbanColumn column, List<TaskItem> visible) {
    if (column == _KanbanColumn.done) {
      return [
        for (final t in visible)
          if (t.status == TaskStatus.done) t,
        for (final t in visible)
          if (t.status == TaskStatus.cancelled) t,
      ];
    }
    return [
      for (final t in visible)
        if (column.statuses.contains(t.status)) t,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final showBoard = !_feed.loading && _feed.error == null;
    return ColoredBox(
      color: kMobile ? AppColors.pageCanvas : Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(showCounts: showBoard),
          Expanded(child: _board()),
        ],
      ),
    );
  }

  Widget _header({required bool showCounts}) {
    final active = _feed.tasks
        .where((t) =>
            t.status == TaskStatus.todo || t.status == TaskStatus.inProgress)
        .length;
    final needsYou = _feed.tasks
        .where((t) =>
            t.status == TaskStatus.inReview ||
            t.status == TaskStatus.blocked ||
            t.status == TaskStatus.failed)
        .length;
    final sub = needsYou > 0
        ? '$active active · $needsYou needs you'
        : '$active active';
    if (!kMobile) return _desktopHeader(showCounts, sub);
    return Padding(
      padding: EdgeInsets.fromLTRB(S.s24, S.s20, S.s24, S.of(14)),
      child: Row(children: [
        Text('Tasks', style: sans(16, weight: W.label, color: AppColors.fg1)),
        SizedBox(width: S.of(10)),
        if (showCounts)
          Text(sub, style: sans(12, color: AppColors.fg3, tabular: true)),
        const Spacer(),
        SizedBox(
          width: 220,
          child: ListSearchField(
            controller: _search,
            hint: 'Search tasks',
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        SizedBox(width: S.of(10)),
        Btn('New task',
            small: true, variant: BtnVariant.secondary, onTap: _create),
      ]),
    );
  }

  Widget _desktopHeader(bool showCounts, String sub) {
    final today = _feed.tasks
        .where((t) => t.status == TaskStatus.done && _isToday(t.updatedAt))
        .length;
    return Container(
      height: PaneRow.height,
      padding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.paneLine, width: AppColors.hairline))),
      child: LayoutBuilder(builder: (context, box) {
        final searchWidth = (box.maxWidth * 0.28).clamp(140.0, 240.0);
        return Row(children: [
          Expanded(
            child: Row(children: [
              Text('Tasks',
                  style: sans(13, weight: W.label, color: taskTitleInk)),
              const SizedBox(width: 8),
              if (showCounts)
                Flexible(
                  child: Text(today > 0 ? '$sub · $today done today' : sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, color: AppColors.fg3, tabular: true)),
                ),
            ]),
          ),
          if (widget.viewToggle != null) ...[
            widget.viewToggle!,
            const SizedBox(width: 8),
          ],
          SizedBox(
            width: searchWidth.toDouble(),
            child: ListSearchField(
              controller: _search,
              hint: 'Search tasks',
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          const SizedBox(width: 8),
          Btn('New task',
              small: true,
              icon: 'plus',
              variant: BtnVariant.secondary,
              onTap: _create),
        ]);
      }),
    );
  }

  static bool _isToday(String iso) {
    final at = DateTime.tryParse(iso)?.toLocal();
    final now = DateTime.now();
    return at != null &&
        at.year == now.year &&
        at.month == now.month &&
        at.day == now.day;
  }

  Widget _board() {
    if (_feed.loading) {
      return const DeskListSkeleton();
    }
    if (_feed.error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Could not load tasks', style: sans(13, color: AppColors.fg2)),
          SizedBox(height: S.of(10)),
          Btn('Retry', small: true, onTap: _feed.refresh),
        ]),
      );
    }
    final visible = _filteredTasks();
    return LayoutBuilder(builder: (context, constraints) {
      final hPad = S.s20;
      final gap = S.s12;
      final available = constraints.maxWidth - hPad * 2 - gap * 3;
      final colWidth = math.max(200.0, available / 4);
      _columnWidth = colWidth;
      final needsScroll =
          colWidth * 4 + gap * 3 + hPad * 2 > constraints.maxWidth + 0.5;
      final row = Padding(
        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, S.s20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < _KanbanColumn.ordered.length; i++) ...[
              if (i > 0) SizedBox(width: gap),
              _column(_KanbanColumn.ordered[i],
                  _itemsFor(_KanbanColumn.ordered[i], visible)),
            ],
          ],
        ),
      );
      if (!needsScroll) return row;
      return Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: row,
        ),
      );
    });
  }

  Widget _column(_KanbanColumn column, List<TaskItem> items) {
    final hasMore = column.statuses.any(_feed.hasMore);
    return DragTarget<TaskItem>(
      onWillAcceptWithDetails: (d) => _accepts(column, d.data),
      onAcceptWithDetails: (d) {
        final target = column.dropStatus;
        if (target != null) _move(d.data, target);
      },
      builder: (context, candidates, _) {
        final dragging = _dragging;
        final hovering = candidates.isNotEmpty;
        final refuses = dragging != null &&
            !column.statuses.contains(dragging.status) &&
            !_accepts(column, dragging);
        return AnimatedContainer(
          duration: Motion.fast,
          width: _columnWidth,
          padding: kMobile ? null : const EdgeInsets.fromLTRB(6, 4, 6, 6),
          decoration: FillDecoration(
            color: hovering
                ? (kMobile
                    ? AppColors.surface2.withValues(alpha: 0.45)
                    : Grouped.card)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(kMobile ? R.lg : R.of(12)),
          ),
          child: Opacity(
            opacity: refuses ? 0.5 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _columnHeader(column, items.length),
                if (!kMobile && column == _KanbanColumn.queued)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                    child: Text('Only a dispatch starts work',
                        style: sans(11.5, color: AppColors.fg3)),
                  ),
                Expanded(
                  child: items.isEmpty
                      ? _emptyColumn(column, refuses)
                      : ListView.builder(
                          padding: EdgeInsets.zero,
                          itemCount: items.length + (hasMore ? 1 : 0),
                          itemBuilder: (_, i) => i < items.length
                              ? _draggableCard(column, items[i])
                              : TaskLoadMore(
                                  onTap: () => Future.wait([
                                    for (final s in column.statuses)
                                      if (_feed.hasMore(s)) _feed.loadMore(s),
                                  ]),
                                ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _columnHeader(_KanbanColumn column, int count) => !kMobile
      ? SizedBox(
          height: 38,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 8, 0),
            child: Row(children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                    color: column.dotColor, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(column.title,
                  style:
                      sans(12, weight: FontWeight.w500, color: AppColors.fg3)),
              const SizedBox(width: 8),
              Text('$count', style: mono(11, color: AppColors.fg3)),
            ]),
          ),
        )
      : Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s8),
          child: Row(children: [
            Container(
              width: 7,
              height: 7,
              decoration:
                  BoxDecoration(color: column.dotColor, shape: BoxShape.circle),
            ),
            SizedBox(width: S.s6),
            Text(column.title,
                style: sans(12, weight: W.label, color: AppColors.fg3)),
            SizedBox(width: S.s6),
            Text('$count', style: mono(11, color: AppColors.fg3)),
          ]),
        );

  Widget _emptyColumn(_KanbanColumn column, bool refuses) => Align(
        alignment: Alignment.topCenter,
        child: Container(
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: kMobile ? null : Grouped.card,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(
                color: kMobile ? AppColors.line : Grouped.cardBorder),
          ),
          child: Text(
              column == _KanbanColumn.working
                  ? (refuses
                      ? 'Only a dispatch starts work'
                      : 'Nothing running')
                  : 'No tasks',
              style: sans(12, color: AppColors.fg3)),
        ),
      );

  String _stepLine(TaskItem task) {
    final note = noteForTask(task, _feed.tasks).line?.trim();
    if (note != null && note.isNotEmpty) return note;
    final step = task.currentStep?.trim();
    if (step != null && step.isNotEmpty) return step;
    final desc = taskBrief(task);
    if (desc.isEmpty) return '';
    return desc.split('\n').first.trim();
  }

  Widget _draggableCard(_KanbanColumn column, TaskItem task) {
    final step = _stepLine(task);
    final folder = _sessionFolders[task.sessionId];
    final agentName =
        task.createdByKind == 'agent' ? _agentNames[task.createdById] : null;
    final needsYou = column == _KanbanColumn.needsYou;
    final card = _TaskCard(
      task: task,
      step: step,
      folder: folder,
      agentName: agentName,
      needsYou: needsYou,
      onTap: () => _open(task),
      onApprove: task.status == TaskStatus.inReview
          ? () => _move(task, TaskStatus.done)
          : null,
      onSendBack: task.status == TaskStatus.inReview
          ? () => _move(task, TaskStatus.todo)
          : null,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: S.s8),
      child: Draggable<TaskItem>(
        data: task,
        onDragStarted: () => setState(() => _dragging = task),
        onDragEnd: (_) => setState(() => _dragging = null),
        feedback: Material(
          color: Colors.transparent,
          child: SizedBox(
            width: _columnWidth,
            child: Transform.rotate(
              angle: -0.02,
              child: _TaskCard(
                task: task,
                step: step,
                folder: folder,
                agentName: agentName,
                needsYou: needsYou,
                lifted: true,
              ),
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.3, child: card),
        child: card,
      ),
    );
  }
}

class _TaskCard extends StatefulWidget {
  const _TaskCard({
    required this.task,
    required this.step,
    required this.needsYou,
    this.folder,
    this.agentName,
    this.onTap,
    this.onApprove,
    this.onSendBack,
    this.lifted = false,
  });

  final TaskItem task;
  final String step;
  final bool needsYou;
  final String? folder;
  final String? agentName;
  final VoidCallback? onTap;
  final VoidCallback? onApprove;
  final VoidCallback? onSendBack;
  final bool lifted;

  @override
  State<_TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends State<_TaskCard> {
  bool _hover = false;

  // Desktop status chips are flat neutral plates; the word carries the state.
  Widget _chip(String label, Color color, TaskStatus status,
          {bool outline = false}) =>
      Container(
        height: 20,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: outline ? Colors.transparent : Grouped.plate,
          border: Border.all(
              color: outline ? AppColors.paneLine : Colors.transparent),
          borderRadius: BorderRadius.circular(R.of(5)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          TaskStatusIcon(status, size: 11),
          const SizedBox(width: 5),
          Text(label,
              style: sans(12,
                  color: kMobile ? color : AppColors.fg2, height: 1.2)),
        ]),
      );

  Widget _desktop(TaskItem t, bool isAgent, String agentLabel, String age) {
    final status = switch (t.status) {
      TaskStatus.inReview =>
        _chip('In review', AppColors.fg2, TaskStatus.inReview),
      TaskStatus.blocked => _chip('Blocked', AppColors.fg2, TaskStatus.blocked),
      TaskStatus.failed => _chip('Failed', AppColors.fg1, TaskStatus.failed),
      TaskStatus.done => _chip('Done', AppColors.fg2, TaskStatus.done),
      TaskStatus.cancelled =>
        _chip('Cancelled', AppColors.fg3, TaskStatus.cancelled, outline: true),
      _ => null,
    };
    final blocked =
        t.status == TaskStatus.blocked || t.status == TaskStatus.failed;
    final folder = widget.folder ?? '';
    final hot = _hover || widget.lifted;
    final showActions = widget.needsYou && t.status == TaskStatus.inReview;
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: TapDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Motion.fast,
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
          decoration: FillDecoration(
            color: hot ? Grouped.row : Grouped.card,
            borderRadius: BorderRadius.circular(R.of(9)),
            border: Border.all(
                color: hot ? AppColors.lineStrong : Grouped.cardBorder),
            boxShadow: widget.lifted ? overlayShadow : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, height: 1.4, color: taskTitleInk)),
              if (status != null || folder.isNotEmpty) ...[
                const SizedBox(height: 7),
                Row(children: [
                  if (status != null) ...[status, const SizedBox(width: 6)],
                  if (folder.isNotEmpty)
                    Flexible(
                      child: Text(folder,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: mono(11, color: AppColors.fg3)),
                    ),
                ]),
              ],
              if (blocked && widget.step.isNotEmpty) ...[
                const SizedBox(height: 7),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: Grouped.plate,
                    borderRadius: BorderRadius.circular(R.of(6)),
                  ),
                  child: Text(widget.step,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, height: 1.4, color: AppColors.fg3)),
                ),
              ],
              const SizedBox(height: 10),
              Row(children: [
                if (isAgent) ...[
                  AgentMochi(t.createdById, size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(agentLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(11.5, color: AppColors.fg3)),
                  ),
                ] else
                  const Spacer(),
                if (widget.needsYou) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                        color: AppColors.run, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Text('Needs you',
                      style: sans(12,
                          weight: FontWeight.w500, color: AppColors.fg2)),
                  if (age.isNotEmpty) const SizedBox(width: 6),
                ],
                if (age.isNotEmpty)
                  Text(age,
                      style: sans(11.5, color: AppColors.fg3, tabular: true)),
              ]),
              if (showActions) ...[
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: Btn('Send back',
                        small: true,
                        variant: BtnVariant.surface,
                        onTap: widget.onSendBack),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Btn('Approve', small: true, onTap: widget.onApprove),
                  ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final isAgent = t.createdByKind == 'agent' && t.createdById.isNotEmpty;
    final agentLabel = isAgent ? (widget.agentName ?? t.createdById) : '';
    final metaText = [agentLabel, widget.folder ?? '']
        .where((s) => s.trim().isNotEmpty)
        .join(' · ');
    final age = taskAge(t);
    final showReviewActions =
        widget.needsYou && t.status == TaskStatus.inReview;
    if (!kMobile) return _desktop(t, isAgent, agentLabel, age);

    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: TapDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Motion.fast,
          padding: EdgeInsets.fromLTRB(S.s12, S.of(10), S.s12, S.of(10)),
          decoration: FillDecoration(
            color: _hover || widget.lifted
                ? (kMobile ? AppColors.surface2 : AppColors.tint3)
                : AppColors.tint1,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(
              color: _hover || widget.lifted
                  ? AppColors.border2
                  : AppColors.border,
            ),
            boxShadow: widget.lifted
                ? const [
                    BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 18,
                        offset: Offset(0, 8)),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: sans(13,
                    weight: W.label, height: 1.35, color: AppColors.fg1),
              ),
              if (widget.step.isNotEmpty) ...[
                SizedBox(height: S.s6),
                Text(
                  widget.step,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12, color: AppColors.fg3),
                ),
              ],
              if (isAgent || metaText.isNotEmpty || age.isNotEmpty) ...[
                SizedBox(height: S.s6),
                Row(children: [
                  if (isAgent) ...[
                    AgentMochi(t.createdById, size: 14),
                    SizedBox(width: S.s6),
                  ],
                  if (metaText.isNotEmpty)
                    Expanded(
                      child: Text(
                        metaText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12, color: AppColors.fg3),
                      ),
                    )
                  else
                    const Spacer(),
                  if (age.isNotEmpty) ...[
                    SizedBox(width: S.s8),
                    Text(
                      age,
                      style: sans(12,
                          color:
                              widget.needsYou ? AppColors.run : AppColors.fg3,
                          tabular: true),
                    ),
                  ],
                ]),
              ],
              if (showReviewActions) ...[
                SizedBox(height: S.of(10)),
                Row(children: [
                  Btn(
                    'Approve',
                    small: true,
                    variant: BtnVariant.secondary,
                    onTap: widget.onApprove,
                  ),
                  SizedBox(width: S.s8),
                  Btn(
                    'Send back',
                    small: true,
                    variant: BtnVariant.ghost,
                    onTap: widget.onSendBack,
                  ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
