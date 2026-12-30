import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../chat/anchored_scroll.dart' show AnchoredScrollPosition;
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';

import '../../app_activity.dart';
import '../../chat/model/step.dart';
import '../../chat/tool_call_row.dart' show toolGroupSummary;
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
import 'density.dart';
import 'step_page.dart';

export 'density.dart';

/// What a work log needs from the screen around it.
class WorkLogScope extends InheritedWidget {
  const WorkLogScope(
      {super.key,
      this.onOpenFile,
      this.onLeave,
      this.waitingAsk,
      required super.child});

  final void Function(String path)? onOpenFile;

  /// The ask a waiting step holds up, drawn as that step's own row: the last
  /// row of the run, with its buttons, and no card of its own.
  final Widget? waitingAsk;

  /// Escape on a row: back to the composer.
  final VoidCallback? onLeave;

  static WorkLogScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkLogScope>();

  @override
  bool updateShouldNotify(WorkLogScope old) =>
      (onOpenFile == null) != (old.onOpenFile == null) ||
      waitingAsk != old.waitingAsk;
}

/// How a step ended, in the order the checks must run.
enum WorkState {
  waiting,
  denied,
  stopped,
  skipped,
  running,
  unknown,
  failed,
  done
}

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
    this.file,
    this.facts = const [],
    this.changes = const [],
  });

  final String id;
  final WorkState state;
  final String icon;
  final String verb;
  final ToolStep step;

  /// The path, command or query.
  final String object;

  /// The file read, which opens; used in place of [object].
  final String? file;
  final List<String> facts;

  /// One file's changes, for an edit.
  final List<Map> changes;

  bool get isCommand => toolBaseName(step.tool) == 'bash';
  String get subject => file == null ? object : fileNameOf(file!);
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

String? stepTook(ToolStep s) {
  final from = s.startMs, to = s.endMs;
  if (from == null || to == null || to - from < 1000) return null;
  return _clock(Duration(milliseconds: to - from));
}

const _readTools = {'read_file', 'view_file', 'view_image', 'list_dir'};
const _searchTools = {'search_content', 'grep_search', 'find_by_name', 'glob'};

String? _readPath(ToolStep s) {
  final a = s.args;
  if (a is! Map || !_readTools.contains(toolBaseName(s.tool))) return null;
  final p = '${a['path'] ?? a['AbsolutePath'] ?? a['DirectoryPath'] ?? ''}';
  return p.trim().isEmpty ? null : p.trim();
}

/// How many lines a whole-file read brought back, when the result says.
int? _readLines(ToolStep s) {
  final total = s.data?['total_lines'] ?? s.data?['line_count'];
  if (total is num && total > 0) return total.toInt();
  final text = s.data?['content'];
  if (text is String && text.isNotEmpty)
    return '\n'.allMatches(text).length + 1;
  return null;
}

String? _readRange(ToolStep s) {
  final a = s.args as Map;
  int? at(String a1, String a2) => ((a[a1] ?? a[a2]) as Object?) is num
      ? ((a[a1] ?? a[a2]) as num).toInt()
      : null;
  final from = at('offset', 'start_line');
  final limit = at('limit', '');
  final to = at('end_line', 'EndLine') ??
      (from != null && limit != null ? from + limit - 1 : null);
  return from == null || to == null || to < from ? null : 'lines $from to $to';
}

/// The steps of a run as rows, one per call, in the order they happened.
List<WorkRow> workRows(List<(String, ToolStep)> steps, {required bool live}) {
  final out = <WorkRow>[];
  for (final (id, s) in steps) {
    final state = workState(s, live: live);
    final path = _readPath(s);
    if (path != null &&
        (state == WorkState.done || state == WorkState.running)) {
      final image = toolBaseName(s.tool) == 'view_image';
      out.add(WorkRow(
        id: id,
        state: state,
        icon: image ? 'image' : 'file-text',
        verb: toolVerb(image ? 'view_image' : 'read_file',
            running: state == WorkState.running),
        step: s,
        file: path,
        facts: [
          if (_readRange(s) case final r?)
            r
          else if (_readLines(s) case final n? when state == WorkState.done)
            '$n ${n == 1 ? 'line' : 'lines'}',
        ],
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
  final took = stepTook(s);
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
    final why = (s.skippedMessage ?? '').trim().split('\n').first;
    yield WorkRow(
        id: id,
        state: state,
        icon: _iconOf(name),
        verb: skippedTitle(s),
        step: s,
        facts: [if (why.isNotEmpty && why.length <= 28) why, 'Skipped']);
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
  final quoted = _searchTools.contains(name) ||
      name == 'web_search' ||
      (name == 'web' && args['query'] != null);
  if (quoted && object.isNotEmpty) object = '“$object”';
  var icon = _iconOf(name);
  final facts = <String>[];
  switch (state) {
    case WorkState.denied:
      icon = 'x';
      verb = 'Denied';
    case WorkState.stopped:
      // The step keeps its own words; the run was stopped under it.
      facts.add('Cut off');
    case WorkState.unknown:
      icon = 'minus';
      verb = 'No result received';
    case WorkState.failed:
      final code = s.exitCode;
      if (code != null && code != 0) facts.add('exit $code');
      facts.add('Failed');
    case WorkState.done:
      if (name == 'bash' && took != null) facts.add(took);
      if (_scriptTools.contains(name)) {
        final calls = scriptCalls(s.data);
        if (calls != null && calls > 0) {
          facts.add('$calls ${calls == 1 ? 'call' : 'calls'}');
        }
        if (took != null) facts.add(took);
      }
      final found = _searchTools.contains(name) ? searchMatchCount(s) : null;
      if (found != null) {
        facts.add('$found ${found == 1 ? 'result' : 'results'}');
      }
      if (quoted && !_searchTools.contains(name)) {
        final pages = s.data?['results'];
        if (pages is List && pages.isNotEmpty) {
          facts.add('${pages.length} ${pages.length == 1 ? 'page' : 'pages'}');
        }
      }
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
    );
    return;
  }

  var n = 0;
  for (final MapEntry(key: path, value: changes) in paths.entries) {
    final one =
        ToolStep(tool: s.tool, args: {'changes': changes}, result: s.result);
    final said = switch (state) {
      WorkState.done ||
      WorkState.running ||
      WorkState.failed =>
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
final outputFailureLine =
    RegExp(r'^\s*(Expected|Actual)\s*:|\[E\]\s*$|^\s*[✗✖×]\s');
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

/// The changed lines of an edit with one line around each, first 12 of them.
({List<ChangeLine> lines, int more}) diffPreview(List<Map> changes) =>
    _diffs[changes] ??= _readDiff(changes);

({List<ChangeLine> lines, int more}) _readDiff(List<Map> changes) {
  final kept = <ChangeLine>[];
  for (final c in changes) {
    final lines = changeLines(c);
    bool changed(int i) => i >= 0 && i < lines.length && lines[i].sign != ' ';
    for (var i = 0; i < lines.length; i++) {
      if (changed(i - 1) || changed(i) || changed(i + 1)) kept.add(lines[i]);
    }
  }
  final shown = kept.take(12).toList();
  return (lines: shown, more: kept.length - shown.length);
}

/// A run of tool steps as a flat record: one closed line per call.
class WorkLog extends StatefulWidget {
  const WorkLog(
      {super.key,
      required this.rows,
      this.live = false,
      this.stopped = false,
      this.motion});

  /// The run's circles, when the rows open out of them: each row unfolds
  /// in turn and its icon lands where its circle flew.
  final RunMotion? motion;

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
    for (final id in ids) {
      _nodes[id] ??= FocusNode(debugLabel: 'work log row');
    }
    _syncStop();
  }

  /// Tab stops at one row: the last one focused, or the newest.
  void _syncStop() {
    if (!mounted) return;
    final stop = _at ?? _rows.lastOrNull?.id;
    for (final e in _nodes.entries) {
      e.value.skipTraversal = e.key != stop;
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

  /// One row, unfolding in its turn while the run opens.
  Widget _unfold(int i, int n, Widget row) {
    final m = widget.motion;
    if (m == null || m.reduced) return row;
    final q = m.rowProgress(i, n);
    if (q >= 1) return row;
    return ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: Curves.easeOutCubic.transform(math.min(1, q * 1.6)),
        child: Opacity(
            opacity: Curves.easeOut.transform(math.min(1, q * 1.4)),
            child: row),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.motion;
    return m == null
        ? _log(context)
        : AnimatedBuilder(animation: m, builder: (context, _) => _log(context));
  }

  Widget _log(BuildContext context) {
    Theme.of(context);
    final rows = _rows;
    final m = widget.motion;
    final n = _items.length;
    m?.landing.clear();
    final failed = _count(WorkState.failed);
    final busy = rows.any(
        (r) => r.state == WorkState.running || r.state == WorkState.waiting);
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
            for (final (i, item) in _items.indexed)
              if (item is WorkRow)
                _unfold(
                    i,
                    n,
                    _RowView(
                      key: m == null
                          ? ValueKey(item.id)
                          : m.landingKey(item.id, item.icon, i,
                              failed: item.state == WorkState.failed),
                      row: item,
                      hideIcon: m != null && m.flying(i, n),
                      node: _nodes[item.id]!,
                      onMove: (by) => _move(item.id, by),
                      onFocus: () {
                        _at = item.id;
                        // Flutter is still walking the nodes this would mark.
                        scheduleMicrotask(_syncStop);
                      },
                    ))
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
    this.dim = false,
    this.object,
    this.facts = const [],
  });

  final Widget icon;
  final String verb;
  final bool strong;

  /// A step that did nothing, such as a skip: all of it a step quieter.
  final bool dim;
  final Widget? object;
  final List<Widget> facts;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final c = kCompactTools;
    final line = scaler.scale(c ? 18 : 20);
    final words = Text(verb,
        style: sans(c ? 12 : 13,
            height: c ? 18 / 12 : 20 / 13,
            color: strong
                ? AppColors.fg1
                : dim
                    ? AppColors.fg3
                    : AppColors.fg2));
    // Each fact, the chevron too, sits centred on the sentence's own line.
    final end = facts.isEmpty
        ? null
        : Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
                for (final f in facts)
                  SizedBox(
                      height: line, child: Center(widthFactor: 1, child: f)),
              ]);
    // Large text gives the subject the full width and puts the facts under it.
    final below = scaler.scale(10) > 14;
    return Padding(
      padding: kTightChat
          ? const EdgeInsets.fromLTRB(kGridIconLeft, 1, 0, 1)
          : c
              ? const EdgeInsets.symmetric(horizontal: 4, vertical: 1)
              : const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 16, height: line, child: icon),
        const SizedBox(width: kTightChat ? kGridIconGap : 8),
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
                  end,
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

const _scriptTools = {'code_run', 'code_resume'};

String _iconOf(String name) => switch (name) {
      'bash' => 'terminal',
      'change_files' => 'edit',
      'web' || 'web_read' || 'web_search' => 'globe',
      _ when _searchTools.contains(name) => 'search',
      _ when _readTools.contains(name) => 'file-text',
      _ => _otherIcon(name),
    };

/// A tool with no glyph of its own gets one for what it is about. Never the
/// working arc, which reads as a spinner on a finished row.
String _otherIcon(String name) {
  if (name.startsWith('code_')) return 'code';
  if (name.contains('review')) return 'eye';
  if (name.contains('task') || name.contains('turn')) return 'tasks';
  if (name.contains('message') ||
      name.contains('post') ||
      name.contains('chat') ||
      name.contains('group') ||
      name.contains('lead')) {
    return 'sessions';
  }
  final own = toolIcon(name);
  return own == 'code' ? 'layers' : own;
}

final _added = RegExp(r'^\+\d+$');
final _removed = RegExp(r'^[-\u2212]\d+$');

class _RowView extends StatefulWidget {
  const _RowView({
    super.key,
    required this.row,
    required this.node,
    required this.onMove,
    required this.onFocus,
    this.hideIcon = false,
  });

  /// Its circle is still on its way to this row's icon.
  final bool hideIcon;
  final WorkRow row;
  final FocusNode node;
  final void Function(int by) onMove;
  final VoidCallback onFocus;

  @override
  State<_RowView> createState() => _RowViewState();
}

class _RowViewState extends State<_RowView> with KeyFocusMark {
  bool _hover = false;
  bool _peek = false;

  /// Set once the panel has been opened on this row.
  ValueNotifier<LiveStep>? _shown;

  LiveStep _news({bool attached = true}) => (
        step: _row.step,
        live: _row.state != WorkState.unknown,
        attached: attached
      );

  void _tell({bool attached = true}) {
    final shown = _shown;
    if (shown == null) return;
    final news = _news(attached: attached);
    // The panel is another subtree: it cannot be rebuilt mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) => shown.value = news);
  }

  @override
  void didUpdateWidget(_RowView old) {
    super.didUpdateWidget(old);
    if (!identical(old.row.step.result, widget.row.step.result) ||
        old.row.step.mark != widget.row.step.mark ||
        old.row.state != widget.row.state) {
      _tell();
    }
  }

  @override
  void dispose() {
    _tell(attached: false);
    super.dispose();
  }

  WorkRow get _row => widget.row;
  void Function(String)? get _openFile =>
      WorkLogScope.maybeOf(context)?.onOpenFile;

  bool get _opens => switch (_row.state) {
        WorkState.waiting => false,
        WorkState.skipped => _inset() != null,
        _ when _row.file != null => _openFile != null,
        _ when _row.isCommand => true,
        _ when _row.changes.isNotEmpty => _row.state == WorkState.done,
        _ => toolHasDetail(_row.step),
      };

  Future<void> _open() async {
    if (!_opens) return;
    final row = _row;
    if (row.file != null) {
      _openFile!(row.file!);
      return;
    }
    if (_inset() != null) {
      setState(() => _peek = !_peek);
      return;
    }
    final diff = row.changes.isNotEmpty;
    final openFile = _openFile;
    final shown = _shown ??= ValueNotifier(_news());
    shown.value = _news();
    await presentScreen<void>(context,
        maxWidth: 760,
        maxHeight: 640,
        purpose: diff ? ShellPanelPurpose.changes : ShellPanelPurpose.generic,
        panelId: 'step-${row.id}',
        icon: diff ? null : toolIcon(row.step.tool),
        title: diff
            ? fileNameOf(row.object)
            : row.isCommand
                ? 'Output'
                : row.verb,
        builder: (_, close) => diff
            ? FileChangesScreen(steps: [row.step], onOpenFile: openFile)
            : StepPage(live: shown, command: row.isCommand, onClose: close));
    if (mounted) widget.node.requestFocus();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = e.logicalKey;
    if (keys.isMetaPressed || keys.isControlPressed) {
      final text = _row.file != null
          ? _row.file!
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
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        widget.onMove(-1);
      case LogicalKeyboardKey.arrowDown:
        widget.onMove(1);
      case LogicalKeyboardKey.enter ||
            LogicalKeyboardKey.numpadEnter ||
            LogicalKeyboardKey.space:
        if (e is KeyDownEvent) _open();
      case LogicalKeyboardKey.escape:
        final leave = WorkLogScope.maybeOf(context)?.onLeave;
        if (leave == null) return KeyEventResult.ignored;
        leave();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  TextStyle _words({bool link = false, bool dim = false}) =>
      sans(kCompactTools ? 12 : 13,
              height: kCompactTools ? 18 / 12 : 20 / 13,
              color: dim ? AppColors.fg3 : AppColors.fg2)
          .copyWith(
              decoration: link ? TextDecoration.underline : null,
              decorationColor: Desk.linkUnderline);

  TextStyle _code({bool link = false}) => codeMono(kCompactTools ? 11.5 : 12,
          height: kCompactTools ? 18 / 11.5 : 20 / 12, color: AppColors.fg2)
      .copyWith(
          decoration: link ? TextDecoration.underline : null,
          decorationColor: Desk.linkUnderline);

  Widget _fileName() {
    final open = _openFile;
    final path = _row.file!;
    Widget name(bool hover) => Text(fileNameOf(path),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _words(link: hover));
    return open == null
        ? name(false)
        : Align(
            alignment: Alignment.centerLeft,
            child: _Link(
                label: 'Open ${fileNameOf(path)}',
                onTap: () => open(path),
                builder: name),
          );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final row = _row;
    if (row.state == WorkState.waiting) {
      final ask = WorkLogScope.maybeOf(context)?.waitingAsk;
      if (ask != null) {
        return Focus(
          focusNode: widget.node,
          onKeyEvent: _onKey,
          child: Padding(
              padding: kTightChat
                  ? const EdgeInsets.only(top: 3, bottom: 3)
                  : const EdgeInsets.fromLTRB(12, 4, 12, 6),
              child: ask),
        );
      }
    }
    final failed = row.state == WorkState.failed;
    final running = row.state == WorkState.running;
    final fact = sans(12, height: 16 / 12, color: AppColors.fg3, tabular: true);
    final skipped = row.state == WorkState.skipped;
    final stopped = row.state == WorkState.stopped;
    // A failed, skipped or cut-off step says so as one phrase at the end.
    final joined = failed || skipped || stopped;
    final line = _Line(
      dim: skipped,
      icon: widget.hideIcon
          ? const SizedBox()
          : running
              ? Center(
                  child: AppIcon('working',
                      size: kCompactTools ? 12 : 14, color: AppColors.fg2))
              : Center(
                  child: AppIcon(row.icon,
                      size: kCompactTools ? 12 : 14,
                      color: failed
                          ? AppColors.fault
                          : row.state == WorkState.waiting
                              ? Desk.amber
                              : AppColors.fg3)),
      verb: row.verb,
      strong: running,
      object: row.file != null
          ? _fileName()
          : row.object.isEmpty
              ? null
              : Text(row.object,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // Only a command is code; a path or a search reads as words.
                  style: row.isCommand
                      ? _code(link: _hover && _opens)
                      : _words(link: _hover && _opens, dim: skipped)),
      facts: joined
          ? [
              Text(row.facts.join('  ·  '),
                  style: failed ? fact.copyWith(color: AppColors.fault) : fact),
            ]
          : [
              for (final (i, f) in row.facts.indexed)
                Text(f,
                    style: failed && i == 0
                        ? fact.copyWith(color: AppColors.fault)
                        // An edit's counts take the diff colours, as in its panel.
                        : row.changes.isNotEmpty && _added.hasMatch(f)
                            ? fact.copyWith(color: AppColors.diffAddFg)
                            : row.changes.isNotEmpty && _removed.hasMatch(f)
                                ? fact.copyWith(color: AppColors.diffDelFg)
                                : fact),
              if (running && row.step.startMs != null)
                RunningClock(from: row.step.startMs!, style: fact),
            ],
    );
    final reads = row.file != null;
    final opens = _opens;
    final inset = reads ? null : _inset();
    final what = row.changes.isNotEmpty
        ? 'the diff'
        : row.isCommand
            ? 'output'
            : 'details';
    final header = Semantics(
      container: true,
      explicitChildNodes: reads,
      excludeSemantics: !reads,
      button: opens && !reads,
      expanded: inset == null ? null : _peek,
      label: opens && !reads
          ? '${_sentence(row)}. ${inset != null ? 'Shows' : 'Opens'} $what.'
          : _sentence(row),
      onTap: opens && !reads ? _open : null,
      child: Container(
        foregroundDecoration: deskFocusRing(keyFocus, 8),
        child: opens && !reads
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
          if (failed) ...[if (_failure() case final out?) out],
          if (_peek && inset != null)
            Container(
                margin: const EdgeInsets.fromLTRB(36, 2, 12, 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(6)),
                child: inset),
        ],
      ),
    );
  }

  /// A failed step shows what went wrong under it, without a tap: from the
  /// first line worth reading, a few lines at most, on a red edge.
  Widget? _failure() {
    final lines = stepOutput(_row.step);
    if (lines.isEmpty) return null;
    final from = lines.indexWhere(isFailureLine);
    final shown =
        lines.skip(from < 0 ? 0 : from).take(kCompactTools ? 3 : 6).toList();
    return Container(
      margin: kTightChat
          ? const EdgeInsets.fromLTRB(kGridText, 1, 0, 4)
          : kCompactTools
              ? const EdgeInsets.fromLTRB(28, 1, 4, 4)
              : const EdgeInsets.fromLTRB(36, 2, 12, 6),
      padding: kCompactTools
          ? const EdgeInsets.fromLTRB(10, 4, 10, 4)
          : const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: Desk.light ? AppColors.surface1 : Desk.cardFill,
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: AppColors.fault, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final l in shown) _OutputLine(l)],
      ),
    );
  }

  /// What opens in place: only three short lines that are all there is.
  /// Anything longer goes to the panel, so no excerpt reads as the whole.
  Widget? _inset() {
    final row = _row;
    final step = row.step;
    final failed = row.state == WorkState.failed;
    bool short(Iterable<String> lines) =>
        lines.isNotEmpty &&
        lines.length <= 3 &&
        lines.every((l) => l.length <= 120);
    var lines = const <String>[];
    switch (row.state) {
      case WorkState.skipped:
        lines = shownLines(step.skippedMessage);
      case WorkState.done when row.changes.isNotEmpty:
        final diff = diffPreview(row.changes);
        return diff.more == 0 && short(diff.lines.map((l) => l.text))
            ? _DiffPreview(diff.lines)
            : null;
      case WorkState.done || WorkState.failed:
        if (row.isCommand && failed) return null;
        if (row.isCommand) {
          // A clipped command is only readable in the panel.
          if (!short([row.object]) || row.object.contains('\n')) return null;
          final total = step.data?['total_lines'];
          lines = stepOutput(step);
          if (total is num && total > lines.length) return null;
        } else if (failed) {
          return null;
        } else if (row.icon == 'activity') {
          final text = step.data?['text'] ?? step.data?['output'];
          if (text is String) lines = shownLines(text);
        }
      default:
        return null;
    }
    if (!short(lines)) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final l in lines)
          _OutputLine(l, strong: failed && isFailureLine(l)),
      ],
    );
  }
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
    bool filled(int i) => i >= 0 && i < lines.length && lines[i].sign != ' ';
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
class RunningClock extends StatefulWidget {
  const RunningClock(
      {super.key,
      required this.from,
      required this.style,
      this.always = false});
  final int from;
  final TextStyle style;

  /// Shown from the start, as m:ss, for a run's own line.
  final bool always;

  @override
  State<RunningClock> createState() => RunningClockState();
}

class RunningClockState extends State<RunningClock> {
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
    if (widget.always) {
      final sec = d.inSeconds < 0 ? 0 : d.inSeconds;
      return Text('${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}',
          style: widget.style);
    }
    return d.inSeconds < 3
        ? const SizedBox.shrink()
        : Text(_clock(d), style: widget.style);
  }
}

/// A run as one quiet line that opens to its steps: "Working · 0:14 ·
/// 1 failed" while it runs, "Worked for 2m 10s · read a file, ran a command"
/// when it is done, "Stopped after 12s" when it was stopped.
class WorkFold extends StatefulWidget {
  const WorkFold({
    super.key,
    required this.steps,
    required this.open,
    required this.onTap,
    this.took,
    this.running = false,
    this.stopped = false,
    this.run,
  });

  final List<ToolStep> steps;
  final bool open;
  final VoidCallback onTap;
  final Duration? took;
  final bool running;
  final bool stopped;

  /// The run's key, so its circles glide to the message once it lands.
  final String? run;

  @override
  State<WorkFold> createState() => _WorkFoldState();
}

class _WorkFoldState extends State<WorkFold> {
  bool _hover = false;
  final _dots = GlobalKey();

  /// Where the circles were, for the message that takes them over.
  void _mark() {
    final run = widget.run;
    final box = _dots.currentContext?.findRenderObject();
    if (run != null && box is RenderBox && box.attached && box.hasSize) {
      RunGlide.mark(run, box.localToGlobal(box.size.centerRight(Offset.zero)));
    }
  }

  int? get _from {
    int? first;
    for (final s in widget.steps) {
      final at = s.startMs;
      if (at != null && (first == null || at < first)) first = at;
    }
    return first;
  }

  @override
  Widget build(BuildContext context) {
    final steps = widget.steps;
    final running = widget.running;
    final stopped = widget.stopped && !running;
    final summary = toolGroupSummary(steps, running: false, article: true);
    final what =
        summary.isEmpty ? '' : summary[0].toLowerCase() + summary.substring(1);
    // A step cut off by a stop did not fail.
    final failed = steps.where((s) => s.failed && !stepStopped(s)).length;
    final took = widget.took;
    final lit = _hover || widget.open;
    final quiet = kCompactTools
        ? sans(12, height: 18 / 12, color: AppColors.fg3, tabular: true)
        : sans(13, height: 20 / 13, color: AppColors.fg3, tabular: true);
    final head = running
        ? 'Working'
        : stopped
            ? (took != null && took.inSeconds > 0
                ? 'Stopped after ${formatWorkDuration(took)}'
                : 'Stopped')
            : took != null && took.inSeconds > 0
                ? 'Worked for ${formatWorkDuration(took)}'
                : 'Worked';
    final dot = Text(kCompactTools ? ' · ' : '  ·  ', style: quiet);
    var from = _from;
    // Compact: while it runs, the line names the step under way and its time.
    var head2 = head;
    if (kCompactTools && running) {
      final now = steps.lastWhere((s) => s.running, orElse: () => steps.last);
      final row = workRows([('now', now)], live: true).firstOrNull;
      if (row != null) {
        head2 = row.subject.isEmpty ? row.verb : '${row.verb} ${row.subject}';
      }
      from = now.startMs ?? from;
    }
    // Tight: the line counts the steps; what they were shows on hover and
    // when it opens.
    final count = '${steps.length} ${steps.length == 1 ? 'step' : 'steps'}';
    final anyRunning =
        steps.any((s) => s.running && s.mark != StepMark.waiting);
    if (kTightChat) {
      head2 = running && anyRunning
          ? head2
          : stopped
              ? 'Stopped · $count'
              : took != null && took.inSeconds > 0 && !running
                  ? '$count · ${formatWorkDuration(took)}'
                  : count;
      if (!(running && anyRunning)) from = null;
    }
    if (kStepsRight && running && anyRunning) {
      return _live(head2, from, quiet, failed);
    }
    final line = Semantics(
      button: true,
      expanded: widget.open,
      label: [
        head,
        if (!running && what.isNotEmpty) what,
        if (failed > 0) '$failed failed',
      ].join(', '),
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(kTightChat ? kGridIconLeft : 0,
                kCompactTools ? 1 : 4, 0, kCompactTools ? 1 : 4),
            child: Row(children: [
              SizedBox(
                width: 16,
                child: Center(
                    child: AppIcon(
                        running
                            ? 'working'
                            : stopped
                                ? 'stop'
                                : 'layers',
                        size: kCompactTools ? 12 : 14,
                        color: running ? AppColors.fg2 : AppColors.fg3)),
              ),
              const SizedBox(width: kTightChat ? kGridIconGap : 8),
              Flexible(
                flex: kCompactTools && running ? 1 : 0,
                fit: FlexFit.loose,
                child: Text(head2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: kCompactTools
                        ? quiet.copyWith(
                            color:
                                lit || running ? AppColors.fg2 : AppColors.fg3)
                        : sans(13,
                            height: 20 / 13,
                            color: lit || running
                                ? AppColors.fg1
                                : AppColors.fg2)),
              ),
              if (running && from != null) ...[
                dot,
                RunningClock(from: from, style: quiet, always: true),
              ],
              if (failed > 0) ...[
                dot,
                Text('$failed failed',
                    style: quiet.copyWith(color: AppColors.danger)),
              ],
              if (!kTightChat && !running && !stopped && what.isNotEmpty) ...[
                dot,
                Flexible(
                    child: Text(what,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: quiet)),
              ],
              const SizedBox(width: 6),
              DisclosureChevron(
                  open: widget.open,
                  down: true,
                  size: 13,
                  color: lit ? AppColors.fg1 : AppColors.fg3),
            ]),
          ),
        ),
      ),
    );
    return kTightChat && what.isNotEmpty
        ? Tooltip(
            message: what[0].toUpperCase() + what.substring(1),
            waitDuration: const Duration(milliseconds: 400),
            child: line)
        : line;
  }

  /// The live line: the step under way with a soft ring around its tool,
  /// its time, and at the right a circle for each kind used so far.
  Widget _live(String text, int? from, TextStyle quiet, int failed) {
    final steps = widget.steps;
    final now = steps.lastWhere((s) => s.running, orElse: () => steps.last);
    final kinds = runKinds(steps);
    final shown = kinds.length > _maxDots
        ? kinds.sublist(kinds.length - (_maxDots - 1))
        : kinds;
    final more = kinds.length - shown.length;
    if (widget.run != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _mark());
    }
    return Semantics(
      liveRegion: false,
      label: [text, '${steps.length} steps', if (failed > 0) '$failed failed']
          .join(', '),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(kGridIconLeft, 1, 0, 1),
        child: Row(children: [
          SizedBox(
            width: 16,
            height: 20,
            child: OverflowBox(
                minWidth: StepDot.size,
                minHeight: StepDot.size,
                maxWidth: StepDot.size,
                maxHeight: StepDot.size,
                child: StepDot(toolKind(now), ring: true)),
          ),
          const SizedBox(width: kGridIconGap),
          Expanded(
            child: Row(children: [
              Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: quiet.copyWith(color: AppColors.fg2)),
              ),
              if (from != null) ...[
                Text(' · ', style: quiet),
                RunningClock(from: from, style: quiet, always: true),
              ],
            ]),
          ),
          const SizedBox(width: 12),
          Row(key: _dots, mainAxisSize: MainAxisSize.min, children: [
            if (more > 0) ...[_MoreDot(more), const SizedBox(width: 3)],
            for (final (i, k) in shown.indexed) ...[
              if (i > 0) const SizedBox(width: 3),
              // Each kind appears as it is first used.
              TweenAnimationBuilder<double>(
                key: ValueKey(k.kind),
                tween: Tween(begin: 0, end: 1),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                builder: (_, v, child) => Opacity(
                    opacity: v,
                    child: Transform.scale(scale: .6 + .4 * v, child: child)),
                child: StepDot(k.kind, failed: k.failed),
              ),
            ],
          ]),
          const SizedBox(width: 8),
          Text('${steps.length}', style: quiet),
          if (failed > 0) ...[
            Text(' · ', style: quiet),
            Text('$failed failed',
                style: quiet.copyWith(color: AppColors.danger)),
          ],
        ]),
      ),
    );
  }
}

/// The steps of a run in one soft panel: a fill and no outline.
class WorkPanel extends StatelessWidget {
  const WorkPanel({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 4, bottom: 2),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
            color: Desk.cardFill, borderRadius: BorderRadius.circular(12)),
        child: child,
      );
}

/// A quiet notice on the transcript's grid, the size of a tool line: an
/// icon on the icon line, its words on the text line.
class GridNote extends StatelessWidget {
  const GridNote(this.text, {super.key, this.icon});
  final String text;
  final String? icon;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(kGridIconLeft, 1, 0, 1),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 16,
              height: 18,
              child: icon == null
                  ? null
                  : Center(
                      child: AppIcon(icon!, size: 12, color: AppColors.fg3))),
          const SizedBox(width: kGridIconGap),
          Expanded(
            child: Text(text,
                style: sans(12, height: 18 / 12, color: AppColors.fg3)),
          ),
        ]),
      );
}

/// The kind of tool a step is, by the icon its row shows.
String toolKind(ToolStep s) => _iconOf(s.tool);

String _kindName(String icon) => switch (icon) {
      'terminal' => 'commands',
      'edit' => 'edits',
      'globe' => 'web',
      'search' => 'searches',
      'file-text' => 'reads',
      _ => 'other steps',
    };

/// Each kind of tool in a run, in the order first used, and whether any
/// step of that kind failed.
List<({String kind, bool failed, int n})> runKinds(List<ToolStep> steps) {
  final order = <String>[];
  final failed = <String, bool>{};
  final n = <String, int>{};
  for (final s in steps) {
    final k = toolKind(s);
    if (!n.containsKey(k)) order.add(k);
    n[k] = (n[k] ?? 0) + 1;
    if (s.failed && !stepStopped(s)) failed[k] = true;
  }
  return [
    for (final k in order) (kind: k, failed: failed[k] ?? false, n: n[k]!)
  ];
}

/// One circle per step instead of one per kind, to compare.
const bool _dotPerStep = String.fromEnvironment('DOTS') == 'step';

/// How many circles a run shows before "+N".
const int _maxDots = _dotPerStep ? 8 : 4;

/// A small circle holding a tool's icon: quiet at rest, red when that
/// kind of step failed.
class StepDot extends StatelessWidget {
  const StepDot(this.icon,
      {super.key, this.failed = false, this.ring = false, this.fill = 1});
  final String icon;
  final bool failed;

  /// The step under way: a soft ring turns around it.
  final bool ring;

  /// How much of the circle's fill shows: it fades as the circle lands.
  final double fill;
  static const double size = 18;

  @override
  Widget build(BuildContext context) {
    final tone = failed ? AppColors.danger : AppColors.fg1;
    final dot = SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: tone.withValues(alpha: (failed ? .16 : .075) * fill),
        ),
        child: Center(
          child: AppIcon(icon,
              size: 11, color: failed ? AppColors.danger : AppColors.fg2),
        ),
      ),
    );
    if (!ring) return dot;
    return SizedBox.square(
      dimension: size,
      child: Stack(alignment: Alignment.center, children: [
        dot,
        SizedBox.square(
          dimension: size,
          child: CircularProgressIndicator(
              strokeWidth: 1.4, color: AppColors.fg2.withValues(alpha: .55)),
        ),
      ]),
    );
  }
}

/// "+3": the kinds that did not get a circle of their own.
class _MoreDot extends StatelessWidget {
  const _MoreDot(this.n, {super.key});
  final int n;
  @override
  Widget build(BuildContext context) => Container(
        height: StepDot.size,
        constraints: const BoxConstraints(minWidth: StepDot.size),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
            color: AppColors.fg1.withValues(alpha: .075),
            borderRadius: BorderRadius.circular(StepDot.size / 2)),
        alignment: Alignment.center,
        child: Text('+$n',
            style: sans(10.5, height: 1, color: AppColors.fg2, tabular: true)),
      );
}

/// One run's opening: shared by its circles at the right of a message and
/// the steps that unfold under it. Lives only as long as its chat.
class RunMotion extends ChangeNotifier {
  RunMotion({bool open = false})
      : _open = open,
        t = open ? 1 : 0;

  bool _open;
  bool get open => _open;

  /// 0 shut, 1 open; between, the circles are on their way.
  double t;

  /// The user asked for less motion: a plain fade.
  bool reduced = false;

  /// Whether the clicked row is being held in place while the chat moves.
  bool holding = false;

  /// Where each circle sits at rest, by kind ('+' for "+N").
  final dots = <String, GlobalKey>{};
  final _rowKeys = <String, GlobalKey>{};

  /// The rows that a circle lands on this frame: key, kind and order.
  final landing = <({GlobalKey key, String kind, int i, bool failed})>[];

  void toggle() {
    _open = !_open;
    holding = true;
    notifyListeners();
  }

  void tick(double v) {
    t = v;
    notifyListeners();
  }

  /// Each row's own progress: rows open one after another, slightly.
  double rowProgress(int i, int n) {
    if (t >= 1) return 1;
    if (t <= 0) return 0;
    final start = n <= 1 ? 0.0 : .35 * i / (n - 1);
    return ((t - start) / .65).clamp(0.0, 1.0);
  }

  bool flying(int i, int n) {
    final q = rowProgress(i, n);
    return !reduced && q > 0 && q < 1;
  }

  GlobalKey landingKey(String id, String kind, int i, {bool failed = false}) {
    final key = _rowKeys.putIfAbsent(id, GlobalKey.new);
    landing.add((key: key, kind: kind, i: i, failed: failed));
    return key;
  }
}

/// Where a run's circles sat on the live line, so they glide from there to
/// the message once it lands.
class RunGlide {
  static final _at = <String, (Offset, DateTime)>{};
  static void mark(String run, Offset at) {
    _at[run] = (at, DateTime.now());
    if (_at.length > 8) _at.remove(_at.keys.first);
  }

  static Offset? take(String run) {
    final v = _at.remove(run);
    if (v == null) return null;
    return DateTime.now().difference(v.$2) < const Duration(seconds: 3)
        ? v.$1
        : null;
  }
}

/// A finished run at the right of a message: a few small circles, one for
/// each kind of tool it used, then its step count at the right edge, with
/// the failures in red. A click, Enter or Space opens the steps under the
/// message, the circles flying to the rows; again closes them.
class RunTag extends StatefulWidget {
  const RunTag({
    super.key,
    required this.steps,
    required this.open,
    required this.onTap,
    this.motion,
    this.run,
    this.stopped = false,
  });
  final List<ToolStep> steps;
  final bool open;
  final VoidCallback onTap;
  final RunMotion? motion;

  /// The run's key, to glide in from the live line.
  final String? run;

  /// The user stopped it: said after the count.
  final bool stopped;

  @override
  State<RunTag> createState() => _RunTagState();
}

class _RunTagState extends State<RunTag> with SingleTickerProviderStateMixin {
  bool _hover = false;
  bool _focus = false;
  AnimationController? _glide;
  Offset _from = Offset.zero;
  final _dots = GlobalKey();

  @override
  void initState() {
    super.initState();
    final run = widget.run;
    final from = run == null ? null : RunGlide.take(run);
    if (from == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _dots.currentContext?.findRenderObject();
      if (!mounted || box is! RenderBox || !box.attached) return;
      if (MediaQuery.disableAnimationsOf(context)) return;
      final now = box.localToGlobal(box.size.centerRight(Offset.zero));
      final by = from - now;
      if (by.distance < 1) return;
      _from = by;
      final c = _glide = AnimationController(
          vsync: this, duration: const Duration(milliseconds: 280));
      c.addListener(() => setState(() {}));
      c.forward().whenComplete(() {
        c.dispose();
        if (mounted) setState(() => _glide = null);
      });
    });
  }

  @override
  void dispose() {
    _glide?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.motion;
    return m == null
        ? _tag(context, widget.open ? 1 : 0)
        : AnimatedBuilder(
            animation: m, builder: (context, _) => _tag(context, m.t));
  }

  Widget _tag(BuildContext context, double t) {
    final steps = widget.steps;
    final failed = steps.where((s) => s.failed && !stepStopped(s)).length;
    final open = widget.motion?.open ?? widget.open;
    final lit = _hover || _focus;
    final quiet = sans(12,
        height: 16 / 12, color: lit ? AppColors.fg2 : Desk.time, tabular: true);
    final kinds = runKinds(steps);
    final what = [
      for (final k in kinds) '${k.n} ${_kindName(k.kind)}',
    ].join(', ');
    final count = '${steps.length} ${steps.length == 1 ? 'step' : 'steps'}';
    final said = [
      count,
      if (failed > 0) '$failed failed',
      if (widget.stopped) 'stopped',
    ].join(', ');
    final m = widget.motion;
    final hidden = m != null && !m.reduced && t > 0;
    // The circles: one per kind, or one per step to compare.
    final shown = _dotPerStep
        ? [
            for (final s in steps)
              (kind: toolKind(s), failed: s.failed && !stepStopped(s), n: 1)
          ]
        : kinds;
    final more = shown.length > _maxDots ? shown.length - (_maxDots - 1) : 0;
    final dots = more > 0 ? shown.take(_maxDots - 1).toList() : shown;
    Widget dot(String kind, Widget child) {
      final key = m?.dots.putIfAbsent(kind, GlobalKey.new);
      return KeyedSubtree(key: _dotPerStep ? null : key, child: child);
    }

    final row = Row(key: _dots, mainAxisSize: MainAxisSize.min, children: [
      for (final (i, k) in dots.indexed) ...[
        if (i > 0) const SizedBox(width: 3),
        dot(k.kind, StepDot(k.kind, failed: k.failed)),
      ],
      if (more > 0) ...[
        const SizedBox(width: 3),
        dot('+', _MoreDot(more)),
      ],
    ]);
    Widget tag = Row(mainAxisSize: MainAxisSize.min, children: [
      // Its room is kept at rest, so hovering never moves a thing.
      Opacity(
        opacity: lit ? 1 : 0,
        child: DisclosureChevron(
            open: open, down: true, size: 12, color: AppColors.fg2),
      ),
      const SizedBox(width: 4),
      Opacity(
        opacity: hidden ? 0 : 1 - (m?.reduced ?? false ? t : 0),
        child: _glide == null
            ? row
            : Transform.translate(
                offset:
                    _from * (1 - Curves.easeOutCubic.transform(_glide!.value)),
                child: row),
      ),
      const SizedBox(width: 8),
      // The count stays where it is, open or shut.
      Text('${steps.length}', style: quiet),
      if (failed > 0) ...[
        Text(' · ', style: quiet),
        Text('$failed failed', style: quiet.copyWith(color: AppColors.danger)),
      ],
      if (widget.stopped) ...[
        Text(' · ', style: quiet),
        Text('stopped', style: quiet),
      ],
    ]);
    return Semantics(
      button: true,
      expanded: open,
      label: [said, what].where((e) => e.isNotEmpty).join(': '),
      excludeSemantics: true,
      child: Transform.translate(
        offset: const Offset(6, 0),
        child: FocusableActionDetector(
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          mouseCursor: SystemMouseCursors.click,
          actions: {
            ActivateIntent:
                CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap()),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Tooltip(
              message: [
                '${[count, if (failed > 0) '$failed failed'].join(', ')}',
                if (what.isNotEmpty) what[0].toUpperCase() + what.substring(1),
              ].join('\n'),
              waitDuration: const Duration(milliseconds: 500),
              child: Container(
                constraints: const BoxConstraints(minHeight: 24),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: lit ? Desk.hoverFill : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                foregroundDecoration: deskFocusRing(_focus, 12),
                child: tag,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A run's steps under the message they led to. Shut, it is nothing at
/// all; opening, its rows unfold one after another and the circles fly
/// from the message's right to each row's icon. Backwards to close.
class StepsUnfold extends StatefulWidget {
  const StepsUnfold({super.key, required this.motion, required this.builder});
  final RunMotion motion;

  /// The panel, given the motion to pass to its [WorkLog].
  final Widget Function(RunMotion motion) builder;

  @override
  State<StepsUnfold> createState() => _StepsUnfoldState();
}

class _StepsUnfoldState extends State<StepsUnfold>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;
  late bool _target;
  final _box = GlobalKey();

  @override
  void initState() {
    super.initState();
    _target = widget.motion.open;
    widget.motion.addListener(_changed);
  }

  @override
  void didUpdateWidget(StepsUnfold old) {
    super.didUpdateWidget(old);
    if (old.motion != widget.motion) {
      old.motion.removeListener(_changed);
      widget.motion.addListener(_changed);
      _target = widget.motion.open;
    }
  }

  void _changed() {
    final m = widget.motion;
    if (m.open == _target) return;
    _target = m.open;
    m.reduced = MediaQuery.disableAnimationsOf(context);
    final c = _c ??= AnimationController(
        vsync: this,
        value: m.t,
        duration: Duration(milliseconds: m.reduced ? 140 : 260))
      ..addListener(() => m.tick(_c!.value))
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed || s == AnimationStatus.dismissed) {
          m.holding = false;
          // Nothing kept running once it has settled.
          final done = _c;
          _c = null;
          WidgetsBinding.instance.addPostFrameCallback((_) => done?.dispose());
          if (mounted) setState(() {});
        }
      });
    if (m.open) {
      c.forward();
    } else {
      c.reverse();
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.motion.removeListener(_changed);
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.motion;
    return AnimatedBuilder(
      animation: m,
      builder: (context, _) {
        if (m.t <= 0 && !m.open) return const SizedBox.shrink();
        final panel = widget.builder(m);
        if (m.reduced) {
          return Opacity(opacity: m.t.clamp(0, 1), child: panel);
        }
        final moving = m.t > 0 && m.t < 1;
        return Stack(key: _box, clipBehavior: Clip.none, children: [
          panel,
          if (moving) ..._flights(m),
        ]);
      },
    );
  }

  /// Each row's circle on its way: from where it sat beside the message to
  /// the row's icon, read from the last frame's layout.
  List<Widget> _flights(RunMotion m) {
    final me = _box.currentContext?.findRenderObject();
    if (me is! RenderBox || !me.hasSize) return const [];
    final n =
        m.landing.isEmpty ? 0 : m.landing.map((l) => l.i).reduce(math.max) + 1;
    final out = <Widget>[];
    for (final l in m.landing) {
      final from =
          (m.dots[l.kind] ?? m.dots['+'])?.currentContext?.findRenderObject();
      final to = l.key.currentContext?.findRenderObject();
      if (from is! RenderBox || to is! RenderBox) continue;
      if (!from.attached || !to.attached) continue;
      final a =
          me.globalToLocal(from.localToGlobal(from.size.center(Offset.zero)));
      final b = me.globalToLocal(to.localToGlobal(const Offset(kGridIcon, 10)));
      // A row below what the panel shows gets no circle.
      if (b.dy > me.size.height || b.dy < 0) continue;
      final q = m.rowProgress(l.i, n);
      if (q <= 0 || q >= 1) continue;
      final p = Curves.easeInOutCubic.transform(q);
      final at = Offset.lerp(a, b, p)!;
      out.add(Positioned(
        left: at.dx - StepDot.size / 2,
        top: at.dy - StepDot.size / 2,
        child: IgnorePointer(
            child: StepDot(l.kind, failed: l.failed, fill: 1 - p)),
      ));
    }
    return out;
  }
}

/// Keeps what sits above it still while it grows or shrinks inside a list
/// held at its bottom: the chat below moves instead. Only while [motion]
/// is opening or closing because of a click.
class HoldPlace extends SingleChildRenderObjectWidget {
  const HoldPlace({super.key, required this.motion, super.child});
  final RunMotion motion;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHoldPlace(motion, Scrollable.maybeOf(context));

  @override
  void updateRenderObject(BuildContext context, _RenderHoldPlace r) => r
    ..motion = motion
    ..scroll = Scrollable.maybeOf(context);
}

class _RenderHoldPlace extends RenderProxyBox {
  _RenderHoldPlace(this.motion, this.scroll);
  RunMotion motion;
  ScrollableState? scroll;
  double? _was;

  @override
  void performLayout() {
    super.performLayout();
    final h = size.height;
    final was = _was;
    _was = h;
    if (was == null || (h - was).abs() < .01 || !motion.holding) return;
    final s = scroll;
    if (s == null || s.axisDirection != AxisDirection.up) return;
    final p = s.position;
    // Above the bottom of a list held at its end, growth pushes up what
    // is above; moving the list by as much keeps it where it was.
    if (p is AnchoredScrollPosition) {
      p.pending += h - was;
    } else {
      p.correctBy(h - was);
    }
  }
}
