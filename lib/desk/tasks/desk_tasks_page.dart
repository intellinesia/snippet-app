import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../desk_prefs.dart' show ChatMeasure;
import '../../desk_tokens.dart';
import '../../models.dart';
import '../../motion.dart' show TabEnter;
import '../../platform.dart';
import '../../screens/tasks/create_task_form.dart';
import '../../screens/tasks/task_common.dart';
import '../../screens/tasks/task_detail_screen.dart';
import '../../screens/tasks/task_phone.dart' show taskOwnerAgent;
import '../../screens/tasks/task_view.dart';
import '../../shell_panel.dart' show openSessionInTab;
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_faces.dart';
import '../desk_layout.dart' show deskNarrow;
import '../desk_list.dart';
import '../desk_list_model.dart';
import '../desk_press.dart';
import '../desk_rail.dart' show deskFocusRing;
import '../desk_rows.dart';
import '../desk_seam.dart';
import '../desk_tip.dart';
import '../reader/reader_header.dart';
import 'task_sections.dart';

/// A task another screen asked the Tasks page to show.
typedef DeskTaskRequest = ({String url, String id, bool full});

final ValueNotifier<DeskTaskRequest?> deskTaskRequest = ValueNotifier(null);

/// Shows a task on the Tasks page: in full view, or beside its list.
void showDeskTask(DaemonClient client, String id, {bool full = true}) {
  deskTaskRequest.value = (url: client.baseUrl, id: id, full: full);
  openTasksInTab?.call();
}

/// Desktop Tasks. The page itself is the reader; its list goes to the shell
/// through [DeskSeam.toolList].
///
/// Keys: J/K or arrows move, Enter opens the full view, X selects, S status,
/// A assign, C new, / search, Escape steps back.
class DeskTasksPage extends StatefulWidget {
  const DeskTasksPage({super.key, required this.client});
  final DaemonClient client;

  @override
  State<DeskTasksPage> createState() => _DeskTasksPageState();
}

class _DeskTasksPageState extends State<DeskTasksPage> {
  late final TaskFeed _feed = TaskFeed(widget.client, onChange: _sync);
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'tasks-search');
  final _readerKeys = FocusNode(debugLabel: 'tasks-reader');
  final _listKeys = FocusNode(debugLabel: 'tasks-list');
  final _scroll = ScrollController();
  final _rowKeys = <String, GlobalKey>{};
  final _filterKey = GlobalKey();
  final _barKey = GlobalKey();

  /// Rebuilds the list, which lives in the shell's column.
  final _listTick = ValueNotifier(0);
  late final _tool = (place: 'tasks', list: _buildList);

  DeskTaskFilter _tab = DeskTaskFilter.all;
  TaskFilter _filter = const TaskFilter();
  TaskSort _sort = TaskSort.updated;
  String? _selected;
  final _checked = <String>{};
  final _unfolded = <DeskTaskSection>{};
  bool _creating = false;
  bool _full = false;
  Map<String, String> _agentNames = const {};
  Map<String, SessionInfo> _sessions = const {};
  bool _loadingContext = false;
  final _askedFor = <String>{};

  @override
  void initState() {
    super.initState();
    deskTaskRequest.addListener(_takeRequest);
    _takeRequest(first: true);
    if (!_feed.loading) _settle();
    unawaited(_loadContext());
    _publish();
  }

  @override
  void didUpdateWidget(DeskTasksPage old) {
    super.didUpdateWidget(old);
    _publish();
  }

  @override
  void dispose() {
    deskTaskRequest.removeListener(_takeRequest);
    final tool = _tool;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final seam = DeskSeam.instance;
      if (seam.toolList.value != tool) return;
      seam.toolList.value = null;
      seam.fullWidth.value = null;
    });
    _feed.dispose();
    _search.dispose();
    _searchFocus.dispose();
    _readerKeys.dispose();
    _listKeys.dispose();
    _scroll.dispose();
    _listTick.dispose();
    super.dispose();
  }

  /// Another machine's Tasks tab can be mounted too; the one on show wins.
  void _publish() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tab = context.findAncestorWidgetOfExactType<TabEnter>();
      if (tab != null && !tab.active) return;
      DeskSeam.instance.toolList.value = _tool;
      DeskSeam.instance.fullWidth.value = _full ? 'tasks' : null;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _set(VoidCallback change) {
    if (!mounted) return;
    final full = _full;
    setState(change);
    _listTick.value++;
    if (full != _full) _publish();
  }

  void _sync() => _set(() {
        _settle();
        // Ask once for sessions that started since; an old one may be gone.
        final fresh = {
          for (final t in _feed.tasks)
            if (t.sessionId.isNotEmpty && !_sessions.containsKey(t.sessionId))
              t.sessionId
        }.difference(_askedFor);
        if (fresh.isEmpty) return;
        _askedFor.addAll(fresh);
        unawaited(_loadContext());
      });

  /// With nothing picked, the first row is.
  void _settle() => _selected ??= _ordered.firstOrNull?.id;

  void _takeRequest({bool first = false}) {
    final ask = deskTaskRequest.value;
    if (ask == null || ask.url != widget.client.baseUrl) return;
    deskTaskRequest.value = null;
    void take() {
      _selected = ask.id;
      _full = ask.full;
      _creating = false;
    }

    first ? take() : _set(take);
  }

  Future<void> _loadContext() async {
    if (_loadingContext) return;
    _loadingContext = true;
    try {
      final agents = await widget.client.coordinationAgents();
      _set(() => _agentNames = {
            for (final a in agents)
              if (a.displayName.trim().isNotEmpty) a.id: a.displayName.trim(),
          });
    } catch (_) {}
    try {
      final sessions = await widget.client.sessions();
      _set(() => _sessions = {for (final s in sessions) s.id: s});
    } catch (_) {}
    _loadingContext = false;
  }

  String _agent(String id) => shortAgentName(_agentNames[id] ?? id);

  String _workspace(TaskItem t) =>
      lastPathSegment(_sessions[t.sessionId]?.projectFolder ?? '');

  List<DeskTaskGroup> get _groups => deskTaskGroups([
        for (final t in _feed.tasks)
          if (_tab.matches(t.status) &&
              taskMatches(t, _search.text) &&
              _filter.matches(t, _workspace))
            t
      ], _sort);

  List<TaskItem> get _ordered => [for (final g in _groups) ...g.tasks];

  TaskItem? get _current =>
      _feed.tasks.where((t) => t.id == _selected).firstOrNull;

  GlobalKey _rowKey(String id) => _rowKeys.putIfAbsent(id, GlobalKey.new);

  // Actions --------------------------------------------------------------

  void _select(TaskItem t) {
    _set(() {
      _selected = t.id;
      _creating = false;
    });
    _readerKeys.requestFocus();
    // The Tasks tab is already open: this only closes a list over the reader.
    if (deskNarrow(MediaQuery.sizeOf(context).width)) openTasksInTab?.call();
  }

  void _toggleCheck(TaskItem t) => _set(() =>
      _checked.contains(t.id) ? _checked.remove(t.id) : _checked.add(t.id));

  void _create() => _set(() => _creating = true);

  /// Moves the open task up or down the list.
  void _step(int by) {
    final list = _ordered;
    final next = moveSelection(
        list.indexWhere((t) => t.id == _selected), by, list.length);
    if (next < 0) return;
    final to = list[next];
    _set(() {
      _selected = to.id;
      _creating = false;
      final section = DeskTaskSection.of(to.status);
      final group = _groups.firstWhere((g) => g.section == section);
      if (section.folds &&
          group.tasks.indexWhere((t) => t.id == to.id) >= deskTaskKeep) {
        _unfolded.add(section);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _rowKeys[to.id]?.currentContext;
      if (row == null || !row.mounted) return;
      if (next == 0) return _scroll.jumpTo(0);
      Scrollable.ensureVisible(row,
          alignmentPolicy: by > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  Future<void> _setStatus(Iterable<TaskItem> picked,
      {BuildContext? anchor, Offset? point}) async {
    final tasks = picked.toList();
    if (tasks.isEmpty) return;
    final to = await showAppMenu<TaskStatus>(context,
        anchor: anchor,
        point: point,
        below: true,
        minWidth: 180,
        maxWidth: 220,
        items: [
          for (final s in taskGroupOrder.take(5))
            appMenuItem<TaskStatus>(
                value: s,
                label: s.label,
                selected: tasks.length == 1 && s == tasks.single.status,
                enabled:
                    s != TaskStatus.done || !tasks.any((t) => t.hasChecklist)),
        ]);
    if (to == null || !mounted) return;
    try {
      for (final t in tasks) {
        if (t.status != to) await widget.client.setTaskStatus(t.id, to);
      }
      _set(_checked.clear);
      await _feed.refresh();
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    }
  }

  Future<void> _assign(TaskItem t,
      {BuildContext? anchor, Offset? point}) async {
    if (_agentNames.isEmpty) return;
    final picked = await showAppMenu<String>(context,
        anchor: anchor,
        point: point,
        below: true,
        minWidth: 200,
        maxWidth: 260,
        items: [
          appMenuHeading<String>('Assign to'),
          for (final id in _agentNames.keys)
            appMenuItem<String>(value: id, label: _agent(id)),
        ]);
    if (picked == null || !mounted) return;
    try {
      await widget.client.addTaskAgent(t.id, picked);
      if (mounted) toast(context, 'Assigned to ${_agent(picked)}');
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    }
  }

  void _openSession(TaskItem t) {
    final title = (_sessions[t.sessionId]?.title ?? '').trim();
    openSessionInTab?.call(
        widget.client, t.sessionId, title.isEmpty ? 'Session' : title);
  }

  Future<void> _rowMenu(TaskItem t, Offset point) async {
    final pick =
        await showAppMenu<String>(context, point: point, minWidth: 190, items: [
      appMenuItem(value: 'full', label: 'Open full view', icon: 'expand'),
      if (t.sessionId.isNotEmpty && openSessionInTab != null)
        appMenuItem(
            value: 'session', label: 'Open session', icon: 'external-link'),
      const PopupMenuDivider(),
      appMenuItem(value: 'status', label: 'Change status', icon: 'edit'),
      appMenuItem(value: 'assign', label: 'Assign to', icon: 'agent'),
      appMenuItem(value: 'select', label: 'Select', icon: 'check'),
      appMenuItem(value: 'copy', label: 'Copy ID', icon: 'copy'),
    ]);
    if (!mounted) return;
    switch (pick) {
      case 'full':
        _select(t);
        _set(() => _full = true);
      case 'session':
        _openSession(t);
      case 'status':
        await _setStatus([t], point: point);
      case 'assign':
        await _assign(t, point: point);
      case 'select':
        _toggleCheck(t);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: t.id));
        if (mounted) toast(context, 'Copied');
    }
  }

  Future<void> _filterMenu(BuildContext anchor) async {
    final agents = {for (final t in _feed.tasks) t.createdById}..remove('');
    final spaces = {for (final t in _feed.tasks) _workspace(t)}..remove('');
    final pick = await showAppMenu<Object>(context,
        anchor: anchor,
        below: true,
        alignEnd: true,
        minWidth: 220,
        maxWidth: 280,
        items: [
          if (!_filter.isEmpty)
            appMenuItem<Object>(
                value: const TaskFilter(), label: 'Clear filters'),
          appMenuHeading<Object>('Sort by'),
          for (final s in TaskSort.values)
            appMenuItem<Object>(value: s, label: s.label, selected: s == _sort),
          appMenuHeading<Object>('Status'),
          for (final s in TaskStatus.values)
            appMenuItem<Object>(
                value: _filter.copyWith(
                    statuses: _filter.statuses.contains(s)
                        ? ({..._filter.statuses}..remove(s))
                        : {..._filter.statuses, s}),
                label: s.label,
                selected: _filter.statuses.contains(s)),
          if (agents.isNotEmpty) appMenuHeading<Object>('Agent'),
          for (final a in agents)
            appMenuItem<Object>(
                value:
                    _filter.copyWith(agent: a, clearAgent: _filter.agent == a),
                label: _agent(a),
                selected: _filter.agent == a),
          if (spaces.isNotEmpty) appMenuHeading<Object>('Workspace'),
          for (final w in spaces)
            appMenuItem<Object>(
                value: _filter.copyWith(
                    workspace: w, clearWorkspace: _filter.workspace == w),
                label: w,
                selected: _filter.workspace == w),
        ]);
    if (!mounted) return;
    switch (pick) {
      case final TaskSort sort:
        _set(() => _sort = sort);
      case final TaskFilter filter:
        _set(() => _filter = filter);
    }
  }

  // Keys -----------------------------------------------------------------

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final focus = FocusManager.instance.primaryFocus;
    final typing =
        focus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (typing) {
      if (k == LogicalKeyboardKey.escape) {
        if (focus == _searchFocus) _search.clear();
        _set(() {});
        _readerKeys.requestFocus();
        return KeyEventResult.handled;
      }
      if (focus != _searchFocus) return KeyEventResult.ignored;
      if (k == LogicalKeyboardKey.arrowDown) {
        _step(1);
      } else if (k == LogicalKeyboardKey.arrowUp) {
        _step(-1);
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    final t = _current;
    final row = t == null ? null : _rowKeys[t.id]?.currentContext;
    if (k == LogicalKeyboardKey.keyJ || k == LogicalKeyboardKey.arrowDown) {
      _step(1);
    } else if (k == LogicalKeyboardKey.keyK ||
        k == LogicalKeyboardKey.arrowUp) {
      _step(-1);
    } else if (e is KeyRepeatEvent) {
      return KeyEventResult.ignored;
    } else if (k == LogicalKeyboardKey.enter && t != null && focus == node) {
      _set(() => _full = true);
    } else if (k == LogicalKeyboardKey.keyX && t != null) {
      _toggleCheck(t);
    } else if (k == LogicalKeyboardKey.keyS && _checked.isNotEmpty) {
      unawaited(_setStatus(_picked, anchor: _barKey.currentContext));
    } else if (k == LogicalKeyboardKey.keyS && t != null) {
      unawaited(_setStatus([t], anchor: row ?? context));
    } else if (k == LogicalKeyboardKey.keyA && t != null) {
      unawaited(_assign(t, anchor: row ?? context));
    } else if (k == LogicalKeyboardKey.keyC) {
      _create();
    } else if (k == LogicalKeyboardKey.slash) {
      if (_full) _set(() => _full = false);
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _searchFocus.requestFocus());
    } else if (k == LogicalKeyboardKey.escape) {
      if (_checked.isNotEmpty) {
        _set(_checked.clear);
      } else if (_creating) {
        _set(() => _creating = false);
      } else if (_full) {
        _set(() => _full = false);
      } else {
        return KeyEventResult.ignored;
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Iterable<TaskItem> get _picked =>
      _feed.tasks.where((t) => _checked.contains(t.id));

  // List -----------------------------------------------------------------

  Widget _buildList(BuildContext context) => ValueListenableBuilder(
        valueListenable: _listTick,
        builder: (context, _, __) => !mounted
            ? const SizedBox.shrink()
            : Focus(
                focusNode: _listKeys,
                skipTraversal: true,
                onKeyEvent: _onKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(height: kMacOS ? kMacTitlebar : 0),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 10, 0),
                      child: Row(children: [
                        Expanded(
                          child: _SearchField(
                              controller: _search,
                              focus: _searchFocus,
                              onChanged: () => _set(() {})),
                        ),
                        const SizedBox(width: 4),
                        DeskNew(label: 'New task', onTap: (_) => _create()),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 10, 0),
                      child: _checked.isEmpty ? _filters() : _pickBar(),
                    ),
                    Expanded(child: _rows()),
                  ],
                ),
              ),
      );

  Widget _filters() {
    final open = openTaskCount(_feed.tasks);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Wrap(spacing: 2, runSpacing: 2, children: [
          for (final f in DeskTaskFilter.values)
            DeskFilterChip(
              key: ValueKey('desk-tasks-${f.name}'),
              label: f.label,
              count: f == DeskTaskFilter.open && open > 0 ? open : null,
              selected: _tab == f,
              onTap: () => _set(() {
                _tab = f;
                if (_scroll.hasClients) _scroll.jumpTo(0);
              }),
            ),
        ]),
      ),
      DeskTip(
        title: 'Filter and sort',
        below: true,
        child: DeskPress(
          key: _filterKey,
          label: 'Filter and sort',
          selected: !_filter.isEmpty,
          onTap: () => _filterMenu(_filterKey.currentContext!),
          builder: (context, state) => AnimatedContainer(
            duration: deskFade(context),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
                color: !_filter.isEmpty
                    ? Desk.selectedFill
                    : state.hover
                        ? Desk.hoverFill
                        : Desk.hoverFill.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(9)),
            foregroundDecoration: deskFocusRing(state.focus, 9),
            child: Center(
              child: AppIcon('filter',
                  size: 16,
                  color: _filter.isEmpty ? Desk.railText : Desk.onSelected),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _pickBar() => Row(key: _barKey, children: [
        const SizedBox(width: 10),
        Expanded(
          child: Text('${_checked.length} selected',
              style: sans(13.5, weight: W.label, color: Desk.listText)),
        ),
        Builder(
          builder: (anchor) => DeskFilterChip(
              label: 'Set status',
              selected: true,
              onTap: () => _setStatus(_picked, anchor: anchor)),
        ),
        const SizedBox(width: 2),
        DeskFilterChip(
            label: 'Clear', selected: false, onTap: () => _set(_checked.clear)),
      ]);

  Widget _rows() {
    if (_feed.error != null) {
      return _note("Couldn't load tasks", 'Check the connection and try again.',
          action: DeskRetry(onTap: _feed.refresh));
    }
    if (_feed.loading) {
      return const Align(
          alignment: Alignment.topCenter, child: ListSkeleton(rows: 8));
    }
    final groups = _groups;
    if (groups.isEmpty) {
      return _feed.tasks.isEmpty
          ? _note(
              'No tasks yet', 'File a task and Lead routes it to a session.')
          : _note('No tasks match', 'Try another search or filter.');
    }
    final children = <Widget>[];
    for (final (:section, :tasks) in groups) {
      final folded = section.folds &&
          !_unfolded.contains(section) &&
          tasks.length > deskTaskKeep;
      children.add(DeskSectionLabel(section.label));
      final shown = folded ? tasks.take(deskTaskKeep).toList() : tasks;
      for (final (i, t) in shown.indexed) {
        children.add(Padding(
          key: _rowKey(t.id),
          padding: EdgeInsets.only(bottom: i == shown.length - 1 ? 0 : 1),
          child: _row(t),
        ));
      }
      if (folded) {
        children.add(_MoreRow('Show ${tasks.length - deskTaskKeep} more',
            onTap: () => _set(() => _unfolded.add(section))));
      } else if (section.statuses.any(_feed.hasMore)) {
        children.add(_MoreRow('Load older',
            onTap: () => unawaited(Future.wait([
                  for (final s in section.statuses)
                    if (_feed.hasMore(s)) _feed.loadMore(s),
                ]))));
      }
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
      itemCount: children.length,
      itemBuilder: (_, i) => children[i],
    );
  }

  Widget _row(TaskItem t) {
    final owner = taskOwnerAgent(t, _sessions, _agentNames);
    final section = DeskTaskSection.of(t.status);
    final needs = section == DeskTaskSection.needsYou;
    final working = section == DeskTaskSection.working;
    final state = needs
        ? 'Ready for your review'
        : working
            ? 'Working'
            : t.status.label;
    final repo = _workspace(t);
    final age = taskAge(t);
    final selected = t.id == _selected && !_creating;
    return DeskListRow(
      item: DeskItem(key: 'task:${t.id}', title: t.title),
      selected: selected,
      strong: needs || working,
      checked: _checked.isEmpty ? null : _checked.contains(t.id),
      spoken: [t.title, state, if (working) repo, owner?.name ?? '', age]
          .where((s) => s.isNotEmpty)
          .join(', '),
      buttons: const [],
      onOpen: () => _checked.isEmpty ? _select(t) : _toggleCheck(t),
      onMenu: (point) => unawaited(_rowMenu(t, point)),
      face: SizedBox(
        width: 24,
        child: Center(
          child: owner?.id == null
              ? AppIcon('task', size: 18, color: Desk.secondText)
              : DeskFaces(
                  ids: [owner!.id!],
                  size: 24,
                  groupFace: 0,
                  groupSize: Size.zero),
        ),
      ),
      second: (context, color, _) {
        final live = selected ? Desk.onSelected : Desk.working;
        Widget line(String text, Color ink) => Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: deskRowSecond(ink));
        return Row(children: [
          if (needs) ...[
            AppIcon('hand', size: 13, color: Desk.needsLabel),
            const SizedBox(width: 5),
          ],
          if (working) ...[
            DeskArc(size: 12, color: live),
            const SizedBox(width: 5),
            Text(state, style: deskRowSecond(live)),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: working
                ? line(repo, color)
                : line(state, needs ? Desk.needsLabel : color),
          ),
          if (age.isNotEmpty) ...[
            const SizedBox(width: 16),
            Text(age, style: deskRowSecond(color)),
          ],
        ]);
      },
    );
  }

  Widget _note(String title, String body, {Widget? action}) =>
      SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(26, 212, 20, 24),
          child: Semantics(
            liveRegion: true,
            child: Column(children: [
              Text(title,
                  textAlign: TextAlign.center,
                  style: sans(15.5, height: 22 / 15.5, color: Desk.listText)
                      .copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(body,
                  textAlign: TextAlign.center,
                  style: sans(13.5, height: 20 / 13.5, color: Desk.secondText)),
              if (action != null) ...[const SizedBox(height: 12), action],
            ]),
          ),
        ),
      );

  // Reader ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _readerKeys,
        autofocus: true,
        onKeyEvent: _onKey,
        child: _reader(),
      );

  Widget _reader() {
    if (_creating) return _newTask();
    final id = _selected;
    if (id == null)
      return const Column(children: [ReaderHeader(title: 'Tasks')]);
    final list = _ordered;
    final at = list.indexWhere((t) => t.id == id);
    return TaskDetailScreen(
      key: ValueKey('pane-task-$id'),
      client: widget.client,
      taskId: id,
      seed: _current,
      sessions: _sessions,
      agentNames: _agentNames,
      pane: true,
      full: _full,
      onFull: () => _set(() => _full = !_full),
      position: at < 0 ? null : (at + 1, list.length),
      onStep: _step,
    );
  }

  Widget _newTask() => Column(children: [
        ReaderHeader(title: 'New task', actions: [
          ReaderIconButton('x',
              tooltip: 'Close', onTap: () => _set(() => _creating = false)),
        ]),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: ChatMeasure(
              child: CreateTaskForm(
                client: widget.client,
                onCreated: () {
                  _set(() => _creating = false);
                  _feed.refresh();
                },
              ),
            ),
          ),
        ),
      ]);
}

/// The list's search, typed into in place.
class _SearchField extends StatelessWidget {
  const _SearchField(
      {required this.controller, required this.focus, required this.onChanged});
  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: focus,
        builder: (context, _) => Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.only(left: 11, right: 4),
          decoration: BoxDecoration(
              color: Desk.searchFill, borderRadius: BorderRadius.circular(10)),
          foregroundDecoration: deskFocusRing(focus.hasFocus, 10),
          child: Row(children: [
            AppIcon('search', size: 16, color: Desk.railText),
            const SizedBox(width: 9),
            Expanded(
              child: TextField(
                key: const ValueKey('desk-tasks-search'),
                controller: controller,
                focusNode: focus,
                onChanged: (_) => onChanged(),
                cursorColor: AppColors.fg1,
                cursorWidth: 1.5,
                style: sans(14, color: Desk.listText),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: 'Search tasks',
                  hintStyle: sans(14, color: Desk.railText),
                ),
              ),
            ),
            if (controller.text.isNotEmpty)
              ReaderIconButton('x', size: 28, iconSize: 14, tooltip: 'Clear',
                  onTap: () {
                controller.clear();
                onChanged();
              }),
          ]),
        ),
      );
}

/// "Show 97 more", in line with the titles above it.
class _MoreRow extends StatelessWidget {
  const _MoreRow(this.label, {required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DeskPress(
        label: label,
        onTap: onTap,
        builder: (context, state) => AnimatedContainer(
          duration: deskFade(context),
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.fromLTRB(45, 6, 10, 6),
          decoration: BoxDecoration(
              color: state.hover
                  ? Desk.hoverFill
                  : Desk.hoverFill.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(9)),
          foregroundDecoration: deskFocusRing(state.focus, 9),
          child: Text(label,
              style: sans(13.5,
                  height: 20 / 13.5, weight: W.label, color: Desk.railText)),
        ),
      );
}
