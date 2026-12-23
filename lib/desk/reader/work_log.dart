import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';

import '../../app_activity.dart';
import '../../chat/model/step.dart';
import '../../desk_tokens.dart';
import '../../keyboard_moves.dart';
import '../../panel.dart';
import '../../screens/file_changes.dart' show FileChangesScreen;
import '../../theme.dart';
import '../../tool_activity.dart';
import '../../tool_views.dart';
import '../../transcript.dart' show DenseToolRow;
import '../../widgets.dart';
import '../desk_rail.dart' show deskFocusRing;
import 'step_page.dart';

/// What a work log needs from the screen around it.
class WorkLogScope extends InheritedWidget {
  const WorkLogScope(
      {super.key, this.onOpenFile, this.onLeave, required super.child});

  final void Function(String path)? onOpenFile;

  /// Escape on a row: back to the composer.
  final VoidCallback? onLeave;

  static WorkLogScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkLogScope>();

  @override
  bool updateShouldNotify(WorkLogScope old) =>
      (onOpenFile == null) != (old.onOpenFile == null);
}

/// How a step ended, in the order the checks must run.
enum WorkState { waiting, denied, stopped, skipped, running, unknown, failed, done }

WorkState workState(ToolStep s, {required bool live}) {
  if (s.mark == StepMark.waiting && s.running) return WorkState.waiting;
  if (s.mark == StepMark.denied) return WorkState.denied;
  if (stepStopped(s)) return WorkState.stopped;
  if (s.skipped) return WorkState.skipped;
  if (s.running) return live ? WorkState.running : WorkState.unknown;
  return stepFailed(s) ? WorkState.failed : WorkState.done;
}

class WorkRow {
  const WorkRow({
    required this.id,
    required this.state,
    required this.icon,
    required this.verb,
    required this.step,
    this.object = '',
    this.files = const [],
    this.facts = const [],
    this.changes = const [],
    this.wholeObject = false,
  });

  final String id;
  final WorkState state;
  final String icon;
  final String verb;
  final ToolStep step;

  /// The path, command or query.
  final String object;

  /// Files read, each of which opens; used in place of [object].
  final List<String> files;
  final List<String> facts;

  /// One file's changes, for an edit.
  final List<Map> changes;

  /// Shows [object] in full instead of its first three lines.
  final bool wholeObject;

  bool get isCommand => toolBaseName(step.tool) == 'bash';
  String get subject =>
      files.isEmpty ? object : files.map(fileNameOf).join(', ');
}

String fileNameOf(String path) =>
    path.split('/').lastWhere((p) => p.isNotEmpty, orElse: () => path);

/// An absolute path keeps its folder and name; a relative one is already short.
String _shortPath(String path) {
  if (!path.startsWith('/')) return path;
  final parts = path.split('/').where((p) => p.isNotEmpty).toList();
  return parts.length <= 2 ? path : parts.sublist(parts.length - 2).join('/');
}

String _clock(Duration d) {
  final s = d.inSeconds;
  if (s < 60) return '${s}s';
  final m = d.inMinutes;
  if (m < 60) return s % 60 == 0 ? '${m}m' : '${m}m ${s % 60}s';
  return '${d.inHours}h ${m % 60}m';
}

String? _took(ToolStep s) {
  final from = s.startMs, to = s.endMs;
  if (from == null || to == null || to - from < 1000) return null;
  return _clock(Duration(milliseconds: to - from));
}

const _readTools = {'read_file', 'view_file', 'view_image', 'list_dir'};
const _searchTools = {
  'search_content',
  'grep_search',
  'find_by_name',
  'glob'
};

String? _readPath(ToolStep s) {
  final a = s.args;
  if (a is! Map || !_readTools.contains(toolBaseName(s.tool))) return null;
  final p = '${a['path'] ?? a['AbsolutePath'] ?? a['DirectoryPath'] ?? ''}';
  return p.trim().isEmpty ? null : p.trim();
}

String? _readRange(ToolStep s) {
  final a = s.args as Map;
  int? at(String a1, String a2) =>
      ((a[a1] ?? a[a2]) as Object?) is num ? ((a[a1] ?? a[a2]) as num).toInt() : null;
  final from = at('offset', 'start_line');
  final limit = at('limit', '');
  final to = at('end_line', 'EndLine') ??
      (from != null && limit != null ? from + limit - 1 : null);
  return from == null || to == null || to < from ? null : 'lines $from to $to';
}

/// The steps of a run as rows, in the order they happened. Only neighbouring
/// reads share a row; one that failed keeps its own.
List<WorkRow> workRows(List<(String, ToolStep)> steps, {required bool live}) {
  final out = <WorkRow>[];
  for (final (id, s) in steps) {
    final state = workState(s, live: live);
    final path = _readPath(s);
    if (path != null &&
        (state == WorkState.done || state == WorkState.running)) {
      final image = toolBaseName(s.tool) == 'view_image';
      final running = state == WorkState.running;
      final icon = image ? 'image' : 'file-text';
      final last = out.lastOrNull;
      if (last != null &&
          last.files.isNotEmpty &&
          last.icon == icon &&
          (last.state == WorkState.done || last.state == WorkState.running)) {
        final files = {...last.files, path}.toList();
        final busy = running || last.state == WorkState.running;
        out.last = WorkRow(
          id: last.id,
          state: busy ? WorkState.running : WorkState.done,
          icon: icon,
          verb: toolVerb(image ? 'view_image' : 'read_file', running: busy),
          step: busy && !running ? last.step : s,
          files: files,
          facts: [if (files.length > 1) '${files.length} files'],
        );
        continue;
      }
      out.add(WorkRow(
        id: id,
        state: state,
        icon: icon,
        verb: toolVerb(image ? 'view_image' : 'read_file', running: running),
        step: s,
        files: [path],
        facts: [if (_readRange(s) case final r?) r],
      ));
      continue;
    }
    out.addAll(_rowsOf(id, s, state));
  }
  return out;
}

// A run is rebuilt on every event, and diffs and long outputs cost too much for
// that. Both keep the event's own maps as their key.
final _editRows = Expando<({String id, Object? args, List<WorkRow> rows})>();
final _outputs = Expando<List<String>>();
final _diffs = Expando<({List<ChangeLine> lines, int more})>();

List<WorkRow> _rowsOf(String id, ToolStep s, WorkState state) {
  final result = s.result;
  if (state != WorkState.done ||
      result is! Map ||
      toolBaseName(s.tool) != 'change_files') {
    return _makeRows(id, s, state).toList();
  }
  final kept = _editRows[result];
  if (kept != null && kept.id == id && identical(kept.args, s.args)) {
    return kept.rows;
  }
  final rows = _makeRows(id, s, state).toList();
  _editRows[result] = (id: id, args: s.args, rows: rows);
  return rows;
}

Iterable<WorkRow> _makeRows(String id, ToolStep s, WorkState state) sync* {
  final name = toolBaseName(s.tool);
  final args = s.args is Map ? s.args as Map : const {};
  final took = _took(s);
  if (state == WorkState.waiting) {
    yield WorkRow(
        id: id,
        state: state,
        icon: 'hand',
        verb: 'Waiting for your approval',
        step: s);
    return;
  }
  if (state == WorkState.skipped) {
    yield WorkRow(
        id: id, state: state, icon: 'minus', verb: skippedTitle(s), step: s);
    return;
  }

  final paths = <String, List<Map>>{};
  if (name == 'change_files') {
    for (final c in s.changes) {
      final path = '${c['path'] ?? ''}';
      if (path.isNotEmpty) (paths[path] ??= []).add(c);
    }
  }

  var (verb, object) = switch (name) {
    'bash' => (toolVerb(name, running: s.running), '${args['command'] ?? ''}'),
    'web' when args['query'] != null => (
        toolVerb('web_search', running: s.running),
        '${args['query']}'
      ),
    'web' || 'web_read' when args['url'] != null => (
        toolVerb('web_read', running: s.running),
        '${args['url']}'.replaceFirst(RegExp(r'^https?://(www\.)?'), '')
      ),
    _ when _searchTools.contains(name) => (
        toolVerb('search_content', running: s.running),
        toolArgSummary(name, args)
      ),
    _ when _readPath(s) != null => (
        toolVerb('read_file', running: s.running),
        fileNameOf(_readPath(s)!)
      ),
    _ => toolSentenceParts(s),
  };
  object = object.trim();
  var icon = switch (name) {
    'bash' => 'terminal',
    'change_files' => 'edit',
    'web' || 'web_read' || 'web_search' => 'globe',
    _ when _searchTools.contains(name) => 'search',
    _ when _readTools.contains(name) => 'file-text',
    _ => 'activity',
  };
  final facts = <String>[];
  switch (state) {
    case WorkState.denied:
      icon = 'x';
      verb = 'Denied';
    case WorkState.stopped:
      icon = 'stop';
      verb = 'Stopped';
      if (took != null) facts.add('after $took');
    case WorkState.unknown:
      icon = 'minus';
      verb = 'No result received';
    case WorkState.failed:
      icon = 'x';
      final code = s.exitCode;
      facts.add(code != null && code != 0 ? 'exit $code' : 'failed');
      if (name == 'bash' && took != null) facts.add(took);
    case WorkState.done:
      if (name == 'bash' && took != null) facts.add(took);
      final found =
          _searchTools.contains(name) ? searchMatchCount(s) : null;
      if (found != null) facts.add('$found ${found == 1 ? 'match' : 'matches'}');
    default:
  }

  if (paths.isEmpty) {
    yield WorkRow(
      id: id,
      state: state,
      icon: icon,
      verb: verb,
      object: object,
      facts: facts,
      step: s,
      wholeObject: state == WorkState.denied,
    );
    return;
  }

  var n = 0;
  for (final MapEntry(key: path, value: changes) in paths.entries) {
    final one = ToolStep(
        tool: s.tool, args: {'changes': changes}, result: s.result);
    final said = switch (state) {
      WorkState.done || WorkState.running || WorkState.failed =>
        toolSentenceParts(one).$1,
      _ => verb,
    };
    final files = state == WorkState.done ? fileChanges([one]) : const [];
    final added = files.fold<int>(0, (sum, f) => sum + (f.added as int));
    final removed = files.fold<int>(0, (sum, f) => sum + (f.removed as int));
    final to = changes.last['to'];
    yield WorkRow(
      id: n == 0 ? id : '$id-$n',
      state: state,
      icon: icon,
      verb: said,
      object: to == null
          ? _shortPath(path)
          : '${_shortPath(path)} → ${_shortPath('$to')}',
      facts: [
        ...facts,
        if (added > 0) '+$added',
        if (removed > 0) '-$removed',
      ],
      step: one,
      changes: changes,
    );
    n++;
  }
}

/// Where output stops being routine: the first line worth reading.
final outputFailureLine = RegExp(
    r'^\s*(Expected|Actual)\s*:|\[E\]\s*$|^\s*[✗✖×]\s');
bool isFailureLine(String l) =>
    outputFailureLine.hasMatch(l) || errorLineMarker.hasMatch(l);

/// All a command printed, and what else the daemon said when it failed.
List<String> stepOutput(ToolStep s) {
  final result = s.result;
  return result is Map ? _outputs[result] ??= _readOutput(s) : _readOutput(s);
}

List<String> _readOutput(ToolStep s) {
  final out = [
    ...shownLines(s.stdout),
    ...shownLines(s.data?['stderr']),
  ];
  if (out.isNotEmpty || s.skipped) return out;
  final r = s.result;
  final error = r is Map ? r['error'] : null;
  return shownLines(error is Map ? error['message'] : error);
}

/// The part of an output shown under its row, and how many lines come before.
({List<String> lines, int earlier}) outputPreview(ToolStep s,
    {required bool failed}) {
  final all = stepOutput(s);
  final said = s.data?['total_lines'];
  final total =
      said is num && said > all.length ? said.toInt() : all.length;
  List<String> lines;
  if (failed) {
    lines = all.length > 12 ? all.sublist(all.length - 12) : all;
    final at = lines.indexWhere(isFailureLine);
    if (at > 0 && total > 12) lines = lines.sublist(at);
  } else {
    // The line naming what is hidden takes one of the three.
    final n = total > 3 ? 2 : 3;
    lines = all.length > n ? all.sublist(all.length - n) : all;
  }
  return (lines: lines, earlier: total - lines.length);
}

/// The changed lines of an edit with one line around each, first 12 of them.
({List<ChangeLine> lines, int more}) diffPreview(List<Map> changes) =>
    _diffs[changes] ??= _readDiff(changes);

({List<ChangeLine> lines, int more}) _readDiff(List<Map> changes) {
  final kept = <ChangeLine>[];
  for (final c in changes) {
    final lines = changeLines(c);
    bool changed(int i) =>
        i >= 0 && i < lines.length && lines[i].sign != ' ';
    for (var i = 0; i < lines.length; i++) {
      if (changed(i - 1) || changed(i) || changed(i + 1)) kept.add(lines[i]);
    }
  }
  final shown = kept.take(12).toList();
  return (lines: shown, more: kept.length - shown.length);
}

/// A run of tool steps as a flat record: every step in order, with its proof
/// under it and nothing to open first.
class WorkLog extends StatefulWidget {
  const WorkLog(
      {super.key, required this.rows, this.live = false, this.stopped = false});

  /// [DenseToolRow]s give steps; any other widget keeps its place among them.
  final List<Widget> rows;
  final bool live;

  /// The user stopped the agent here.
  final bool stopped;

  @override
  State<WorkLog> createState() => _WorkLogState();
}

class _WorkLogState extends State<WorkLog> {
  final _nodes = <String, FocusNode>{};
  final _select = FocusNode(skipTraversal: true, debugLabel: 'work log text');
  String? _at;
  late List<Object> _items = _build();
  List<WorkRow> get _rows => _items.whereType<WorkRow>().toList();

  List<Object> _build() {
    final out = <Object>[];
    var steps = <(String, ToolStep)>[];
    void flush() {
      out.addAll(workRows(steps, live: widget.live));
      steps = [];
    }

    for (final (i, r) in widget.rows.indexed) {
      if (r is DenseToolRow) {
        final key = r.key;
        steps.add((key is ValueKey ? '${key.value}' : '$i', r.step));
      } else {
        flush();
        out.add(r);
      }
    }
    flush();
    return out;
  }

  @override
  void initState() {
    super.initState();
    _syncNodes();
  }

  @override
  void didUpdateWidget(WorkLog old) {
    super.didUpdateWidget(old);
    final failed = _count(WorkState.failed);
    _items = _build();
    _syncNodes();
    if (!old.live) return;
    final say = widget.stopped && !old.stopped
        ? 'You stopped the run'
        : _count(WorkState.failed) > failed
            ? _sentence(_rows.lastWhere((r) => r.state == WorkState.failed))
            : !widget.live
                ? 'Work finished'
                : null;
    if (say != null) {
      SemanticsService.sendAnnouncement(
          View.of(context), say, Directionality.of(context));
    }
  }

  int _count(WorkState s) => _rows.where((r) => r.state == s).length;

  void _syncNodes() {
    final ids = {for (final r in _rows) r.id};
    _nodes.removeWhere((id, node) {
      if (ids.contains(id)) return false;
      // Still attached until this frame's build drops its row.
      WidgetsBinding.instance.addPostFrameCallback((_) => node.dispose());
      return true;
    });
    if (!ids.contains(_at)) _at = null;
    final stop = _at ?? _rows.lastOrNull?.id;
    for (final id in ids) {
      (_nodes[id] ??= FocusNode(debugLabel: 'work log row')).skipTraversal =
          id != stop;
    }
  }

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    _select.dispose();
    super.dispose();
  }

  void _move(String from, int by) {
    final rows = _rows;
    final to = rows.indexWhere((r) => r.id == from) + by;
    if (to < 0 || to >= rows.length) return;
    final node = _nodes[rows[to].id]!..requestFocus();
    final at = node.context;
    if (at != null) {
      Scrollable.ensureVisible(at,
          alignmentPolicy: by < 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
              : ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final rows = _rows;
    final failed = _count(WorkState.failed);
    final busy = rows.any((r) =>
        r.state == WorkState.running || r.state == WorkState.waiting);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: [
        'Work',
        '${rows.length} ${rows.length == 1 ? 'step' : 'steps'}',
        if (failed > 0) '$failed failed',
      ].join(', '),
      child: SelectionArea(
        focusNode: _select,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in _items)
              if (item is WorkRow)
                _RowView(
                  key: ValueKey(item.id),
                  row: item,
                  node: _nodes[item.id]!,
                  onMove: (by) => _move(item.id, by),
                  onFocus: () {
                    _at = item.id;
                    for (final e in _nodes.entries) {
                      e.value.skipTraversal = e.key != _at;
                    }
                  },
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: item as Widget,
                ),
            if (widget.live && !busy)
              _Line(icon: const _Dot(), verb: 'Thinking', strong: true),
            if (widget.stopped)
              const _Line(icon: SizedBox(), verb: 'You stopped the run'),
          ],
        ),
      ),
    );
  }
}

String _sentence(WorkRow r) => [
      r.subject.isEmpty ? r.verb : '${r.verb} ${r.subject}',
      if (r.state == WorkState.failed && !r.facts.contains('failed')) 'failed',
      ...r.facts,
    ].join(', ');

class _Dot extends StatelessWidget {
  const _Dot();
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 8,
          height: 8,
          decoration:
              BoxDecoration(color: AppColors.fg1, shape: BoxShape.circle),
        ),
      );
}

/// The frame every row shares: icon at 12, words at 36, facts 12 from the edge.
class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.verb,
    this.strong = false,
    this.object,
    this.facts = const [],
  });

  final Widget icon;
  final String verb;
  final bool strong;
  final Widget? object;
  final List<Widget> facts;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final line = scaler.scale(20);
    final words = Text(verb,
        style: sans(13,
            height: 20 / 13, color: strong ? AppColors.fg1 : AppColors.fg2));
    final end = facts.isEmpty
        ? null
        : Wrap(spacing: 12, children: facts);
    // Large text gives the subject the full width and puts the facts under it.
    final below = scaler.scale(10) > 14;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 16, height: line, child: icon),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (object == null)
                  Expanded(child: words)
                else ...[
                  // A long sentence shares the row; a verb keeps its width.
                  if (verb.length > 24) Flexible(child: words) else words,
                  const SizedBox(width: 8),
                  Expanded(child: object!),
                ],
                if (end != null && !below) ...[
                  const SizedBox(width: 12),
                  Padding(
                      padding: EdgeInsets.only(top: scaler.scale(2)),
                      child: end),
                ],
              ]),
              if (end != null && below) end,
            ],
          ),
        ),
      ]),
    );
  }
}

class _RowView extends StatefulWidget {
  const _RowView({
    super.key,
    required this.row,
    required this.node,
    required this.onMove,
    required this.onFocus,
  });

  final WorkRow row;
  final FocusNode node;
  final void Function(int by) onMove;
  final VoidCallback onFocus;

  @override
  State<_RowView> createState() => _RowViewState();
}

class _RowViewState extends State<_RowView> with KeyFocusMark {
  bool _hover = false;
  int _file = 0;

  WorkRow get _row => widget.row;
  void Function(String)? get _openFile =>
      WorkLogScope.maybeOf(context)?.onOpenFile;

  bool get _opens => switch (_row.state) {
        WorkState.waiting || WorkState.skipped => false,
        _ when _row.files.isNotEmpty => _openFile != null,
        _ when _row.isCommand => true,
        _ when _row.changes.isNotEmpty => _row.state == WorkState.done,
        _ => toolHasDetail(_row.step),
      };

  Future<void> _open({bool byKey = false}) async {
    if (!_opens) return;
    final row = _row;
    if (row.files.isNotEmpty) {
      _openFile!(row.files[_file.clamp(0, row.files.length - 1)]);
      return;
    }
    final diff = row.changes.isNotEmpty;
    final openFile = _openFile;
    await presentScreen<void>(context,
        maxWidth: 760,
        maxHeight: 640,
        purpose: diff ? ShellPanelPurpose.changes : ShellPanelPurpose.generic,
        panelId: 'step-${row.id}',
        title: diff
            ? fileNameOf(row.object)
            : row.isCommand
                ? 'Output'
                : row.verb,
        builder: (_, close) => diff
            ? FileChangesScreen(steps: [row.step], onOpenFile: openFile)
            : StepPage(step: row.step, command: row.isCommand));
    if (byKey && mounted) widget.node.requestFocus();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = e.logicalKey;
    if (keys.isMetaPressed || keys.isControlPressed) {
      final text = _row.files.isNotEmpty
          ? _row.files[_file.clamp(0, _row.files.length - 1)]
          : _row.changes.isNotEmpty
              ? '${_row.changes.first['path']}'
              : _row.object;
      if (key != LogicalKeyboardKey.keyC || text.isEmpty) {
        return KeyEventResult.ignored;
      }
      Clipboard.setData(ClipboardData(text: text));
      return KeyEventResult.handled;
    }
    if (keys.isAltPressed || keys.isShiftPressed) return KeyEventResult.ignored;
    void file(int by) => setState(
        () => _file = (_file + by).clamp(0, _row.files.length - 1));
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        widget.onMove(-1);
      case LogicalKeyboardKey.arrowDown:
        widget.onMove(1);
      case LogicalKeyboardKey.arrowLeft when _row.files.length > 1:
        file(-1);
      case LogicalKeyboardKey.arrowRight when _row.files.length > 1:
        file(1);
      case LogicalKeyboardKey.enter ||
            LogicalKeyboardKey.numpadEnter ||
            LogicalKeyboardKey.space:
        if (e is KeyDownEvent) _open(byKey: true);
      case LogicalKeyboardKey.escape:
        final leave = WorkLogScope.maybeOf(context)?.onLeave;
        if (leave == null) return KeyEventResult.ignored;
        leave();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  TextStyle _code({bool link = false}) => codeMono(12,
          height: 20 / 12, color: AppColors.fg1)
      .copyWith(
          decoration: link ? TextDecoration.underline : null,
          decorationColor: Desk.linkUnderline);

  Widget _files() {
    final open = _openFile;
    final files = _row.files;
    final picked = keyFocus && files.length > 1 ? _file : -1;
    return Wrap(spacing: MediaQuery.textScalerOf(context).scale(7), children: [
      for (final (i, path) in files.indexed)
        Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: Container(
                  foregroundDecoration:
                      deskFocusRing(picked == i, 4, outside: true),
                  child: open == null
                      ? Text(fileNameOf(path), style: _code())
                      : _Link(
                          label: 'Open ${fileNameOf(path)}',
                          onTap: () => open(path),
                          builder: (hover) => Text(fileNameOf(path),
                              style: _code(link: hover)),
                        ),
                ),
              ),
              if (i < files.length - 1) Text(',', style: _code()),
            ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final row = _row;
    final failed = row.state == WorkState.failed;
    final running = row.state == WorkState.running;
    final fact = sans(12, height: 16 / 12, color: AppColors.fg3, tabular: true);
    final line = _Line(
      icon: running
          ? const _Dot()
          : Center(
              child: AppIcon(row.icon,
                  size: 14, color: failed ? AppColors.fault : AppColors.fg3)),
      verb: row.verb,
      strong: running,
      object: row.files.isNotEmpty
          ? _files()
          : row.object.isEmpty
              ? null
              : Text(row.object,
                  maxLines: row.wholeObject ? null : 3,
                  overflow: row.wholeObject ? null : TextOverflow.ellipsis,
                  style: _code(link: _hover && _opens)),
      facts: [
        for (final (i, f) in row.facts.indexed)
          Text(f,
              style: failed && i == 0
                  ? fact.copyWith(color: AppColors.fault)
                  : fact),
        if (running && row.step.startMs != null)
          _RunningClock(from: row.step.startMs!, style: fact),
      ],
    );
    final reads = row.files.isNotEmpty;
    final ring = keyFocus && row.files.length < 2;
    final header = Semantics(
      container: true,
      explicitChildNodes: reads,
      excludeSemantics: !reads,
      button: _opens && !reads,
      label: _opens && !reads
          ? '${_sentence(row)}. Opens ${row.changes.isNotEmpty ? 'the diff' : row.isCommand ? 'output' : 'details'}.'
          : _sentence(row),
      onTap: _opens && !reads ? _open : null,
      child: Container(
        foregroundDecoration: deskFocusRing(ring, 8),
        child: _opens && !reads
            ? MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _open,
                    child: line),
              )
            : line,
      ),
    );
    final evidence = _evidence();
    return Focus(
      focusNode: widget.node,
      onKeyEvent: _onKey,
      onFocusChange: (on) {
        focusChanged(on);
        if (on) widget.onFocus();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (evidence != null)
            Padding(
                padding: const EdgeInsets.fromLTRB(36, 2, 12, 8),
                child: evidence),
        ],
      ),
    );
  }

  Widget? _evidence() {
    final row = _row;
    final failed = row.state == WorkState.failed;
    switch (row.state) {
      case WorkState.skipped:
        final why = row.step.skippedMessage?.trim() ?? '';
        return why.isEmpty ? null : _plain([why]);
      case WorkState.done || WorkState.failed || WorkState.stopped:
        break;
      default:
        return null;
    }
    if (row.changes.isNotEmpty && row.state == WorkState.done) {
      final diff = diffPreview(row.changes);
      return diff.lines.isEmpty
          ? null
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _DiffPreview(diff.lines),
              if (diff.more > 0)
                _more('${diff.more} more ${diff.more == 1 ? 'line' : 'lines'}'),
            ]);
    }
    if (row.isCommand) {
      final out = outputPreview(row.step, failed: failed);
      // The interrupted call's own message only repeats that it was stopped.
      if (out.lines.isEmpty ||
          row.state == WorkState.stopped && row.step.stdout.isEmpty) {
        return null;
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (out.earlier > 0)
            _more('${out.earlier} earlier '
                '${out.earlier == 1 ? 'line' : 'lines'}'),
          for (final l in out.lines)
            _OutputLine(l, strong: failed && isFailureLine(l)),
        ],
      );
    }
    if (failed) {
      final said = stepOutput(row.step);
      return said.isEmpty ? null : _plain(said);
    }
    if (row.icon != 'activity') return null;
    final text = row.step.data?['text'] ?? row.step.data?['output'];
    final said = text is String ? shownLines(text) : const <String>[];
    return said.isEmpty ? null : _plain(said);
  }

  Widget _plain(List<String> lines) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final l in lines.take(3)) _OutputLine(l),
        if (lines.length > 3)
          _more('${lines.length - 3} more '
              '${lines.length == 4 ? 'line' : 'lines'}'),
      ]);

  Widget _more(String text) => Align(
        alignment: Alignment.centerLeft,
        child: _Link(
          label: text,
          onTap: _open,
          builder: (hover) => Text(text,
              style: sans(12,
                      height: 18 / 12,
                      color: hover ? AppColors.fg1 : AppColors.fg2)
                  .copyWith(
                      decoration: TextDecoration.underline,
                      decorationColor: Desk.linkUnderline)),
        ),
      );
}

class _OutputLine extends StatelessWidget {
  const _OutputLine(this.text, {this.strong = false});
  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Text(
        // One endless line must not fill the chat.
        text.isEmpty
            ? ' '
            : text.length > 1200
                ? text.substring(0, 1200)
                : text,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: codeMono(12,
            height: 18 / 12, color: strong ? AppColors.fg1 : AppColors.fg3),
      );
}

class _DiffPreview extends StatelessWidget {
  const _DiffPreview(this.lines);
  final List<ChangeLine> lines;

  @override
  Widget build(BuildContext context) {
    bool filled(int i) =>
        i >= 0 && i < lines.length && lines[i].sign != ' ';
    const r = Radius.circular(6);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, l) in lines.indexed)
          Container(
            decoration: BoxDecoration(
              color: switch (l.sign) {
                '+' => AppColors.diffAddBg,
                '-' => AppColors.diffDelBg,
                _ => null,
              },
              borderRadius: BorderRadius.vertical(
                top: filled(i - 1) ? Radius.zero : r,
                bottom: filled(i + 1) ? Radius.zero : r,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text('${l.sign} ${l.text}',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                style: codeMono(12,
                    height: 20 / 12,
                    color: switch (l.sign) {
                      '+' => AppColors.diffAddFg,
                      '-' => AppColors.diffDelFg,
                      _ => AppColors.fg2,
                    })),
          ),
      ],
    );
  }
}

class _Link extends StatefulWidget {
  const _Link(
      {required this.label, required this.onTap, required this.builder});
  final String label;
  final VoidCallback onTap;
  final Widget Function(bool hover) builder;

  @override
  State<_Link> createState() => _LinkState();
}

class _LinkState extends State<_Link> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label,
        excludeSemantics: true,
        onTap: widget.onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: widget.builder(_hover)),
        ),
      );
}

/// Time so far, from the third second on. It alone redraws each second.
class _RunningClock extends StatefulWidget {
  const _RunningClock({required this.from, required this.style});
  final int from;
  final TextStyle style;

  @override
  State<_RunningClock> createState() => _RunningClockState();
}

class _RunningClockState extends State<_RunningClock> {
  late final Timer _tick = ActivityPoll(const Duration(seconds: 1), (_) {
    if (mounted) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = Duration(
        milliseconds: DateTime.now().millisecondsSinceEpoch - widget.from);
    return d.inSeconds < 3
        ? const SizedBox.shrink()
        : Text(_clock(d), style: widget.style);
  }
}
