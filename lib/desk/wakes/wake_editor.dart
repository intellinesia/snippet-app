import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models.dart' show CoordinationAgent, GroupSummary, TaskItem;
import '../../plain_error.dart';
import '../../screens/agent_wake_panel.dart' show wakeNameSlug;
import '../../text_size.dart';
import '../../theme.dart';
import '../../wake_models.dart';
import '../../widgets.dart';
import '../desk_confirm.dart';
import '../desk_lines.dart';
import '../desk_press.dart';
import '../desk_rail.dart' show deskFocusRing;
import '../reader/reader_header.dart';
import 'wake_reader.dart' show wakeReportRule;
import 'wake_when.dart';
import 'wakes_model.dart';

/// Changes a wake, or makes one when [wake] is null, in the reader's place.
class WakeEditor extends StatefulWidget {
  const WakeEditor({
    super.key,
    required this.model,
    this.wake,
    this.title = '',
    this.owner,
    this.dialog = false,
    required this.onDone,
  });

  /// Who a new wake is for, when it starts from an agent.
  final String? owner;

  /// Desktop: drawn as a dialog over the page, not in the reader's place.
  final bool dialog;

  final WakesModel model;
  final WakeSchedule? wake;

  /// What the wake is called on its page.
  final String title;

  /// Called with the saved wake, or null when nothing was saved.
  final void Function(WakeSchedule? saved) onDone;

  @override
  State<WakeEditor> createState() => _WakeEditorState();
}

class _WakeEditorState extends State<WakeEditor> {
  late String _owner = widget.wake?.owner ?? widget.owner ?? 'lead';
  late WakeWhen _when = WakeWhen.parse(
      widget.wake?.editableSchedule ?? 'weekdays 09:00');
  late final _name = TextEditingController();
  late final _value = TextEditingController(text: _when.value);
  late final _brief = TextEditingController(text: widget.wake?.brief);
  late final _plan = TextEditingController(text: widget.wake?.planPath);
  late final _from =
      TextEditingController(text: widget.wake?.quietHours?.start);
  late final _until = TextEditingController(text: widget.wake?.quietHours?.end);
  late final _cap = TextEditingController(
      text: '${widget.wake?.maxRunsPerDay ?? _limits.defaultMaxRunsPerDay}');
  late WakeReport _report = widget.wake?.report ?? const WakeReport();
  bool _ownQuiet = false;
  bool _saving = false;

  /// Why the last save failed.
  String? _refused;
  List<TaskItem> _tasks = const [];
  List<GroupSummary> _groups = const [];

  /// Fields left or tried to save, so their errors show.
  final _seen = <String>{};
  late final _nodes = {
    for (final id in _order) id: FocusNode(debugLabel: 'wake $id')
  };
  static const _order = ['name', 'when', 'from', 'until', 'cap', 'target'];
  late final String _before = _snapshot();

  WakeLimits get _limits => widget.model.book?.limits ?? const WakeLimits();
  bool get _new => widget.wake == null;

  @override
  void initState() {
    super.initState();
    _before;
    for (final MapEntry(key: id, value: node) in _nodes.entries) {
      node.addListener(() {
        if (!node.hasFocus && mounted && _touched.contains(id)) {
          setState(() => _seen.add(id));
        }
      });
    }
    for (final c in [_name, _value, _from, _until, _cap]) {
      c.addListener(() => setState(() {}));
    }
    _loadTargets();
    // A dialog starts in its first field.
    if (widget.dialog) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _nodes[_new ? 'name' : 'when']?.requestFocus();
      });
    }
  }

  final _touched = <String>{};

  Future<void> _loadTargets() async {
    final c = widget.model.client;
    final (tasks, groups) = await (
      c.tasks().then((v) => v, onError: (_) => const <TaskItem>[]),
      c.groups().then((v) => v, onError: (_) => const <GroupSummary>[]),
    ).wait;
    if (mounted) {
      setState(() {
        _tasks = tasks;
        _groups = groups;
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _value, _brief, _plan, _from, _until, _cap]) {
      c.dispose();
    }
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  String _snapshot() => [
        _owner,
        _name.text,
        _when.label,
        _value.text,
        _brief.text,
        _plan.text,
        _from.text,
        _until.text,
        _cap.text,
        _report.toJson(),
      ].join('\n');

  WakeWhen get _now => _when.withValue(_value.text);
  bool get _quiet => _from.text.trim().isNotEmpty || _until.text.trim().isNotEmpty;

  String? _problem(String id) {
    switch (id) {
      case 'name' when _new:
        final slug = wakeNameSlug(_name.text);
        final who = widget.model.ownerName(_owner);
        final theirs = [
          for (final w in widget.model.book?.every ?? const <WakeSchedule>[])
            if (w.owner == _owner && !w.legacy) w.name ?? ''
        ];
        if (!theirs.contains(slug)) return null;
        // Saving would write over the wake that has this name.
        return slug.isEmpty
            ? '$who already has a wake, so name this one.'
            : '$who already has a wake with this name.';
      case 'when':
        return _now.problem(minMinutes: _limits.minUserIntervalSecs ~/ 60);
      case 'from' when _quiet || _ownQuiet:
        return clockTime(_from.text) == null ? badTime : null;
      case 'until' when _quiet || _ownQuiet:
        return clockTime(_until.text) == null ? badTime : null;
      case 'cap':
        final n = int.tryParse(_cap.text.trim());
        final most = _limits.maxRunsPerDayUser;
        return n == null || n < 1 || n > most
            ? 'Use a number from 1 to $most.'
            : null;
      case 'target' when _report.to == 'task_room' && _report.taskId == null:
        return 'Choose a task.';
      case 'target' when _report.to == 'group' && _report.group == null:
        return 'Choose a group.';
    }
    return null;
  }

  String? _shown(String id) => _seen.contains(id) ? _problem(id) : null;

  Future<void> _save() async {
    if (_saving) return;
    final wrong = _order.where((id) => _problem(id) != null).firstOrNull;
    if (wrong != null) {
      setState(() => _seen.addAll(_order));
      _nodes[wrong]!.requestFocus();
      return;
    }
    final w = widget.wake;
    final slug = _new ? wakeNameSlug(_name.text) : w!.name ?? '';
    final who = widget.model.ownerName(_owner);
    setState(() {
      _saving = true;
      _refused = null;
    });
    try {
      final saved = await widget.model.client.setWake(_owner, {
        if (slug.isNotEmpty) 'name': slug,
        'schedule': _now.schedule,
        'brief': _brief.text.trim(),
        if (w?.planPath != null) 'plan_path': _plan.text.trim(),
        'title': _new
            ? (slug.isEmpty ? 'Wake $who' : _name.text.trim())
            : w!.title.isNotEmpty
                ? w.title
                : 'Wake $who',
        'enabled': w?.enabled ?? true,
        'quiet_start': _quiet ? clockTime(_from.text) : '',
        'quiet_end': _quiet ? clockTime(_until.text) : '',
        'report': _report.toJson(),
        'max_runs_per_day': int.parse(_cap.text.trim()),
      });
      await widget.model.refresh();
      if (mounted) widget.onDone(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _refused = "Couldn't save. ${thrownText(e)}";
      });
    }
  }

  Future<void> _leave() async {
    if (_saving) return;
    if (_snapshot() != _before) {
      final drop = await confirmDesk(context,
          title: _new ? 'Discard this wake?' : 'Discard your changes?',
          keep: 'Keep editing',
          act: 'Discard');
      if (!drop || !mounted) return;
    }
    widget.onDone(null);
  }

  Future<T?> _pick<T>(BuildContext anchor, List<(T, String)> options,
          {T? selected}) =>
      showAppMenu<T>(anchor, anchor: anchor, below: true, items: [
        for (final (value, label) in options)
          appMenuItem(value: value, label: label, selected: value == selected),
      ]);

  Future<void> _pickWhen(BuildContext anchor) async {
    const time = '09:00';
    final options = [
      const WakeWhen(WakeRepeat.days, days: WakeWhen.weekdays),
      const WakeWhen(WakeRepeat.days, days: WakeWhen.everyDay),
      for (var d = 1; d <= 7; d++) WakeWhen(WakeRepeat.days, days: [d]),
      if (_when.repeat == WakeRepeat.days &&
          _when.days.length > 1 &&
          _when.days.length < 7 &&
          _when.label != 'Weekdays')
        _when,
      const WakeWhen(WakeRepeat.every),
      const WakeWhen(WakeRepeat.custom),
    ];
    final to = await _pick(anchor, [for (final o in options) (o.label, o.label)],
        selected: _when.label);
    if (to == null || !mounted || to == _when.label) return;
    final next = options.firstWhere((o) => o.label == to);
    // A valid time carries over; a custom schedule starts from what was set.
    final value = switch (next.repeat) {
      WakeRepeat.days => clockTime(_value.text) ?? time,
      WakeRepeat.every => '60',
      WakeRepeat.custom =>
        _now.problem(minMinutes: 1) == null ? _now.schedule : '',
    };
    setState(() {
      _when = next;
      _value.text = value;
      _seen.remove('when');
    });
  }

  Future<void> _pickQuiet(BuildContext anchor) async {
    const usual = ['21:00 to 07:00', '22:00 to 07:00'];
    final now = _quiet && !_ownQuiet ? '${_from.text} to ${_until.text}' : null;
    final to = await _pick(anchor, [
      ('', 'None'),
      for (final q in {...usual, if (now != null) now}) (q, q),
      ('own', 'Other hours'),
    ], selected: _ownQuiet ? 'own' : now ?? '');
    if (to == null || !mounted) return;
    setState(() {
      _ownQuiet = to == 'own';
      if (_ownQuiet) return;
      final parts = to.isEmpty ? const ['', ''] : to.split(' to ');
      _from.text = parts.first;
      _until.text = parts.last;
    });
  }

  Future<void> _pickTarget(BuildContext anchor) async {
    final task = _report.to == 'task_room';
    final options = task
        ? [
            for (final t in _tasks)
              if (!t.status.isTerminal || t.id == _report.taskId)
                (t.id, t.title.isEmpty ? 'Untitled task' : t.title)
          ]
        : [
            for (final g in _groups)
              if (g.members.any((m) => m.id == _owner) || g.id == _report.group)
                (g.id, g.title.isEmpty ? 'Untitled group' : g.title)
          ];
    if (options.isEmpty) {
      toast(context, task ? 'No open tasks' : 'Not in any group');
      return;
    }
    final to = await _pick(anchor, options,
        selected: task ? _report.taskId : _report.group);
    if (to == null || !mounted) return;
    setState(() => _report = WakeReport(
        to: _report.to,
        taskId: task ? to : null,
        group: task ? null : to,
        onlyOnChange: _report.onlyOnChange));
  }

  String get _targetLabel {
    if (_report.to == 'task_room') {
      final t = _tasks.where((t) => t.id == _report.taskId).firstOrNull;
      return _report.taskId == null
          ? 'Choose a task'
          : t == null || t.title.isEmpty
              ? 'A task'
              : t.title;
    }
    final g = _groups.where((g) => g.id == _report.group).firstOrNull;
    return _report.group == null
        ? 'Choose a group'
        : g == null || g.title.isEmpty
            ? 'A group'
            : g.title;
  }

  Widget _drop(String label, String value,
          void Function(BuildContext anchor)? onTap,
          {Key? key, FocusNode? node}) =>
      onTap == null
          ? _box(child: Text(value, style: deskLineText()))
          : Builder(
              builder: (anchor) => DeskPress(
                key: key,
                label: '$label, $value',
                focusNode: node,
                onTap: () => onTap(anchor),
                builder: (_, state) => _box(
                  ring: state.focus,
                  child: Row(children: [
                    Expanded(
                        child: Text(value,
                            maxLines: largeDesktopText(context) ? 3 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: deskLineText())),
                    const SizedBox(width: 8),
                    AppIcon('chevron-down', size: 16, color: AppColors.fg1),
                  ]),
                ),
              ),
            );

  Widget _box({required Widget child, bool ring = false}) => Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
            color: AppColors.bg, borderRadius: BorderRadius.circular(7)),
        foregroundDecoration: deskFocusRing(ring, 7, outside: true),
        child: child,
      );

  Widget _field(TextEditingController c, String label,
      {String? id, Key? key, String? hint, String? unit, bool long = false}) {
    final node = id == null ? null : _nodes[id];
    return _Field(
      key: key,
      controller: c,
      focusNode: node,
      label: label,
      error: id == null ? null : _shown(id),
      hint: hint,
      unit: unit,
      long: long,
      // In a dialog, Enter in a one-line field saves, as its button does.
      onSubmit: widget.dialog && !long ? _save : null,
      box: (child, ring) => _box(child: child, ring: ring),
      onChanged: () {
        if (id != null) _touched.add(id);
      },
    );
  }

  Widget _note(String text, {bool bad = false}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Semantics(
          liveRegion: bad,
          child: Text(text,
              style: deskLineText(
                  color: bad ? AppColors.danger : AppColors.fg3)),
        ),
      );

  Widget _under(String id) => switch (_shown(id)) {
        final text? => _note(text, bad: true),
        _ => const SizedBox.shrink(),
      };

  Widget _whenField() {
    final pick = _drop('When', _when.label, _pickWhen,
        key: const Key('wake-when'));
    if (_when.repeat == WakeRepeat.custom) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        pick,
        const SizedBox(height: 8),
        _field(_value, 'Schedule', id: 'when', key: const Key('wake-value')),
      ]);
    }
    final every = _when.repeat == WakeRepeat.every;
    return Row(children: [
      Expanded(child: pick),
      const SizedBox(width: 12),
      SizedBox(
        width: scaledChrome(context, 104),
        child: _field(_value, every ? 'Minutes between runs' : 'Time',
            id: 'when',
            key: const Key('wake-value'),
            unit: every ? 'min' : null),
      ),
    ]);
  }

  /// A limit and its field, on one line while there is room.
  Widget _limit(String label, Widget field) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: DeskFact(label, child: field),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final when = _shown('when');
    final own = _ownQuiet;
    final agents = widget.model.agents ?? const <CoordinationAgent>[];
    final name = widget.title;
    final title = _new
        ? 'New wake'
        : name.isEmpty
            ? 'Edit wake'
            : 'Edit ${_lower(name)}';
    final fields = <Widget>[
                        const DeskFactLabel('Agent'),
                        _drop(
                            'Agent',
                            widget.model.ownerName(_owner),
                            // The service cannot move a wake to another agent.
                            !_new
                                ? null
                                : (anchor) async {
                                    final to = await _pick(
                                        anchor,
                                        [
                                          ('lead', 'Lead'),
                                          for (final a in agents)
                                            if (a.id != 'lead')
                                              (a.id, a.humanName),
                                        ],
                                        selected: _owner);
                                    if (to == null || !mounted) return;
                                    setState(() {
                                      _owner = to;
                                      if (_report.to == 'group') {
                                        _report = WakeReport(
                                            to: 'group',
                                            onlyOnChange:
                                                _report.onlyOnChange);
                                      }
                                    });
                                  },
                            key: const Key('wake-agent')),
                        if (_new) ...[
                          const DeskFactLabel('Name'),
                          _field(_name, 'Name',
                              id: 'name',
                              key: const Key('wake-name'),
                              hint: 'For example, morning report'),
                          _under('name'),
                        ],
                        const DeskFactLabel('When'),
                        _whenField(),
                        _note(when ?? _now.words(wakeClock()),
                            bad: when != null),
                        const DeskFactLabel('Brief'),
                        _field(_brief, 'Brief',
                            key: const Key('wake-brief'),
                            hint: 'What to do on each wake',
                            long: true),
                        if (widget.wake?.planPath != null) ...[
                          const DeskFactLabel('Plan file'),
                          _field(_plan, 'Plan file'),
                        ],
                        const DeskFactLabel('Limits'),
                        _limit(
                            'Quiet hours',
                            _drop(
                                'Quiet hours',
                                own
                                    ? 'Other hours'
                                    : _quiet
                                        ? '${_from.text} to ${_until.text}'
                                        : 'None',
                                _pickQuiet,
                                key: const Key('wake-quiet'))),
                        if (own) ...[
                          _limit(
                              'From',
                              _field(_from, 'Quiet from',
                                  id: 'from', key: const Key('wake-from'))),
                          _under('from'),
                          _limit(
                              'Until',
                              _field(_until, 'Quiet until',
                                  id: 'until', key: const Key('wake-until'))),
                          _under('until'),
                        ],
                        _limit(
                            'Runs per day',
                            _field(_cap, 'Runs per day',
                                id: 'cap', key: const Key('wake-cap'))),
                        _under('cap'),
                        _limit(
                            'Report',
                            _drop(
                                'Report', wakeReportRule(_report.onlyOnChange),
                                (anchor) async {
                              final to = await _pick(
                                  anchor,
                                  [
                                    for (final v in [true, false])
                                      (v, wakeReportRule(v))
                                  ],
                                  selected: _report.onlyOnChange);
                              if (to == null || !mounted) return;
                              setState(() => _report = WakeReport(
                                  to: _report.to,
                                  taskId: _report.taskId,
                                  group: _report.group,
                                  onlyOnChange: to));
                            }, key: const Key('wake-report-rule'))),
                        _limit(
                            'Report to',
                            _drop('Report to', _report.label, (anchor) async {
                              final to = await _pick(
                                  anchor,
                                  [
                                    for (final v in const [
                                      'lead',
                                      'user',
                                      'task_room',
                                      'group',
                                      'none'
                                    ])
                                      (v, WakeReport.labelFor(v))
                                  ],
                                  selected: _report.to);
                              if (to == null || !mounted || to == _report.to) {
                                return;
                              }
                              setState(() {
                                _seen.remove('target');
                                _report = WakeReport(
                                    to: to, onlyOnChange: _report.onlyOnChange);
                              });
                            }, key: const Key('wake-report-to'))),
                        if (const {'task_room', 'group'}
                            .contains(_report.to)) ...[
                          _limit(
                              _report.to == 'group' ? 'Group' : 'Task',
                              _drop(_report.to == 'group' ? 'Group' : 'Task',
                                  _targetLabel, _pickTarget,
                                  key: const Key('wake-target'),
                                  node: _nodes['target'])),
                          _under('target'),
                        ],
    ];
    final refused = switch (_refused) {
      final reason? => Semantics(
          liveRegion: true,
          child: DeskLineNote(reason,
              leading:
                  AppIcon('alert-circle', size: 15, color: AppColors.danger),
              action: DeskAct('Retry', onTap: _save)),
        ),
      null => null,
    };
    if (widget.dialog) return _dialog(title, fields, refused);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _leave},
      child: FocusTraversalGroup(
        child: Column(
          key: const Key('wake-editor'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReaderHeader(
              leading: [
                ReaderIconButton('back',
                    key: const Key('wake-edit-back'),
                    iconSize: 17,
                    tooltip: 'Back to the wake',
                    onTap: _leave),
              ],
              title: title,
              actions: [
                DeskAct(_saving ? 'Saving' : 'Save',
                    key: const Key('wake-save'),
                    primary: true,
                    onTap: _saving ? null : _save),
              ],
            ),
            if (refused != null)
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 736),
                  child: refused,
                ),
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 704),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: fields,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Desktop: the same fields in a dialog over the page. Escape, a click
  /// outside and Cancel all ask first when something was typed.
  Widget _dialog(String title, List<Widget> fields, Widget? refused) =>
      CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _leave},
        // Its own focus scope: when the pressed Save turns off while it
        // saves, focus falls back here, so Escape still reaches the dialog.
        child: FocusScope(
          autofocus: true,
          child: DeskDialog(
          label: title,
          onOutside: _leave,
          maxWidth: 560,
          child: FocusTraversalGroup(
            child: Column(
              key: const Key('wake-editor'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 2),
                  child: Semantics(
                    header: true,
                    child: Text(title,
                        key: const Key('wake-dialog-title'),
                        style: sans(16,
                            height: 22 / 16,
                            weight: W.label,
                            color: AppColors.fg1)),
                  ),
                ),
                // Always in the column, so the fields under it keep their
                // place, and the keyboard its field, when a save is refused.
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: refused ?? const SizedBox.shrink(),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: fields,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 16,
                    runSpacing: 10,
                    children: [
                      DeskAct('Cancel',
                          key: const Key('wake-cancel'), onTap: _leave),
                      DeskAct(
                          _saving
                              ? (_new ? 'Creating' : 'Saving')
                              : (_new ? 'Create wake' : 'Save'),
                          key: const Key('wake-save'),
                          primary: true,
                          onTap: _saving ? null : _save),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      );

  /// "Morning report" inside a title, but "CSV check" and "Lead" as they are.
  static String _lower(String name) =>
      name.length > 1 && name.contains(' ') && name[1] == name[1].toLowerCase()
          ? '${name[0].toLowerCase()}${name.substring(1)}'
          : name;
}

class _Field extends StatefulWidget {
  const _Field({
    super.key,
    required this.controller,
    required this.label,
    required this.box,
    required this.onChanged,
    this.focusNode,
    this.error,
    this.hint,
    this.unit,
    this.long = false,
    this.onSubmit,
  });
  final VoidCallback? onSubmit;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String label;
  final String? error;
  final String? hint;
  final String? unit;
  final bool long;
  final Widget Function(Widget child, bool ring) box;
  final VoidCallback onChanged;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final field = TextField(
      controller: w.controller,
      focusNode: w.focusNode,
      minLines: w.long ? 2 : 1,
      maxLines: w.long ? null : 1,
      onChanged: (_) => w.onChanged(),
      onSubmitted: w.onSubmit == null ? null : (_) => w.onSubmit!(),
      cursorColor: AppColors.accent,
      style: deskLineText(),
      decoration: InputDecoration(
        isCollapsed: true,
        border: InputBorder.none,
        hintText: w.hint,
        hintStyle: deskLineText(color: AppColors.fg3),
      ),
    );
    return Semantics(
      label: w.error == null ? w.label : '${w.label}, ${w.error}',
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (v) => setState(() => _focus = v),
        child: w.box(
            w.unit == null
                ? field
                : Row(children: [
                    Expanded(child: field),
                    Text(w.unit!, style: deskLineText(color: AppColors.fg3)),
                  ]),
            _focus),
      ),
    );
  }
}
