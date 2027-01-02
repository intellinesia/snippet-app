import 'package:flutter/material.dart';

import '../../models.dart';
import '../../pull_refresh.dart';
import '../../tap_detector.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../../mobile_kit.dart';
import '../../mochi.dart';
import '../mobile_home/collapsing_root.dart';
import 'task_phone.dart';
import 'task_sheet_parts.dart' show taskBrief;

enum TaskScope { all, mine, agents }

/// The phone Tasks root (TK-01): compact header, then
/// the All / Mine / Agents filter group, then Needs you, Open and Completed
/// sections of state-led rows.
class PhoneTasksRoot extends StatefulWidget {
  const PhoneTasksRoot({
    super.key,
    required this.tasks,
    required this.sessions,
    required this.agentNames,
    required this.onOpen,
    required this.onNew,
    required this.onRefresh,
    this.leading,
    this.actions = const [],
    this.stateBody,
    this.notice,
    this.onSetStatus,
    this.hasMore,
    this.onLoadMore,
    this.title = 'Tasks',
  });

  final List<TaskItem> tasks;
  final Map<String, SessionInfo> sessions;
  final Map<String, String> agentNames;
  final ValueChanged<TaskItem> onOpen;
  final VoidCallback onNew;
  final Future<void> Function() onRefresh;
  final Widget? leading;
  final List<Widget> actions;
  final String title;

  /// Loading or error block shown under the title instead of the groups.
  final Widget? stateBody;

  /// A slim line over the groups, such as a refresh that could not connect,
  /// while the last list stays on screen.
  final Widget? notice;

  /// Moves a task to another state; the rows' swipe actions use it.
  final Future<void> Function(TaskItem task, TaskStatus to)? onSetStatus;
  final bool Function(TaskStatus)? hasMore;
  final Future<void> Function(TaskStatus)? onLoadMore;

  @override
  State<PhoneTasksRoot> createState() => _PhoneTasksRootState();
}

class _PhoneTasksRootState extends State<PhoneTasksRoot> {
  TaskScope _scope = TaskScope.all;
  bool _loadingMore = false;
  bool _searching = false;
  final _q = TextEditingController();

  /// Groups folded shut; Completed starts folded so open work leads.
  final Set<String> _folded = {'Completed'};

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  bool _hit(TaskItem t) {
    final q = _q.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    final owner =
        taskOwnerAgent(t, widget.sessions, widget.agentNames)?.name ?? '';
    return t.title.toLowerCase().contains(q) ||
        t.id.toLowerCase().contains(q) ||
        owner.toLowerCase().contains(q);
  }

  bool _in(TaskItem t, TaskScope s) => switch (s) {
        TaskScope.all => true,
        TaskScope.mine => t.createdByKind == 'human',
        TaskScope.agents => t.createdByKind == 'agent',
      };

  @override
  Widget build(BuildContext context) {
    final all = widget.tasks;
    final shown = [
      for (final t in all)
        if (_in(t, _scope) && _hit(t)) t
    ];
    List<TaskItem> of(Set<TaskStatus> s) => [
          for (final t in shown)
            if (s.contains(t.status)) t
        ];
    int newest(TaskItem a, TaskItem b) => b.updatedAt.compareTo(a.updatedAt);
    final done = of({TaskStatus.done, TaskStatus.cancelled})..sort(newest);
    final groups = <(String, List<TaskItem>)>[
      (
        'Needs you',
        [for (final t in shown) if (taskWaitsOnUser(t.status)) t]..sort(newest)
      ),
      (
        'In progress',
        [
          ...of({TaskStatus.inProgress})..sort(newest),
          ...of({TaskStatus.todo})..sort(newest),
        ]
      ),
      ('Completed', done),
    ];

    final showChips = widget.stateBody == null && all.isNotEmpty;
    // The scope capsule lives in search; a narrowed scope stays visible.
    final children = <Widget>[
      if (!_searching && showChips && _scope != TaskScope.all) _chips(all),
    ];
    Widget? empty;
    if (widget.stateBody != null) {
      empty = widget.stateBody;
    } else if (all.isEmpty) {
      empty = MkIndexEmpty(
        title: 'No tasks yet',
        body: 'Ask an agent to file one, or add your own.',
        actionLabel: 'File a task',
        onAction: widget.onNew,
      );
    } else if (shown.isEmpty) {
      empty = _q.text.trim().isNotEmpty
          ? MkSearchEmpty(
              query: _q.text,
              scope: switch (_scope) {
                TaskScope.all => null,
                TaskScope.mine => 'Mine',
                TaskScope.agents => 'Agents',
              },
              onClear: () => setState(_q.clear))
          : MkIndexEmpty(
              mood: EmptyMood.resting,
              title: 'Nothing here',
              body: _scope == TaskScope.agents
                  ? 'No tasks created by agents.'
                  : 'No tasks created by you.',
              actionLabel: 'Show all tasks',
              onAction: () => setState(() => _scope = TaskScope.all),
            );
    } else {
      if (widget.notice != null) children.add(widget.notice!);
      for (final (label, items) in groups) {
        if (items.isEmpty) continue;
        final open = !_folded.contains(label);
        // A group with more on the machine counts as "600+".
        final more = _statusesOf(label).any(_hasMore);
        children.add(_label(label, items.length, more: more, open: open));
        if (open) children.addAll(_rows(items));
      }
      // The next page loads by itself as the list nears its end; while it
      // does, two rows in the shape of tasks sit where they will land.
      if (_loadingMore) {
        children.add(const PhoneListSkeleton(
            key: ValueKey('tasks-more'),
            lead: BoneLead.ring,
            heading: false,
            rows: 2));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
    }

    return CollapsingRoot(
      title: widget.title,
      leading: widget.leading,
      searchBar: _searching
          ? MkSearchBar(
              controller: _q,
              hint: 'Search tasks',
              onChanged: (_) => setState(() {}),
              onClose: () => setState(() {
                    _searching = false;
                    _q.clear();
                  }))
          : null,
      searchContext: showChips ? _chips(all) : null,
      actions: [
        ...widget.actions,
        // Search carries the scope capsule, so both platforms need it.
        MkIconTap('search', 'Search', () => setState(() => _searching = true)),
      ],
      child: MkIndexSheet(
        child: Stack(fit: StackFit.expand, children: [
          PullToRefresh(
            onRefresh: widget.onRefresh,
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                _extentAfter = n.metrics.extentAfter;
                _maybeLoadMore();
                return false;
              },
              child: MkScrollList(
                  empty: empty,
                  bottom: MkIndexComposer.clearance(context),
                  children: children),
            ),
          ),
          // An empty page offers its one extended FAB instead (section 7).
          if (all.isNotEmpty || widget.stateBody != null)
            MkIndexComposerDock(
              child: MkIndexComposer(
                  hint: 'File a task for Lead', onTap: widget.onNew),
            ),
        ]),
      ),
    );
  }

  /// How far the list can still scroll; a list shorter than the screen
  /// reads as zero, so it loads on until it fills the screen.
  double _extentAfter = 0;

  static List<TaskStatus> _statusesOf(String group) => switch (group) {
        'Needs you' => const [
            TaskStatus.inReview,
            TaskStatus.blocked,
            TaskStatus.failed
          ],
        'In progress' => const [TaskStatus.inProgress, TaskStatus.todo],
        _ => const [TaskStatus.done, TaskStatus.cancelled],
      };

  bool _hasMore(TaskStatus s) => widget.hasMore?.call(s) ?? false;

  /// Loads one more page for an open group once the list nears its end.
  /// A folded group waits until it is opened.
  Future<void> _maybeLoadMore() async {
    final load = widget.onLoadMore;
    if (load == null || _loadingMore || !mounted) return;
    if (_extentAfter > 600) return;
    TaskStatus? next;
    for (final g in const ['Needs you', 'In progress', 'Completed']) {
      if (_folded.contains(g)) continue;
      for (final s in _statusesOf(g)) {
        if (_hasMore(s)) {
          next = s;
          break;
        }
      }
      if (next != null) break;
    }
    if (next == null) return;
    setState(() => _loadingMore = true);
    final before = widget.tasks.length;
    try {
      await load(next);
      // A page that brought nothing new waits for the next scroll.
      if (mounted && widget.tasks.length == before) {
        _extentAfter = double.infinity;
      }
    } catch (_) {
      // A failed page stops here; the next scroll tries again.
      if (mounted) toast(context, "Couldn't load more tasks", danger: true);
      _extentAfter = double.infinity;
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Widget _label(String t, int n, {required bool open, bool more = false}) =>
      KeyedSubtree(
        key: ValueKey('group-$t'),
        child: TaskGroupHead(
          label: t,
          count: n,
          more: more,
          open: open,
          onTap: () => setState(() {
            if (!_folded.remove(t)) _folded.add(t);
          }),
        ),
      );

  Widget _chips(List<TaskItem> all) {
    int n(TaskScope s) => all.where((t) => _in(t, s)).length;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: MkFilterGroup<TaskScope>(
        padding: MK.filterPad,
        options: [
          MkFilter(TaskScope.all, 'All', count: n(TaskScope.all)),
          MkFilter(TaskScope.mine, 'Mine', count: n(TaskScope.mine)),
          MkFilter(TaskScope.agents, 'Agents', count: n(TaskScope.agents)),
        ],
        selected: _scope,
        onSelect: (s) => setState(() => _scope = s),
      ),
    );
  }

  List<Widget> _rows(List<TaskItem> items) => [for (final t in items) _row(t)];

  Widget _row(TaskItem t) {
    final o = taskOwnerAgent(t, widget.sessions, widget.agentNames);
    final row = TaskIndexRow(
      key: ValueKey('t-${t.id}'),
      task: t,
      owner: o?.name,
      ownerId: o?.id,
      onTap: () => widget.onOpen(t),
    );
    if (widget.onSetStatus == null) return row;
    final finished =
        t.status == TaskStatus.done || t.status == TaskStatus.cancelled;
    return SwipeRow(
      key: ValueKey('swipe-${t.id}'),
      actions: [
        if (finished)
          SwipeAction('rotate', 'Reopen', () => _move(t, TaskStatus.todo, 'Reopened'),
              key: const ValueKey('swipe-reopen'))
        else ...[
          SwipeAction('check', 'Done', () => _move(t, TaskStatus.done, 'Marked done'),
              key: const ValueKey('swipe-done')),
          SwipeAction('x', 'Cancel', () => _move(t, TaskStatus.cancelled, 'Task cancelled'),
              danger: true, key: const ValueKey('swipe-cancel')),
        ],
      ],
      child: row,
    );
  }

  /// A swipe moves the task at once and offers Undo, which puts it back.
  Future<void> _move(TaskItem t, TaskStatus to, String done) async {
    final set = widget.onSetStatus!;
    final was = t.status;
    try {
      await set(t, to);
    } catch (e) {
      if (mounted) toast(context, "Couldn't change the task", danger: true);
      return;
    }
    if (!mounted) return;
    toast(context, done, actionLabel: 'Undo', onAction: () {
      set(t, was).catchError((_) {});
    });
  }
}

/// A group's heading, which folds the group: "Needs you · 2" and a chevron.
class TaskGroupHead extends StatelessWidget {
  const TaskGroupHead(
      {super.key,
      required this.label,
      required this.count,
      required this.open,
      required this.onTap,
      this.more = false});
  final String label;
  final int count;

  /// There are more on the machine than the count: it reads "600+".
  final bool more;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        expanded: open,
        label: '$label, $count${more ? ' or more' : ''}',
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 2),
              child: Row(children: [
                Flexible(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: label),
                      TextSpan(
                          text: ' \u00b7 $count${more ? '+' : ''}',
                          style: TextStyle(color: AppColors.fg3)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(14, color: AppColors.fg2),
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: open ? 0 : -0.25,
                  duration: Motion.quick,
                  child:
                      AppIcon('chevron-down', size: 16, color: AppColors.fg3),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// How a task's state reads in a row: the word and its colour.
(String, Color) taskStateWord(TaskStatus s) => switch (s) {
      TaskStatus.inReview => ('Ready for review', taskReadyColour()),
      TaskStatus.blocked => ('Needs input', MK.amber),
      TaskStatus.failed => ('Failed', AppColors.danger),
      TaskStatus.inProgress => ('Working', AppColors.fg2),
      TaskStatus.todo => ('Up next', AppColors.fg3),
      TaskStatus.done => ('Done', AppColors.fg3),
      TaskStatus.cancelled => ('Cancelled', AppColors.fg3),
    };

/// Ready reads green. The graphite themes keep their "ok" grey, so they get a
/// soft sage here that sits with the warm greys; colour themes keep theirs.
Color taskReadyColour() {
  final ok = AppColors.ok;
  if (HSLColor.fromColor(ok).saturation >= 0.15) return ok;
  return MK.light ? const Color(0xFF3F7A55) : const Color(0xFF8DC09E);
}

/// The one line that says where the task is: why it waits, the step under
/// way, or the first line of its description.
String taskSummary(TaskItem t) {
  for (final v in [t.statusReason, t.currentStep, taskBrief(t)]) {
    if (v == null) continue;
    final line = v
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'[#*_`>]+'), '').trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    // A bare state word ("working", "in_progress") repeats the coloured
    // state beside it, so it says nothing.
    if (line.isNotEmpty && !_bareState.contains(line.toLowerCase())) {
      return line;
    }
  }
  return '';
}

const _bareState = {
  'working', 'in progress', 'in_progress', 'todo', 'to do', 'up next',
  'blocked', 'in_review', 'in review', 'ready for review', 'review',
  'done', 'completed', 'cancelled', 'canceled', 'failed', 'needs input',
};

/// A small ring that shows how far a task has come: a quarter for up next,
/// half while working, three quarters when it waits on you, whole when it
/// is ready or failed, and a filled disc with a tick once done.
class TaskRing extends StatelessWidget {
  const TaskRing(this.status, {super.key, this.size = 18});
  final TaskStatus status;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (_, colour) = taskStateWord(status);
    if (status == TaskStatus.done) {
      return SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: AppColors.fg3.withValues(alpha: 0.28),
              shape: BoxShape.circle),
          child: Center(
              child: AppIcon('check', size: size * 0.62, color: AppColors.fg2)),
        ),
      );
    }
    final part = switch (status) {
      TaskStatus.todo => 0.0,
      TaskStatus.inProgress => 0.5,
      TaskStatus.blocked => 0.75,
      _ => 1.0,
    };
    return CustomPaint(
      size: Size.square(size),
      painter: _RingPainter(
        part: part,
        colour: colour,
        track: AppColors.fg3.withValues(alpha: 0.30),
        cross: status == TaskStatus.cancelled,
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(
      {required this.part,
      required this.colour,
      required this.track,
      required this.cross});
  final double part;
  final Color colour;
  final Color track;
  final bool cross;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.0;
    final r = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke,
        size.height - stroke);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(r, line..color = track);
    if (part > 0) {
      canvas.drawArc(r, -1.5707963, 6.2831853 * part, false, line..color = colour);
    }
    if (cross) {
      final c = size.center(Offset.zero);
      final d = size.width * 0.22;
      canvas.drawLine(c + Offset(-d, d), c + Offset(d, -d), line..color = track);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.part != part ||
      old.colour != colour ||
      old.track != track ||
      old.cross != cross;
}

/// One task in the phone list: a ring for its state, the title with its age
/// at the right, then the state in its colour and the line that explains it.
class TaskIndexRow extends StatelessWidget {
  const TaskIndexRow(
      {super.key,
      required this.task,
      required this.owner,
      required this.onTap,
      this.ownerId});
  final TaskItem task;
  final String? owner;
  final String? ownerId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = task;
    final (word, colour) = taskStateWord(t.status);
    final summary = taskSummary(t);
    final rest = summary.isNotEmpty ? summary : (owner ?? '');
    final time = shortAgo(t.updatedAt);
    final big = MediaQuery.textScalerOf(context).scale(10) > 13.5;
    return Semantics(
      button: true,
      label: '${t.title}, $word${rest.isEmpty ? '' : ', $rest'}',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  // Centre the ring on the title's line.
                  padding: const EdgeInsets.only(top: 2),
                  child: TaskRing(t.status),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: Text(t.title,
                              maxLines: big ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(16, height: 1.3, color: AppColors.fg1)),
                        ),
                        if (time.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(time,
                                style: sans(13, color: AppColors.fg3)),
                          ),
                        ],
                      ]),
                      const SizedBox(height: 3),
                      Text.rich(
                        TextSpan(children: [
                          TextSpan(text: word, style: TextStyle(color: colour)),
                          if (rest.isNotEmpty) TextSpan(text: ' \u00b7 $rest'),
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13.5, height: 1.35, color: AppColors.fg3),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The phone task list while it loads: a group heading and rows in the shape
/// of the real ones, ring, title, state line and age, under one soft sweep.
class PhoneTaskSkeleton extends StatelessWidget {
  const PhoneTaskSkeleton({super.key});

  static const _title = [0.72, 0.56, 0.80, 0.48, 0.64, 0.58];
  static const _sub = [0.86, 0.62, 0.74, 0.54, 0.80, 0.66];

  @override
  Widget build(BuildContext context) {
    final strong = AppColors.fg1.withValues(alpha: 0.07);
    final quiet = AppColors.fg1.withValues(alpha: 0.045);
    Widget bar(double f, double h, Color c) => FractionallySizedBox(
          widthFactor: f,
          alignment: Alignment.centerLeft,
          child: Container(
              height: h,
              decoration: BoxDecoration(
                  color: c, borderRadius: BorderRadius.circular(h / 2))),
        );
    Widget head(double w) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
          child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(width: w, child: bar(1, 10, strong))),
        );
    Widget row(int i) => SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 11, 20, 0),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: strong, width: 2)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(child: bar(_title[i % 6], 13, strong)),
                      const SizedBox(width: 16),
                      SizedBox(width: 24, child: bar(1, 10, quiet)),
                    ]),
                    const SizedBox(height: 10),
                    bar(_sub[i % 6], 10, quiet),
                  ],
                ),
              ),
            ]),
          ),
        );
    return Semantics(
      label: 'Loading tasks',
      container: true,
      child: ExcludeSemantics(
        child: BoneSweep(
          child: Builder(builder: (context) {
            final room = MediaQuery.sizeOf(context).height * 0.8;
            // Two groups, as the list opens: a short one, then the rest.
            final rest = ((room - 2 * 54 - 2 * 64) / 64).floor().clamp(2, 12);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                head(96),
                row(0),
                row(1),
                head(112),
                for (var i = 0; i < rest; i++) row(i + 2),
              ],
            );
          }),
        ),
      ),
    );
  }
}

/// One task row, built like a session row: the state mark leads, title
/// over owner, priority and time, the owner's character on the right.
class PhoneTaskCard extends StatelessWidget {
  const PhoneTaskCard(
      {super.key,
      required this.task,
      required this.owner,
      required this.onTap,
      this.ownerId,
      this.last = false,
      this.showPriority = true});
  final TaskItem task;
  final String? owner;
  final String? ownerId;
  final VoidCallback onTap;

  /// No hairline under the last row of a run (iPhone).
  final bool last;

  /// False where the source has no priority (a goal's task list).
  final bool showPriority;

  @override
  Widget build(BuildContext context) {
    final finished =
        task.status == TaskStatus.done || task.status == TaskStatus.cancelled;
    final word = needsYouWord(task.status);
    final time = shortAgo(task.updatedAt);
    final progress = task.checklistTotal > 0 ? '${task.checklistDone} of ${task.checklistTotal} done' : null;
    final rest = [
      if (progress != null) progress,
      if (owner != null) owner!,
      if (showPriority && !finished) priorityWord(task.priority),
      if (time.isNotEmpty) time,
    ].join(' · ');
    final big = MediaQuery.textScalerOf(context).scale(10) > 13.5;
    final sub = Text.rich(
      TextSpan(children: [
        if (word != null)
          TextSpan(
              text: rest.isEmpty ? word : '$word · ',
              style: sans(13.5, weight: W.label, color: AppColors.fg2)),
        TextSpan(text: rest),
      ]),
      maxLines: big ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: mkRowSub(),
    );
    final id = ownerId;
    final a = kAndroidLook;
    final whoSize = a ? 28.0 : 24.0;
    final Widget? who = id != null && id.isNotEmpty
        ? ExcludeSemantics(child: AgentMochi(id, size: whoSize))
        : owner != null
            ? OwnerAvatar(owner!, size: whoSize)
            : null;
    final titleText = Text(task.title,
        maxLines: big ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        style: mkRowTitle().copyWith(fontSize: a ? 15.5 : 15));
    // Android rows sit inside segmented tiles, which own the outer inset.
    final left = a ? 16.0 : MK.gutter;
    final markSlot = a ? 40.0 : 24.0;
    final gap = a ? 14.0 : 12.0;
    final Widget text;
    if (a) {
      text = Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [titleText, const SizedBox(height: 2), sub]);
    } else {
      // iPhone puts the owner's character on the title line.
      text = Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: titleText),
              if (who != null) ...[
                const SizedBox(width: 8),
                SizedBox(width: whoSize, height: whoSize, child: who),
              ],
            ]),
            const SizedBox(height: 2),
            sub,
          ]);
    }
    return Semantics(
      button: true,
      label: '${task.title}, ${word ?? task.status.label}, '
          '${progress == null ? '' : '$progress, '}'
          '${owner == null ? '' : '$owner, '}${showPriority ? '${priorityWord(task.priority)} priority' : ''}',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: left),
          child: Row(children: [
            SizedBox(
                width: markSlot, child: Center(child: TaskGlyph(task.status))),
            SizedBox(width: gap),
            Expanded(
              child: Container(
                constraints: BoxConstraints(minHeight: a ? 68 : 64),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  border: !a && !last
                      ? Border(
                          bottom: BorderSide(color: MK.hairline, width: 0.5))
                      : null,
                ),
                child: Row(children: [
                  Expanded(child: text),
                  if (a && who != null) ...[
                    const SizedBox(width: 14),
                    SizedBox(width: whoSize, height: whoSize, child: who),
                  ],
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
