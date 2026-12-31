import 'dart:async';

import 'package:flutter/material.dart';

import '../error_text.dart';
import '../api.dart';
import '../chat/chat_info.dart'
    show
        AgentPageButton,
        AgentPageCaption,
        DockedInfoNav,
        dockedPick,
        dockedPromptText;
import '../models.dart';
import '../plain_error.dart';
import '../desk/desk_list.dart' show DeskRetry;
import '../desk/wakes/desktop_wakes.dart' show showWakeDialog;
import '../desk/panels/panel_parts.dart' show DeskPanelRow;
import '../platform.dart';
import '../inline_flow.dart';
import '../mobile_kit.dart' show MkFilter, MkFilterGroup, kAndroidLook;
import '../settings_form.dart';
import '../desk_tokens.dart';
import '../theme.dart';
import '../wake_models.dart';
import '../widgets.dart';
import '../tap_detector.dart';

/// Wake schedule for one agent, in a popover on
/// desktop and a sheet on phones.
Future<void> showAgentWakeSettings(
  BuildContext context, {
  required DaemonClient client,
  required String owner,
  required String name,
  Offset? point,
  VoidCallback? onChanged,
  String? wakeName,
  bool create = false,
}) {
  final nav = DockedInfoNav.maybeOf(context);
  if (nav != null) {
    final edit = AgentWakeEdit();
    nav.push(
        'Wakes and reporting',
        (_) => Padding(
              // Desktop: 20 in from both panel edges, like the panel's own
              // cards. Phones keep their layout.
              padding: kMobile
                  ? EdgeInsets.zero
                  : const EdgeInsets.fromLTRB(20, 6, 20, 16),
              child: AgentWakePanel(
                  client: client,
                  owner: owner,
                  name: name,
                  onChanged: onChanged,
                  wakeName: wakeName,
                  create: create,
                  edit: edit),
            ),
        actions: [
          ListenableBuilder(
            listenable: edit,
            builder: (_, __) => edit.shown
                ? AgentPageButton(edit.hasWake ? 'Edit' : 'Set schedule',
                    onTap: edit.start)
                : const SizedBox.shrink(),
          ),
        ]);
    return Future<void>.value();
  }
  final panel = AgentWakePanel(
      client: client,
      owner: owner,
      name: name,
      onChanged: onChanged,
      wakeName: wakeName,
      create: create);
  if (kMobile) {
    return showAppSheet(context, title: name, maxHeight: 640, child: panel);
  }
  return showPointPopover<void>(context,
      point: point,
      width: 400,
      maxHeight: 700,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 700),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(S.s12),
          child: panel,
        ),
      ));
}

String _clock(int unixSec) => wakeTime(unixSec, wakeClock());

/// "in 25m" for a future time, "5m ago" for a past one.
String wakeWhen(int unixSec, {int? now}) {
  final n = now ?? wakeClock().millisecondsSinceEpoch ~/ 1000;
  final diff = unixSec - n;
  final span = diff.abs();
  final text = span < 60
      ? '<1m'
      : span < 3600
          ? '${span ~/ 60}m'
          : span < 86400
              ? '${span ~/ 3600}h'
              : '${span ~/ 86400}d';
  if (span < 60) return diff >= 0 ? 'in under a minute' : 'just now';
  return diff >= 0 ? 'in $text' : '$text ago';
}

Color wakeStatusColor(String? status) => switch (status) {
      'ok' ||
      'done' ||
      'completed' ||
      'success' ||
      'running' ||
      'fired' ||
      'started' =>
        AppColors.ok,
      'error' || 'failed' => AppColors.danger,
      _ => AppColors.fg3,
    };

String _statusWord(String status) => switch (status) {
      'ok' || 'done' || 'completed' || 'success' => 'Finished',
      'failed' || 'error' => 'Failed',
      'running' || 'started' || 'fired' => 'Running',
      'skipped' => 'Skipped',
      '' => 'Ran',
      _ => _sentence(status),
    };

String _sentence(String raw) {
  final words = raw.replaceAll('_', ' ').trim();
  return words.isEmpty ? raw : words[0].toUpperCase() + words.substring(1);
}

/// A watch waits between checks, so "idle" and "running" both mean it is on.
String _watchWord(String status) => switch (status) {
      'idle' || 'running' => 'Watching',
      'error' || 'failed' => 'Failed',
      _ => _sentence(status),
    };

String _watchEventWord(String kind) => switch (kind) {
      'fired' => 'Woke the agent',
      'error' || 'failed' => 'Failed',
      _ => _sentence(kind),
    };

Widget _statusDot(String? status) => Container(
      width: 7,
      height: 7,
      decoration:
          BoxDecoration(color: wakeStatusColor(status), shape: BoxShape.circle),
    );

Widget _panelDivider() => Padding(
      padding: EdgeInsets.symmetric(vertical: S.s12),
      child: Divider(height: 1, thickness: 1, color: AppColors.border),
    );

Widget _panelLine(String label, String value,
        {Color? color, Key? key, int maxLines = 3}) =>
    Padding(
      key: key,
      padding: EdgeInsets.symmetric(horizontal: S.s4, vertical: S.of(3.5)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
            width: 82,
            child: Text(label, style: sans(13, color: AppColors.fg3))),
        Expanded(
            child: Text(value,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: sans(13, color: color ?? AppColors.fg1))),
      ]),
    );

/// Lets a page header carry the wake panel's Edit button.
class AgentWakeEdit extends ChangeNotifier {
  bool _shown = false;
  bool _hasWake = false;
  VoidCallback? _start;

  /// False while loading or already editing.
  bool get shown => _shown;
  bool get hasWake => _hasWake;
  void start() => _start?.call();

  void _set(bool shown, bool hasWake, VoidCallback start) {
    _start = start;
    if (shown == _shown && hasWake == _hasWake) return;
    _shown = shown;
    _hasWake = hasWake;
    scheduleMicrotask(notifyListeners);
  }
}

class AgentWakePanel extends StatefulWidget {
  const AgentWakePanel({
    super.key,
    required this.client,
    required this.owner,
    required this.name,
    this.onChanged,
    this.edit,
    this.wakeName,
    this.create = false,
  });

  final DaemonClient client;
  final String owner;
  final String name;
  final VoidCallback? onChanged;

  /// The named wake to show first; null is the owner's default wake.
  final String? wakeName;

  /// Opens straight into the editor for a new wake.
  final bool create;

  /// Set when the page header shows Edit, so the panel leaves its own out.
  final AgentWakeEdit? edit;

  @override
  State<AgentWakePanel> createState() => _AgentWakePanelState();
}

/// A wake name as the daemon stores it: lowercase words joined by `-`.
String wakeNameSlug(String raw) => raw
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');

class _AgentWakePanelState extends State<AgentWakePanel> {
  /// Every wake this owner holds, the default (unnamed) one first.
  List<WakeSchedule> _wakes = const [];

  /// One-offs and watches beside the schedules, so the page shows the same
  /// failures Settings does.
  List<WakeEntry> _entries = const [];

  /// The wake shown and edited; null is the owner's default wake.
  String? _name;
  WakeSchedule? _wake;
  List<GroupSummary> _groups = const [];
  String? _group;
  WakeLimits _wakeLimits = const WakeLimits();
  List<WakeRun> _runs = const [];
  List<TaskItem> _tasks = const [];
  List<AgentWatch> _watches = const [];
  bool _loading = true;

  /// Whether the wakes were ever read, so an empty list means none.
  bool _loaded = false;
  String? _error;

  /// Parts of the page the last load could not get.
  Set<String> _failed = const {};

  bool _editing = false;
  bool _saving = false;
  bool _enabled = true;
  String _reportTo = 'lead';
  bool _onlyOnChange = true;
  final _schedule = TextEditingController();
  final _brief = TextEditingController();
  final _plan = TextEditingController();
  final _quietStart = TextEditingController();
  final _quietEnd = TextEditingController();
  final _taskId = TextEditingController();
  final _cap = TextEditingController();

  @override
  void initState() {
    super.initState();
    _name = widget.wakeName;
    _load().then((_) {
      if (!mounted || !widget.create || _error != null) return;
      // The owner's first wake is its default; later ones need a name.
      _wakes.isEmpty ? _startEdit() : _newWake();
    });
  }

  @override
  void dispose() {
    for (final c in [
      _schedule,
      _brief,
      _plan,
      _quietStart,
      _quietEnd,
      _taskId,
      _cap
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final c = widget.client;
    final failed = <String>{};
    List<T> missing<T>(String what, List<T> last) {
      failed.add(what);
      return last;
    }

    try {
      final book = await c.wakeBook(owner: widget.owner);
      final now = wakeClock().millisecondsSinceEpoch ~/ 1000;
      final list = WakeList(book.every, book.limits);
      final mine = _sorted(list.wakes.where((w) => w.owner == widget.owner));
      final entries = WakeEntry.list(book, now: now)
          .where((e) => e.owner == widget.owner)
          .toList();
      final runs = await c
          .wakeRuns(owner: widget.owner, limit: 20)
          .catchError((_) => missing('recent runs', _runs));
      final groups = await c
          .groups()
          .then((all) => [
                for (final g in all)
                  if (g.members.any((m) => m.id == widget.owner)) g
              ])
          .catchError((_) => missing('groups', _groups));
      final lists = await Future.wait<Object?>([
        Future<Object?>.value(list.limits),
        c
            .tasks()
            .then<Object?>((t) => t)
            .catchError((_) => missing('tasks', _tasks)),
        c
            .agentWatches(widget.owner)
            .catchError((_) => missing('watches', _watches)),
      ]);
      if (!mounted) return;
      setState(() {
        _wakes = mine;
        _entries = entries;
        _wake = _pick(mine, _name);
        _name = _wake?.name;
        _failed = failed;
        _groups = groups;
        _runs = runs;
        _wakeLimits = lists[0] as WakeLimits? ?? _wakeLimits;
        _tasks = lists[1] as List<TaskItem>? ?? const [];
        _watches = lists[2] as List<AgentWatch>? ?? const [];
        _loading = false;
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = thrownText(e);
        });
      }
    }
  }

  static List<WakeSchedule> _sorted(Iterable<WakeSchedule> wakes) =>
      [...wakes]..sort((a, b) => (a.name ?? '').compareTo(b.name ?? ''));

  static WakeSchedule? _pick(List<WakeSchedule> wakes, String? name) {
    for (final w in wakes) {
      if (w.name == name) return w;
    }
    return wakes.isEmpty ? null : wakes.first;
  }

  void _keep(WakeSchedule wake) {
    _wakes = _sorted([
      for (final w in _wakes)
        if (w.name != wake.name) w,
      wake,
    ]);
    _wake = wake;
    _name = wake.name;
  }

  List<WakeRun> get _shownRuns => [
        for (final r in _runs)
          if (_wake == null || r.jobId == _wake!.jobId) r
      ].take(3).toList();

  void _select(String? name) {
    setState(() {
      _name = name;
      _wake = _pick(_wakes, name);
      _editing = false;
    });
  }

  Future<void> _newWake() async {
    // Desktop: the same dialog as the Wakes page, for this agent.
    if (!kMobile) {
      final saved =
          await showWakeDialog(context, widget.client, owner: widget.owner);
      if (saved == null || !mounted) return;
      await _load();
      if (mounted) _select(saved.name);
      return;
    }
    final raw = await dockedPromptText(context,
        title: 'New wake',
        hint: 'Name, for example linkedin-sync',
        anchored: true);
    if (raw == null || !mounted) return;
    final name = wakeNameSlug(raw);
    if (name.isEmpty) return;
    if (_wakes.any((w) => w.name == name)) return _select(name);
    setState(() {
      _name = name;
      _wake = null;
    });
    _startEdit();
  }

  void _fail(Object e) {
    if (mounted) toast(context, thrownText(e), danger: true);
  }

  void _startEdit() {
    _fill();
    setState(() => _editing = true);
  }

  /// Loads the shown wake into the editor fields.
  void _fill() {
    final w = _wake;
    _schedule.text = w?.editableSchedule ?? '';
    _brief.text = w?.brief ?? '';
    _plan.text = w?.planPath ?? '';
    _quietStart.text = w?.quietHours?.start ?? '';
    _quietEnd.text = w?.quietHours?.end ?? '';
    _taskId.text = w?.report.taskId ?? '';
    _group = w?.report.group;
    _cap.text = '${w?.maxRunsPerDay ?? _wakeLimits.defaultMaxRunsPerDay}';
    _enabled = w?.enabled ?? true;
    _reportTo = w?.report.to ?? 'lead';
    _onlyOnChange = w?.report.onlyOnChange ?? true;
  }

  /// A Report to row: saves at once, or opens the editor when the target
  /// needs a task or group picked.
  Future<void> _setReport(String to) async {
    final w = _wake;
    if (w == null ||
        (w.report.to == to && to != 'group' && to != 'task_room')) {
      return;
    }
    _fill();
    if (to == 'task_room' || to == 'group') {
      setState(() {
        _reportTo = to;
        _editing = true;
      });
      if (to == 'task_room' &&
          _taskId.text.trim().isEmpty &&
          _tasks.isNotEmpty) {
        final active = _tasks.where((t) => !t.status.isTerminal).toList();
        _taskId.text = (active.isNotEmpty ? active.first : _tasks.first).id;
      }
      if (to == 'group' && _group == null && _groups.isNotEmpty) {
        setState(() => _group = _groups.first.id);
      }
      return;
    }
    _reportTo = to;
    await _save();
  }

  Future<void> _save() async {
    final schedule = _schedule.text.trim();
    if (schedule.isEmpty) {
      toast(context, 'Enter a schedule, for example daily 09:00', danger: true);
      return;
    }
    if (kMobile && _reportTo == 'task_room' && _taskId.text.trim().isEmpty) {
      toast(context, 'Pick a task for the report', danger: true);
      return;
    }
    if (kMobile && _reportTo == 'group' && _group == null) {
      toast(context, 'Pick a group for the report', danger: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final wake = await widget.client.setWake(widget.owner, {
        if (_name != null) 'name': _name,
        'schedule': schedule,
        'brief': _brief.text.trim(),
        if (_plan.text.trim().isNotEmpty || _wake?.planPath != null)
          'plan_path': _plan.text.trim(),
        'title': _wake?.title.isNotEmpty == true
            ? _wake!.title
            : _name == null
                ? 'Wake ${widget.name}'
                : '${widget.name}: $_name',
        'enabled': _enabled,
        'quiet_start': _quietStart.text.trim(),
        'quiet_end': _quietEnd.text.trim(),
        'report': WakeReport(
                to: _reportTo,
                taskId:
                    _reportTo == 'task_room' && _taskId.text.trim().isNotEmpty
                        ? _taskId.text.trim()
                        : null,
                group: _reportTo == 'group' ? _group : null,
                onlyOnChange: _onlyOnChange)
            .toJson(),
        if (int.tryParse(_cap.text.trim()) != null)
          'max_runs_per_day': int.parse(_cap.text.trim()),
      });
      if (!mounted) return;
      setState(() {
        _keep(wake);
        _editing = false;
        _saving = false;
      });
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) setState(() => _saving = false);
      _fail(e);
    }
  }

  Future<void> _remove() async {
    final name = _name;
    final wake = _wake;
    if (kMobile && wake != null) {
      final ok = await confirmAction(context,
          title: 'Remove ${_tabName(wake)}?',
          body: '${widget.name} stops waking on this schedule.',
          confirmLabel: 'Remove');
      if (!ok || !mounted || _name != name) return;
    }
    try {
      await widget.client.clearWake(widget.owner, name: name);
      if (!mounted) return;
      setState(() {
        _wakes = [
          for (final w in _wakes)
            if (w.name != name) w
        ];
        _wake = _pick(_wakes, null);
        _name = _wake?.name;
        _editing = false;
      });
      widget.onChanged?.call();
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _toggleWake(bool on) async {
    final before = _wake;
    if (before == null) return;
    try {
      final wake = await widget.client.setWake(
          widget.owner, {'enabled': on, if (_name != null) 'name': _name});
      if (mounted) setState(() => _keep(wake));
      widget.onChanged?.call();
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _pickReport(BuildContext anchor) async {
    const reports = [
      ('lead', 'Lead', 'Summarised in its feed'),
      ('user', 'You', 'Sent as a notification'),
      ('task_room', 'Task room', 'Posted on a task'),
      ('group', 'Group', 'Posted in a group'),
      ('none', 'Nobody', 'Runs silently'),
    ];
    final picked = await dockedPick<String>(
      context,
      title: 'Report to',
      options: [
        for (final (v, label, _) in reports) (v, label, 'check-circle')
      ],
      selected: _reportTo,
      subtitle: _reportDetail,
      fallback: () => showAppMenu<String>(
        context,
        anchor: anchor,
        title: 'Report to',
        items: [
          for (final (v, label, sub) in reports)
            appMenuRow<String>(
                value: v,
                icon: 'check-circle',
                label: label,
                description: sub,
                selected: v == _reportTo),
        ],
      ),
    );
    if (picked != null && mounted) {
      setState(() => _reportTo = picked);
      if (picked == 'task_room' &&
          _taskId.text.trim().isEmpty &&
          _tasks.isNotEmpty) {
        final active = _tasks.where((t) => !t.status.isTerminal).toList();
        final first = active.isNotEmpty ? active.first : _tasks.first;
        setState(() => _taskId.text = first.id);
      }
      if (picked == 'group' && _group == null && _groups.isNotEmpty) {
        setState(() => _group = _groups.first.id);
      }
    }
  }

  String _reportLabel(WakeReport r) {
    if (r.to != 'group' || r.group == null) return r.label;
    for (final g in _groups) {
      if (g.id == r.group && g.title.isNotEmpty) return 'Group: ${g.title}';
    }
    return r.label;
  }

  String _selectedGroupLabel() {
    if (kMobile && _groups.isEmpty && _failed.contains('groups')) {
      return "Couldn't load groups";
    }
    final id = _group;
    if (id == null) {
      return _groups.isEmpty ? 'Not in any group' : 'Select group…';
    }
    for (final g in _groups) {
      if (g.id == id) return g.title.isNotEmpty ? g.title : g.id;
    }
    return id;
  }

  Future<void> _pickGroup(BuildContext anchor) async {
    if (_groups.isEmpty) {
      if (kMobile && _failed.contains('groups')) await _load();
      return;
    }
    final picked = await dockedPick<String>(
      context,
      title: 'Group',
      options: [
        for (final g in _groups)
          (g.id, g.title.isEmpty ? g.id : g.title, 'users')
      ],
      selected: _group ?? '',
      fallback: () => showAppMenu<String>(
        context,
        anchor: anchor,
        title: 'Group',
        items: [
          for (final g in _groups)
            appMenuRow<String>(
                value: g.id,
                icon: 'users',
                label: g.title.isEmpty ? g.id : g.title,
                selected: g.id == _group),
        ],
      ),
    );
    if (picked != null && mounted) setState(() => _group = picked);
  }

  String _selectedTaskLabel() {
    final id = _taskId.text.trim();
    if (id.isEmpty) return 'Select task…';
    for (final t in _tasks) {
      if (t.id == id) return t.title.isNotEmpty ? t.title : t.id;
    }
    return id.length > 12 ? '${id.substring(0, 8)}…' : id;
  }

  Future<void> _pickTask(BuildContext anchor) async {
    final current = _taskId.text.trim();
    final open = _tasks.where((t) => !t.status.isTerminal).toList();
    final closed = _tasks.where((t) => t.status.isTerminal).take(8).toList();
    final ordered = [...open, ...closed];
    if (ordered.isEmpty) {
      final manual = await dockedPromptText(
        context,
        title: 'Task ID',
        initial: current,
        hint: 'Task ID for wake reports',
        anchored: true,
      );
      if (manual != null && mounted) {
        setState(() => _taskId.text = manual.trim());
      }
      return;
    }
    String taskLabel(TaskItem t) =>
        '${t.title.isEmpty ? t.id : t.title} · ${t.status.label}';
    final picked = await dockedPick<String>(
      context,
      title: 'Task',
      options: [
        for (final t in open) (t.id, taskLabel(t), 'task'),
        for (final t in closed) (t.id, taskLabel(t), 'check-circle'),
        ('__custom__', 'Enter task ID…', 'edit'),
      ],
      selected: current,
      fallback: () => showAppMenu<String>(
        context,
        anchor: anchor,
        title: 'Task',
        items: [
          if (open.isNotEmpty) appMenuHeading<String>('Open tasks'),
          for (final t in open)
            appMenuRow<String>(
              value: t.id,
              icon: 'task',
              label: t.title.isEmpty ? t.id : t.title,
              description:
                  '${t.status.label} · ${t.id.length > 8 ? t.id.substring(0, 8) : t.id}',
              selected: t.id == current,
            ),
          if (closed.isNotEmpty) appMenuHeading<String>('Recent tasks'),
          for (final t in closed)
            appMenuRow<String>(
              value: t.id,
              icon: 'check-circle',
              label: t.title.isEmpty ? t.id : t.title,
              description:
                  '${t.status.label} · ${t.id.length > 8 ? t.id.substring(0, 8) : t.id}',
              selected: t.id == current,
            ),
          const PopupMenuDivider(height: 9),
          appMenuRow<String>(
            value: '__custom__',
            icon: 'edit',
            label: 'Enter task ID…',
            description: 'Paste a task ID manually',
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    if (picked == '__custom__') {
      final manual = await dockedPromptText(
        context,
        title: 'Task ID',
        initial: current,
        hint: 'Task ID for wake reports',
        anchored: true,
      );
      if (manual != null && mounted) {
        setState(() => _taskId.text = manual.trim());
      }
      return;
    }
    setState(() => _taskId.text = picked);
  }

  @override
  Widget build(BuildContext context) {
    widget.edit?._set(!_loading && !_editing && (_loaded || !kMobile),
        _wake != null, _startEdit);
    if (_loading) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.s24),
        child: Center(
            child: SizedBox(width: 18, height: 18, child: Spinner(size: 18))),
      );
    }
    return FlatGroupScope(
        child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null && !kMobile)
          DeskPanelRow(
              label: _loaded
                  ? "Couldn't refresh. These wakes may have changed."
                  : "Couldn't load wakes",
              sub: _error,
              maxLines: null,
              trailing: DeskRetry(onTap: _load))
        else if (_error != null)
          _retryRow(
              _loaded
                  ? "Couldn't refresh. These wakes may have changed."
                  : "Couldn't load wakes",
              _error),
        if (kMobile)
          for (final what in _failed) _retryRow("Couldn't load $what", null),
        if (!kMobile)
          for (final what in _failed)
            DeskPanelRow(
                label: "Couldn't load $what",
                maxLines: null,
                trailing: DeskRetry(onTap: _load)),
        if (_loaded || _editing) _wakeSection(),
        if (!_editing && _wakeAttentionEntries.isNotEmpty) ...[
          _panelDivider(),
          _wakeAttentionSection(),
        ],
        if (!_editing && _watches.isNotEmpty) ...[
          _panelDivider(),
          _watchesSection(),
        ],
      ],
    ));
  }

  Widget _retryRow(String label, String? why) => SettingsGroup(children: [
        SettingsRow(
          label: label,
          sub: why,
          subMaxLines: 3,
          trailing:
              Text('Retry', style: sans(14, color: AppColors.fg1)),
          chevron: false,
          onTap: _load,
        ),
      ]);

  // Watches have their own section with status and error; listing failed
  // ones here too rendered every failing watch twice.
  List<WakeEntry> get _wakeAttentionEntries => [
        for (final e in _entries)
          if (e.type != WakeType.watch &&
              (e.type == WakeType.once || e.status == WakeStatus.failed))
            e
      ];

  Widget _wakeAttentionSection() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _head('One-offs and failures', icon: 'alert-circle'),
          SettingsGroup(children: [
            for (final e in _wakeAttentionEntries)
              SettingsRow(
                key: ValueKey('wake-entry-${e.id}'),
                label: e.title.isEmpty ? 'Wake' : e.title,
                sub: e.error?.isNotEmpty == true ? e.error : e.detail,
                trailing: Text(e.status.label,
                    style: sans(13,
                        color: e.status == WakeStatus.failed
                            ? AppColors.danger
                            : AppColors.fg3)),
                chevron: false,
              ),
          ]),
        ],
      );

  Widget _head(String text, {String? icon, Widget? trailing}) => Padding(
        padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s8),
        child: Row(children: [
          if (icon != null) ...[
            AppIcon(icon, size: 14, color: AppColors.fg3),
            SizedBox(width: S.s8),
          ],
          Expanded(
              child: Text(text,
                  style: kMobile
                      ? sans(13, weight: FontWeight.w500, color: AppColors.fg1)
                      : sans(13.5, weight: W.label, color: AppColors.fg1))),
          if (trailing != null) trailing,
        ]),
      );

  Widget _actionLink(String label, VoidCallback onTap, {String? icon}) =>
      TapDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          // Phones need a full target; the link stays visually quiet.
          padding: EdgeInsets.symmetric(
              vertical: kMobile ? (kAndroidLook ? 15.0 : 13.5) : S.s2,
              horizontal: kMobile ? 10.0 : S.s4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[
              AppIcon(icon, size: 12, color: AppColors.accent),
              SizedBox(width: S.s4),
            ],
            Text(label,
                style:
                    sans(13, weight: FontWeight.w500, color: AppColors.accent)),
          ]),
        ),
      );

  /// One row of the grouped list; `edit` rows open the editor, as Edit does.
  Widget _line(String label, String value,
          {Color? color, Key? key, bool edit = false, VoidCallback? onTap}) =>
      SettingsRow(
        key: key,
        label: label,
        trailing: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: kMobile ? 200 : 170),
          child: Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: sans(kMobile ? 14 : 13, color: color ?? AppColors.fg3)),
        ),
        chevron: edit || onTap != null,
        onTap: onTap ?? (edit ? _startEdit : null),
      );

  /// The wake at a glance: schedule as the title with its on/off switch,
  /// when it runs next and last ran, then the brief in full.
  Widget _summary(WakeSchedule w) {
    final next = !w.enabled
        ? 'Paused'
        : w.queued
            ? 'Queued behind the current goal'
            : w.nextRunAt > 0
                ? _clock(w.nextRunAt)
                : 'No next run';
    final last = w.lastRunAt == null ? 'Never run' : _clock(w.lastRunAt!);
    final failed = w.lastError != null && w.lastError!.trim().isNotEmpty;
    final pad = kMobile ? Grouped.padX : S.of(14);
    final small = sans(kMobile ? 14 : 12.5, color: AppColors.fg3, height: 1.35);
    final value = sans(kMobile ? 14 : 12.5, color: AppColors.fg2, height: 1.35);
    return Padding(
      key: const ValueKey('wake-summary'),
      padding: EdgeInsets.fromLTRB(pad, kMobile ? 14 : 12, pad - 4, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: TapDetector(
              onTap: _startEdit,
              behavior: HitTestBehavior.opaque,
              child: Text(w.scheduleText.isEmpty ? w.schedule : w.scheduleText,
                  key: const ValueKey('wake-schedule'),
                  style: sans(kMobile ? 17 : 15,
                      weight: W.label,
                      height: 1.3,
                      color: w.enabled ? AppColors.fg1 : AppColors.fg3)),
            ),
          ),
          SizedBox(width: S.s8),
          Semantics(
            label: w.enabled ? 'Pause this wake' : 'Turn this wake on',
            child: SettingsSwitch(
                key: const ValueKey('wake-enabled'),
                value: w.enabled,
                onChanged: _toggleWake),
          ),
        ]),
        SizedBox(height: S.s6),
        Wrap(spacing: 14, runSpacing: 2, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Next ', style: small),
            Text(next,
                key: const ValueKey('wake-next'),
                style: w.enabled ? value : small),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Last ', style: small),
            Text(last, style: value),
            if (w.lastStatus != null && !failed) ...[
              SizedBox(width: S.s6),
              _statusDot(w.lastStatus),
              SizedBox(width: S.s4),
              Text(_statusWord(w.lastStatus!), style: value),
            ],
          ]),
        ]),
        if (failed)
          Padding(
            padding: EdgeInsets.only(top: S.s8),
            child: Text('Last run failed: ${w.lastError!.trim()}',
                key: const ValueKey('wake-error'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: sans(kMobile ? 14 : 12.5,
                    color: AppColors.danger, height: 1.4)),
          ),
        if (w.brief.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.symmetric(vertical: kMobile ? 12 : 10),
            child: Container(
                height: AppColors.hairline,
                color: AppColors.fg1.withValues(alpha: 0.07)),
          ),
          TapDetector(
            onTap: _startEdit,
            behavior: HitTestBehavior.opaque,
            child: Text(w.brief,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: sans(kMobile ? 15 : 13,
                    color: AppColors.fg2, height: 1.45)),
          ),
        ],
        if (w.setBy.isNotEmpty) ...[
          SizedBox(height: S.s8),
          Text('Set by ${w.setBy == 'user' ? 'you' : w.setBy}', style: small),
        ],
      ]),
    );
  }

  /// Picks who hears about each run, from the row that shows it.
  Future<void> _chooseReport(BuildContext anchor) async {
    final w = _wake;
    if (w == null) return;
    final picked = await dockedPick<String>(
      context,
      title: 'Report to',
      options: [
        for (final (v, label, _) in _reports) (v, label, 'check-circle')
      ],
      selected: w.report.to,
      subtitle: _reportDetail,
      fallback: () => showAppMenu<String>(
        context,
        anchor: anchor,
        alignEnd: true,
        title: 'Report to',
        items: [
          for (final (v, label, sub) in _reports)
            appMenuRow<String>(
                value: v,
                label: label,
                description: sub,
                selected: v == w.report.to),
        ],
      ),
    );
    if (picked != null && mounted) await _setReport(picked);
  }

  static const _reports = [
    ('lead', 'Lead', 'Summarised in its feed'),
    ('user', 'You', 'Sent as a notification'),
    ('task_room', 'Task room', 'Posted on a task'),
    ('group', 'Group', 'Posted in a group'),
    ('none', 'Nobody', 'Runs silently'),
  ];

  static String? _reportDetail(String to) =>
      _reports.where((r) => r.$1 == to).firstOrNull?.$3;

  static String _tabName(WakeSchedule w) =>
      w.givenName.isEmpty ? 'Default wake' : w.givenName;

  Widget _wakeSection() {
    final w = _wake;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.edit == null)
        _head('Wakes and reporting',
            icon: 'calendar-clock',
            trailing: _editing
                ? null
                : _actionLink(
                    w == null ? 'Set schedule' : 'Edit',
                    _startEdit,
                    icon: w == null ? 'plus' : 'edit',
                  )),
      if (_wakes.length > 1 && !_editing)
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s8),
          // The wake picker is a filter, not a chip row: the kit's segmented
          // control on phones, the quiet pills on desktop.
          child: kMobile
              ? MkFilterGroup<String>(
                  key: const ValueKey('wake-switcher'),
                  padding: EdgeInsets.symmetric(vertical: S.s4),
                  options: [
                    for (final x in _wakes)
                      MkFilter(x.name ?? '', _tabName(x)),
                  ],
                  selected: _name ?? '',
                  onSelect: (v) => _select(v.isEmpty ? null : v),
                )
              : Pills<String>(
                  key: const ValueKey('wake-switcher'),
                  items: [
                    for (final x in _wakes) (x.name ?? '', _tabName(x)),
                  ],
                  selected: _name ?? '',
                  onSelect: (v) => _select(v.isEmpty ? null : v),
                ),
        ),
      if (_editing && _name != null && w == null)
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s8),
          child:
              Text('New wake: $_name', style: sans(13, color: AppColors.fg3)),
        ),
      if (w == null && !_editing)
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s12),
          child: Text(
              'No wake schedule. A wake gives ${widget.name} a brief on a timetable and reports back.',
              style: sans(13, color: AppColors.fg3, height: 1.45)),
        ),
      if (w != null && !_editing) ...[
        // One card that answers "when, and what": the schedule, the next and
        // last run, the brief, and the switch that pauses it.
        SettingsGroup(children: [_summary(w)]),
        SettingsGroup(children: [
          Builder(
            builder: (row) => _line('Reports to',
                '${_reportLabel(w.report)}${w.report.onlyOnChange ? ', only on change' : ''}',
                key: const ValueKey('wake-report'),
                onTap: () => _chooseReport(row)),
          ),
          _line('Quiet hours', w.quietHours?.label ?? 'None', edit: true),
          if (w.planPath != null) _line('Plan file', w.planPath!, edit: true),
          if (w.maxRunsPerDay > 0)
            _line('Runs today', '${w.runsLastDay} of ${w.maxRunsPerDay}'),
        ]),
      ],
      Reveal(show: _editing, child: _form()),
      if (_shownRuns.isNotEmpty && !_editing) ...[
        const AgentPageCaption('Recent runs'),
        SettingsGroup(children: [for (final r in _shownRuns) _runRow(r)]),
      ],
      if (!_editing)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.only(bottom: S.s8),
            child: AgentPageButton('New wake', icon: 'plus', onTap: _newWake),
          ),
        ),
    ]);
  }

  Widget _runRow(WakeRun r) => Padding(
        key: ValueKey('run-${r.id}'),
        padding: EdgeInsets.symmetric(
            horizontal: kMobile ? S.of(14) : S.of(10), vertical: S.s8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.only(top: S.of(5), right: S.s8),
            child: _statusDot(r.status),
          ),
          Expanded(
            child: Text(_runText(r),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: sans(kMobile ? 14 : 13,
                    color: _runFailed(r) ? AppColors.danger : AppColors.fg2,
                    height: 1.35)),
          ),
          SizedBox(width: S.s8),
          Text(wakeWhen(r.firedAt),
              style:
                  sans(kMobile ? 13 : 12, color: AppColors.fg3, tabular: true)),
        ]),
      );

  static bool _runFailed(WakeRun r) =>
      r.status == 'failed' || r.status == 'error';

  /// "Two deals stalled", or "Failed: Session was busy"; the status word
  /// alone only when there is nothing else to say.
  static String _runText(WakeRun r) {
    final summary = (r.summary ?? '').trim();
    final word = _statusWord(r.status);
    if (summary.isEmpty) return word;
    return _runFailed(r) || word == 'Skipped' ? '$word: $summary' : summary;
  }

  /// Schedules most wakes use, one tap away from typing the syntax.
  static const _presets = [
    ('Every 30 min', 'every 30m'),
    ('Every hour', 'every 60m'),
    ('Daily 09:00', 'daily 09:00'),
    ('Weekdays 09:00', 'weekdays 09:00'),
  ];

  Widget _preset(String label, String value) {
    final on = _schedule.text.trim() == value;
    return TapDetector(
      key: ValueKey('wake-preset-$value'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _schedule.text = value,
      child: Container(
        padding: EdgeInsets.symmetric(
            horizontal: kMobile ? 14 : 10, vertical: kMobile ? 8 : 5),
        decoration: BoxDecoration(
          color: on ? AppColors.fg1 : AppColors.surface2,
          borderRadius: BorderRadius.circular(99),
          border: kMobile
              ? null
              : Border.all(color: on ? AppColors.fg1 : Desk.switchOutline),
        ),
        child: Text(label,
            style: sans(kMobile ? 14 : 12.5,
                weight: on ? W.label : null,
                color: on ? AppColors.bg : AppColors.fg2)),
      ),
    );
  }

  /// A group's caption; [first] when a group above already leaves its gap.
  Widget _caption(String text, {bool first = false}) => Padding(
        padding: EdgeInsets.only(top: first ? 0 : (kMobile ? 20 : 16)),
        child: AgentPageCaption(text),
      );

  Widget _pickRow(String label, String value, bool empty,
          void Function(BuildContext) onTap) =>
      Builder(
        builder: (ctx) => SettingsRow(
          label: label,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: kMobile ? 190 : 170),
              child: Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(kMobile ? 14 : 13,
                      color: empty ? AppColors.fg3 : AppColors.fg2)),
            ),
            SizedBox(width: S.s6),
            AppIcon('chevron-down', size: 14, color: AppColors.fg3),
          ]),
          onTap: () => onTap(ctx),
        ),
      );

  Widget _quietPickers() => ListenableBuilder(
        listenable: Listenable.merge([_quietStart, _quietEnd]),
        builder: (context, _) => SettingsGroup(children: [
          _timeRow('Quiet from', _quietStart, const TimeOfDay(hour: 22, minute: 0)),
          _timeRow('Quiet until', _quietEnd, const TimeOfDay(hour: 7, minute: 0)),
          if (_quietStart.text.isNotEmpty || _quietEnd.text.isNotEmpty)
            SettingsRow(
              label: 'Clear quiet hours',
              chevron: false,
              onTap: () {
                _quietStart.clear();
                _quietEnd.clear();
              },
            ),
        ]),
      );

  Widget _timeRow(
          String label, TextEditingController field, TimeOfDay fallback) =>
      SettingsRow(
        label: label,
        trailing: Text(field.text.isEmpty ? 'Not set' : field.text,
            style: sans(14, color: AppColors.fg2)),
        chevron: false,
        onTap: () => _pickTime(field, fallback),
      );

  Future<void> _pickTime(
      TextEditingController field, TimeOfDay fallback) async {
    final parts = field.text.split(':');
    final hour = int.tryParse(parts.first);
    final minute = parts.length == 2 ? int.tryParse(parts.last) : null;
    final picked = await showTimePicker(
        context: context,
        initialTime: hour == null || minute == null
            ? fallback
            : TimeOfDay(hour: hour, minute: minute));
    if (picked == null || !mounted) return;
    String two(int n) => n.toString().padLeft(2, '0');
    field.text = '${two(picked.hour)}:${two(picked.minute)}';
  }

  /// The editor, in the order people think about a wake: when it runs,
  /// what it does, who hears about it, and how often it may run. Fields
  /// carry their own labels; captions name only the grouped rows.
  Widget _form() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppField(
          label: 'Schedule',
          controller: _schedule,
          mono: true,
          hint: 'every 30m, daily 09:00, weekdays 09:00, mon,thu 18:00',
          helper:
              'Shortest interval ${_wakeLimits.minAgentIntervalSecs ~/ 60} minutes. Times are in your time zone.'),
      SizedBox(height: S.s8),
      // Follows the field, so a typed schedule lights its preset too.
      ListenableBuilder(
        listenable: _schedule,
        builder: (_, __) => Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (label, value) in _presets) _preset(label, value),
        ]),
      ),
      SizedBox(height: S.s12),
      if (kMobile)
        _quietPickers()
      else
        Row(children: [
          Expanded(
              child: AppField(
                  label: 'Quiet from',
                  controller: _quietStart,
                  mono: true,
                  hint: '22:00')),
          SizedBox(width: S.s8),
          Expanded(
              child: AppField(
                  label: 'Quiet until',
                  controller: _quietEnd,
                  mono: true,
                  hint: '07:00')),
        ]),
      SizedBox(height: kMobile ? 20 : 16),
      AppField(
          label: 'Brief',
          controller: _brief,
          minLines: 2,
          maxLines: 5,
          hint: 'What to do on each wake'),
      SizedBox(height: S.s12),
      AppField(
          label: 'Plan file',
          controller: _plan,
          mono: true,
          hint: 'notes/plan.md',
          helper: 'Optional. Reread and added to the brief on every run.'),
      _caption('Who hears about it'),
      SettingsGroup(children: [
        _pickRow(
            'Report to', WakeReport.labelFor(_reportTo), false, _pickReport),
        if (_reportTo == 'task_room')
          _pickRow('Task', _selectedTaskLabel(), _taskId.text.trim().isEmpty,
              _pickTask),
        if (_reportTo == 'group')
          _pickRow('Group', _selectedGroupLabel(), _group == null, _pickGroup),
        SettingsRow(
          label: 'Only when something changed',
          sub: 'Skip the report when nothing is new',
          trailing: SettingsSwitch(
              value: _onlyOnChange,
              onChanged: (v) => setState(() => _onlyOnChange = v)),
          onTap: () => setState(() => _onlyOnChange = !_onlyOnChange),
        ),
      ]),
      _caption('Runs', first: true),
      SettingsGroup(children: [
        SettingsRow(
          label: 'Wake on',
          sub: 'Off keeps the schedule but skips its runs',
          trailing: SettingsSwitch(
              value: _enabled, onChanged: (v) => setState(() => _enabled = v)),
          onTap: () => setState(() => _enabled = !_enabled),
        ),
      ]),
      AppField(
          label: 'Runs per day',
          controller: _cap,
          mono: true,
          keyboardType: TextInputType.number,
          helper: 'Up to ${_wakeLimits.maxRunsPerDayUser}'),
      SizedBox(height: kMobile ? 20 : 16),
      Row(children: [
        if (_wake != null)
          Btn('Remove',
              variant: BtnVariant.danger, small: true, onTap: _remove),
        const Spacer(),
        Btn('Cancel',
            variant: BtnVariant.ghost,
            small: true,
            onTap: () => setState(() => _editing = false)),
        SizedBox(width: S.s8),
        Btn('Save', busy: _saving,
            small: true, onTap: _save),
      ]),
    ]);
  }

  Widget _watchesSection() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _head('Watches', icon: 'eye'),
        SettingsGroup(children: [for (final w in _watches) _watchRow(w)]),
      ]);

  Widget _watchRow(AgentWatch w) {
    final statusLabel = w.effectiveStatus;
    final sub = [
      _watchWord(statusLabel),
      w.modeLabel,
      if (w.lastFiredAt != null) 'Last woke ${wakeWhen(w.lastFiredAt!)}',
    ].join(' · ');
    return Builder(
      builder: (ctx) => SettingsRow(
        key: ValueKey('watch-${w.id}'),
        label: w.name,
        sub: sub,
        chevron: false,
        trailing: SettingsSwitch(
          value: w.enabled,
          onChanged: (on) => _toggleWatch(w, on),
        ),
        onTap: () => _openWatch(ctx, w),
      ),
    );
  }

  Future<void> _toggleWatch(AgentWatch watch, bool on) async {
    try {
      final updated =
          await widget.client.setAgentWatchEnabled(widget.owner, watch.id, on);
      if (!mounted) return;
      setState(() {
        _watches = [
          for (final w in _watches) w.id == watch.id ? updated : w,
        ];
      });
      widget.onChanged?.call();
    } catch (e) {
      _fail(e);
    }
  }

  void _openWatch(BuildContext ctx, AgentWatch watch) {
    final nav = DockedInfoNav.maybeOf(ctx);
    final detail = _AgentWatchDetail(
      client: widget.client,
      owner: widget.owner,
      watch: watch,
      onDeleted: () {
        if (!mounted) return;
        setState(() {
          _watches = [
            for (final w in _watches)
              if (w.id != watch.id) w,
          ];
        });
        widget.onChanged?.call();
      },
      onClose: (detailCtx) {
        if (nav != null) {
          nav.pop();
        } else {
          Navigator.of(detailCtx).maybePop();
        }
      },
    );
    if (nav != null) {
      nav.push(watch.name, (_) => detail);
      return;
    }
    showAppSheet<void>(
      ctx,
      title: watch.name,
      subtitle: watch.modeLabel,
      maxWidth: 520,
      maxHeight: 680,
      child: detail,
    );
  }
}

class _AgentWatchDetail extends StatefulWidget {
  const _AgentWatchDetail({
    required this.client,
    required this.owner,
    required this.watch,
    required this.onDeleted,
    required this.onClose,
  });

  final DaemonClient client;
  final String owner;
  final AgentWatch watch;
  final VoidCallback onDeleted;
  final void Function(BuildContext detailContext) onClose;

  @override
  State<_AgentWatchDetail> createState() => _AgentWatchDetailState();
}

class _AgentWatchDetailState extends State<_AgentWatchDetail> {
  List<AgentWatchEvent> _events = const [];
  String _script = '';
  String? _eventsError;
  String? _scriptError;
  bool _loading = true;
  bool _deleting = false;
  bool _confirmingDelete = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = widget.client;
    final eventsFuture = c
        .agentWatchEvents(widget.owner, widget.watch.id)
        .then<(List<AgentWatchEvent>, String?)>(
          (v) => (v, null),
          onError: (Object e) => (const <AgentWatchEvent>[], thrownText(e)),
        );
    final scriptFuture = c
        .agentWatchScript(widget.owner, widget.watch.id)
        .then<(String, String?)>(
          (v) => (v, null),
          onError: (Object e) => ('', thrownText(e)),
        );
    final results = await Future.wait<Object>([eventsFuture, scriptFuture]);
    if (!mounted) return;
    final (events, eventsErr) = results[0] as (List<AgentWatchEvent>, String?);
    final (script, scriptErr) = results[1] as (String, String?);
    setState(() {
      _events = events;
      _eventsError = eventsErr;
      _script = script;
      _scriptError = scriptErr;
      _loading = false;
    });
  }

  Future<void> _deleteWatch() async {
    if (!kMobile) {
      if (!_confirmingDelete) {
        setState(() => _confirmingDelete = true);
        return;
      }
      setState(() => _confirmingDelete = false);
    } else {
      final ok = await confirmAction(
        context,
        title: 'Delete ${widget.watch.name}?',
        body: 'This stops the watch and removes its script and event history.',
        confirmLabel: 'Delete',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _deleting = true);
    try {
      await widget.client.deleteAgentWatch(widget.owner, widget.watch.id);
      if (!mounted) return;
      widget.onDeleted();
      widget.onClose(context);
    } catch (e) {
      if (mounted) {
        setState(() => _deleting = false);
        toast(context, thrownText(e), danger: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.watch;
    final statusLabel = w.effectiveStatus;
    final statusColor = switch (statusLabel) {
      'running' => AppColors.ok,
      'error' => AppColors.danger,
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _panelLine('Status', _watchWord(statusLabel), color: statusColor),
        _panelLine('Mode', w.modeLabel),
        if (w.filter != null) _panelLine('Filter', w.filter!),
        if (w.quietStart != null && w.quietEnd != null)
          _panelLine('Quiet hours', '${w.quietStart} to ${w.quietEnd}'),
        _panelLine('Today', '${w.firesLastDay} of ${w.maxWakesPerDay} wakes'),
        if (w.lastRunAt != null) _panelLine('Last check', wakeWhen(w.lastRunAt!)),
        if (w.lastFiredAt != null)
          _panelLine('Last woke', wakeWhen(w.lastFiredAt!)),
        if (w.lastError != null)
          _panelLine('Error', w.lastError!,
              color: AppColors.danger, maxLines: 6),
        _panelDivider(),
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s6),
          child: Text('Recent events',
              style: sans(12,
                  weight: FontWeight.w500,
                  color: kMobile ? AppColors.fg3 : AppColors.fg2)),
        ),
        if (_loading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: S.s16),
            child: Center(
                child:
                    SizedBox(width: 18, height: 18, child: Spinner(size: 18))),
          )
        else ...[
          if (_eventsError != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: S.s4),
              child:
                  ErrorText(_eventsError!, style: sans(12, color: AppColors.danger)),
            )
          else if (_events.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: S.s4),
              child:
                  Text('No events yet.', style: sans(13, color: AppColors.fg3)),
            )
          else
            for (final e in _events) _eventRow(e),
          _panelDivider(),
          Padding(
            padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s6),
            child: Text('Script',
                style: sans(12,
                  weight: FontWeight.w500,
                  color: kMobile ? AppColors.fg3 : AppColors.fg2)),
          ),
          if (w.scriptPath.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s6),
              child:
                  Text(w.scriptPath, style: codeMono(11, color: AppColors.fg3)),
            ),
          if (_scriptError != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: S.s4),
              child:
                  ErrorText(_scriptError!, style: sans(12, color: AppColors.danger)),
            )
          else
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(S.s12),
              decoration: BoxDecoration(
                color: AppColors.canvas,
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: AppColors.border),
              ),
              child: SelectableText(
                _script.isEmpty ? '# Empty script' : _script,
                style: codeMono(12, height: 1.45, color: AppColors.fg2),
              ),
            ),
        ],
        SizedBox(height: S.s16),
        SizeEase(
          child: _confirmingDelete
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(R.md),
                  child: InlineConfirmStrip(
                    title: 'Delete ${widget.watch.name}?',
                    body:
                        'Stops the watch and removes its script and event history.',
                    confirmLabel: 'Delete',
                    onCancel: () {
                      if (mounted) setState(() => _confirmingDelete = false);
                    },
                    onConfirm: _deleteWatch,
                  ),
                )
              : Row(children: [
                  Btn('Delete', busy: _deleting,
                    variant: BtnVariant.danger,
                    small: true,
                    onTap: _deleteWatch,
                  ),
                ]),
        ),
      ],
    );
  }

  Widget _eventRow(AgentWatchEvent e) => Padding(
        padding: EdgeInsets.symmetric(horizontal: S.s4, vertical: S.s4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              _statusDot(e.kind),
              SizedBox(width: S.s8),
              Expanded(
                child: Text(_watchEventWord(e.kind),
                    style: sans(13, weight: W.label, color: AppColors.fg2)),
              ),
              if (e.at != null)
                Text(wakeWhen(e.at!), style: mono(11, color: AppColors.fg3)),
            ]),
            if (e.excerpt != null) ...[
              SizedBox(height: S.s4),
              Padding(
                padding: EdgeInsets.only(left: S.of(15)),
                child: Text(
                  e.excerpt!,
                  style: codeMono(12, height: 1.45, color: AppColors.fg3),
                ),
              ),
            ],
          ],
        ),
      );
}
