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
  final bool Function(TaskStatus)? hasMore;
  final Future<void> Function(TaskStatus)? onLoadMore;

  @override
  State<PhoneTasksRoot> createState() => _PhoneTasksRootState();
}

class _PhoneTasksRootState extends State<PhoneTasksRoot> {
  TaskScope _scope = TaskScope.all;
  bool _loadingAll = false;
  bool _searching = false;
  final _q = TextEditingController();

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
    final done = of({TaskStatus.done, TaskStatus.cancelled})
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final groups = <(String, List<TaskItem>)>[
      ('Needs you', [for (final t in shown) if (taskWaitsOnUser(t.status)) t]),
      (
        'In progress',
        [
          ...of({TaskStatus.inProgress}),
          ...of({TaskStatus.todo})
        ]
      ),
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
      for (final (label, items) in groups) {
        if (items.isEmpty) continue;
        children.add(_label(label, items.length));
        children.addAll(_rows(items));
      }
      if (done.isNotEmpty) {
        children.add(_label('Completed', done.length));
        children.addAll(_rows(done));
      }
      final more = [
        for (final s in TaskStatus.values)
          if (widget.hasMore?.call(s) ?? false) s
      ];
      if (more.isNotEmpty) {
        children.add(_FoldRow(
            key: const ValueKey('load-more'),
            label: _loadingAll ? 'Loading\u2026' : 'Load all',
            open: false,
            onTap: _loadingAll ? () {} : () => _loadAll(more)));
      }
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
            child: MkScrollList(
                empty: empty,
                bottom: MkIndexComposer.clearance(context),
                children: children),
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

  // Pages until the feed runs out; the cap guards a feed that never says done.
  Future<void> _loadAll(List<TaskStatus> statuses) async {
    final load = widget.onLoadMore;
    if (load == null) return;
    setState(() => _loadingAll = true);
    try {
      for (final s in statuses) {
        for (var i = 0; i < 50 && (widget.hasMore?.call(s) ?? false); i++) {
          await load(s);
          if (!mounted) return;
        }
      }
    } catch (_) {
      // A failed page ends the sweep; rows already loaded stay on screen.
      if (mounted) toast(context, 'Could not load more tasks', danger: true);
    } finally {
      if (mounted) setState(() => _loadingAll = false);
    }
  }

  Widget _label(String t, int n) => KeyedSubtree(
        key: ValueKey('group-$t'),
        child: MkIndexLabel(t,
            count: n, dot: t == 'Needs you' ? MK.amber : null),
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
    return TaskIndexRow(
      key: ValueKey('t-${t.id}'),
      task: t,
      owner: o?.name,
      ownerId: o?.id,
      onTap: () => widget.onOpen(t),
    );
  }
}

/// A 48 high fold row: label 14/500 fg2 and a chevron 16.
class _FoldRow extends StatelessWidget {
  const _FoldRow(
      {super.key,
      required this.label,
      required this.open,
      required this.onTap});
  final String label;
  final bool open;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: kAndroidLook ? 28 : MK.gutter),
              child: Row(children: [
                Flexible(
                  child: Text(label,
                      style: sans(14, weight: W.label, color: AppColors.fg3)),
                ),
                const SizedBox(width: 6),
                AppIcon(open ? 'chevron-up' : 'chevron-down',
                    size: 16, color: AppColors.fg3),
              ]),
            ),
          ),
        ),
      );
}

/// Index-family task row (spec section 3): title, then the owner's face,
/// owner, the reason it sits where it does and its age. One right-edge
/// glyph: the amber hand only where the user must act. Priority shows only
/// when it is High, so the constant Low is gone.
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

  static String reason(TaskStatus s, {required bool owned}) => switch (s) {
        TaskStatus.inReview => 'waiting on your approval',
        TaskStatus.blocked => 'blocked on you',
        TaskStatus.failed => 'failed, needs your call',
        TaskStatus.inProgress => 'working',
        TaskStatus.todo => owned ? 'up next' : 'unassigned',
        TaskStatus.done => 'done',
        TaskStatus.cancelled => 'cancelled',
      };

  @override
  Widget build(BuildContext context) {
    final t = task;
    final needs = taskWaitsOnUser(t.status);
    final time = shortAgo(t.updatedAt);
    final finished =
        t.status == TaskStatus.done || t.status == TaskStatus.cancelled;
    final why = reason(t.status, owned: owner != null);
    final id = ownerId;
    final dot = TextSpan(
        text: ' \u00b7 ', style: TextStyle(color: AppColors.fg3));
    final parts = <InlineSpan>[];
    void add(InlineSpan sp) {
      if (parts.isNotEmpty) parts.add(dot);
      parts.add(sp);
    }

    if (t.status == TaskStatus.todo && owner == null) {
      add(const TextSpan(text: 'Up next'));
    }
    if (owner != null) add(TextSpan(text: owner));
    add(TextSpan(text: why));
    if (!finished && t.priority >= 2) {
      add(TextSpan(text: 'High', style: TextStyle(color: AppColors.fg2)));
    }
    if (time.isNotEmpty) add(TextSpan(text: time));
    final meta = TextSpan(children: [
      if (id != null && id.isNotEmpty) ...[
        WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: ExcludeSemantics(child: AgentMochi(id, size: 16))),
        dot,
      ],
      ...parts,
    ]);
    final glyph = needs
        ? AppIcon('hand', size: 22, color: MK.amber)
        : TaskGlyph(t.status, size: 20);
    return MkIndexRow(
      title: t.title,
      metaWidget: meta,
      trailing: glyph,
      onTap: onTap,
      semanticLabel: '${t.title}, '
          '${needs ? 'needs you, ' : ''}${owner == null ? '' : '$owner, '}$why',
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
