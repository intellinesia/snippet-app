import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../chat/anchored_scroll.dart' show AnchoredScrollPosition;
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';

import '../../app_activity.dart';
import '../../chat/model/step.dart';
import '../../chat/model/step_groups.dart';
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
import '../../app_popover.dart' show DeskGlass;
import '../desk_rail.dart' show deskFocusRing;
import '../../chat/chat_faces.dart';
import 'agent_notes.dart' show AgentNote, agentFace, agentNoteName;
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
            // The command names its panel, never a label like "Output".
            : row.isCommand
                ? (row.subject.isEmpty ? row.verb : row.subject)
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

/// Programs whose second word says what they do: "git checkout".
const _withSub = {
  'git',
  'gh',
  'flutter',
  'dart',
  'npm',
  'pnpm',
  'yarn',
  'cargo',
  'go',
  'docker',
  'kubectl',
  'make',
  'brew',
  'pip',
  'pip3',
  'uv',
  'bun',
  'deno',
  'systemctl',
  'journalctl',
  'apt',
  'apt-get',
  'gcloud',
  'aws',
};

final _quotes = RegExp('^[\'"]|[\'"]\$');

/// A shell command as a few words to read at a glance: each part's program,
/// its sub-command where it has one, and the file it acts on by name, with
/// variables, flags, hashes and quoting left out. "C=61da…; git checkout -q
/// --detach $C && git rev-parse HEAD" reads "git checkout, git rev-parse".
/// Empty when nothing readable is left, so the caller keeps its own words.
String readableCommand(String command) {
  final parts = command
      .split(RegExp(r'\n|;|&&|\|\||\|'))
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty);
  final said = <String>[];
  for (final part in parts) {
    final words =
        part.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    var i = 0;
    // Leading assignments and wrappers say nothing about what runs.
    while (i < words.length &&
        (RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=').hasMatch(words[i]) ||
            const {'sudo', 'env', 'time', 'exec', 'nohup', 'timeout'}
                .contains(words[i]) ||
            RegExp(r'^\d+[smh]?$').hasMatch(words[i]))) {
      i++;
    }
    if (i >= words.length) continue;
    final prog = words[i].split('/').last;
    if (prog.isEmpty || prog.startsWith(r'$') || prog.startsWith('-')) {
      continue;
    }
    // Moving about, and plumbing after the first part, add nothing to read.
    if (prog == 'cd' ||
        said.isNotEmpty &&
            const {'echo', 'true', 'false', 'set', 'export', 'tail', 'head'}
                .contains(prog)) {
      continue;
    }
    String? arg(int from) {
      for (var k = from; k < words.length; k++) {
        final w = words[k];
        if (w.startsWith('-') ||
            w.startsWith(r'$') ||
            w.contains('=') ||
            w.startsWith('<') ||
            w.startsWith('>') ||
            w.startsWith('2>')) {
          continue;
        }
        return w.replaceAll(_quotes, '');
      }
      return null;
    }

    var said1 = prog;
    if (_withSub.contains(prog)) {
      final sub = arg(i + 1);
      if (sub != null) said1 = '$prog $sub';
    } else {
      final target = arg(i + 1);
      if (target != null &&
          (target.contains('/') || RegExp(r'\.\w{1,6}$').hasMatch(target))) {
        final name = target.split('/').where((x) => x.isNotEmpty).lastOrNull;
        if (name != null && name.length <= 32) said1 = '$prog $name';
      }
    }
    if (!said.contains(said1)) said.add(said1);
    if (said.length == 3) break;
  }
  return said.join(', ');
}

/// The ask a step of a run holds up, as the screen draws it, on the grid.
class HeldAsk extends StatelessWidget {
  const HeldAsk({super.key});

  @override
  Widget build(BuildContext context) {
    final ask = WorkLogScope.maybeOf(context)?.waitingAsk;
    if (ask == null) return const SizedBox.shrink();
    return Padding(
        padding: kTightChat
            ? const EdgeInsets.only(top: 3, bottom: 3)
            : const EdgeInsets.fromLTRB(12, 4, 12, 6),
        child: ask);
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
    this.notes = const [],
  });

  final List<ToolStep> steps;
  final bool open;
  final VoidCallback onTap;
  final Duration? took;
  final bool running;
  final bool stopped;

  /// The run's key, so its circles glide to the message once it lands.
  final String? run;

  /// Messages with other agents in the same stretch, each after that many
  /// [steps]: the live line carries the whole group so far, so their faces
  /// sit with the circles and nothing else stands for the group.
  final List<(int, AgentNote)> notes;

  @override
  State<WorkFold> createState() => _WorkFoldState();
}

class _WorkFoldState extends State<WorkFold> {
  bool _hover = false;
  final _dots = GlobalKey();

  /// The steps so far, for a glass opened on the live line.
  ValueNotifier<List<ToolStep>>? _liveSteps;

  Future<void> _openLive() async {
    final box = _dots.currentContext?.findRenderObject();
    final me = context.findRenderObject();
    if (box is! RenderBox || !box.attached || _liveSteps != null) return;
    final at = box.localToGlobal(Offset.zero) & box.size;
    final right = me is RenderBox
        ? me.localToGlobal(Offset(me.size.width, 0)).dx
        : at.right;
    final live = _liveSteps = ValueNotifier(widget.steps);
    await showStepsGlass(context,
        from: at.inflate(3),
        right: right,
        steps: const [],
        live: live,
        notes: widget.notes,
        faces: ChatFaces.of(context));
    _liveSteps = null;
    live.dispose();
  }

  @override
  void didUpdateWidget(WorkFold old) {
    super.didUpdateWidget(old);
    final live = _liveSteps;
    if (live != null && !identical(old.steps, widget.steps)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(live, _liveSteps)) live.value = widget.steps;
      });
    }
  }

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
      final cmd = now.args is Map ? (now.args as Map)['command'] : null;
      final short = cmd is String ? readableCommand(cmd) : '';
      if (short.isNotEmpty) {
        head2 = 'Running $short';
      } else if (row != null) {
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
          // Between two steps of a run still going: it is working, and its
          // time counts from the run's start.
          : running && kStepsRight
              ? 'Working'
              : stopped
                  ? 'Stopped · $count'
                  : took != null && took.inSeconds > 0 && !running
                      ? '$count · ${formatWorkDuration(took)}'
                      : count;
      if (running && !anyRunning && kStepsRight) {
        from = _from;
      } else if (!(running && anyRunning)) {
        from = null;
      }
    }
    if (kStepsRight && running) {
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
    final showFaces = ChatFaces.of(context);
    final kinds =
        showFaces ? runKinds(steps) : runKindsWith(steps, widget.notes);
    final shown = kinds.length > _maxDots
        ? _keepFailed(kinds.reversed.toList(), _maxDots - 1).reversed.toList()
        : kinds;
    final more = kinds.length - shown.length;
    // Who wrote: each agent once, in the order they first did.
    final faces = <String>[
      if (showFaces)
        for (final (_, n) in widget.notes)
          if (!n.outbound) n.agentId,
    ].toSet().toList();
    if (showFaces && faces.isEmpty && widget.notes.isNotEmpty) {
      faces.add(widget.notes.first.$2.agentId);
    }
    if (widget.run != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _mark());
    }
    return Semantics(
      liveRegion: false,
      label: [
        text,
        if (widget.notes.isNotEmpty)
          '${widget.notes.length} ${widget.notes.length == 1 ? 'message' : 'messages'}',
        '${steps.length} steps',
        if (failed > 0) '$failed failed'
      ].join(', '),
      excludeSemantics: true,
      // The whole line opens the steps so far, not only its circles.
      child: MouseRegion(
        cursor: kGlassSteps ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: kGlassSteps ? _openLive : null,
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
                    // A turning ring alone: the circles at the right already
                    // name the kinds of step, so the tool is not shown twice.
                    child: SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(
                          strokeWidth: 1.4,
                          color: AppColors.fg2.withValues(alpha: .7)),
                    )),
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
              if (kGlassSteps)
                _liveTap(Row(mainAxisSize: MainAxisSize.min, children: [
                  if (faces.isNotEmpty) ...[
                    _Overlap(children: [
                      for (final id in faces.take(3))
                        SizedBox.square(
                            dimension: StepDot.size,
                            child: Center(
                                child: agentFace(id, size: StepDot.size))),
                    ]),
                    if (kCountsApart) ...[
                      const SizedBox(width: kTagPair),
                      Text('${widget.notes.length}', style: quiet),
                      const SizedBox(width: kTagBetween),
                    ] else
                      const SizedBox(width: 3),
                  ],
                  _liveDots(more, shown),
                  const SizedBox(width: kTagPair),
                  Text(
                      '${showFaces && kCountsApart ? steps.length : steps.length + widget.notes.length}',
                      style: quiet),
                  if (failed > 0) ...[
                    Text(' · ', style: quiet),
                    Text('$failed failed',
                        style: quiet.copyWith(color: AppColors.danger)),
                  ],
                ]))
              else ...[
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
                          child: Transform.scale(
                              scale: .6 + .4 * v, child: child)),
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
              ],
            ]),
          ),
        ),
      ),
    );
  }

  /// A click on the live line's circles opens the steps so far in glass.
  Widget _liveTap(Widget child) => Semantics(
        button: true,
        label: 'Show the steps so far',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openLive,
            child: Opacity(opacity: _liveSteps == null ? 1 : 0, child: child),
          ),
        ),
      );

  Widget _liveDots(int more, List<({String kind, bool failed, int n})> shown) {
    final overlap = shown.length + (more > 0 ? 1 : 0) > 1;
    return _Overlap(key: _dots, children: [
      for (final k in shown) StepDot(k.kind, failed: k.failed, ringed: overlap),
      if (more > 0) _MoreDot(more, ringed: overlap),
    ]);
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

/// What a message with another agent shows as among the circles, where the
/// chat shows no faces: the chat bubble that tools which read or send chats
/// already use, so the two share one circle.
const String kNoteKind = 'sessions';

/// The grouped line's spacing: a count sits this close to its icons...
const double kTagPair = 5;

/// ...and the pairs (faces and their count, circles and theirs) this far
/// apart. The arrow at the start sits from the first icon as a count does.
const double kTagBetween = 12;

/// The grouped line's fill pads its end this much.
const double _tagEnd = 8;

/// [runKinds] with the messages beside the steps counted in as [kNoteKind],
/// each where it came.
List<({String kind, bool failed, int n})> runKindsWith(
    List<ToolStep> steps, List<(int, AgentNote)> notes) {
  final order = <String>[];
  final failed = <String, bool>{};
  final n = <String, int>{};
  void add(String k, bool f) {
    if (!n.containsKey(k)) order.add(k);
    n[k] = (n[k] ?? 0) + 1;
    if (f) failed[k] = true;
  }

  var j = 0;
  for (var i = 0; i <= steps.length; i++) {
    while (j < notes.length && notes[j].$1 <= i) {
      add(kNoteKind, false);
      j++;
    }
    if (i < steps.length) {
      add(toolKind(steps[i]), steps[i].failed && !stepStopped(steps[i]));
    }
  }
  return [
    for (final k in order) (kind: k, failed: failed[k] ?? false, n: n[k]!)
  ];
}

/// The first [n] circles, but a kind that failed always keeps its own, so
/// a failure never hides inside "+N". Kept in their order.
List<({String kind, bool failed, int n})> _keepFailed(
    List<({String kind, bool failed, int n})> all, int n) {
  final keep = <int>{
    for (final (i, k) in all.indexed)
      if (k.failed) i
  };
  for (var i = 0; i < all.length && keep.length < n; i++) {
    keep.add(i);
  }
  final pick = keep.toList()..sort();
  return [for (final i in pick.take(math.max(n, 1))) all[i]];
}

/// One circle per step instead of one per kind, to compare.
const bool _dotPerStep = String.fromEnvironment('DOTS') == 'step';

/// How many circles a run shows before "+N".
const int _maxDots = _dotPerStep ? 8 : 4;

/// A small circle holding a tool's icon: quiet at rest, red when that
/// kind of step failed.
class StepDot extends StatelessWidget {
  const StepDot(this.icon,
      {super.key,
      this.failed = false,
      this.ring = false,
      this.fill = 1,
      this.ringed = false});
  final String icon;

  /// In an overlapping cluster: a thin ring of the chat's ground keeps
  /// each circle apart from the one under it.
  final bool ringed;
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
          // Over each other, each one needs a solid fill.
          color: ringed
              ? Color.alphaBlend(
                  tone.withValues(alpha: failed ? .2 : .1), AppColors.surface1)
              : tone.withValues(alpha: (failed ? .16 : .075) * fill),
          border:
              ringed ? Border.all(color: AppColors.surface1, width: 2) : null,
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
  const _MoreDot(this.n, {super.key, this.ringed = false});
  final int n;
  final bool ringed;
  @override
  Widget build(BuildContext context) => Container(
        height: StepDot.size,
        constraints: const BoxConstraints(minWidth: StepDot.size),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
            color: ringed
                ? Color.alphaBlend(
                    AppColors.fg1.withValues(alpha: .1), AppColors.surface1)
                : AppColors.fg1.withValues(alpha: .075),
            border: ringed
                ? Border.all(color: AppColors.surface1, width: 1.5)
                : null,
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

  /// What flies, for a kind: a tool's circle by default, or an agent's face.
  Widget Function(String kind, bool failed, double fill)? flyer;

  /// Whether the clicked row is being held in place while the chat moves.
  bool holding = false;

  /// A step's bubble that opens holds the row above it for a moment too.
  DateTime? _holdUntil;
  void holdAWhile() =>
      _holdUntil = DateTime.now().add(const Duration(milliseconds: 600));
  bool get holds => holding || (_holdUntil?.isAfter(DateTime.now()) ?? false);

  /// Where each circle sits at rest, by kind ('+' for "+N").
  final dots = <String, GlobalKey>{};
  final _rowKeys = <String, GlobalKey>{};

  /// The rows that a circle lands on this frame: key, kind and order.
  final landing =
      <({GlobalKey key, String kind, int i, bool failed, Offset anchor})>[];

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

  GlobalKey landingKey(String id, String kind, int i,
      {bool failed = false, Offset anchor = const Offset(kGridIcon, 10)}) {
    final key = _rowKeys.putIfAbsent(id, GlobalKey.new);
    landing.add((key: key, kind: kind, i: i, failed: failed, anchor: anchor));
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
    this.took,
    this.notes = const [],
  });
  final List<ToolStep> steps;
  final bool open;
  final VoidCallback onTap;
  final RunMotion? motion;
  final Duration? took;

  /// Messages with other agents between the same two chat messages, each
  /// after the number of steps that came before it. The tag shows their
  /// faces before the circles, and the glass lists both in the order they
  /// happened.
  final List<(int, AgentNote)> notes;

  /// The run's key, to glide in from the live line.
  final String? run;

  /// The user stopped it: said after the count.
  final bool stopped;

  @override
  State<RunTag> createState() => _RunTagState();
}

class _RunTagState extends State<RunTag>
    with SingleTickerProviderStateMixin, OneLit {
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

  bool _glass = false;

  /// Glass: the circles grow into the bubble; otherwise as the chat says.
  Future<void> _tap({bool atFailure = false}) async {
    if (!kGlassSteps) return widget.onTap();
    final box = _dots.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || _glass) return;
    final at = box.localToGlobal(Offset.zero) & box.size;
    final tag = context.findRenderObject();
    final right = tag is RenderBox
        ? tag.localToGlobal(Offset(tag.size.width, 0)).dx
        : at.right;
    setState(() => _glass = true);
    await showStepsGlass(context,
        from: at.inflate(3),
        right: right,
        took: widget.took,
        atFailure: atFailure,
        notes: widget.notes,
        steps: [for (final (i, s) in widget.steps.indexed) ('$i', s)]);
    if (mounted) setState(() => _glass = false);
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
    final lit = this.lit(_hover, _focus);
    final quiet = sans(12,
        height: 16 / 12, color: lit ? AppColors.fg2 : Desk.time, tabular: true);
    final notes = widget.notes;
    // A chat with one agent shows no faces: its messages are circles too,
    // counted with the steps.
    final showFaces = ChatFaces.of(context);
    final kinds = showFaces ? runKinds(steps) : runKindsWith(steps, notes);
    final what = [
      for (final k in kinds) '${k.n} ${_kindName(k.kind)}',
    ].join(', ');
    final count = '${steps.length} ${steps.length == 1 ? 'step' : 'steps'}';
    final words = notes.isEmpty
        ? count
        : '${notes.length} ${notes.length == 1 ? 'message' : 'messages'}, '
            '$count';
    final said = [
      words,
      if (failed > 0) '$failed failed',
      if (widget.stopped) 'stopped',
    ].join(', ');
    // Who wrote: each agent once, in the order they first did.
    final faces = <String>[
      if (showFaces)
        for (final (_, n) in notes)
          if (!n.outbound) n.agentId,
    ].toSet().toList();
    if (showFaces && faces.isEmpty && notes.isNotEmpty) {
      faces.add(notes.first.$2.agentId);
    }
    final total =
        showFaces && kCountsApart ? steps.length : steps.length + notes.length;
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
    final dots = more > 0 ? _keepFailed(shown, _maxDots - 1) : shown;
    Widget dot(String kind, Widget child) {
      final key = m?.dots.putIfAbsent(kind, GlobalKey.new);
      return KeyedSubtree(key: _dotPerStep ? null : key, child: child);
    }

    // A ring of the chat's ground only keeps overlapping circles apart.
    final overlap = dots.length + (more > 0 ? 1 : 0) > 1;
    final row = kGlassSteps
        ? _Overlap(key: _dots, children: [
            for (final k in dots)
              StepDot(k.kind, failed: k.failed, ringed: overlap),
            if (more > 0) _MoreDot(more, ringed: overlap),
          ])
        : Row(key: _dots, mainAxisSize: MainAxisSize.min, children: [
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
      const SizedBox(width: kTagPair),
      if (faces.isNotEmpty) ...[
        _Overlap(children: [
          for (final id in faces.take(3))
            SizedBox.square(
                dimension: StepDot.size,
                child: Center(child: agentFace(id, size: StepDot.size))),
        ]),
        if (kCountsApart) ...[
          const SizedBox(width: kTagPair),
          Text('${notes.length}', style: quiet),
          const SizedBox(width: kTagBetween),
        ] else
          const SizedBox(width: 3),
      ],
      Opacity(
        opacity: hidden ? 0 : 1 - (m?.reduced ?? false ? t : 0),
        child: _glide == null
            ? row
            : Transform.translate(
                offset:
                    _from * (1 - Curves.easeOutCubic.transform(_glide!.value)),
                child: row),
      ),
      const SizedBox(width: kTagPair),
      // The count stays where it is, open or shut: everything between the
      // two messages, or the steps alone when the faces keep their own.
      Text('$total', style: quiet),
      if (failed > 0) ...[
        Text(' · ', style: quiet),
        // The failure count opens the steps at the first failure.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: kGlassSteps ? () => _tap(atFailure: true) : null,
          child: Text('$failed failed',
              style: quiet.copyWith(color: AppColors.danger)),
        ),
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
        // The count ends on the chat's right line; the fill's end padding
        // hangs past it.
        offset: const Offset(_tagEnd, 0),
        child: FocusableActionDetector(
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          mouseCursor: SystemMouseCursors.click,
          actions: {
            ActivateIntent:
                CallbackAction<ActivateIntent>(onInvoke: (_) => _tap()),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _tap,
            child: Tooltip(
              message: [
                '${[words, if (failed > 0) '$failed failed'].join(', ')}',
                if (what.isNotEmpty) what[0].toUpperCase() + what.substring(1),
              ].join('\n'),
              waitDuration: const Duration(milliseconds: 500),
              child: Container(
                constraints: const BoxConstraints(minHeight: 24),
                // Even at both ends: the arrow's glyph sits 2 inside its box,
                // so the start is 2 shorter than the end.
                padding: const EdgeInsets.fromLTRB(_tagEnd - 2, 3, _tagEnd, 3),
                decoration: BoxDecoration(
                  color: lit ? Desk.hoverFill : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                foregroundDecoration: deskFocusRing(keyed(_focus), 12),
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
      final b = me.globalToLocal(to.localToGlobal(l.anchor));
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
            child: m.flyer?.call(l.kind, l.failed, 1 - p) ??
                StepDot(l.kind, failed: l.failed, fill: 1 - p)),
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
    if (was == null || (h - was).abs() < .01 || !motion.holds) return;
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

/// A run's steps once its circles open: each step a small bubble with a
/// short sentence, on the text line, a failure red at a glance. A bubble
/// opens on its own, in place, to its output, its changes or its error;
/// the others stay small. Circles fly into the bubbles, and back.
class StepBubbles extends StatefulWidget {
  const StepBubbles(
      {super.key, required this.steps, this.motion, this.onOpenFile});
  final List<(String, ToolStep)> steps;
  final RunMotion? motion;
  final void Function(String path)? onOpenFile;

  @override
  State<StepBubbles> createState() => _StepBubblesState();
}

class _StepBubblesState extends State<StepBubbles> {
  final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final m = widget.motion;
    return m == null
        ? _bubbles(context)
        : AnimatedBuilder(animation: m, builder: (c, _) => _bubbles(c));
  }

  Widget _bubbles(BuildContext context) {
    final rows = workRows(widget.steps, live: false);
    final m = widget.motion;
    m?.landing.clear();
    final n = rows.length;
    return Padding(
      padding: const EdgeInsets.only(left: kGridText),
      child: LayoutBuilder(
        builder: (context, box) => Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final (i, r) in rows.indexed)
              _unfold(
                m,
                i,
                n,
                _StepBubble(
                  key: m == null
                      ? ValueKey(r.id)
                      : m.landingKey(r.id, r.icon, i,
                          failed: r.state == WorkState.failed,
                          anchor: const Offset(13, 12)),
                  row: r,
                  open: _open.contains(r.id),
                  width: box.maxWidth,
                  hideIcon: m != null && m.flying(i, n),
                  onTap: () {
                    // The message above holds still while this one grows.
                    m?.holdAWhile();
                    setState(() {
                      if (!_open.remove(r.id)) _open.add(r.id);
                    });
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _unfold(RunMotion? m, int i, int n, Widget child) {
    if (m == null || m.reduced) return child;
    final q = m.rowProgress(i, n);
    if (q >= 1) return child;
    final v = Curves.easeOutCubic.transform(q);
    return Opacity(
      opacity: math.min(1, q * 1.6),
      child: Transform.scale(
          scale: .7 + .3 * v, alignment: Alignment.centerLeft, child: child),
    );
  }
}

class _StepBubble extends StatefulWidget {
  const _StepBubble({
    super.key,
    required this.row,
    required this.open,
    required this.width,
    required this.onTap,
    this.hideIcon = false,
  });
  final WorkRow row;
  final bool open;
  final double width;
  final VoidCallback onTap;
  final bool hideIcon;

  @override
  State<_StepBubble> createState() => _StepBubbleState();
}

class _StepBubbleState extends State<_StepBubble> with OneLit {
  bool _hover = false;
  bool _focus = false;

  /// What it says closed: the verb and a short subject, a file by its name.
  String get _short {
    final r = widget.row;
    var subject = r.subject;
    if (!r.isCommand && (r.file != null || subject.contains('/'))) {
      subject =
          subject.split('/').where((p) => p.isNotEmpty).lastOrNull ?? subject;
    }
    final text = subject.isEmpty ? r.verb : '${r.verb} $subject';
    return text.length > 44 ? '${text.substring(0, 43)}\u2026' : text;
  }

  Widget? _detail() => stepDetail(widget.row);

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final failed = r.state == WorkState.failed;
    final open = widget.open;
    final lit = this.lit(_hover, _focus);
    final tone = failed ? AppColors.danger : AppColors.fg1;
    final fill =
        tone.withValues(alpha: failed ? (lit ? .2 : .14) : (lit ? .11 : .065));
    final words = sans(12,
        height: 16 / 12, color: failed ? AppColors.danger : AppColors.fg2);
    final facts = sans(12,
        height: 16 / 12,
        color: failed ? AppColors.danger : AppColors.fg3,
        tabular: true);
    final icon = SizedBox(
      width: 14,
      child: widget.hideIcon
          ? null
          : AppIcon(r.icon,
              size: 11, color: failed ? AppColors.danger : AppColors.fg2),
    );
    final head = Row(
        mainAxisSize: open ? MainAxisSize.max : MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 5),
          Flexible(
            fit: open ? FlexFit.tight : FlexFit.loose,
            child: Text(
                open
                    ? (r.subject.isEmpty ? r.verb : '${r.verb} ${r.subject}')
                    : _short,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: words.copyWith(
                    fontFamily:
                        open && r.isCommand ? codeMono(12).fontFamily : null)),
          ),
          if (failed && !open) ...[
            const SizedBox(width: 6),
            Text(
                r.facts.firstWhere((f) => f.startsWith('exit'),
                    orElse: () => 'failed'),
                style: facts),
          ],
          if (open && r.facts.isNotEmpty) ...[
            const SizedBox(width: 12),
            Text(r.facts.join(' · '), style: facts),
          ],
        ]);
    final detail = open ? _detail() : null;
    final body = AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: Container(
        width: open ? widget.width : null,
        constraints: BoxConstraints(maxWidth: widget.width),
        padding: open
            ? const EdgeInsets.fromLTRB(8, 4, 10, 8)
            : const EdgeInsets.fromLTRB(6, 4, 10, 4),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(open ? 12 : 12),
        ),
        foregroundDecoration: deskFocusRing(keyed(_focus), 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            head,
            if (detail != null) ...[
              const SizedBox(height: 6),
              Padding(padding: const EdgeInsets.only(left: 19), child: detail),
            ],
          ],
        ),
      ),
    );
    return Semantics(
      button: true,
      expanded: open,
      label: _sentence(r),
      excludeSemantics: !open,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        mouseCursor: SystemMouseCursors.click,
        actions: {
          ActivateIntent:
              CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap()),
        },
        child: GestureDetector(
            behavior: HitTestBehavior.opaque, onTap: widget.onTap, child: body),
      ),
    );
  }
}

/// A step's output, changes or error, shortened to [lines].
Widget? stepDetail(WorkRow r, {int max = 8}) {
  final step = r.step;
  if (r.changes.isNotEmpty) {
    final d = diffPreview(r.changes);
    if (d.lines.isNotEmpty) return _DiffPreview(d.lines);
  }
  var lines = stepOutput(step);
  if (lines.isEmpty) {
    final text = step.data?['content'] ?? step.data?['text'];
    if (text is String) lines = shownLines(text);
  }
  if (lines.isEmpty) return null;
  final failed = r.state == WorkState.failed;
  final from = failed ? lines.indexWhere(isFailureLine) : -1;
  final shown = lines.skip(from < 0 ? 0 : from).take(max).toList();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final l in shown) _OutputLine(l, strong: failed && isFailureLine(l)),
      if (lines.length > shown.length + math.max(from, 0))
        Text('${lines.length - shown.length - math.max(from, 0)} more lines',
            style: sans(11.5, height: 16 / 11.5, color: AppColors.fg3)),
    ],
  );
}

/// Tools open as glass, not as rows in the chat.
const bool kGlassSteps = kStepsRight;

/// A run's steps in one floating glass bubble, grown out of its circles
/// and anchored where they were, over the chat: the chat underneath does
/// not move. One line per step, its circle down the left edge; a step
/// opens in place to its output, and the glass grows around it. A click
/// outside or Esc shrinks it back into the circles.
Future<void> showStepsGlass(
  BuildContext context, {
  required Rect from,
  required List<(String, ToolStep)> steps,
  Duration? took,
  double? right,
  ValueListenable<List<ToolStep>>? live,
  bool atFailure = false,
  List<(int, AgentNote)> notes = const [],
  bool? faces,
}) {
  // The glass floats over the chat, outside it: it takes the chat's word on
  // faces with it.
  final show = faces ?? ChatFaces.of(context);
  return Navigator.of(context).push(_GlassRoute(
    from: from,
    right: right,
    builder: (appear) => ChatFaces(
        show: show,
        child: _StepsGlass(
            steps: steps,
            took: took,
            appear: appear,
            live: live,
            notes: notes,
            atFailure: atFailure)),
  ));
}

/// Any floating glass grown out of a small cluster at [from]: tool steps,
/// messages with other agents.
Future<void> showClusterGlass(
  BuildContext context, {
  required Rect from,
  double? right,
  required Widget Function(Animation<double> appear) builder,
}) =>
    Navigator.of(context)
        .push(_GlassRoute(from: from, right: right, builder: builder));

class _GlassRoute extends PopupRoute<void> {
  _GlassRoute({required this.from, required this.builder, this.right});
  final Rect from;
  final Widget Function(Animation<double> appear) builder;

  /// The edge the glass keeps on its right: the count's, past the circles.
  final double? right;

  @override
  Color? get barrierColor => Colors.transparent;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Close the steps';
  @override
  Duration get transitionDuration => const Duration(milliseconds: 340);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildPage(
      BuildContext context, Animation<double> a, Animation<double> b) {
    final still = MediaQuery.disableAnimationsOf(context);
    final grow = CurvedAnimation(
        parent: a,
        curve: still ? Curves.linear : const _Settle(),
        reverseCurve: Curves.easeInCubic);
    return _Morph(
      from: from,
      right: right ?? from.right,
      grow: grow,
      still: still,
      // The glass is there from the first frame, grown out of the circles;
      // its words come in once it has room for them.
      child: builder(CurvedAnimation(
          parent: a,
          curve: const Interval(.35, 1, curve: Curves.easeOut),
          reverseCurve: const Interval(.5, 1, curve: Curves.easeIn))),
    );
  }
}

/// A soft spring: a fast start and a settle that just passes and comes
/// back, like the app's sheets.
class _Settle extends Curve {
  const _Settle();
  @override
  double transformInternal(double t) {
    // A lightly damped spring, normalised to end at 1.
    const z = .78, w = 13.0;
    final wd = w * math.sqrt(1 - z * z);
    final e = math.exp(-z * w * t);
    return 1 - e * (math.cos(wd * t) + z * w / wd * math.sin(wd * t));
  }
}

/// Lays the glass out beside where its circles were, and grows it out of
/// their small rounded box into its own.
class _Morph extends SingleChildRenderObjectWidget {
  const _Morph(
      {required this.from,
      required this.right,
      required this.grow,
      required this.still,
      super.child});
  final Rect from;
  final double right;
  final Animation<double> grow;
  final bool still;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMorph(from, grow, still, MediaQuery.paddingOf(context).top + 58)
        ..right = right;

  @override
  void updateRenderObject(BuildContext context, _RenderMorph r) {
    r
      ..from = from
      ..right = right
      ..grow = grow
      ..still = still;
  }
}

class _RenderMorph extends RenderProxyBox {
  _RenderMorph(this._from, this._grow, this.still, this.top);
  Rect _from;
  Animation<double> _grow;
  bool still;
  final double top;
  Offset _at = Offset.zero;
  bool _below = true;
  double right = 0;

  set from(Rect v) {
    _from = v;
    markNeedsLayout();
  }

  set grow(Animation<double> v) {
    if (v == _grow) return;
    if (attached) _grow.removeListener(markNeedsPaint);
    _grow = v;
    if (attached) _grow.addListener(markNeedsPaint);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _grow.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _grow.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    const edge = 12.0, gap = 6.0;
    // The message box and a waiting approval sit at the bottom: the glass
    // stays clear of them, opening upwards when it is low in the window.
    const foot = 150.0;
    final below = size.height - _from.bottom - gap - foot;
    final above = _from.top - gap - top;
    _below = below >= 300 || below >= above;
    final room = (_below ? below : above).clamp(120.0, 520.0);
    child!.layout(
        BoxConstraints(
            maxWidth: math.min(420, size.width - 2 * edge), maxHeight: room),
        parentUsesSize: true);
    final c = child!.size;
    // Its right edge stays on the circles' right edge.
    final x = (right - c.width).clamp(edge, size.width - c.width - edge);
    final y = _below ? _from.bottom + gap : _from.top - gap - c.height;
    _at = Offset(x, y);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translate(_at.dx, _at.dy);

  Rect get _rect {
    final to = _at & child!.size;
    if (still) return to;
    return Rect.lerp(_from, to, _grow.value)!;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final r = _rect.shift(offset);
    final t = _grow.value.clamp(0.0, 1.0);
    final radius = ui.lerpDouble(_from.height / 2, 16, t)!;
    if (!still && t < .999) {
      // Out of the circles' little box: the glass, laid out in full, shows
      // through a window that grows to it, held by its right edge and the
      // edge nearest the circles, so it unfolds from them.
      final at = Offset(r.right - child!.size.width,
          _below ? r.top : r.bottom - child!.size.height);
      layer = context.pushClipRRect(
          needsCompositing,
          Offset.zero,
          r,
          RRect.fromRectAndRadius(r, Radius.circular(radius)),
          (ctx, o) => ctx.paintChild(child!, o + at),
          oldLayer: layer as ClipRRectLayer?);
      return;
    }
    layer = null;
    context.paintChild(child!, offset + _at);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
          offset: _at,
          position: position,
          hitTest: (r, p) => child!.hitTest(r, position: p));
}

class _StepsGlass extends StatefulWidget {
  const _StepsGlass(
      {required this.steps,
      this.took,
      required this.appear,
      this.live,
      this.notes = const [],
      this.atFailure = false});
  final List<(String, ToolStep)> steps;
  final Duration? took;
  final Animation<double> appear;

  /// Messages with other agents among the steps, each after the number of
  /// steps that came before it.
  final List<(int, AgentNote)> notes;

  /// A run still going: its steps as they come. The glass opens at the
  /// newest and follows it, unless the user has scrolled up.
  final ValueListenable<List<ToolStep>>? live;

  /// Open scrolled to the first failure.
  final bool atFailure;

  @override
  State<_StepsGlass> createState() => _StepsGlassState();
}

/// One line of the open list: a step's row, or a folded group of steps.
typedef _GlassLine = ({
  WorkRow? row,
  StepGroup? group,
  bool inner,
  List<AgentNote>? notes,
});

class _StepsGlassState extends State<_StepsGlass> {
  String? _open;
  final _unfolded = <String>{};
  final _scroll = ScrollController();
  List<_GlassLine> _lines = const [];
  Object? _builtFrom;

  /// Past this many lines only those in view are built.
  static const _lazyAbove = 16;

  /// A shut line's height: a row is 32 with 1 above and below.
  static const _lineHeight = 34.0;

  List<(String, ToolStep)> get _steps {
    final live = widget.live;
    if (live == null) return widget.steps;
    return [for (final (i, s) in live.value.indexed) ('$i', s)];
  }

  @override
  void initState() {
    super.initState();
    widget.live?.addListener(_grew);
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToStart());
  }

  @override
  void dispose() {
    widget.live?.removeListener(_grew);
    _scroll.dispose();
    super.dispose();
  }

  bool get _atEnd =>
      !_scroll.hasClients ||
      _scroll.position.pixels >= _scroll.position.maxScrollExtent - 40;

  void _grew() {
    final follow = _atEnd;
    setState(() {});
    if (follow) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toEnd());
    }
  }

  /// A lazy list only guesses its length until the end is built, so the
  /// jump to the newest step is checked again on the next frames.
  void _toEnd([int tries = 3]) {
    if (!mounted) return;
    if (_scroll.hasClients) {
      final p = _scroll.position;
      if (p.pixels < p.maxScrollExtent) p.jumpTo(p.maxScrollExtent);
    }
    if (tries <= 1) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _toEnd(tries - 1));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _jumpToStart() {
    if (!mounted) return;
    if (widget.live != null) return _toEnd(6);
    if (!_scroll.hasClients) return;
    if (!widget.atFailure) return;
    final at = _lines.indexWhere((l) => l.row?.state == WorkState.failed);
    if (at <= 0) return;
    // A little of what led to it shows above.
    _scroll.jumpTo(((at - 1) * _lineHeight)
        .clamp(0, _scroll.position.maxScrollExtent)
        .toDouble());
  }

  List<_GlassLine> _build() {
    final steps = _steps;
    final live = widget.live != null;
    final key = (
      identityHashCode(widget.live?.value ?? widget.steps),
      steps.length,
      Object.hashAll(_unfolded),
    );
    if (key == _builtFrom) return _lines;
    _builtFrom = key;
    final out = <_GlassLine>[];
    // Messages split the steps into stretches; each stretch folds on its
    // own, so a message never hides inside "Read 12 files".
    final notes = widget.notes;
    var next = 0;
    void notesUpTo(int at) {
      while (next < notes.length && notes[next].$1 <= at) {
        // One writer's messages in a row read under one name.
        final run = <AgentNote>[notes[next].$2];
        next++;
        while (next < notes.length &&
            notes[next].$1 == notes[next - 1].$1 &&
            notes[next].$2.agentId == run.first.agentId &&
            notes[next].$2.outbound == run.first.outbound) {
          run.add(notes[next].$2);
          next++;
        }
        out.add((row: null, group: null, inner: false, notes: run));
      }
    }

    final cuts = {0, steps.length, for (final (at, _) in notes) at};
    final bounds = cuts.where((c) => c >= 0 && c <= steps.length).toList()
      ..sort();
    for (var b = 0; b < bounds.length; b++) {
      final from = bounds[b];
      notesUpTo(from);
      if (b + 1 >= bounds.length) break;
      final to = bounds[b + 1];
      final stretch = [for (var i = from; i < to; i++) steps[i].$2];
      for (final g0
          in foldSteps(stretch, live: live, fold: steps.length > kFoldAbove)) {
        final g = g0.shift(from);
        final rows = [
          for (var i = g.first; i < g.end; i++) ..._rowsFor(steps[i], live),
        ];
        if (!g.folded) {
          out.addAll([
            for (final r in rows)
              (row: r, group: null, inner: false, notes: null)
          ]);
          continue;
        }
        out.add((row: null, group: g, inner: false, notes: null));
        if (_unfolded.contains(g.key)) {
          out.addAll([
            for (final r in rows)
              (row: r, group: null, inner: true, notes: null)
          ]);
        }
      }
    }
    notesUpTo(steps.length);
    return _lines = out;
  }

  /// A finished step's rows never change, so each is worked out once.
  static final _rowCache = Expando<(String, List<WorkRow>)>();

  static List<WorkRow> _rowsFor((String, ToolStep) step, bool live) {
    final (id, s) = step;
    if (s.running) return workRows([step], live: live);
    final hit = _rowCache[s];
    if (hit != null && hit.$1 == id) return hit.$2;
    final rows = workRows([step], live: live);
    _rowCache[s] = (id, rows);
    return rows;
  }

  Widget _line(BuildContext context, int i) {
    final l = _lines[i];
    if (l.notes case final notes?) return _GlassNotes(notes);
    final g = l.group;
    if (g != null) {
      final steps = [
        for (var k = g.first; k < g.end; k++) _steps[k].$2,
      ];
      return _GlassGroup(
        group: g,
        steps: steps,
        open: _unfolded.contains(g.key),
        autofocus: i == 0,
        onTap: () => setState(() => _unfolded.contains(g.key)
            ? _unfolded.remove(g.key)
            : _unfolded.add(g.key)),
      );
    }
    final r = l.row!;
    final row = _GlassRow(
      row: r,
      open: _open == r.id,
      autofocus: i == 0,
      onTap: () => setState(() => _open = _open == r.id ? null : r.id),
    );
    return l.inner
        ? Padding(padding: const EdgeInsets.only(left: 14), child: row)
        : row;
  }

  @override
  Widget build(BuildContext context) {
    final lines = _build();
    final lazy = lines.length > _lazyAbove;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Steps',
      child: DeskGlass(
        radius: 16,
        child: SizedBox(
          width: 400,
          child: FadeTransition(
            opacity: widget.appear,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: lazy
                      // A long run builds only the lines in view.
                      ? ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.all(6),
                          itemCount: lines.length,
                          itemBuilder: _line,
                        )
                      : SingleChildScrollView(
                          controller: _scroll,
                          padding: const EdgeInsets.all(6),
                          child: AnimatedSize(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 260),
                            curve: const _Settle(),
                            alignment: Alignment.topCenter,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (var i = 0; i < lines.length; i++)
                                  _line(context, i),
                              ],
                            ),
                          ),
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

/// Messages and steps counted apart on a run's tag ("faces 6, tools 9 · 1
/// failed"), so the failures read against the steps they belong to and each
/// count matches what the panel lists. COUNTS=total draws one total instead.
const bool kCountsApart = String.fromEnvironment('COUNTS') != 'total';

/// One writer's messages among the steps: their face in the circles' place,
/// their name, then the words, all on the steps' text line. A message this
/// agent sent names who it went to, with an arrow in place of a face.
class _GlassNotes extends StatelessWidget {
  const _GlassNotes(this.notes);
  final List<AgentNote> notes;

  @override
  Widget build(BuildContext context) {
    final first = notes.first;
    final out = first.outbound;
    final name = agentNoteName(first.agentId);
    return Semantics(
      label: '${out ? 'To $name' : 'From $name'}: '
          '${notes.map((n) => n.body.trim()).join(' ')}',
      excludeSemantics: true,
      child: Padding(
        // A step row's own padding, so the face sits where a circle does.
        padding: const EdgeInsets.fromLTRB(8, 7, 10, 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: StepDot.size,
            height: 20,
            child: Center(
              // Without faces a message has the chat bubble's circle, as
              // on the tag; the name says who, and "To" which way.
              child: !ChatFaces.of(context)
                  ? StepDot(kNoteKind)
                  : out
                      ? AppIcon('arrow-right', size: 13, color: AppColors.fg3)
                      : agentFace(first.agentId, size: StepDot.size),
            ),
          ),
          // A step row's gap after its circle, so the words share its line.
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(out ? 'To $name' : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13,
                      height: 20 / 13,
                      weight: W.label,
                      color: out ? AppColors.fg2 : AppColors.fg1)),
              for (final n in notes)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(n.body.trim(),
                      style: sans(13, height: 19 / 13, color: AppColors.fg1)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Neighbouring steps of one kind as one line: "Read 24 files". A click
/// unfolds the steps under it, in place.
class _GlassGroup extends StatefulWidget {
  const _GlassGroup(
      {required this.group,
      required this.steps,
      required this.open,
      required this.onTap,
      this.autofocus = false});
  final StepGroup group;
  final List<ToolStep> steps;
  final bool open;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  State<_GlassGroup> createState() => _GlassGroupState();
}

class _GlassGroupState extends State<_GlassGroup> with OneLit {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final said = foldedSentence(widget.group.kind, widget.steps);
    final lit = this.lit(_hover, _focus);
    final figures =
        sans(12, height: 16 / 12, color: AppColors.fg3, tabular: true);
    return Semantics(
      button: true,
      expanded: widget.open,
      label: [
        said.words,
        if (said.added > 0) '${said.added} lines added',
        if (said.removed > 0) '${said.removed} taken out',
      ].join(', '),
      excludeSemantics: true,
      child: FocusableActionDetector(
        autofocus: widget.autofocus,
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
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 1),
            decoration: BoxDecoration(
              color: lit
                  ? AppColors.fg1.withValues(alpha: Desk.light ? .06 : .07)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            foregroundDecoration: deskFocusRing(keyed(_focus), 10),
            padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
            child: Row(children: [
              // One circle with a second peeking out behind it: several
              // steps, and the words still start where a single step's do.
              SizedBox(
                width: StepDot.size + 3,
                height: StepDot.size,
                child: Stack(clipBehavior: Clip.none, children: [
                  Positioned(
                      left: 3,
                      child: Opacity(
                          opacity: .55,
                          child: StepDot(toolKind(widget.steps.first)))),
                  StepDot(toolKind(widget.steps.first), ringed: true),
                ]),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(said.words,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13, height: 20 / 13, color: AppColors.fg1)),
              ),
              if (said.added > 0 || said.removed > 0) ...[
                const SizedBox(width: 10),
                Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: '+${said.added}',
                          style: TextStyle(color: AppColors.diffAddFg)),
                      const TextSpan(text: ' '),
                      TextSpan(
                          text: '−${said.removed}',
                          style: TextStyle(color: AppColors.diffDelFg)),
                    ]),
                    style: figures),
              ],
              const SizedBox(width: 6),
              DisclosureChevron(
                  open: widget.open,
                  down: true,
                  size: 12,
                  color: lit ? AppColors.fg2 : AppColors.fg3),
            ]),
          ),
        ),
      ),
    );
  }
}

class _GlassRow extends StatefulWidget {
  const _GlassRow(
      {required this.row,
      required this.open,
      required this.onTap,
      this.autofocus = false});
  final WorkRow row;
  final bool open;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  State<_GlassRow> createState() => _GlassRowState();
}

class _GlassRowState extends State<_GlassRow> with OneLit {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final failed = r.state == WorkState.failed;
    final lit = this.lit(_hover, _focus);
    final words = r.subject.isEmpty ? r.verb : '${r.verb} ${r.subject}';
    // Lines added and taken out read as one figure, "+2 −1".
    final fs = r.facts.where((f) => !failed || f != 'Failed').toList();
    final diff = fs.isNotEmpty &&
        fs.every(
            (f) => f.startsWith('+') || f.startsWith('-') || f.startsWith('−'));
    final detail = widget.open ? stepDetail(r, max: 10) : null;
    final tone = failed ? AppColors.danger : AppColors.fg1;
    return Semantics(
      button: true,
      expanded: widget.open,
      label: _sentence(r),
      excludeSemantics: !widget.open,
      child: FocusableActionDetector(
        autofocus: widget.autofocus,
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
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 1),
            decoration: BoxDecoration(
              color: lit
                  ? AppColors.fg1.withValues(alpha: Desk.light ? .06 : .07)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            foregroundDecoration: deskFocusRing(keyed(_focus), 10),
            padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  StepDot(r.icon, failed: failed),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(words,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13,
                            height: 20 / 13,
                            color: failed ? AppColors.danger : AppColors.fg1)),
                  ),
                  if (fs.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Text.rich(
                        TextSpan(children: [
                          for (final (k, f) in fs.indexed) ...[
                            if (k > 0) TextSpan(text: diff ? ' ' : ' · '),
                            TextSpan(
                                // Lines taken out read with a real minus.
                                text: diff && f.startsWith('-')
                                    ? '−${f.substring(1)}'
                                    : f,
                                style: TextStyle(
                                    color: failed
                                        ? AppColors.danger
                                        : f.startsWith('+')
                                            ? AppColors.diffAddFg
                                            : f.startsWith('-') ||
                                                    f.startsWith('−')
                                                ? AppColors.diffDelFg
                                                : AppColors.fg3)),
                          ],
                        ]),
                        style: sans(12,
                            height: 16 / 12,
                            color: AppColors.fg3,
                            tabular: true)),
                  ],
                ]),
                if (detail != null)
                  Container(
                    margin: const EdgeInsets.fromLTRB(28, 8, 0, 2),
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    decoration: BoxDecoration(
                      color: tone.withValues(
                          alpha: failed ? .12 : (Desk.light ? .05 : .06)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: detail,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Circles that overlap a little, like the faces under a message, the
/// first one on top.
class _Overlap extends StatelessWidget {
  const _Overlap({super.key, required this.children});
  final List<Widget> children;
  static const double _step = StepDot.size - 4;

  @override
  Widget build(BuildContext context) {
    final n = children.length;
    final w = n == 0
        ? 0.0
        : StepDot.size + (n - 1) * _step + (children.last is _MoreDot ? 8 : 0);
    return SizedBox(
      width: w,
      height: StepDot.size,
      child: Stack(clipBehavior: Clip.none, children: [
        for (var i = n - 1; i >= 0; i--)
          Positioned(left: i * _step, top: 0, child: children[i]),
      ]),
    );
  }
}
