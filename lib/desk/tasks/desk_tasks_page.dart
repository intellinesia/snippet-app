import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../desk_prefs.dart' show ChatMeasure;
import '../../desk_tokens.dart';
import '../../mochi.dart' show AgentMochi;
import '../../models.dart';
import '../../motion.dart' show TabEnter;
import '../../plain_error.dart';
import '../../screens/tasks/create_task_form.dart';
import '../../screens/tasks/task_common.dart';
import '../../screens/tasks/task_detail_screen.dart';
import '../../screens/tasks/task_view.dart';
import '../../shell_panel.dart' show openSessionInTab;
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_layout.dart' show kDeskTopInset;
import '../desk_lights.dart' show deskTopClear;
import '../desk_list.dart';
import '../desk_list_model.dart';
import '../desk_note.dart';
import '../desk_press.dart';
import '../desk_rail.dart' show deskFocusRing;
import '../desk_rows.dart';
import '../desk_search_field.dart';
import '../desk_seam.dart';
import '../desk_status_row.dart';
import '../desk_tip.dart';
import '../reader/reader_header.dart';
import '../../keyboard_moves.dart' show movingByKeyboard;
import 'task_peek.dart';
import 'task_sections.dart';
import '../../fill_decoration.dart';

/// A task another screen asked the Tasks page to show.
typedef DeskTaskRequest = ({String url, String id, bool full});

/// The agents whose tasks another screen asked the Tasks page to list; none
/// lists them all.
final ValueNotifier<({String url, Set<String> agentIds})?> deskTaskAgents =
    ValueNotifier(null);

final ValueNotifier<DeskTaskRequest?> deskTaskRequest = ValueNotifier(null);

/// Shows a task on the Tasks page: in full view, or beside its list.
void showDeskTask(DaemonClient client, String id, {bool full = true}) {
  deskTaskRequest.value = (url: client.baseUrl, id: id, full: full);
  openTasksInTab?.call();
}

/// Lists the tasks [agentIds] are on.
void showDeskTasksOf(DaemonClient client, Set<String> agentIds) {
  deskTaskAgents.value = (url: client.baseUrl, agentIds: agentIds);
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
  String _query = '';
  final _searchFocus = FocusNode(debugLabel: 'tasks-search');
  final _readerKeys = FocusNode(debugLabel: 'tasks-reader');
  final _listKeys = FocusNode(debugLabel: 'tasks-list');
  final _scroll = ScrollController();
  final _rowKeys = <String, GlobalKey>{};
  final _filterKey = GlobalKey();
  final _barKey = GlobalKey();
  final _listBox = GlobalKey();

  /// The search field is open: from its icon, `/`, or a query typed.
  bool _searchOpen = false;

  /// The row under the pointer, which shows its menu in place of its time.
  final _hovered = ValueNotifier<String?>(null);

  /// The card beside the list for the row pointed at.
  final _peek = TaskPeek();
  final _peekPortal = OverlayPortalController();

  /// Tasks in full, with their steps, for the card; the list has summaries.
  final _fullTasks = <String, TaskItem>{};
  final _fetching = <String>{};

  /// Rebuilds the list, which lives in the shell's column.
  final _listTick = ValueNotifier(0);
  late final _tool = (place: 'tasks', list: _buildList);

  DeskTaskFilter _tab = DeskTaskFilter.all;
  TaskFilter _filter = const TaskFilter();
  TaskSort _sort = TaskSort.updated;

  /// Only tasks these agents are on; empty lists every task.
  Set<String> _people = const {};
  Set<String> _peopleTasks = const {};
  String? _selected;
  final _checked = <String>{};
  final _folds = DeskTaskFolds.instance;

  /// Sections whose older rows are on their way.
  final _loadingOlder = <DeskTaskSection>{};
  bool _creating = false;
  bool _full = false;
  Map<String, String> _agentNames = const {};
  Map<String, SessionInfo> _sessions = const {};
  bool _loadingContext = false;
  Future<bool>? _agentsRequest;
  final _askedFor = <String>{};

  @override
  void initState() {
    super.initState();
    deskTaskRequest.addListener(_takeRequest);
    _takeRequest(first: true);
    deskTaskAgents.addListener(_takeAgents);
    _takeAgents();
    if (!_feed.loading) _settle();
    unawaited(_loadContext());
    unawaited(_folds.load().then((_) => _set(() {})));
    _peek.shown.addListener(_onPeek);
    _publish();
  }

  void _onPeek() {
    if (_peek.shown.value != null) {
      _peekPortal.show();
    } else {
      _peekPortal.hide();
    }
  }

  /// Loads [t] in full for its card, once.
  void _fetchFull(TaskItem t) {
    final have = _fullTasks[t.id];
    if (have != null && have.updatedAt == t.updatedAt) return;
    if (!_fetching.add(t.id)) return;
    unawaited(widget.client
        .getTask(t.id)
        .then((full) {
          _fullTasks[t.id] = full;
          if (mounted && _peek.shown.value == t.id) setState(() {});
        })
        .catchError((_) {})
        .whenComplete(() => _fetching.remove(t.id)));
  }

  void _pointAt(TaskItem t) {
    _hovered.value = t.id;
    _fetchFull(t);
    _peek.enter(t.id);
  }

  void _pointOff(TaskItem t) {
    if (_hovered.value == t.id) _hovered.value = null;
    _peek.leave(t.id);
  }

  void _openSearch() {
    _peek.close();
    _set(() => _searchOpen = true);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _searchFocus.requestFocus());
  }

  /// Closes the field and the search with it.
  void _closeSearch() {
    _set(() {
      _searchOpen = false;
      _query = '';
    });
    _readerKeys.requestFocus();
  }

  bool get _searching => _searchOpen || _query.isNotEmpty;

  @override
  void didUpdateWidget(DeskTasksPage old) {
    super.didUpdateWidget(old);
    _publish();
  }

  @override
  void dispose() {
    deskTaskRequest.removeListener(_takeRequest);
    deskTaskAgents.removeListener(_takeAgents);
    final tool = _tool;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final seam = DeskSeam.instance;
      if (seam.toolList.value != tool) return;
      seam.toolList.value = null;
      seam.fullWidth.value = null;
    });
    _feed.dispose();
    _peek.dispose();
    _hovered.dispose();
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

  void _takeAgents() {
    final ask = deskTaskAgents.value;
    if (ask == null || ask.url != widget.client.baseUrl) return;
    deskTaskAgents.value = null;
    unawaited(_limitTo(ask.agentIds));
  }

  Future<void> _limitTo(Set<String> agentIds) async {
    try {
      final lists = await Future.wait([
        for (final a in agentIds) widget.client.tasks(agentId: a, limit: 500),
      ]);
      _set(() {
        _people = agentIds;
        _peopleTasks = {
          for (final l in lists)
            for (final t in l) t.id
        };
        _tab = DeskTaskFilter.all;
        _filter = const TaskFilter();
        _query = '';
        _creating = _full = false;
        _selected = null;
        _settle();
      });
    } catch (_) {
      if (mounted) {
        toast(context, "Couldn't load the group's tasks. Try again.",
            danger: true);
      }
    }
  }

  Future<void> _loadContext() async {
    if (_loadingContext) return;
    _loadingContext = true;
    await _loadAgents();
    try {
      final sessions = await widget.client.sessions();
      _set(() => _sessions = {for (final s in sessions) s.id: s});
    } catch (_) {}
    _loadingContext = false;
  }

  /// Whether the list arrived. Callers share a request already on its way.
  Future<bool> _loadAgents() => _agentsRequest ??= () async {
        try {
          final agents = await widget.client.coordinationAgents();
          _set(() => _agentNames = {
                for (final a in agents)
                  if (a.displayName.trim().isNotEmpty)
                    a.id: a.displayName.trim(),
              });
          return true;
        } catch (_) {
          return false;
        } finally {
          _agentsRequest = null;
        }
      }();

  String _agent(String id) => shortAgentName(_agentNames[id] ?? id);

  String _owner(TaskItem t) => deskTaskOwner(t, _sessions, _agentNames);

  String _workspace(TaskItem t) =>
      lastPathSegment(_sessions[t.sessionId]?.projectFolder ?? '');

  List<DeskTaskGroup> get _groups => deskTaskGroups([
        for (final t in _feed.tasks)
          if (_tab.matches(t.status) &&
              taskMatches(t, _query) &&
              _filter.matches(t, _owner, _workspace) &&
              (_people.isEmpty || _peopleTasks.contains(t.id)))
            t
      ], _sort);

  /// Whether a section shows its rows. A search opens them all, and a tab
  /// that leaves one section shows it.
  bool _isOpen(DeskTaskSection s, int sections) =>
      sections == 1 || _query.trim().isNotEmpty || _folds.isOpen(s);

  /// The rows on show, in order: what J and K move through.
  List<TaskItem> get _ordered {
    final groups = _groups;
    return [
      for (final g in groups)
        if (_isOpen(g.section, groups.length)) ...g.tasks
    ];
  }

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
    DeskSeam.instance.closeListOver?.call();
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
    if (tasks.length > 1) return _moveMany(tasks, to);
    try {
      if (tasks.single.status != to) {
        await widget.client.setTaskStatus(tasks.single.id, to);
      }
      _set(_checked.clear);
      await _feed.refresh();
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  Future<void> _moveMany(List<TaskItem> picked, TaskStatus to) async {
    final tasks = [
      for (final t in picked)
        if (t.status != to) t
    ];
    final failed = await _move([for (final t in tasks) (t.id, to)]);
    if (!mounted) return;
    _set(() => _checked
      ..clear()
      ..addAll(failed));
    unawaited(_feed.refresh());
    final moved = [
      for (final t in tasks)
        if (!failed.contains(t.id)) (t.id, t.status)
    ];
    if (tasks.isEmpty) return;
    toast(
        context,
        failed.isEmpty
            ? '${_count(moved.length)} moved to ${to.label}'
            : moved.isEmpty
                ? "Couldn't move ${_count(failed.length)}. Try again."
                : '${moved.length} of ${tasks.length} moved. '
                    "${failed.length} couldn't be changed.",
        danger: failed.isNotEmpty,
        actionLabel: moved.isEmpty ? null : 'Undo',
        onAction: moved.isEmpty ? null : () => _undoMove(moved, to));
  }

  Future<void> _undoMove(
      List<(String, TaskStatus)> moved, TaskStatus to) async {
    if (!mounted) return;
    await _feed.refresh();
    // Someone may have moved a task again since; theirs stands.
    final still = {
      for (final t in _feed.tasks)
        if (t.status == to) t.id
    };
    final failed = await _move([
      for (final m in moved)
        if (still.contains(m.$1)) m
    ]);
    if (!mounted) return;
    unawaited(_feed.refresh());
    if (failed.isNotEmpty) {
      toast(context, "Couldn't move ${_count(failed.length)} back. Try again.",
          danger: true);
    }
  }

  /// Sets each status and returns the ids that could not be changed.
  Future<Set<String>> _move(List<(String, TaskStatus)> moves) async {
    final failed = <String>{};
    for (final (id, status) in moves) {
      try {
        await widget.client.setTaskStatus(id, status);
      } catch (_) {
        failed.add(id);
      }
    }
    return failed;
  }

  static String _count(int n) => n == 1 ? '1 task' : '$n tasks';

  Future<void> _assign(TaskItem t,
      {BuildContext? anchor, Offset? point}) async {
    if (_agentNames.isEmpty) {
      final loaded = await _loadAgents();
      if (!mounted) return;
      if (!loaded) {
        toast(context, "Couldn't load agents",
            danger: true, actionLabel: 'Try again', onAction: () {
          if (mounted) unawaited(_assign(t, anchor: anchor, point: point));
        });
        return;
      }
      if (_agentNames.isEmpty) {
        toast(context, 'No agents to assign');
        return;
      }
      // The row can go while the list loads.
      if (anchor == null || !anchor.mounted) {
        return _assignMenu(t, context, point);
      }
    }
    return _assignMenu(t, anchor ?? context, point);
  }

  Future<void> _assignMenu(
      TaskItem t, BuildContext anchor, Offset? point) async {
    final picked = await showAppMenu<String>(context,
        anchor: anchor,
        point: point,
        below: true,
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
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  void _openSession(TaskItem t) {
    final title = (_sessions[t.sessionId]?.title ?? '').trim();
    openSessionInTab?.call(
        widget.client, t.sessionId, title.isEmpty ? 'Session' : title);
  }

  Future<void> _rowMenu(TaskItem t, Offset point) async {
    final pick = await showAppMenu<String>(context, point: point, items: [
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
    final agents = {for (final t in _feed.tasks) _owner(t)}..remove('');
    final spaces = {for (final t in _feed.tasks) _workspace(t)}..remove('');
    final people = _people;
    // Every row stays put, so a second choice never lands on a moved one.
    List<PopupMenuEntry<Object>> items() => [
          appMenuItem<Object>(
              value: 'clear', label: 'Clear filters', enabled: _filtered),
          if (people.isNotEmpty)
            appMenuItem<Object>(
                value: _people.isEmpty ? people : const <String>{},
                label: people.map(_agent).join(', '),
                selected: _people.isNotEmpty),
          appMenuHeading<Object>('Sort by'),
          for (final s in TaskSort.values)
            appMenuItem<Object>(value: s, label: s.label, selected: s == _sort),
          appMenuHeading<Object>('Filter by status'),
          // The tabs cover the rest; these are the ones that are stuck.
          for (final s in const [TaskStatus.blocked, TaskStatus.failed])
            appMenuItem<Object>(
                value: _filter.copyWith(
                    statuses: _filter.statuses.contains(s)
                        ? ({..._filter.statuses}..remove(s))
                        : {..._filter.statuses, s}),
                label: s.label,
                selected: _filter.statuses.contains(s)),
          if (agents.isNotEmpty) appMenuHeading<Object>('Filter by agent'),
          for (final a in agents)
            appMenuItem<Object>(
                value:
                    _filter.copyWith(agent: a, clearAgent: _filter.agent == a),
                label: _agent(a),
                selected: _filter.agent == a),
          if (spaces.isNotEmpty) appMenuHeading<Object>('Filter by repo'),
          for (final w in spaces)
            appMenuItem<Object>(
                value: _filter.copyWith(
                    workspace: w, clearWorkspace: _filter.workspace == w),
                label: w,
                selected: _filter.workspace == w),
        ];
    await showAppMenu<Object>(context,
        anchor: anchor,
        below: true,
        alignEnd: true,
        items: items(), onStay: (pick) {
      _applyFilter(pick);
      return items();
    });
  }

  void _applyFilter(Object pick) => _set(() {
        switch (pick) {
          case final TaskSort sort:
            _sort = sort;
          case final TaskFilter filter:
            _filter = filter;
          case final Set<String> people:
            _people = people;
          case 'clear':
            _filter = const TaskFilter();
            _people = const {};
        }
      });

  bool get _filtered => !_filter.isEmpty || _people.isNotEmpty;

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
        if (focus == _searchFocus) {
          _closeSearch();
        } else {
          _readerKeys.requestFocus();
        }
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
      _openSearch();
    } else if (k == LogicalKeyboardKey.escape) {
      if (_peek.shown.value != null) {
        _peek.close();
      } else if (_checked.isNotEmpty) {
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
                child: OverlayPortal(
                  controller: _peekPortal,
                  overlayChildBuilder: _peekCard,
                  child: Column(
                    key: _listBox,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The page's name where Agents and Sessions have theirs.
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                            16 + deskTopClear(context), kDeskTopInset, 10, 0),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                              minHeight: kDeskHeaderHeight),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Semantics(
                                header: true,
                                child: Text('Tasks',
                                    key: const ValueKey('desk-tasks-title'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: sans(15,
                                            weight: W.label,
                                            color: Desk.listTitleStrong)
                                        .copyWith(fontWeight: FontWeight.w500)),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 10, 0),
                        child: _checked.isNotEmpty
                            ? _pickBar()
                            : _searching
                                ? _searchRow()
                                : _filters(),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 10, 2),
                        child: _addRow(),
                      ),
                      Expanded(
                        child: Listener(
                          // A press or a scroll puts the card away.
                          onPointerDown: (_) => _peek.close(),
                          onPointerSignal: (_) => _peek.close(),
                          child: _rows(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      );

  Widget _searchRow() => SizedBox(
        height: 30,
        child: DeskSearchField(
            fieldKey: const ValueKey('desk-tasks-search'),
            hint: 'Search tasks',
            text: _query,
            focusNode: _searchFocus,
            onClose: _closeSearch,
            onChanged: (q) => _set(() => _query = q)),
      );

  /// In place of a plus in the header: a small button that starts a new
  /// task. Its words say what it does, so it has no tip; its light is a snug
  /// pill round the icon and words, not the whole row.
  Widget _addRow() => Align(
        alignment: Alignment.centerLeft,
        child: DeskPress(
          key: const ValueKey('desk-tasks-add'),
          label: 'Add a task',
          onTap: _create,
          builder: (context, state) => AnimatedContainer(
            duration: deskFade(context),
            height: 30,
            padding: const EdgeInsets.only(left: 10, right: 12),
            decoration: FillDecoration(
                color: state.hover ? Desk.hoverFill : Desk.hoverFill.fade(0),
                borderRadius: BorderRadius.circular(8)),
            foregroundDecoration: deskFocusRing(state.focus, 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 14,
                child: AppIcon('plus', size: 14, color: Desk.secondText),
              ),
              const SizedBox(width: 10),
              Text('Add a task',
                  maxLines: 1,
                  style: sans(13.5,
                      color: state.hover ? Desk.listText : Desk.secondText)),
            ]),
          ),
        ),
      );

  /// The pointed-at row's card, to the right of the list.
  Widget _peekCard(BuildContext overlay) {
    final id = _peek.shown.value;
    final t =
        id == null ? null : _feed.tasks.where((t) => t.id == id).firstOrNull;
    final over = Overlay.of(overlay).context.findRenderObject() as RenderBox?;
    Rect? box(GlobalKey k) {
      final b = k.currentContext?.findRenderObject() as RenderBox?;
      if (b == null || !b.hasSize || over == null) return null;
      return b.localToGlobal(Offset.zero, ancestor: over) & b.size;
    }

    final list = box(_listBox);
    final row = id == null ? null : _rowKeys[id];
    final at = row == null ? null : box(row);
    if (t == null || list == null || at == null) return const SizedBox.shrink();
    return Positioned.fill(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: CustomSingleChildLayout(
            delegate: TaskPeekPlace(list: list, row: at),
            child: TaskPeekCard(task: t, full: _fullTasks[t.id]),
          ),
        ),
      ),
    );
  }

  /// The search and filter buttons at the end of the pills' row.
  Widget _roundIcon(String icon,
          {required String label,
          Key? key,
          bool on = false,
          String? shortcut,
          required VoidCallback onTap}) =>
      DeskTip(
        title: label,
        state: shortcut,
        below: true,
        child: DeskPress(
          key: key,
          label: label,
          selected: on,
          onTap: onTap,
          builder: (context, state) => AnimatedContainer(
            duration: deskFade(context),
            width: 30,
            height: 30,
            decoration: FillDecoration(
                color: on
                    ? Desk.selectedFill
                    : state.hover
                        ? Desk.hoverFill
                        : Desk.hoverFill.fade(0),
                borderRadius: BorderRadius.circular(Desk.pillRadius(30))),
            foregroundDecoration:
                deskFocusRing(state.focus, Desk.pillRadius(30)),
            child: Center(
              child: AppIcon(icon,
                  size: 16, color: on ? Desk.onSelected : Desk.railText),
            ),
          ),
        ),
      );

  Widget _filters() {
    final open = openTaskCount(_feed.tasks);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // One row whatever the width: in a narrow list the pills slide under
      // a soft edge before the two buttons.
      Expanded(
        child: _PillsRow(children: [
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
      const SizedBox(width: 2),
      _roundIcon('filter',
          key: _filterKey,
          label: 'Filter and sort',
          on: _filtered,
          onTap: () => _filterMenu(_filterKey.currentContext!)),
      _roundIcon('search',
          key: const ValueKey('desk-tasks-search-open'),
          label: 'Search tasks',
          shortcut: '/',
          onTap: _openSearch),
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

  Widget _none() => _feed.tasks.isEmpty
      ? DeskNote.list(
          'No tasks yet', 'File a task and Lead routes it to a session.',
          icon: 'task',
          action: Btn('New task', icon: 'plus', small: true, onTap: _create))
      : const DeskNote.list('No tasks match', 'Try another search or filter.',
          icon: 'search');

  Widget _rows() {
    if (_feed.error != null) {
      return DeskNote.list(
          "Couldn't load tasks", 'Check the connection and try again.',
          action: DeskRetry(onTap: _feed.refresh));
    }
    if (_feed.loading) {
      return const Align(
          alignment: Alignment.topCenter, child: ListSkeleton(rows: 8));
    }
    final groups = _groups;
    if (groups.isEmpty) return _none();
    final all = _feed.tasks;
    final children = <Widget>[];
    for (final (:section, :tasks) in groups) {
      final open = _isOpen(section, groups.length);
      final more = section.statuses.any(_feed.hasMore);
      children.add(DeskFoldHeading(
        key: ValueKey('desk-tasks-head-${section.name}'),
        label: section.label,
        count: deskCount(tasks.length, more: more),
        open: open,
        onTap: () => _set(() => _folds.toggle(section)),
      ));
      if (!open) continue;
      for (final (i, t) in tasks.indexed) {
        final last = i == tasks.length - 1;
        children.add(_Built(
          key: _rowKey(t.id),
          // Near the end of a section with older rows, load them.
          onBuilt: last && more ? () => _loadOlder(section) : null,
          child: Padding(
            padding: EdgeInsets.only(bottom: last ? 0 : 1),
            child: _row(t, all),
          ),
        ));
      }
      if (more && _loadingOlder.contains(section)) {
        children.add(const DeskLoadingRow());
      }
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
      itemCount: children.length,
      itemBuilder: (_, i) => children[i],
    );
  }

  /// Loads a section's older rows once its last row is in reach.
  void _loadOlder(DeskTaskSection section) {
    if (_loadingOlder.contains(section)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _loadingOlder.contains(section)) return;
      _set(() => _loadingOlder.add(section));
      unawaited(Future.wait([
        for (final s in section.statuses)
          if (_feed.hasMore(s)) _feed.loadMore(s),
      ])
          .catchError((_) => const <void>[])
          .whenComplete(() => _set(() => _loadingOlder.remove(section))));
    });
  }

  Widget _row(TaskItem t, List<TaskItem> all) {
    final owner = _owner(t);
    final section = DeskTaskSection.of(t.status);
    final stalled = t.statusReason == 'stalled';
    final (glyph, state) = switch (section) {
      DeskTaskSection.needsYou => (DeskGlyph.needs, 'Needs your review'),
      DeskTaskSection.blocked => (DeskGlyph.blocked, 'Blocked'),
      DeskTaskSection.working => (
          DeskGlyph.working,
          stalled ? 'Stalled' : 'Working'
        ),
      DeskTaskSection.todo => (DeskGlyph.todo, 'To do'),
      DeskTaskSection.done => (DeskGlyph.done, 'Done'),
      DeskTaskSection.cancelled => t.status == TaskStatus.failed
          ? (DeskGlyph.failed, 'Failed')
          : (DeskGlyph.cancelled, 'Cancelled'),
    };
    final ink = stalled ? DeskStatusInk.needs : DeskStatusInk.of(glyph);
    final detail = _detail(t, all);
    final age = taskAge(t);
    final selected = t.id == _selected && !_creating;
    final needs = section == DeskTaskSection.needsYou ||
        section == DeskTaskSection.blocked;
    final working = section == DeskTaskSection.working;
    Widget row(bool pointed) => DeskListRow(
          item: DeskItem(key: 'task:${t.id}', title: t.title),
          selected: selected,
          strong: needs || working,
          checked: _checked.isEmpty ? null : _checked.contains(t.id),
          spoken: [
            t.title,
            state,
            detail,
            owner.isEmpty ? '' : _agent(owner),
            age
          ].where((s) => s.isNotEmpty).join(', '),
          buttons: const [],
          onOpen: () => _checked.isEmpty ? _select(t) : _toggleCheck(t),
          onMenu: (point) => unawaited(_rowMenu(t, point)),
          lead: DeskStatusGlyph(glyph, color: ink),
          // Under the pointer the time gives its place to the row's menu.
          titleEnd: age.isEmpty
              ? (pointed ? const SizedBox(width: 22, height: 18) : null)
              : Opacity(
                  opacity: pointed ? 0 : 1,
                  child: Text(age,
                      style: deskRowSecond(
                          selected ? Desk.rowSelectedSecond : Desk.secondText)),
                ),
          second: (context, color, _) => Row(children: [
            Expanded(
              child: DeskStatusLine(
                status: state,
                color: ink,
                detail: detail,
                detailColor: color,
              ),
            ),
            if (owner.isNotEmpty) ...[
              const SizedBox(width: 8),
              DeskTip(
                title: _agent(owner),
                below: true,
                child: AgentMochi(owner,
                    key: const ValueKey('task-row-face'),
                    size: 14,
                    tile: false),
              ),
            ],
          ]),
        );
    return MouseRegion(
      onEnter: (_) => _pointAt(t),
      onExit: (_) => _pointOff(t),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        // Reached with Tab or the arrows, the card shows as for the pointer;
        // a click that focuses the row does not.
        onFocusChange: (on) {
          if (on && movingByKeyboard.value) {
            _fetchFull(t);
            _peek.enter(t.id);
          } else if (!on) {
            _peek.leave(t.id);
          }
        },
        child: ValueListenableBuilder<String?>(
          valueListenable: _hovered,
          builder: (context, hovered, _) {
            final pointed = hovered == t.id && _checked.isEmpty;
            return Stack(children: [
              row(pointed),
              if (pointed)
                Positioned(
                  top: 4,
                  right: 5,
                  child: Builder(
                    builder: (anchor) => DeskPress(
                      key: ValueKey('desk-task-more-${t.id}'),
                      label: 'More for ${t.title}',
                      onTap: () {
                        _peek.close();
                        final b = anchor.findRenderObject() as RenderBox;
                        unawaited(_rowMenu(t,
                            b.localToGlobal(b.size.bottomLeft(Offset.zero))));
                      },
                      builder: (context, state) => Container(
                        width: 26,
                        height: 24,
                        decoration: BoxDecoration(
                            color: state.hover ? Desk.hoverFill : null,
                            borderRadius: BorderRadius.circular(6)),
                        foregroundDecoration: deskFocusRing(state.focus, 6),
                        child: Center(
                          child: AppIcon('more',
                              size: 14,
                              color: selected
                                  ? Desk.rowSelectedSecond
                                  : Desk.secondText),
                        ),
                      ),
                    ),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }

  /// A few words after the status: where it stands, else what it is.
  String _detail(TaskItem t, List<TaskItem> all) {
    final note = noteForTask(t, all);
    // The reasons that only repeat the status are left out.
    const same = {
      'Working',
      'In review',
      'Queued',
      'Blocked',
      'Stalled, no recent activity'
    };
    final line = note.step ??
        (same.contains(note.reason) ? null : note.reason) ??
        note.replacedBy;
    if (line != null && line.isNotEmpty) return line;
    if (t.status == TaskStatus.inProgress) {
      final repo = _workspace(t);
      if (repo.isNotEmpty) return repo;
    }
    final about = t.description.trim().split('\n').first.trim();
    return about.replaceAll(RegExp(r'^[#>*\-\s]+'), '');
  }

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
    if (id == null) {
      return Column(children: [
        const ReaderHeader(title: 'Tasks'),
        if (_feed.error != null || (!_feed.loading && _groups.isEmpty))
          Expanded(child: DeskUnlisted(child: _rows())),
      ]);
    }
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

/// The filter pills on one line. When they don't fit they scroll sideways,
/// and the end that runs on fades out.
class _PillsRow extends StatefulWidget {
  const _PillsRow({required this.children});
  final List<Widget> children;

  @override
  State<_PillsRow> createState() => _PillsRowState();
}

class _PillsRowState extends State<_PillsRow> {
  final _scroll = ScrollController();
  bool _start = false, _end = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _measure(ScrollMetrics m) {
    final start = m.pixels > 0.5, end = m.pixels < m.maxScrollExtent - 0.5;
    if (start != _start || end != _end) {
      setState(() {
        _start = start;
        _end = end;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final row = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _measure(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _measure(n.metrics),
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: Row(spacing: 2, children: widget.children),
        ),
      ),
    );
    if (!_start && !_end) return row;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) => LinearGradient(
        colors: [
          _start ? Colors.transparent : Colors.black,
          Colors.black,
          Colors.black,
          _end ? Colors.transparent : Colors.black,
        ],
        stops: const [0, 0.1, 0.88, 1],
      ).createShader(r),
      child: row,
    );
  }
}

/// Calls [onBuilt] after it is laid out: the list builds rows as they come
/// into reach, so the last row of a section asks for older ones.
class _Built extends StatefulWidget {
  const _Built({super.key, required this.child, this.onBuilt});
  final Widget child;
  final VoidCallback? onBuilt;

  @override
  State<_Built> createState() => _BuiltState();
}

class _BuiltState extends State<_Built> {
  @override
  void initState() {
    super.initState();
    widget.onBuilt?.call();
  }

  @override
  void didUpdateWidget(_Built old) {
    super.didUpdateWidget(old);
    if (old.onBuilt == null) widget.onBuilt?.call();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
