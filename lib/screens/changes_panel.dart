import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../desk/desk_lines.dart';
import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../plain_error.dart';
import '../models.dart';
import '../swr.dart';
import '../theme.dart';
import '../tool_activity.dart';
import '../widgets.dart';
import 'file_changes.dart' show sessionChangeSteps, shellChanges;
import 'git.dart' show GitBranchPicker;
import 'pane_add_menu.dart' show PaneAddEntry;

enum DiffMark { same, added, removed, gap, file, note, failed }

class DiffRow {
  const DiffRow(this.mark, this.text, [this.line]);
  final DiffMark mark;
  final String text;
  final int? line;
}

/// A patch as the rows to show: new line numbers, and a gap between hunks.
List<DiffRow> parsePatch(String patch) {
  final hunk = RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)');
  final out = <DiffRow>[];
  int? line;
  for (final raw in patch.split('\n')) {
    final at = hunk.firstMatch(raw);
    if (at != null) {
      if (line != null) out.add(const DiffRow(DiffMark.gap, ''));
      line = int.parse(at.group(1)!);
    } else if (raw.startsWith('diff ')) {
      line = null;
    } else if (line == null) {
      if (raw.startsWith('Binary files')) {
        out.add(const DiffRow(DiffMark.note, 'Binary file changed'));
      }
    } else if (raw.startsWith('+')) {
      out.add(DiffRow(DiffMark.added, raw.substring(1), line++));
    } else if (raw.startsWith('-')) {
      out.add(DiffRow(DiffMark.removed, raw.substring(1)));
    } else if (raw.startsWith(' ')) {
      out.add(DiffRow(DiffMark.same, raw.substring(1), line++));
    }
  }
  return out;
}

/// One changed file: from Git, or from the session's own record once Git has
/// nothing left to show.
class ChangedFile {
  const ChangedFile(this.path, {this.git, this.rows});
  final String path;
  final GitFile? git;
  final List<DiffRow>? rows;

  bool get deleted => git?.x == 'D' || git?.y == 'D';

  String get name => lastPathSegment(path, ifEmpty: path);

  String get folder {
    final clean = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    final slash = clean.lastIndexOf('/');
    return slash > 0 ? clean.substring(0, slash) : '';
  }

  bool get isTest =>
      RegExp(r'(^|/)(tests?|__tests__|spec|integration_test)/').hasMatch(path) ||
      RegExp(r'([._-](test|spec)s?\.\w+|^test_\w+\.\w+)$').hasMatch(name);
}

/// Files this session edited, by its own steps.
List<ChangedFile> sessionEdits(
    List<Map<String, dynamic>> events, String workspace) {
  final steps = sessionChangeSteps(events);
  final root = workspace.endsWith('/') ? workspace : '$workspace/';
  final changes = fileChanges(steps);
  List<DiffRow> rowsOf(String path) {
    final out = <DiffRow>[];
    void lines(DiffMark mark, Object? text, {bool number = false}) {
      final t = '${text ?? ''}'.trimRight();
      if (t.isEmpty) return;
      for (final (i, l) in t.split('\n').indexed) {
        out.add(DiffRow(mark, l, number ? i + 1 : null));
      }
    }

    for (final s in steps) {
      if (s.failed || s.skipped) continue;
      for (final c in s.changes) {
        final action = c['action'];
        final at =
            action == 'move' ? '${c['path']} → ${c['to']}' : '${c['path']}';
        if (at != path) continue;
        if (out.isNotEmpty) out.add(const DiffRow(DiffMark.gap, ''));
        switch (action) {
          case 'create':
            lines(DiffMark.added, c['content'], number: true);
          case 'replace':
            lines(DiffMark.removed, c['find']);
            lines(DiffMark.added, c['with']);
          case 'delete':
            out.add(const DiffRow(DiffMark.note, 'File deleted'));
          case 'move':
            out.add(DiffRow(DiffMark.note, 'Moved to ${c['to']}'));
        }
      }
    }
    return out;
  }

  String short(String p) => workspace.isEmpty ? p : p.replaceAll(root, '');
  return [
    for (final c in changes) ChangedFile(short(c.path), rows: rowsOf(c.path)),
    for (final c in shellChanges(events, changes))
      ChangedFile(short(c.path), rows: const [
        DiffRow(DiffMark.note, 'Changed by a command. Its lines were not kept.')
      ]),
  ];
}

/// The session's changed files, their whole diff, and one file a level deeper.
class ChangesPanel extends StatefulWidget {
  const ChangesPanel({
    super.key,
    required this.client,
    required this.sessionId,
    required this.workspace,
    required this.events,
    required this.file,
    required this.focused,
    required this.onOpen,
    this.onWorkspace,
    this.onOpenTab,
  });

  final DaemonClient client;
  final String sessionId;
  final String workspace;

  /// Null until the session's state has loaded.
  final List<Map<String, dynamic>>? events;
  final ChangedFile? file;

  /// The panel has the keyboard, so its mark shows.
  final bool focused;
  final ValueChanged<ChangedFile> onOpen;

  /// Opens the page that commits and pushes.
  final VoidCallback? onWorkspace;
  final ValueChanged<GitFile>? onOpenTab;

  @override
  State<ChangesPanel> createState() => ChangesPanelState();
}

class ChangesPanelState extends State<ChangesPanel> {
  late Swr<GitStatus> _git;
  final _diff = GlobalKey<_DiffPaneState>();
  final _activeKey = GlobalKey();
  bool _showDiff = false;

  /// The marked row, or -1 for the tabs over it.
  int _at = 0;
  bool _slow = false;
  Timer? _slowTimer;
  Timer? _ageTimer;
  List<ChangedFile>? _edits;
  int _editsFrom = -1;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(ChangesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId || oldWidget.client != widget.client) {
      _git.dispose();
      _editsFrom = -1;
      _at = 0;
      _watch();
    }
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _ageTimer?.cancel();
    _git.dispose();
    super.dispose();
  }

  void _watch() {
    _wait();
    _git = Swr<GitStatus>(
      client: widget.client,
      key: 'git:${widget.sessionId}',
      fetch: () => widget.client.gitStatus(widget.sessionId),
      revalidateOn: (e) =>
          const {DeviceEventHub.attachedToolResult, 'idle', 'done', 'error'}
              .contains(e['kind']) &&
          (e['session'] == widget.sessionId ||
              e['workspace'] == widget.workspace),
      onChange: () {
        if (!mounted) return;
        // The age of rows that could not be refreshed keeps counting.
        _ageTimer?.cancel();
        _ageTimer = _git.error == null
            ? null
            : Timer.periodic(const Duration(seconds: 30), (_) {
                if (mounted) setState(() {});
              });
        setState(() {});
      },
    );
  }

  void _wait() {
    _slowTimer?.cancel();
    _slow = false;
    _slowTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _slow = true);
    });
  }

  void _retry() {
    setState(_wait);
    _git.refresh();
  }

  /// Git has no current changes to show, so the files are what the session
  /// itself edited earlier.
  bool get _past {
    final status = _git.data;
    return status == null
        ? _git.error != null
        : !status.ok || status.files.isEmpty;
  }

  /// Source first, then tests. Null while it is not known yet.
  List<ChangedFile>? get _files {
    final status = _git.data;
    if (status == null && _git.error == null) return null;
    var files = [
      if (status != null && status.ok)
        for (final f in status.files) ChangedFile(f.path, git: f)
    ];
    if (_past) {
      final events = widget.events;
      if (events == null) return null;
      if (_editsFrom != events.length) {
        _editsFrom = events.length;
        _edits = [
          for (final f in sessionEdits(events, widget.workspace))
            ChangedFile(f.path, rows: [
              const DiffRow(DiffMark.note,
                  'Earlier activity. This is not the current diff.'),
              ...?f.rows,
            ])
        ];
      }
      files = _edits!;
    }
    return [
      ...files.where((f) => !f.isTest),
      ...files.where((f) => f.isTest),
    ];
  }

  /// Git could not be read. A folder without Git is an answer, not a failure.
  bool get _failed {
    final status = _git.data;
    return status == null
        ? _git.error != null
        : _git.error != null || (!status.ok && !status.notRepo);
  }

  bool get _tabs => !_past && (_files?.isNotEmpty ?? true);

  /// A key the focused panel did not use itself.
  bool onKey(KeyEvent e) {
    final k = e.logicalKey;
    final down = k == LogicalKeyboardKey.arrowDown;
    final up = k == LogicalKeyboardKey.arrowUp;
    // Held Enter would run on from whatever opened the panel.
    final enter = e is KeyDownEvent &&
        (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter);
    if (widget.file != null || (_showDiff && _tabs)) {
      final pane = _diff.currentState;
      if (enter) return pane?.retry() ?? false;
      if (down && widget.file == null && _at < 0) {
        setState(() => _at = 0);
        return true;
      }
      if (down || up) {
        final moved = pane?.scrollBy(down ? 72 : -72) ?? false;
        if (!moved && up && widget.file == null) setState(() => _at = -1);
        return true;
      }
    }
    if (widget.file != null) return false;
    if (_tabs &&
        (k == LogicalKeyboardKey.arrowLeft ||
            k == LogicalKeyboardKey.arrowRight)) {
      setState(() => _showDiff = k == LogicalKeyboardKey.arrowRight);
      return true;
    }
    final files = _files ?? const <ChangedFile>[];
    if (files.isEmpty || (_at < 0 && _past)) {
      if (enter && _failed) {
        _retry();
        return true;
      }
      if (files.isEmpty) return false;
    }
    final at = _at.clamp(-1, files.length - 1);
    if (enter && at >= 0) {
      widget.onOpen(files[at]);
      return true;
    }
    if (!down && !up) return false;
    setState(() => _at = (at + (down ? 1 : -1)).clamp(-1, files.length - 1));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _activeKey.currentContext;
      if (!mounted || row == null) return;
      for (final edge in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        Scrollable.ensureVisible(row, alignmentPolicy: edge);
      }
    });
    return true;
  }

  /// What the panel's menu offers here.
  List<PaneAddEntry> get menu {
    final file = widget.file;
    final repo = _git.data?.ok ?? false;
    final dirty = repo && _git.data!.files.isNotEmpty;
    return [
      if (file != null) ...[
        if (file.git != null)
          PaneAddEntry(
              icon: 'clipboard',
              label: 'Copy diff',
              onTap: () => _diff.currentState?.copy()),
        if (file.git case final git? when widget.onOpenTab != null)
          PaneAddEntry(
              icon: 'maximize-2',
              label: 'Open in a tab',
              onTap: () => widget.onOpenTab!(git)),
      ] else ...[
        PaneAddEntry(icon: 'refresh', label: 'Refresh', onTap: _retry),
        if (repo && widget.onWorkspace != null)
          PaneAddEntry(
              icon: 'pull-request',
              label: 'Commit, push or open a PR',
              onTap: widget.onWorkspace!),
        if (repo)
          PaneAddEntry(
              icon: 'git-branch',
              label: 'Switch branch',
              meta: _git.data!.branch,
              onTap: _branches),
        if (dirty) ...[
          PaneAddEntry(
              icon: 'archive',
              label: 'Stash changes',
              onTap: () => _change(
                  title: 'Stash changes?',
                  body:
                      'Moves uncommitted changes to the git stash. Bring them back with git stash pop.',
                  button: 'Stash',
                  run: () => widget.client.gitStash(widget.sessionId, 'push'))),
          PaneAddEntry(
              icon: 'trash',
              label: 'Discard all changes',
              onTap: () => _change(
                  title: 'Discard all changes?',
                  body:
                      'Every uncommitted change in this workspace is deleted, including new files. This cannot be undone.',
                  button: 'Discard',
                  danger: true,
                  run: () => widget.client.gitDiscard(widget.sessionId))),
        ],
      ],
    ];
  }

  Future<void> _runGit(Future<Map<String, dynamic>> Function() run, String fail,
      [String? done]) async {
    try {
      final r = await run();
      if (!mounted) return;
      if (r['ok'] != true) {
        final e = '${r['stderr'] ?? r['error'] ?? ''}'.trim();
        toast(context, e.isEmpty ? fail : e, danger: true);
      } else if (done != null) {
        toast(context, done);
      }
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
    if (mounted) await _git.refresh();
  }

  Future<void> _change(
      {required String title,
      required String body,
      required String button,
      bool danger = false,
      required Future<Map<String, dynamic>> Function() run}) async {
    final ok = await confirmAction(context,
        title: title, body: body, confirmLabel: button, danger: danger);
    if (ok && mounted) await _runGit(run, '$button failed');
  }

  Future<void> _branches() async {
    try {
      final b = await widget.client.gitBranches(widget.sessionId);
      if (!mounted) return;
      await showAppSheet<void>(context,
          title: 'Branches',
          maxWidth: 420,
          child: GitBranchPicker(
            current: b.current,
            local: b.local,
            remotes: b.remotes,
            onSelect: (name, {required bool create}) {
              Navigator.pop(context);
              _runGit(
                  () => widget.client
                      .gitCheckout(widget.sessionId, name, create: create),
                  'Could not switch branch',
                  create ? 'Created $name' : 'Switched to $name');
            },
          ));
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    if (file != null) {
      return _DiffPane(
          key: _diff,
          client: widget.client,
          sessionId: widget.sessionId,
          files: [file],
          stamp: _git.data,
          focused: widget.focused);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_tabs) _tabRow(),
        Expanded(child: _body()),
      ],
    );
  }

  Widget _body() {
    final files = _files;
    if (files == null && !_failed) {
      return Align(
          alignment: Alignment.topCenter,
          child: _slow ? const DeskLineLoading('Loading files') : null);
    }
    if (files == null || files.isEmpty) {
      return Align(alignment: Alignment.topCenter, child: _standing(true));
    }
    if (_showDiff && _tabs) {
      return _DiffPane(
          key: _diff,
          client: widget.client,
          sessionId: widget.sessionId,
          files: files,
          stamp: _git.data,
          names: true,
          focused: widget.focused && _at >= 0);
    }
    final at = widget.focused ? _at.clamp(-1, files.length - 1) : -2;
    final tests = files.indexWhere((f) => f.isTest);
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_past || _failed) _standing(false),
          if (_past) const DeskLineGroup('Earlier activity', top: 4),
          for (final (i, f) in files.indexed) ...[
            if (_past)
              const SizedBox.shrink()
            else if (i == tests)
              const DeskLineGroup('Tests', top: 12)
            else if (i == 0)
              const DeskLineGroup('Source', top: 12),
            DeskLine(
              key: i == at ? _activeKey : null,
              icon: f.path.endsWith('/') ? 'folder' : fileLineIcon(f.path),
              title: f.name,
              detail: [
                if (f.folder.isNotEmpty) f.folder,
                if (f.deleted) 'deleted',
              ].join(', '),
              spoken: '${f.path}${f.deleted ? ', deleted' : ''}',
              chevron: true,
              active: i == at,
              onTap: () {
                _at = i;
                widget.onOpen(f);
              },
            ),
          ],
        ],
      ),
    );
  }

  /// What Git says now, over whatever else there is to show.
  Widget _standing(bool alone) {
    final status = _git.data;
    if (_failed) {
      if (_git.validating) {
        return _slow
            ? const DeskLineLoading('Checking Git')
            : const DeskLineNote('');
      }
      return DeskLineNote(
          status == null || !status.ok
              ? "Couldn't check Git for current changes."
              : _age(_git.entry.updatedAt),
          action: DeskLineAct('Retry status',
              focused: widget.focused && (alone || (_past && _at < 0)),
              onTap: _retry));
    }
    if (status!.ok) {
      return DeskLineNote(alone
          ? 'No files have changed in this session.'
          : 'No current changes.');
    }
    return DeskLineNote(
        alone
            ? 'No files have changed in this session.'
            : 'This folder does not use Git.',
        action: widget.workspace.isEmpty
            ? null
            : DeskLineAct('Initialize Git',
                onTap: () => _runGit(
                    () => widget.client.gitInit(widget.sessionId),
                    'Could not initialize Git',
                    'Git initialized')));
  }

  static String _age(DateTime? at) {
    if (at == null) return 'Could not refresh';
    final d = DateTime.now().difference(at);
    String ago(int n, String unit) =>
        'Updated $n $unit${n == 1 ? '' : 's'} ago';
    return d.inMinutes < 1
        ? 'Updated just now'
        : d.inHours < 1
            ? ago(d.inMinutes, 'minute')
            : d.inDays < 1
                ? ago(d.inHours, 'hour')
                : ago(d.inDays, 'day');
  }

  Widget _tabRow() => Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border))),
        child: ExcludeFocus(
          child: Row(children: [
            for (final (label, diff) in const [('Files', false), ('Diff', true)])
              Padding(
                padding: EdgeInsets.only(left: diff ? 20 : 0),
                child: DeskPress(
                  label: label,
                  selected: _showDiff == diff,
                  onTap: () => setState(() => _showDiff = diff),
                  builder: (context, state) {
                    final on = _showDiff == diff;
                    return Container(
                      padding: const EdgeInsets.fromLTRB(0, 4, 0, 3),
                      decoration: BoxDecoration(
                          border: Border(
                              bottom: BorderSide(
                                  width: 2,
                                  color: on
                                      ? AppColors.fg1
                                      : Colors.transparent))),
                      foregroundDecoration: deskFocusRing(
                          on && widget.focused && _at < 0, 2,
                          outside: true),
                      child: Text(label,
                          style: deskLineText(
                              weight: on ? W.label : null,
                              color: on || state.hover
                                  ? AppColors.fg1
                                  : AppColors.fg2)),
                    );
                  },
                ),
              ),
          ]),
        ),
      );
}

/// The lines of one file, or of all of them under their names.
class _DiffPane extends StatefulWidget {
  const _DiffPane({
    super.key,
    required this.client,
    required this.sessionId,
    required this.files,
    required this.stamp,
    required this.focused,
    this.names = false,
  });

  final DaemonClient client;
  final String sessionId;
  final List<ChangedFile> files;

  /// Changes when the files may have.
  final Object? stamp;
  final bool focused;
  final bool names;

  @override
  State<_DiffPane> createState() => _DiffPaneState();
}

class _DiffPaneState extends State<_DiffPane> {
  final _scroll = ScrollController();

  /// A null entry could not load.
  Map<String, List<DiffRow>?> _rows = {};
  final _patches = <String, String>{};
  int _gen = 0;
  bool _slow = false;
  bool _done = false;
  Timer? _slowTimer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_DiffPane old) {
    super.didUpdateWidget(old);
    final same = old.files.length == widget.files.length &&
        old.files.indexed.every((f) => f.$2.path == widget.files[f.$1].path);
    if (!same || !identical(old.stamp, widget.stamp)) _load();
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Old lines stay until their new ones arrive.
  Future<void> _load() async {
    final gen = ++_gen;
    final files = widget.files;
    _done = _slow = false;
    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _slow = true);
    });
    final keep = {for (final f in files) f.path};
    _rows = {
      for (final e in _rows.entries)
        if (keep.contains(e.key) && e.value != null) e.key: e.value
    };
    for (final f in files) {
      List<DiffRow>? rows = f.rows;
      final git = f.git;
      if (git != null) {
        try {
          final patch = await widget.client.gitDiff(widget.sessionId,
              file: git.path,
              staged: git.staged && !git.unstaged,
              untracked: git.untracked);
          if (!mounted || gen != _gen) return;
          _patches[f.path] = patch;
          rows = parsePatch(patch);
        } catch (_) {
          if (!mounted || gen != _gen) return;
        }
      }
      if (rows != null && rows.isEmpty) {
        rows = const [DiffRow(DiffMark.note, 'Nothing to show for this file.')];
      }
      _rows[f.path] = rows;
      if (git != null) setState(() {});
    }
    _done = true;
    if (mounted) setState(() {});
  }

  bool scrollBy(double by) {
    if (!_scroll.hasClients) return false;
    final p = _scroll.position;
    final to = (p.pixels + by).clamp(p.minScrollExtent, p.maxScrollExtent);
    if (to == p.pixels) return false;
    p.jumpTo(to);
    return true;
  }

  bool retry() {
    if (!_done || !_rows.containsValue(null)) return false;
    _load();
    setState(() {});
    return true;
  }

  void copy() {
    final text = [
      for (final f in widget.files)
        _patches[f.path] ??
            [
              for (final r in _rows[f.path] ?? const <DiffRow>[])
                switch (r.mark) {
                  DiffMark.added => '+${r.text}',
                  DiffMark.removed => '-${r.text}',
                  _ => r.text,
                }
            ].join('\n')
    ].join('\n');
    if (text.trim().isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    toast(context, 'Diff copied');
  }

  TextStyle _code([Color? color]) => codeMono(12, height: 2, color: color);

  @override
  Widget build(BuildContext context) {
    final rows = <DiffRow>[
      for (final f in widget.files)
        if (_rows.containsKey(f.path)) ...[
          if (widget.names) DiffRow(DiffMark.file, f.path),
          ..._rows[f.path] ??
              const [DiffRow(DiffMark.failed, 'Could not load changes')],
        ],
    ];
    final waiting = !_done && _slow;
    if (rows.isEmpty) {
      return Align(
          alignment: Alignment.topCenter,
          child: waiting ? const DeskLineLoading('Loading files') : null);
    }
    if (rows.length == 1 && rows.first.mark == DiffMark.failed) {
      return Align(alignment: Alignment.topCenter, child: _failedRow(true));
    }
    final scaler = MediaQuery.textScalerOf(context);
    double measure(String text) {
      final p = TextPainter(
          text: TextSpan(text: text, style: _code()),
          textDirection: TextDirection.ltr,
          textScaler: scaler)
        ..layout();
      final w = p.width;
      p.dispose();
      return w.ceilToDouble();
    }

    var last = 0;
    var longest = '';
    for (final r in rows) {
      if ((r.line ?? 0) > last) last = r.line!;
      if (r.text.length > longest.length) longest = r.text;
    }
    final number = measure('0' * ('$last'.length + 2));
    final gap = measure('000');
    final width = 16 + number + gap + measure(_shown(longest)) + 24;
    final firstFailed = rows.indexWhere((r) => r.mark == DiffMark.failed);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width > box.maxWidth ? width : box.maxWidth,
          child: SelectionArea(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(vertical: 14),
              itemCount: rows.length + (waiting ? 1 : 0),
              itemBuilder: (_, i) => i == rows.length
                  ? const DeskLineLoading('Loading files')
                  : _row(rows[i], number, gap, i == firstFailed, i == 0),
            ),
          ),
        ),
      ),
    );
  }

  static String _shown(String text) => text.replaceAll('\t', '    ');

  Widget _failedRow(bool first) => DeskLineNote('Could not load changes',
      action: DeskLineAct('Retry',
          focused: first && widget.focused, onTap: retry));

  Widget _row(
      DiffRow r, double number, double gap, bool firstFailed, bool top) {
    switch (r.mark) {
      case DiffMark.failed:
        return Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(width: 280, child: _failedRow(firstFailed)));
      case DiffMark.file:
        return Padding(
          padding: EdgeInsets.fromLTRB(16, top ? 0 : 20, 16, 4),
          child: Text(r.text,
              maxLines: 1,
              softWrap: false,
              style: deskLineText(weight: W.label)),
        );
      case DiffMark.note:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: Text(r.text, style: deskLineText(color: AppColors.fg2)),
        );
      default:
    }
    final added = r.mark == DiffMark.added;
    final removed = r.mark == DiffMark.removed;
    final ink = added
        ? AppColors.fg1
        : removed
            ? AppColors.fg3
            : AppColors.fg2;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      color: added ? AppColors.surface3 : null,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SelectionContainer.disabled(
          child: SizedBox(
            width: number,
            child: Text(
                switch (r.mark) {
                  DiffMark.removed => '−',
                  DiffMark.gap => '⋯',
                  _ => r.line == null ? (added ? '+' : '') : '${r.line}',
                },
                semanticsLabel: added
                    ? 'Added'
                    : removed
                        ? 'Removed'
                        : null,
                textAlign: TextAlign.right,
                style: _code(ink)),
          ),
        ),
        SizedBox(width: gap),
        Expanded(
          child: Text(_shown(r.text),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: _code(ink)),
        ),
      ]),
    );
  }
}
