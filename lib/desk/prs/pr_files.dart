part of '../../screens/pull_request_detail.dart';

const double _filesMin = 220;
const double _filesMax = 420;
double _filesWidth = 300;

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
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
            color: on
                ? Desk.tabSelected
                : Desk.tabSelected.withValues(alpha: state.hover ? 0.5 : 0),
            borderRadius: BorderRadius.circular(9)),
        foregroundDecoration: deskFocusRing(state.focus, 9),
        child: Row(children: [
          Expanded(
            child: Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(14,
                    height: 20 / 14,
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
                size: 14, color: on ? Desk.onSelected : Desk.readerIcon),
          ],
          const SizedBox(width: 10),
          _prCounts(f.additions, f.deletions),
        ]),
      ),
    );
  }

  Widget _tree() {
    final quiet = sans(13, height: 19 / 13, color: Desk.time);
    final viewed = widget.viewed;
    final n = widget.files.length;
    final label = viewed == null
        ? '$n ${n == 1 ? 'file' : 'files'}'
        : '${widget.files.where((f) => viewed.contains(f.path)).length} of $n viewed';
    final order = _prFileOrder(widget.files);
    void step(int by) {
      final at = order.indexWhere((f) => f.path == widget.path) + by;
      if (at >= 0 && at < order.length) widget.onPath(order[at].path);
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => step(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => step(-1),
      },
      child: SingleChildScrollView(
        key: const ValueKey('pr-file-list'),
        padding: const EdgeInsets.all(12),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.centerLeft,
            child: Text(label, style: quiet),
          ),
          for (final g in prFileGroups(widget.files)) ...[
            if (g.folder.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                child: Text(g.folder,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
              ),
            for (final f in g.files) _file(f, f.path == widget.path),
          ],
        ]),
      ),
    );
  }

  Future<void> _jump(BuildContext anchor) async {
    final path = await showAppMenu<String>(anchor,
        anchor: anchor,
        minWidth: 300,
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

  Widget _head(PrFile f, bool jump) {
    final seen = widget.viewed?.contains(f.path) ?? false;
    final title = Text(f.path,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: readerStrong(15, height: 20 / 15));
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 17, 24, 13),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Row(children: [
          Expanded(child: title),
          const SizedBox(width: 12),
          _prCounts(f.additions, f.deletions, size: 13.5),
          if (jump) ...[
            const SizedBox(width: 12),
            Builder(
                builder: (anchor) => _PrButton('Jump to file',
                    icon: 'folder-open', onTap: () => _jump(anchor))),
          ],
          if (widget.viewed != null) ...[
            const SizedBox(width: 12),
            Semantics(
              toggled: seen,
              child: _PrButton(seen ? 'Viewed' : 'Mark viewed',
                  key: const ValueKey('pr-mark-viewed'),
                  onTap: () => _toggleViewed(f.path)),
            ),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.files.where((f) => f.path == widget.path).firstOrNull;
    if (f == null) return prMessage('No files changed.');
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
              width: 6,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  key: const ValueKey('pr-files-resize'),
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragUpdate: (d) => setState(() => _filesWidth =
                      (_filesWidth + d.delta.dx).clamp(_filesMin, _filesMax)),
                  onDoubleTap: () => setState(() => _filesWidth = 300),
                ),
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

  static double get _lineHeight => 22 / 12.5;

  TextStyle _mono(Color color) =>
      codeMono(12.5, height: _lineHeight, spacing: 0, color: color);

  static String _shown(String text) =>
      text.replaceAll('\t', '    ').replaceAll('\r', '');

  TextSpan _codeOf(DiffLine line) => _code.putIfAbsent(line, () {
        final text = _shown(line.text);
        // Without this the code takes on Material's wider letter spacing.
        return TextSpan(style: const TextStyle(letterSpacing: 0), children: [
          highlightedCodeSpan(text.isEmpty ? ' ' : text,
              language: _ext, fontSize: 12.5, height: _lineHeight),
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
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: DeskPress(
        key: ValueKey('pr-gap-${gap.index}'),
        label: _missing ? label : 'Show $n',
        onTap: () => _open(gap),
        builder: (context, state) => Container(
          constraints: const BoxConstraints(minHeight: 30),
          padding: const EdgeInsets.only(left: 76, right: 14),
          alignment: Alignment.centerLeft,
          color: state.hover ? Desk.tabSelected : Desk.yourFill,
          foregroundDecoration: deskFocusRing(state.focus, 0),
          child: Text(label, style: sans(13, color: Desk.time)),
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
    if (!can) return row;
    return Semantics(
      button: true,
      selected: picked,
      hint: 'Comment on line $number',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _tap(index),
            child: row),
      ),
    );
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
        out.add((_) => PrThreadBox(
              key: ValueKey(t.id),
              thread: t,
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
          content: _codeWidth(context) + 48 + 2 + scale.scale(64) + 14,
          child: CustomScrollView(slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              sliver: DecoratedSliver(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                sliver: SliverPadding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 1, vertical: 9),
                  sliver: SliverList.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) => rows[i](side),
                  ),
                ),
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
