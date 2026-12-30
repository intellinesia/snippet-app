part of '../../screens/pull_request_detail.dart';

const double _filesMin = 220;
const double _filesMax = 420;
double _filesWidth = 260;

/// Half-written line comments, kept while another file is on show.
final Map<String, ({int start, int? end, String text})> _lineDrafts = {};

Widget _prCounts(int add, int del, {double size = 13}) {
  final style = sans(size, height: 20 / size, tabular: true);
  return Text.rich(
    TextSpan(style: style, children: [
      if (add > 0)
        TextSpan(text: '+$add', style: TextStyle(color: Desk.linesAdded)),
      if (add > 0 && del > 0) const TextSpan(text: ' '),
      if (del > 0)
        TextSpan(
            text: '\u2212$del', style: TextStyle(color: Desk.linesRemoved)),
    ]),
    maxLines: 1,
    softWrap: false,
  );
}

/// A list of files beside the diff of one of them.
class _PrFilesView extends StatefulWidget {
  const _PrFilesView({
    required this.files,
    required this.diff,
    required this.path,
    required this.onPath,
    required this.client,
    required this.session,
    required this.number,
    required this.draftKey,
    this.url = '',
    this.threads = const [],
    this.pending = const [],
    this.viewed,
    this.canComment = false,
    this.onPendingChanged,
    this.onThreadsChanged,
  });

  final List<PrFile> files;
  final Map<String, List<DiffLine>> diff;
  final String? path;
  final ValueChanged<String> onPath;
  final DaemonClient client;
  final String session;
  final int number;
  final String draftKey;
  final String url;
  final List<PrThread> threads;
  final List<PendingComment> pending;

  /// Null where files are not ticked off: a single commit.
  final Set<String>? viewed;
  final bool canComment;
  final VoidCallback? onPendingChanged;
  final Future<void> Function()? onThreadsChanged;

  @override
  State<_PrFilesView> createState() => _PrFilesViewState();
}

class _PrFilesViewState extends State<_PrFilesView> {
  final _current = GlobalKey();
  final _filter = TextEditingController();
  final _folded = <String>{};

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  /// The files the filter lets through, in the list's order.
  List<PrFile> get _shown {
    final q = _filter.text.trim().toLowerCase();
    final order = _prFileOrder(widget.files);
    return q.isEmpty
        ? order
        : order.where((f) => f.path.toLowerCase().contains(q)).toList();
  }

  void _step(int by) {
    final order = _shown;
    final at = order.indexWhere((f) => f.path == widget.path) + by;
    if (at >= 0 && at < order.length) widget.onPath(order[at].path);
  }

  @override
  void initState() {
    super.initState();
    _showCurrent();
  }

  @override
  void didUpdateWidget(_PrFilesView old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _showCurrent();
  }

  void _showCurrent() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _current.currentContext;
        if (!mounted || c == null) return;
        for (final p in ScrollPositionAlignmentPolicy.values.skip(1)) {
          Scrollable.ensureVisible(c, alignmentPolicy: p);
        }
      });

  void _toggleViewed(String path) => setState(() {
        final v = widget.viewed!;
        v.contains(path) ? v.remove(path) : v.add(path);
      });

  Widget _file(PrFile f, bool on) {
    final seen = widget.viewed?.contains(f.path) ?? false;
    final name = f.path.split('/').last;
    return DeskPress(
      key: on ? _current : ValueKey('pr-file-${f.path}'),
      label: [
        f.path,
        '${f.additions} added',
        '${f.deletions} removed',
        if (seen) 'viewed',
      ].join(', '),
      selected: on,
      onTap: () => widget.onPath(f.path),
      builder: (context, state) => AnimatedContainer(
        duration: deskFade(context),
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.fromLTRB(22, 2, 10, 2),
        decoration: BoxDecoration(
            color: on
                ? Desk.tabSelected
                : Desk.tabSelected.fade( state.hover ? 0.5 : 0),
            borderRadius: BorderRadius.circular(9)),
        foregroundDecoration: deskFocusRing(state.focus, 9),
        child: Row(children: [
          AppIcon('file-code',
              size: 13, color: on ? Desk.onSelected : Desk.readerIcon),
          const SizedBox(width: 8),
          Expanded(
            child: Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(13,
                    height: 18 / 13,
                    weight: on ? W.label : null,
                    color: on
                        ? Desk.onSelected
                        : seen
                            ? Desk.time
                            : AppColors.fg1)),
          ),
          if (seen) ...[
            const SizedBox(width: 8),
            AppIcon('check',
                size: 13, color: on ? Desk.onSelected : Desk.readerIcon),
          ],
          const SizedBox(width: 10),
          _prCounts(f.additions, f.deletions, size: 12),
        ]),
      ),
    );
  }

  Widget _tree() {
    final quiet = sans(12, height: 16 / 12, color: Desk.time);
    final viewed = widget.viewed;
    final n = widget.files.length;
    final label = viewed == null
        ? '$n ${n == 1 ? 'file' : 'files'}'
        : '${widget.files.where((f) => viewed.contains(f.path)).length} of $n viewed';
    final shown = _shown.toSet();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
          child: DeskSearchField(
              key: const ValueKey('pr-file-filter'),
              hint: 'Filter files',
              text: _filter.text,
              onChanged: (v) => setState(() => _filter.text = v)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 12, 4),
          child: Text(label, style: quiet),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('pr-file-list'),
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final g in prFileGroups(widget.files))
                    if (g.files.any(shown.contains)) ...[
                      if (g.folder.isNotEmpty) _folder(g.folder),
                      if (!_folded.contains(g.folder))
                        for (final f in g.files)
                          if (shown.contains(f)) _file(f, f.path == widget.path),
                    ],
                ]),
          ),
        ),
      ]),
    );
  }

  /// A folder's line: a click folds its files away and back.
  Widget _folder(String folder) {
    final shut = _folded.contains(folder);
    return DeskPress(
      key: ValueKey('pr-folder-$folder'),
      label: '$folder, ${shut ? 'folded' : 'open'}',
      onTap: () => setState(
          () => shut ? _folded.remove(folder) : _folded.add(folder)),
      builder: (context, state) => Container(
        constraints: const BoxConstraints(minHeight: 26),
        padding: const EdgeInsets.fromLTRB(4, 2, 10, 2),
        decoration: BoxDecoration(
            color: Desk.tabSelected.fade(state.hover ? 0.5 : 0),
            borderRadius: BorderRadius.circular(7)),
        child: Row(children: [
          DisclosureChevron(
              open: !shut, down: true, size: 12, color: Desk.readerIcon),
          const SizedBox(width: 4),
          Expanded(
            child: Text(folder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(12, height: 16 / 12, color: Desk.time)),
          ),
        ]),
      ),
    );
  }

  Future<void> _jump(BuildContext anchor) async {
    final path = await showAppMenu<String>(anchor,
        anchor: anchor,
        items: [
          for (final f in _prFileOrder(widget.files))
            appMenuRow<String>(
              value: f.path,
              icon: (widget.viewed?.contains(f.path) ?? false)
                  ? 'check-circle'
                  : 'file-code',
              label: f.path.split('/').last,
              description: f.path.contains('/')
                  ? f.path.substring(0, f.path.lastIndexOf('/'))
                  : null,
              selected: f.path == widget.path,
            ),
        ]);
    if (path != null) widget.onPath(path);
  }

  /// The file's own line over its diff: where it is, its counts and Viewed,
  /// small, with the keys that move between files in the tips.
  Widget _head(PrFile f, bool jump) {
    final seen = widget.viewed?.contains(f.path) ?? false;
    final slash = f.path.lastIndexOf('/');
    final folder = slash < 0 ? '' : f.path.substring(0, slash + 1);
    final name = f.path.substring(slash + 1);
    return Container(
      constraints: const BoxConstraints(minHeight: 36),
      padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: Desk.readerRing))),
      child: Row(children: [
        Expanded(
          child: SelectableText.rich(
            TextSpan(children: [
              TextSpan(
                  text: folder,
                  style: codeMono(12, height: 18 / 12, color: Desk.time)),
              TextSpan(
                  text: name,
                  style: codeMono(12, height: 18 / 12, color: AppColors.fg1)),
            ]),
            maxLines: 1,
          ),
        ),
        const SizedBox(width: 12),
        _prCounts(f.additions, f.deletions, size: 12),
        if (jump) ...[
          const SizedBox(width: 8),
          Builder(
              builder: (anchor) => Tooltip(
                    message: 'Jump to file',
                    child: _PrButton('Jump to file',
                        icon: 'folder-open', onTap: () => _jump(anchor)),
                  )),
        ],
        if (widget.viewed != null) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: seen ? 'Mark not viewed   V' : 'Mark viewed   V',
            waitDuration: const Duration(milliseconds: 500),
            child: Semantics(
              toggled: seen,
              child: DeskPress(
                key: const ValueKey('pr-mark-viewed'),
                label: seen ? 'Viewed' : 'Mark viewed',
                onTap: () => _toggleViewed(f.path),
                builder: (context, state) => Container(
                  constraints: const BoxConstraints(minHeight: 26),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                      color: Desk.tabSelected
                          .fade(seen ? 1 : state.hover ? 0.6 : 0),
                      borderRadius: BorderRadius.circular(7)),
                  foregroundDecoration: deskFocusRing(state.focus, 7),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    AppIcon(seen ? 'check-circle' : 'circle',
                        size: 13,
                        color: seen ? AppColors.fg1 : Desk.readerIcon),
                    const SizedBox(width: 6),
                    Text('Viewed',
                        style: sans(12,
                            height: 18 / 12,
                            color: seen ? AppColors.fg1 : Desk.time)),
                  ]),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.files.where((f) => f.path == widget.path).firstOrNull;
    if (f == null) return prMessage('No files changed.');
    // Mac habits: J and K move between files, V marks the one in front.
    return Focus(
      autofocus: true,
      // Never while a box takes typing: the letters are its.
      onKeyEvent: (_, e) {
        final keys = HardwareKeyboard.instance;
        if (e is! KeyDownEvent ||
            deskTypingFocused() ||
            keys.isMetaPressed ||
            keys.isControlPressed ||
            keys.isAltPressed) {
          return KeyEventResult.ignored;
        }
        switch (e.logicalKey) {
          case LogicalKeyboardKey.keyJ:
            _step(1);
          case LogicalKeyboardKey.keyK:
            _step(-1);
          case LogicalKeyboardKey.keyV when widget.viewed != null:
            _toggleViewed(f.path);
          default:
            return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: _layout(f),
    );
  }

  Widget _layout(PrFile f) {
    return LayoutBuilder(builder: (context, box) {
      final beside = box.maxWidth >= 720;
      final file =
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _head(f, !beside),
        Expanded(
          child: _PrDeskDiff(
            key: ValueKey('${widget.draftKey}|${f.path}'),
            draftKey: '${widget.draftKey}|${f.path}',
            url: widget.url,
            file: f,
            lines: widget.diff[f.path] ?? const [],
            threads: widget.threads.where((t) => t.path == f.path).toList(),
            pending: widget.pending,
            canComment: widget.canComment,
            client: widget.client,
            session: widget.session,
            number: widget.number,
            onPendingChanged: () => widget.onPendingChanged?.call(),
            onThreadsChanged: () async => widget.onThreadsChanged?.call(),
          ),
        ),
      ]);
      if (!beside) return file;
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          width: math.min(_filesWidth, box.maxWidth - 400),
          decoration: BoxDecoration(
              border: Border(right: BorderSide(color: AppColors.border))),
          child: Stack(children: [
            Positioned.fill(child: _tree()),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: ResizeBand(
                key: const ValueKey('pr-files-resize'),
                edge: Alignment.centerRight,
                onDrag: (dx) => setState(() => _filesWidth =
                    (_filesWidth + dx).clamp(_filesMin, _filesMax)),
                onReset: () => setState(() => _filesWidth = 260),
              ),
            ),
          ]),
        ),
        Expanded(child: file),
      ]);
    });
  }
}

List<PrFile> _prFileOrder(List<PrFile> files) =>
    [for (final g in prFileGroups(files)) ...g.files];

/// One file's diff. Long lines scroll sideways together while the numbers,
/// signs and comments stay put.
class _PrDeskDiff extends PrFileDiff {
  const _PrDeskDiff({
    super.key,
    required this.draftKey,
    required this.url,
    required super.file,
    required super.lines,
    required super.threads,
    required super.pending,
    required super.canComment,
    required super.client,
    required super.session,
    required super.number,
    required super.onPendingChanged,
    required super.onThreadsChanged,
  }) : super(viewed: false, onViewed: null);

  final String draftKey;
  final String url;

  @override
  State<PrFileDiff> createState() => _PrDeskDiffState();
}

class _PrDeskDiffState extends _PrFileDiffState {
  final _side = ScrollController();
  final _code = <DiffLine, TextSpan>{};
  late List<DiffGap> _gaps = diffGaps(widget.lines);

  /// Skipped lines that were opened, by the gap's place in the diff.
  final _opened = <int, List<DiffLine>>{};
  bool _reading = false;
  bool _missing = false;

  _PrDeskDiff get _desk => widget as _PrDeskDiff;

  @override
  void initState() {
    super.initState();
    final d = _lineDrafts.remove(_desk.draftKey);
    if (d != null &&
        widget.canComment &&
        d.start < widget.lines.length &&
        (d.end ?? 0) < widget.lines.length) {
      _selStart = d.start;
      _selEnd = d.end;
      _composer.text = d.text;
    }
  }

  @override
  void didUpdateWidget(PrFileDiff old) {
    super.didUpdateWidget(old);
    if (identical(old.lines, widget.lines)) return;
    _code.clear();
    _opened.clear();
    _missing = false;
    _gaps = diffGaps(widget.lines);
    final r = _range;
    if (r != null &&
        (r.$2 >= widget.lines.length ||
            widget.lines[r.$1].anchor == null ||
            widget.lines[r.$2].anchor == null)) {
      _selStart = _selEnd = null;
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    _code.clear();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Theme.of(context);
    _code.clear();
  }

  @override
  void dispose() {
    if (_selStart != null && _composer.text.trim().isNotEmpty) {
      _lineDrafts[_desk.draftKey] =
          (start: _selStart!, end: _selEnd, text: _composer.text);
    }
    _side.dispose();
    super.dispose();
  }

  Future<void> _open(DiffGap gap) async {
    if (_missing) {
      if (_desk.url.isNotEmpty) {
        launchUrl(Uri.parse('${_desk.url}/files'),
            mode: LaunchMode.externalApplication);
      }
      return;
    }
    if (_reading) return;
    setState(() => _reading = true);
    final lines = widget.lines;
    List<String>? got;
    try {
      // The diff has no other lines, so they come from the session's own copy,
      // and only when that copy is the version under review.
      final root = knownSessions[widget.session]?.folder ?? '';
      if (root.isNotEmpty) {
        final f = await widget.client.readFile('$root/${widget.file.path}');
        if (!f.truncated && !f.binary) got = gapLines(lines, gap, f.content);
      }
    } catch (_) {}
    if (!mounted || !identical(lines, widget.lines)) return;
    setState(() {
      _reading = false;
      if (got == null) {
        _missing = true;
        return;
      }
      _opened[gap.index] = [
        for (final (n, text) in got.indexed)
          DiffLine(DiffKind.context, text, newLine: gap.from + n)
      ];
    });
  }

  static double get _lineHeight => 19 / 12;

  TextStyle _mono(Color color) =>
      codeMono(12, height: _lineHeight, spacing: 0, color: color);

  static String _shown(String text) =>
      text.replaceAll('\t', '    ').replaceAll('\r', '');

  TextSpan _codeOf(DiffLine line) => _code.putIfAbsent(line, () {
        final text = _shown(line.text);
        // Without this the code takes on Material's wider letter spacing.
        return TextSpan(style: const TextStyle(letterSpacing: 0), children: [
          highlightedCodeSpan(text.isEmpty ? ' ' : text,
              language: _ext, fontSize: 12, height: _lineHeight),
        ]);
      });

  Widget _band(DiffGap gap) {
    final n = '${gap.count} unchanged ${gap.count == 1 ? 'line' : 'lines'}';
    final label = _missing
        ? "$n, not in this session's copy. Open on GitHub"
        : _reading
            ? 'Opening $n'
            : n;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: DeskPress(
        key: ValueKey('pr-gap-${gap.index}'),
        label: _missing ? label : 'Show $n',
        onTap: () => _open(gap),
        builder: (context, state) => Container(
          constraints: const BoxConstraints(minHeight: 24),
          padding: const EdgeInsets.only(left: 64, right: 14),
          alignment: Alignment.centerLeft,
          color: state.hover ? Desk.tabSelected : Desk.yourFill,
          foregroundDecoration: deskFocusRing(state.focus, 0),
          child: Text(label, style: sans(12, color: Desk.time)),
        ),
      ),
    );
  }

  Widget _row(DiffLine line, int? index, ViewportOffset side) {
    final r = _range;
    final picked = index != null && r != null && index >= r.$1 && index <= r.$2;
    final can = index != null && widget.canComment && line.anchor != null;
    final number = line.newLine ?? line.oldLine;
    final scale = MediaQuery.textScalerOf(context);
    final quiet = picked ? Desk.onSelected : Desk.time;
    final row = ColoredBox(
      color: picked
          ? Desk.selectedFill
          : switch (line.kind) {
              DiffKind.add => AppColors.diffAddBg,
              DiffKind.del => AppColors.diffDelBg,
              _ => Colors.transparent,
            },
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: scale.scale(46),
          padding: const EdgeInsets.only(right: 13),
          child: Text('${number ?? ''}',
              textAlign: TextAlign.right,
              maxLines: 1,
              softWrap: false,
              style: _mono(quiet)),
        ),
        SizedBox(
          width: scale.scale(18),
          child: Text(
              switch (line.kind) {
                DiffKind.add => '+',
                DiffKind.del => '\u2212',
                _ => '',
              },
              style: _mono(switch (line.kind) {
                DiffKind.add => Desk.linesAdded,
                DiffKind.del => Desk.linesRemoved,
                _ => quiet,
              })),
        ),
        Expanded(
          child: ClipRect(
            child: ListenableBuilder(
              listenable: side,
              builder: (_, code) => Transform.translate(
                  offset: Offset(side.hasPixels ? -side.pixels : 0, 0),
                  child: code),
              child: Text.rich(_codeOf(line),
                  softWrap: false, overflow: TextOverflow.visible),
            ),
          ),
        ),
        const SizedBox(width: 14),
      ]),
    );
    return Semantics(
      button: can,
      selected: picked,
      hint: can ? 'Comment on line $number' : null,
      child: _LineHover(
        canComment: can,
        onTap: can ? () => _tap(index) : null,
        onMenu: (at) => _lineMenu(at, line, can ? index : null),
        child: row,
      ),
    );
  }

  /// A right-click on a line: comment on it, copy it or where it is.
  Future<void> _lineMenu(Offset at, DiffLine line, int? index) async {
    final number = line.newLine ?? line.oldLine;
    final where = number == null
        ? widget.file.path
        : '${widget.file.path}:$number';
    final pick = await showAppMenu<String>(context, point: at, items: [
      if (index != null)
        appMenuRow<String>(
            value: 'comment', icon: 'message', label: 'Comment on this line'),
      appMenuRow<String>(value: 'line', icon: 'copy', label: 'Copy line'),
      appMenuRow<String>(value: 'where', icon: 'file-code', label: 'Copy $where'),
    ]);
    switch (pick) {
      case 'comment':
        _tap(index!);
      case 'line':
        Clipboard.setData(ClipboardData(text: line.text));
      case 'where':
        Clipboard.setData(ClipboardData(text: where));
    }
  }

  double _codeWidth(BuildContext context) {
    var longest = '';
    void see(String t) {
      if (t.length > longest.length) longest = t;
    }

    for (final l in widget.lines) {
      if (l.kind != DiffKind.hunk) see(_shown(l.text));
    }
    for (final g in _opened.values) {
      for (final l in g) {
        see(_shown(l.text));
      }
    }
    final p = TextPainter(
        text: TextSpan(text: longest, style: _mono(AppColors.fg1)),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1)
      ..layout();
    final w = p.width;
    p.dispose();
    return w;
  }

  List<Widget Function(ViewportOffset side)> _content() {
    final gaps = {for (final g in _gaps) g.index: g};
    final r = _range;
    final out = <Widget Function(ViewportOffset)>[];
    if (widget.lines.isEmpty) {
      out.add((_) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            child: Text(
                'No textual changes (binary, renamed or too large to show).',
                style: sans(13.5, height: 20 / 13.5, color: Desk.time)),
          ));
    }
    for (final (i, line) in widget.lines.indexed) {
      if (line.kind == DiffKind.hunk) {
        final gap = gaps[i];
        final opened = _opened[i];
        if (opened != null) {
          for (final l in opened) {
            out.add((side) => _row(l, null, side));
          }
        } else if (gap != null) {
          out.add((_) => _band(gap));
        }
        continue;
      }
      out.add((side) => _row(line, i, side));
      for (final t
          in widget.threads.where((t) => _matches(line, t.line, t.side))) {
        out.add((_) => _DeskThread(
              key: ValueKey(t.id),
              thread: t,
              path: widget.file.path,
              client: widget.client,
              session: widget.session,
              number: widget.number,
              onChanged: widget.onThreadsChanged,
            ));
      }
      for (final p in widget.pending.where((p) =>
          p.path == widget.file.path && _matches(line, p.line, p.side))) {
        out.add((_) => _PendingBox(
              comment: p,
              onRemove: () {
                widget.pending.remove(p);
                widget.onPendingChanged();
                setState(() {});
              },
            ));
      }
      if (r != null && i == r.$2) {
        out.add((_) => KeyedSubtree(
            key: const ValueKey('pr-line-composer'), child: _composerBox()));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _content();
    final scale = MediaQuery.textScalerOf(context);
    return Scrollbar(
      controller: _side,
      scrollbarOrientation: ScrollbarOrientation.bottom,
      notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
      child: Scrollable(
        axisDirection: AxisDirection.right,
        controller: _side,
        viewportBuilder: (context, side) => _SidePort(
          offset: side,
          // Everything beside the code: margins, edges, numbers and signs.
          content: _codeWidth(context) + scale.scale(64) + 14,
          // Edge to edge: no card around the code.
          child: CustomScrollView(slivers: [
            SliverPadding(
              padding: const EdgeInsets.only(top: 4, bottom: 24),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (_, i) => rows[i](side),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Tells a sideways scroll how wide its content is while the child keeps the
/// width it is given; the rows move their own code.
class _SidePort extends SingleChildRenderObjectWidget {
  const _SidePort(
      {required this.offset, required this.content, required super.child});
  final ViewportOffset offset;
  final double content;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSidePort(offset, content);

  @override
  void updateRenderObject(BuildContext context, _RenderSidePort render) =>
      render
        ..offset = offset
        ..content = content;
}

class _RenderSidePort extends RenderProxyBox {
  _RenderSidePort(this._offset, this._content);
  ViewportOffset _offset;
  double _content;

  set offset(ViewportOffset v) {
    if (v == _offset) return;
    _offset = v;
    markNeedsLayout();
  }

  set content(double v) {
    if (v == _content) return;
    _content = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    _offset
      ..applyViewportDimension(size.width)
      ..applyContentDimensions(0, math.max(0, _content - size.width));
  }
}


/// A diff line under the pointer: a faint fill, and the comment mark in the
/// number column where a comment can go. A right-click opens its menu.
class _LineHover extends StatefulWidget {
  const _LineHover(
      {required this.canComment,
      required this.onTap,
      required this.onMenu,
      required this.child});
  final bool canComment;
  final VoidCallback? onTap;
  final ValueChanged<Offset> onMenu;
  final Widget child;

  @override
  State<_LineHover> createState() => _LineHoverState();
}

class _LineHoverState extends State<_LineHover> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: widget.onTap == null
            ? SystemMouseCursors.text
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
          child: Stack(children: [
            widget.child,
            if (_hover)
              Positioned.fill(
                  child: IgnorePointer(
                      child: ColoredBox(
                          color: AppColors.fg1.withValues(alpha: .035)))),
            if (_hover && widget.canComment)
              Positioned(
                left: 4,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                          color: AppColors.fg1,
                          borderRadius: BorderRadius.circular(5)),
                      child: Center(
                          child: AppIcon('plus', size: 11, color: AppColors.bg)),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}


/// A review thread in place under its line, in the chats' form: small faces,
/// the words on the code's own left line, and quiet actions. No card.
class _DeskThread extends StatefulWidget {
  const _DeskThread({
    super.key,
    required this.thread,
    required this.path,
    required this.client,
    required this.session,
    required this.number,
    required this.onChanged,
  });
  final PrThread thread;
  final String path;
  final DaemonClient client;
  final String session;
  final int number;
  final Future<void> Function() onChanged;

  @override
  State<_DeskThread> createState() => _DeskThreadState();
}

class _DeskThreadState extends State<_DeskThread>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late bool _open = !widget.thread.resolved;
  bool _replying = false;
  bool _busy = false;
  bool _asked = false;
  final _reply = TextEditingController();

  /// The agent this session is, who can be asked to take a comment on.
  String? get _agent =>
      displayAgentIdForSessionId(widget.session, knownSessions.values);

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() => _run(() async {
        final text = _reply.text.trim();
        final root = widget.thread.comments.firstOrNull;
        if (text.isEmpty || root == null) return;
        await widget.client
            .replyToThread(widget.session, widget.number, root.id, text);
        _reply.clear();
        _replying = false;
        await widget.onChanged();
      });

  Future<void> _resolve() => _run(() async {
        await widget.client.resolveThread(
            widget.session, widget.thread.id, !widget.thread.resolved);
        await widget.onChanged();
      });

  /// Hands the comment to the session's agent, as a message from you.
  Future<void> _ask() => _run(() async {
        final agent = _agent;
        final t = widget.thread;
        if (agent == null || t.comments.isEmpty) return;
        final c = t.comments.first;
        await widget.client.sendAgentMessage(
          toAgentId: agent,
          originSession: widget.session,
          idempotencyKey: 'pr-${widget.number}-thread-${t.id}',
          body: 'Please take on this review comment on pull request '
              '#${widget.number}, ${widget.path} line ${t.line}, from '
              '${c.author}:\n\n> ${c.body.replaceAll('\n', '\n> ')}',
        );
        if (mounted) setState(() => _asked = true);
      });

  Widget _comment(PrThreadComment c) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          prAvatar(c.author, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(TextSpan(children: [
                TextSpan(
                    text: c.author,
                    style: sans(12, height: 18 / 12, weight: W.label,
                        color: AppColors.fg1)),
                TextSpan(
                    text: '  ${prAgo(c.at)}',
                    style: sans(12, height: 18 / 12, color: Desk.time)),
              ])),
              PrCommentBody(c.body),
            ]),
          ),
        ]),
      );

  Widget _act(String label, VoidCallback? onTap, {String? tip}) => Tooltip(
        message: tip ?? label,
        waitDuration: const Duration(milliseconds: 500),
        child: DeskPress(
          label: label,
          enabled: onTap != null,
          onTap: onTap ?? () {},
          builder: (context, state) => Container(
            constraints: const BoxConstraints(minHeight: 24),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
                color: Desk.tabSelected.fade(state.hover ? 0.7 : 0),
                borderRadius: BorderRadius.circular(6)),
            foregroundDecoration: deskFocusRing(state.focus, 6),
            alignment: Alignment.center,
            child: Text(label,
                style: sans(12,
                    height: 16 / 12,
                    color: onTap == null ? Desk.time : AppColors.fg2)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = widget.thread;
    final who = t.comments.firstOrNull?.author ?? '';
    final head = [
      if (t.resolved) 'Resolved',
      if (t.outdated) 'Outdated',
      '${t.comments.length} ${t.comments.length == 1 ? 'comment' : 'comments'}',
      if (!_open && who.isNotEmpty) who,
    ].join(' · ');
    return Container(
      color: AppColors.fg1.withValues(alpha: Desk.light ? .03 : .035),
      padding: const EdgeInsets.fromLTRB(64, 6, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DeskPress(
          label: _open ? 'Fold the thread' : 'Open the thread',
          onTap: () => setState(() => _open = !_open),
          builder: (context, state) => Row(children: [
            if (t.resolved) ...[
              AppIcon('check-circle', size: 12, color: AppColors.ok),
              const SizedBox(width: 6),
            ],
            Text(head, style: sans(12, height: 18 / 12, color: Desk.time)),
            const SizedBox(width: 4),
            DisclosureChevron(
                open: _open, down: true, size: 11, color: Desk.readerIcon),
          ]),
        ),
        if (_open) ...[
          for (final c in t.comments) _comment(c),
          const SizedBox(height: 6),
          if (_replying)
            Padding(
              padding: const EdgeInsets.only(left: 26),
              child: PrMarkdownComposer(
                controller: _reply,
                hint: 'Reply',
                minLines: 2,
                autofocus: true,
                onChanged: () => setState(() {}),
                footer: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  _act('Cancel', () => setState(() {
                        _replying = false;
                        _reply.clear();
                      })),
                  const SizedBox(width: 4),
                  _act('Reply',
                      _busy || _reply.text.trim().isEmpty ? null : _send,
                      tip: 'Reply   ⌘↩'),
                ]),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(left: 18),
              child: Row(children: [
                _act('Reply', () => setState(() => _replying = true)),
                _act(t.resolved ? 'Unresolve' : 'Resolve',
                    _busy ? null : _resolve),
                if (_agent != null && !t.resolved)
                  _act(_asked ? 'Asked' : 'Ask the agent to fix',
                      _busy || _asked ? null : _ask,
                      tip: 'Send this comment to the session’s agent'),
              ]),
            ),
        ],
      ]),
    );
  }
}
