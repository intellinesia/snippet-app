import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../chat/chat_info.dart'
    show
        AgentPageButton,
        AgentPageCaption,
        AgentPageRow,
        DockedInfoNav,
        dockedPick,
        dockedPromptText;
import '../models.dart';
import '../platform.dart';
import '../inline_flow.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../wake_models.dart';
import '../widgets.dart';
import '../tap_detector.dart';

/// Wake schedule and keep-warm for one agent, in a popover on
/// desktop and a sheet on phones.
Future<void> showAgentWakeSettings(
  BuildContext context, {
  required DaemonClient client,
  required String owner,
  required String name,
  Offset? point,
  VoidCallback? onChanged,
}) {
  final nav = DockedInfoNav.maybeOf(context);
  if (nav != null) {
    final edit = AgentWakeEdit();
    nav.push(
        'Wakes and reporting',
        (_) => AgentWakePanel(
            client: client,
            owner: owner,
            name: name,
            onChanged: onChanged,
            edit: edit),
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
      client: client, owner: owner, name: name, onChanged: onChanged);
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

/// Overridden in tests so relative times stay stable.
@visibleForTesting
DateTime Function() wakeClock = DateTime.now;

String _clock(int unixSec) {
  final d = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
  final now = wakeClock();
  final hm =
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (d.year == now.year && d.month == now.month && d.day == now.day) {
    return 'today $hm';
  }
  final t = now.add(const Duration(days: 1));
  if (d.year == t.year && d.month == t.month && d.day == t.day) {
    return 'tomorrow $hm';
  }
  return '${d.day}/${d.month} $hm';
}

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
      _ => AppColors.fg4,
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
            child: Text(label, style: sans(13, color: AppColors.fg4))),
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
  });

  final DaemonClient client;
  final String owner;
  final String name;
  final VoidCallback? onChanged;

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

  /// The wake shown and edited; null is the owner's default wake.
  String? _name;
  WakeSchedule? _wake;
  List<GroupSummary> _groups = const [];
  String? _group;
  WakeLimits _wakeLimits = const WakeLimits();
  List<WakeRun> _runs = const [];
  List<TaskItem> _tasks = const [];
  List<AgentWatch> _watches = const [];
  KeepWarmEntry? _warm;
  KeepWarmLimits _warmLimits = const KeepWarmLimits();
  bool _loading = true;
  String? _error;

  bool _editing = false;
  bool _saving = false;
  bool _enabled = true;
  String _reportTo = 'lead';
  bool _onlyOnChange = true;
  final _schedule = TextEditingController();
  final _brief = TextEditingController();
  final _quietStart = TextEditingController();
  final _quietEnd = TextEditingController();
  final _taskId = TextEditingController();
  final _cap = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _schedule,
      _brief,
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
    try {
      final list = await c.wakes();
      final mine = _sorted(list.wakes.where((w) => w.owner == widget.owner));
      final runs = await c
          .wakeRuns(owner: widget.owner, limit: 20)
          .catchError((_) => <WakeRun>[]);
      final groups = await c
          .groups()
          .then((all) => [
                for (final g in all)
                  if (g.members.any((m) => m.id == widget.owner)) g
              ])
          .catchError((_) => <GroupSummary>[]);
      final warm = await c.keepWarmFor(widget.owner).catchError((_) => null);
      final lists = await Future.wait<Object?>([
        Future<Object?>.value(list.limits),
        c.keepWarm().then<Object?>((l) => l.limits).catchError((_) => null),
        c.tasks().then<Object?>((t) => t).catchError((_) => const <TaskItem>[]),
        c.agentWatches(widget.owner).catchError((_) => const <AgentWatch>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _wakes = mine;
        _wake = _pick(mine, _name);
        _name = _wake?.name;
        _groups = groups;
        _runs = runs;
        _warm = warm;
        _wakeLimits = lists[0] as WakeLimits? ?? _wakeLimits;
        _warmLimits = lists[1] as KeepWarmLimits? ?? _warmLimits;
        _tasks = lists[2] as List<TaskItem>? ?? const [];
        _watches = lists[3] as List<AgentWatch>? ?? const [];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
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
    if (mounted) toast(context, '$e', danger: true);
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
    setState(() => _saving = true);
    try {
      final wake = await widget.client.setWake(widget.owner, {
        if (_name != null) 'name': _name,
        'schedule': schedule,
        'brief': _brief.text.trim(),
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
    try {
      await widget.client.clearWake(widget.owner, name: _name);
      if (!mounted) return;
      setState(() {
        _wakes = [
          for (final w in _wakes)
            if (w.name != _name) w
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
      fallback: () => showAppMenu<String>(
        context,
        anchor: anchor,
        minWidth: 240,
        maxWidth: 320,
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
    if (_groups.isEmpty) return;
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
        minWidth: 240,
        maxWidth: 320,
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
        minWidth: 260,
        maxWidth: 340,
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

  Future<void> _setWarm(bool on) async {
    final before = _warm;
    try {
      final entry = await widget.client.setKeepWarm(widget.owner,
          enabled: on,
          intervalMinutes:
              before?.intervalMinutes == 0 ? null : before?.intervalMinutes,
          maxIdleHours:
              before?.maxIdleHours == 0 ? null : before?.maxIdleHours);
      if (mounted) setState(() => _warm = entry);
      widget.onChanged?.call();
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _pickWarmNumber(
      BuildContext anchor, bool interval, List<int> options) async {
    final w = _warm;
    if (w == null) return;
    final current = interval ? w.intervalMinutes : w.maxIdleHours;
    final heading = interval ? 'Ping every' : 'Stop after idle for';
    final picked = await dockedPick<int>(
      context,
      title: heading,
      options: [
        for (final o in options) (o, interval ? '$o min' : '$o h', 'repeat'),
      ],
      selected: current,
      fallback: () => showAppMenu<int>(
        context,
        anchor: anchor,
        minWidth: 200,
        maxWidth: 260,
        items: [
          appMenuHeading<int>(heading),
          for (final o in options)
            appMenuRow<int>(
                value: o,
                icon: 'repeat',
                label: interval ? '$o min' : '$o h',
                selected: o == current),
        ],
      ),
    );
    if (picked == null || picked == current) return;
    try {
      final entry = await widget.client.setKeepWarm(widget.owner,
          enabled: w.enabled,
          intervalMinutes: interval ? picked : w.intervalMinutes,
          maxIdleHours: interval ? w.maxIdleHours : picked);
      if (mounted) setState(() => _warm = entry);
    } catch (e) {
      _fail(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    widget.edit?._set(!_loading && !_editing, _wake != null, _startEdit);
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
        if (_error != null)
          Padding(
            padding: EdgeInsets.only(bottom: S.s8),
            child: Text(_error!, style: sans(12, color: AppColors.danger)),
          ),
        _wakeSection(),
        SizedBox(height: S.s8),
        _warmSection(),
        if (_watches.isNotEmpty) ...[
          _panelDivider(),
          _watchesSection(),
        ],
      ],
    ));
  }

  Widget _head(String text, {String? icon, Widget? trailing}) => Padding(
        padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s8),
        child: Row(children: [
          if (icon != null) ...[
            AppIcon(icon, size: 14, color: AppColors.fg3),
            SizedBox(width: S.s8),
          ],
          Expanded(
              child: Text(text,
                  style:
                      sans(13, weight: FontWeight.w600, color: AppColors.fg1))),
          if (trailing != null) trailing,
        ]),
      );

  Widget _actionLink(String label, VoidCallback onTap, {String? icon}) =>
      TapDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: S.s2, horizontal: S.s4),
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
          {Color? color, Key? key, bool edit = false}) =>
      SettingsRow(
        key: key,
        label: label,
        trailing: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: kMobile ? 200 : 240),
          child: Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: sans(kMobile ? 14 : 13, color: color ?? AppColors.fg3)),
        ),
        chevron: edit,
        onTap: edit ? _startEdit : null,
      );

  static const _reports = [
    ('lead', 'Lead', 'Summarised in its feed'),
    ('user', 'You', 'Sent as a notification'),
    ('task_room', 'Task room', 'Posted on a task'),
    ('group', 'Group', 'Posted in a group'),
    ('none', 'Nobody', 'Runs silently'),
  ];

  Widget _wakeSection() {
    final w = _wake;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.edit == null)
        _head('Wakes and reporting',
            icon: 'scheduled',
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
          child: Pills<String>(
            key: const ValueKey('wake-switcher'),
            items: [
              for (final x in _wakes) (x.name ?? '', x.name ?? 'Default'),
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
        SettingsGroup(children: [
          _line(
              'Schedule', w.scheduleText.isEmpty ? w.schedule : w.scheduleText,
              key: const ValueKey('wake-schedule'), edit: true),
          if (w.brief.isNotEmpty) _line('Brief', w.brief, edit: true),
          _line('Quiet hours', w.quietHours?.label ?? 'None', edit: true),
          _line('Reports to',
              '${_reportLabel(w.report)}${w.report.onlyOnChange ? ', only on change' : ''}',
              edit: true),
          _line(
              'Next',
              !w.enabled
                  ? 'Paused'
                  : w.queued
                      ? 'Queued behind the current goal'
                      : w.nextRunAt > 0
                          ? _clock(w.nextRunAt)
                          : 'Not scheduled',
              key: const ValueKey('wake-next')),
          _line(
              'Last',
              w.lastRunAt == null
                  ? 'Never run'
                  : '${_clock(w.lastRunAt!)}${w.lastStatus == null ? '' : ' · ${w.lastStatus}'}',
              color: w.lastError != null ? AppColors.danger : null),
          if (w.lastError != null)
            _line('Error', w.lastError!, color: AppColors.danger),
        ]),
        const AgentPageCaption('Report to'),
        SettingsGroup(children: [
          for (final (v, label, sub) in _reports)
            AgentPageRow(
              key: ValueKey('report-$v'),
              label: v == 'group' && w.report.to == 'group'
                  ? _reportLabel(w.report)
                  : label,
              subtitle: sub,
              checked: w.report.to == v,
              chevron: false,
              onTap: () => _setReport(v),
            ),
        ]),
        SettingsGroup(children: [
          AgentPageRow(
            label: 'Wake enabled',
            subtitle: [
              if (w.setBy.isNotEmpty) 'Set by ${w.setBy}',
              '${w.runsLastDay} of ${w.maxRunsPerDay} runs today',
            ].join(' · '),
            trailing: SettingsSwitch(value: w.enabled, onChanged: _toggleWake),
            onTap: () => _toggleWake(!w.enabled),
          ),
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
            child: Text(
                r.summary == null ? r.status : '${r.status}: ${r.summary}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: sans(13, color: AppColors.fg2)),
          ),
          SizedBox(width: S.s8),
          Text(wakeWhen(r.firedAt), style: mono(11, color: AppColors.fg4)),
        ]),
      );

  Widget _form() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppField(
          label: 'Schedule',
          controller: _schedule,
          mono: true,
          hint: 'every 30m, daily 09:00, weekdays 09:00, mon,thu 18:00',
          helper:
              'Shortest interval ${_wakeLimits.minAgentIntervalSecs ~/ 60} minutes. Times are in your time zone.'),
      SizedBox(height: S.s12),
      AppField(
          label: 'Brief',
          controller: _brief,
          minLines: 2,
          maxLines: 5,
          hint: 'What to do on each wake'),
      SizedBox(height: S.s12),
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
      SizedBox(height: S.s12),
      Builder(
        builder: (ctx) => ListRow(
          title: 'Report to',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(WakeReport.labelFor(_reportTo),
                style: sans(13, color: AppColors.fg3)),
            SizedBox(width: S.s6),
            AppIcon('chevron-down', size: 15, color: AppColors.fg4),
          ]),
          onTap: () => _pickReport(ctx),
        ),
      ),
      Reveal(
        show: _reportTo == 'task_room',
        child: Padding(
          padding: EdgeInsets.only(top: S.s4),
          child: Builder(
            builder: (ctx) => ListRow(
              title: 'Task',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    _selectedTaskLabel(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13,
                        color: _taskId.text.trim().isEmpty
                            ? AppColors.fg4
                            : AppColors.fg2),
                  ),
                ),
                SizedBox(width: S.s6),
                AppIcon('chevron-down', size: 15, color: AppColors.fg4),
              ]),
              onTap: () => _pickTask(ctx),
            ),
          ),
        ),
      ),
      Reveal(
        show: _reportTo == 'group',
        child: Padding(
          padding: EdgeInsets.only(top: S.s4),
          child: Builder(
            builder: (ctx) => ListRow(
              title: 'Group',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    _selectedGroupLabel(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13,
                        color: _group == null ? AppColors.fg4 : AppColors.fg2),
                  ),
                ),
                SizedBox(width: S.s6),
                AppIcon('chevron-down', size: 15, color: AppColors.fg4),
              ]),
              onTap: () => _pickGroup(ctx),
            ),
          ),
        ),
      ),
      SizedBox(height: S.s8),
      AppToggle(
          flat: true,
          on: _onlyOnChange,
          onChanged: (v) => setState(() => _onlyOnChange = v),
          label: 'Report only on change',
          sub: 'Skip reports when nothing is new'),
      SizedBox(height: S.s4),
      AppToggle(
          flat: true,
          on: _enabled,
          onChanged: (v) => setState(() => _enabled = v),
          label: 'Enabled'),
      SizedBox(height: S.s12),
      AppField(
          label: 'Runs per day',
          controller: _cap,
          mono: true,
          keyboardType: TextInputType.number,
          helper: 'Up to ${_wakeLimits.maxRunsPerDayUser}'),
      SizedBox(height: S.s12),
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
        Btn(_saving ? 'Saving' : 'Save',
            small: true, disabled: _saving, onTap: _save),
      ]),
    ]);
  }

  Widget _warmSection() {
    final w = _warm;
    final on = w?.enabled ?? false;
    final reason = w?.reason;
    final ints = {
      for (final m in [
        _warmLimits.minIntervalMinutes,
        _warmLimits.defaultIntervalMinutes,
        5,
        10,
        15,
        30,
        _warmLimits.maxIntervalMinutes
      ])
        if (m >= _warmLimits.minIntervalMinutes &&
            m <= _warmLimits.maxIntervalMinutes)
          m
    }.toList()
      ..sort();
    final idles = {
      for (final h in [
        1,
        _warmLimits.defaultMaxIdleHours,
        4,
        8,
        _warmLimits.maxIdleHoursCeiling
      ])
        if (h >= 1 && h <= _warmLimits.maxIdleHoursCeiling) h
    }.toList()
      ..sort();
    final statusText = reason ??
        (w?.lastWarmAt != null
            ? 'Warmed ${wakeWhen(w!.lastWarmAt!)}${w.lastCacheReadTokens == null ? '' : ', ${tokensLabel(w.lastCacheReadTokens!)} tokens read from cache'}.'
            : 'Most providers cannot be warmed. If this one cannot, the reason appears here.');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const AgentPageCaption('Keep warm'),
      SettingsGroup(children: [
        AgentPageRow(
          label: 'Keep prompt cache warm',
          subtitle:
              'Pings the idle session so its cached prefix is not re-billed',
          trailing: SettingsSwitch(value: on, onChanged: _setWarm),
          onTap: () => _setWarm(!on),
        ),
        if (w != null && on) ...[
          Builder(
            builder: (ctx) => AgentPageRow(
              label: 'Ping every',
              value: '${w.intervalMinutes} min',
              valueMono: true,
              onTap: () => _pickWarmNumber(ctx, true, ints),
            ),
          ),
          Builder(
            builder: (ctx) => AgentPageRow(
              label: 'Stop after idle for',
              value: '${w.maxIdleHours} h',
              valueMono: true,
              onTap: () => _pickWarmNumber(ctx, false, idles),
            ),
          ),
        ],
      ]),
      Padding(
        key: const ValueKey('warm-reason'),
        padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s8),
        child: Text(
          statusText,
          style: sans(12,
              color: reason != null ? AppColors.fg2 : AppColors.fg4,
              height: 1.4),
        ),
      ),
    ]);
  }

  Widget _watchesSection() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _head('Watches', icon: 'eye'),
        for (final w in _watches) _watchRow(w),
      ]);

  Widget _watchRow(AgentWatch w) {
    final statusLabel = w.effectiveStatus;
    final sub = [
      w.modeLabel,
      statusLabel,
      if (w.lastFiredAt != null) 'fired ${wakeWhen(w.lastFiredAt!)}',
    ].join(' · ');
    return Builder(
      builder: (ctx) => ListRow(
        key: ValueKey('watch-${w.id}'),
        title: w.name,
        subtitle: sub,
        leading: _statusDot(statusLabel),
        trailing: AppSwitch(
          on: w.enabled,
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
          onError: (Object e) => (const <AgentWatchEvent>[], '$e'),
        );
    final scriptFuture = c
        .agentWatchScript(widget.owner, widget.watch.id)
        .then<(String, String?)>(
          (v) => (v, null),
          onError: (Object e) => ('', '$e'),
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
        toast(context, '$e', danger: true);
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
        _panelLine('Status', statusLabel, color: statusColor),
        _panelLine('Mode', w.modeLabel),
        if (w.filter != null) _panelLine('Filter', w.filter!),
        if (w.quietStart != null && w.quietEnd != null)
          _panelLine('Quiet hours', '${w.quietStart} to ${w.quietEnd}'),
        _panelLine('Today', '${w.firesLastDay} of ${w.maxWakesPerDay} wakes'),
        if (w.lastRunAt != null) _panelLine('Last run', wakeWhen(w.lastRunAt!)),
        if (w.lastFiredAt != null)
          _panelLine('Last fired', wakeWhen(w.lastFiredAt!)),
        if (w.lastError != null)
          _panelLine('Error', w.lastError!,
              color: AppColors.danger, maxLines: 6),
        _panelDivider(),
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s6),
          child: Text('Recent events',
              style: sans(12, weight: FontWeight.w600, color: AppColors.fg3)),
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
                  Text(_eventsError!, style: sans(12, color: AppColors.danger)),
            )
          else if (_events.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: S.s4),
              child:
                  Text('No events yet.', style: sans(13, color: AppColors.fg4)),
            )
          else
            for (final e in _events) _eventRow(e),
          _panelDivider(),
          Padding(
            padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s6),
            child: Text('Script',
                style: sans(12, weight: FontWeight.w600, color: AppColors.fg3)),
          ),
          if (w.scriptPath.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s6),
              child:
                  Text(w.scriptPath, style: codeMono(11, color: AppColors.fg4)),
            ),
          if (_scriptError != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: S.s4),
              child:
                  Text(_scriptError!, style: sans(12, color: AppColors.danger)),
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
                    body: 'Stops the watch and removes its script and event history.',
                    confirmLabel: 'Delete',
                    onCancel: () {
                      if (mounted) setState(() => _confirmingDelete = false);
                    },
                    onConfirm: _deleteWatch,
                  ),
                )
              : Row(children: [
                  Btn(
                    _deleting ? 'Deleting' : 'Delete',
                    variant: BtnVariant.danger,
                    small: true,
                    disabled: _deleting,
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
                child: Text(e.kind,
                    style: sans(13, weight: W.label, color: AppColors.fg2)),
              ),
              if (e.at != null)
                Text(wakeWhen(e.at!), style: mono(11, color: AppColors.fg4)),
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
