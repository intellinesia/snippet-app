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

/// Side by side, as the person last left it.
bool _prSplit = false;

class _PrFilesViewState extends State<_PrFilesView> {
  final _current = GlobalKey();
  final _filter = TextEditingController();
  final _folded = <String>{};
  final _vert = ScrollController();
  final _sideBar = ScrollController();

  /// Files folded to their header line: viewed ones, and ones folded by hand.
  final _shut = <String>{};
  final _groups = <String, GlobalKey>{};

  /// The file in front: picked, or reached by scrolling.
  late String? _at = widget.path;

  /// Set while the scroll itself moves [_at], so it isn't scrolled back.
  bool _quiet = false;

  @override
  void dispose() {
    _filter.dispose();
    _vert.dispose();
    _sideBar.dispose();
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
    final at = order.indexWhere((f) => f.path == _at) + by;
    if (at >= 0 && at < order.length) _pick(order[at].path);
  }

  /// Brings [path] to the top of the diff, under its own pinned header.
  void _pick(String path) {
    setState(() => _at = path);
    widget.onPath(path);
    _reveal(path);
  }

  void _reveal(String path, {int tries = 3}) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final render = _groups[path]?.currentContext?.findRenderObject();
        if (!mounted || render is! RenderSliver || !_vert.hasClients) return;
        final view = RenderAbstractViewport.of(render);
        final to = view
            .getOffsetToReveal(render, 0)
            .offset
            .clamp(0.0, _vert.position.maxScrollExtent);
        if ((to - _vert.offset).abs() < 0.5) return;
        _vert.jumpTo(to);
        // Lists further down only guess their height until they are built.
        if (tries > 1) _reveal(path, tries: tries - 1);
      });

  @override
  void initState() {
    super.initState();
    _shut.addAll(widget.viewed ?? const <String>{});
    _showCurrent();
    final at = _at;
    if (at != null && at != _prFileOrder(widget.files).firstOrNull?.path) {
      _reveal(at);
    }
  }

  @override
  void didUpdateWidget(_PrFilesView old) {
    super.didUpdateWidget(old);
    if (old.path == widget.path) return;
    if (_quiet) {
      _quiet = false;
    } else if (widget.path != null && widget.path != _at) {
      _at = widget.path;
      _reveal(widget.path!);
    }
    _showCurrent();
  }

  void _showCurrent() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _current.currentContext;
        if (!mounted || c == null) return;
        for (final p in ScrollPositionAlignmentPolicy.values.skip(1)) {
          Scrollable.ensureVisible(c, alignmentPolicy: p);
        }
      });

  /// While scrolling: the file whose header is pinned is the one in front.
  bool _scrolled(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    String? front;
    for (final f in _shown) {
      final r = _groups[f.path]?.currentContext?.findRenderObject();
      if (r is! RenderSliver || r.geometry == null) continue;
      if (r.constraints.scrollOffset < r.geometry!.scrollExtent - 1) {
        front = f.path;
        break;
      }
    }
    if (front != null && front != _at) {
      setState(() => _at = front);
      _quiet = true;
      widget.onPath(front);
      _showCurrent();
    }
    return false;
  }

  void _toggleViewed(String path) => setState(() {
        final v = widget.viewed!;
        if (v.contains(path)) {
          v.remove(path);
          _shut.remove(path);
        } else {
          // A viewed file folds to its header, as on GitHub.
          v.add(path);
          _shut.add(path);
        }
      });

  void _toggleShut(String path) => setState(
      () => _shut.contains(path) ? _shut.remove(path) : _shut.add(path));

  void _toggleSplit() => setState(() => _prSplit = !_prSplit);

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
      onTap: () => _pick(f.path),
      builder: (context, state) => AnimatedContainer(
        duration: deskFade(context),
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.fromLTRB(22, 2, 10, 2),
        decoration: FillDecoration(
            color: on
                ? Desk.tabSelected
                : Desk.tabSelected.fade(state.hover ? 0.5 : 0),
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

  /// Unified or side by side, small, with its key in the tip.
  Widget _splitSwitch() {
    Widget one(String label, bool split) {
      final on = _prSplit == split;
      return DeskTip(
        title: split ? 'Side by side' : 'Unified',
        state: 'S',
        child: DeskPress(
          key: ValueKey(split ? 'pr-diff-split' : 'pr-diff-unified'),
          label: label,
          selected: on,
          onTap: () => setState(() => _prSplit = split),
          builder: (context, state) => Container(
            constraints: const BoxConstraints(minHeight: 22),
            padding: const EdgeInsets.symmetric(horizontal: 7),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: on
                    ? Desk.tabSelected
                    : Desk.tabSelected.fade(state.hover ? 0.5 : 0),
                borderRadius: BorderRadius.circular(6)),
            foregroundDecoration: deskFocusRing(state.focus, 6),
            child: Text(label,
                style: sans(12,
                    height: 16 / 12,
                    color: on ? AppColors.fg1 : Desk.time)),
          ),
        ),
      );
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [
      one('Unified', false),
      const SizedBox(width: 2),
      one('Split', true),
    ]);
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
          padding: const EdgeInsets.fromLTRB(22, 2, 10, 2),
          child: Row(children: [
            Expanded(child: Text(label, style: quiet)),
            _splitSwitch(),
          ]),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('pr-file-list'),
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final g in prFileGroups(widget.files))
                    if (g.files.any(shown.contains)) ...[
                      if (g.folder.isNotEmpty) _folder(g.folder),
                      if (!_folded.contains(g.folder))
                        for (final f in g.files)
                          if (shown.contains(f)) _file(f, f.path == _at),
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
              selected: f.path == _at,
            ),
        ]);
    if (path != null) _pick(path);
  }

  /// A right-click on a file's header.
  Future<void> _headMenu(Offset at, PrFile f) async {
    final seen = widget.viewed?.contains(f.path) ?? false;
    final shut = _shut.contains(f.path);
    final pick = await showAppMenu<String>(context, point: at, items: [
      if (widget.viewed != null)
        appMenuRow<String>(
            value: 'viewed',
            icon: seen ? 'circle' : 'check-circle',
            label: seen ? 'Mark not viewed' : 'Mark viewed',
            trailing: 'V'),
      appMenuRow<String>(
          value: 'fold',
          icon: shut ? 'chevron-down' : 'chevron-up',
          label: shut ? 'Show the changes' : 'Fold the changes'),
      appMenuRow<String>(value: 'path', icon: 'copy', label: 'Copy path'),
      if (widget.url.isNotEmpty)
        appMenuRow<String>(
            value: 'github', icon: 'external-link', label: 'Open on GitHub'),
    ]);
    switch (pick) {
      case 'viewed':
        _toggleViewed(f.path);
      case 'fold':
        _toggleShut(f.path);
      case 'path':
        Clipboard.setData(ClipboardData(text: f.path));
      case 'github':
        launchUrl(Uri.parse('${widget.url}/files'),
            mode: LaunchMode.externalApplication);
    }
  }

  /// The file's own line over its diff, pinned while its changes scroll:
  /// a fold, where it is, its counts and Viewed, small, with keys in tips.
  Widget _head(PrFile f, bool jump) {
    final seen = widget.viewed?.contains(f.path) ?? false;
    final shut = _shut.contains(f.path);
    final slash = f.path.lastIndexOf('/');
    final folder = slash < 0 ? '' : f.path.substring(0, slash + 1);
    final name = f.path.substring(slash + 1);
    return GestureDetector(
      onSecondaryTapUp: (d) => _headMenu(d.globalPosition, f),
      child: Container(
        key: ValueKey('pr-file-head-${f.path}'),
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
        // Solid, so lines scrolling under the pinned header never show
        // through it.
        decoration: BoxDecoration(
            color: AppColors.surface1,
            border: Border(
                top: BorderSide(color: Desk.readerRing),
                bottom: BorderSide(color: Desk.readerRing))),
        child: Row(children: [
          DeskTip(
            title: shut ? 'Show the changes' : 'Fold the changes',
            child: DeskPress(
              key: ValueKey('pr-file-fold-${f.path}'),
              label: shut ? 'Show the changes' : 'Fold the changes',
              onTap: () => _toggleShut(f.path),
              builder: (context, state) => Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: Desk.tabSelected.fade(state.hover ? 0.6 : 0),
                    borderRadius: BorderRadius.circular(6)),
                foregroundDecoration: deskFocusRing(state.focus, 6),
                child: DisclosureChevron(
                    open: !shut, down: true, size: 12, color: Desk.readerIcon),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: folder,
                    style: codeMono(12, height: 18 / 12, color: Desk.time)),
                TextSpan(
                    text: name,
                    style:
                        codeMono(12, height: 18 / 12, color: AppColors.fg1)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          _prCounts(f.additions, f.deletions, size: 12),
          if (jump) ...[
            const SizedBox(width: 8),
            Builder(
                builder: (anchor) => DeskTip(
                      title: 'Jump to file',
                      state: 'J  K',
                      child: _PrButton('Jump to file',
                          icon: 'folder-open', onTap: () => _jump(anchor)),
                    )),
          ],
          if (widget.viewed != null) ...[
            const SizedBox(width: 8),
            DeskTip(
              title: seen ? 'Mark not viewed' : 'Mark viewed',
              state: 'V',
              child: Semantics(
                toggled: seen,
                child: DeskPress(
                  key: ValueKey('pr-mark-viewed-${f.path}'),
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.files.isEmpty) return prMessage('No files changed.');
    // Mac habits: J and K move between files, V marks the one in front,
    // S puts the two sides beside each other.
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
        final at = _at;
        switch (e.logicalKey) {
          case LogicalKeyboardKey.keyJ:
            _step(1);
          case LogicalKeyboardKey.keyK:
            _step(-1);
          case LogicalKeyboardKey.keyV when widget.viewed != null && at != null:
            _toggleViewed(at);
          case LogicalKeyboardKey.keyS:
            _toggleSplit();
          default:
            return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: _layout(),
    );
  }

  /// Every file in one scroll, each under its own pinned header. Long lines
  /// scroll sideways together while numbers, signs and headers stay put.
  Widget _diffs(bool beside) {
    final files = _shown;
    final scale = MediaQuery.textScalerOf(context);
    final code = _prCodeWidth(context, [
      for (final f in files) ...widget.diff[f.path] ?? const <DiffLine>[]
    ]);
    final gutter = scale.scale(64) + 14;
    return LayoutBuilder(builder: (context, box) {
      final content = _prSplit
          ? code + gutter + box.maxWidth / 2
          : code + gutter;
      return Scrollbar(
        controller: _sideBar,
        scrollbarOrientation: ScrollbarOrientation.bottom,
        notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
        child: Scrollable(
          axisDirection: AxisDirection.right,
          controller: _sideBar,
          viewportBuilder: (context, side) => _SidePort(
            offset: side,
            content: content,
            child: NotificationListener<ScrollNotification>(
              onNotification: _scrolled,
              child: SelectionArea(
                child: CustomScrollView(
                  key: const ValueKey('pr-diffs'),
                  controller: _vert,
                  slivers: [
                    for (final f in files)
                      _PrDeskDiff(
                        key: _groups.putIfAbsent(f.path, GlobalKey.new),
                        draftKey: '${widget.draftKey}|${f.path}',
                        url: widget.url,
                        file: f,
                        lines: widget.diff[f.path] ?? const [],
                        threads: widget.threads
                            .where((t) => t.path == f.path)
                            .toList(),
                        pending: widget.pending,
                        canComment: widget.canComment,
                        client: widget.client,
                        session: widget.session,
                        number: widget.number,
                        onPendingChanged: () =>
                            widget.onPendingChanged?.call(),
                        onThreadsChanged: () async =>
                            widget.onThreadsChanged?.call(),
                        side: side,
                        split: _prSplit,
                        shut: _shut.contains(f.path),
                        head: SelectionContainer.disabled(
                            child: _head(f, !beside)),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 40)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _layout() {
    return LayoutBuilder(builder: (context, box) {
      final beside = box.maxWidth >= 720;
      final diffs = _diffs(beside);
      if (!beside) return diffs;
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
        Expanded(child: diffs),
      ]);
    });
  }
}

/// One diff line under a selection: it ends with a line break when copied,
/// so lines copied together come out one to a line.
class _PrLineSelection extends StatefulWidget {
  const _PrLineSelection({required this.child});
  final Widget child;

  @override
  State<_PrLineSelection> createState() => _PrLineSelectionState();
}

class _PrLineSelectionState extends State<_PrLineSelection> {
  final _delegate = _PrLineEnd();

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _delegate, child: widget.child);
}

class _PrLineEnd extends MultiSelectableSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final got = super.getSelectedContent();
    return got == null ? null : SelectedContent(plainText: '${got.plainText}\n');
  }

  @override
  void ensureChildUpdated(Selectable selectable) {}
}

TextStyle _prMono(Color color) =>
    codeMono(12, height: 19 / 12, spacing: 0, color: color);

String _prShown(String text) =>
    text.replaceAll('\t', '    ').replaceAll('\r', '');

/// How wide the longest line of [lines] is set.
double _prCodeWidth(BuildContext context, Iterable<DiffLine> lines) {
  var longest = '';
  for (final l in lines) {
    if (l.kind == DiffKind.hunk) continue;
    final t = _prShown(l.text);
    if (t.length > longest.length) longest = t;
  }
  final p = TextPainter(
      text: TextSpan(text: longest, style: _prMono(AppColors.fg1)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1)
    ..layout();
  final w = p.width;
  p.dispose();
  return w;
}

List<PrFile> _prFileOrder(List<PrFile> files) =>
    [for (final g in prFileGroups(files)) ...g.files];

/// One file's diff, as a group in the files' one scroll: its header pinned
/// over its lines. Long lines scroll sideways together while the numbers,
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
    required this.side,
    required this.head,
    this.split = false,
    this.shut = false,
  }) : super(viewed: false, onViewed: null);

  final String draftKey;
  final String url;

  /// The sideways scroll every file's code shares.
  final ViewportOffset side;

  /// The file's header, pinned while its changes scroll under it.
  final Widget head;

  /// The old and new sides beside each other.
  final bool split;

  /// Folded to its header.
  final bool shut;

  @override
  State<PrFileDiff> createState() => _PrDeskDiffState();
}

class _PrDeskDiffState extends _PrFileDiffState {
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

  TextStyle _mono(Color color) => _prMono(color);

  TextSpan _codeOf(DiffLine line) => _code.putIfAbsent(line, () {
        final text = _prShown(line.text);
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

  /// One side of a line: its number, sign and code, with the hover, the
  /// click to comment and the right-click menu. [number] picks the old or
  /// new number; [line] null is the empty side of a split row.
  Widget _cell(DiffLine? line, int? index, ViewportOffset side,
      {int? number, bool split = false}) {
    final r = _range;
    final picked = index != null && r != null && index >= r.$1 && index <= r.$2;
    final can =
        line != null && index != null && widget.canComment && line.anchor != null;
    final scale = MediaQuery.textScalerOf(context);
    final quiet = picked ? Desk.onSelected : Desk.time;
    final row = ColoredBox(
      color: line == null
          ? AppColors.fg1.withValues(alpha: 0.025)
          : picked
              ? Desk.selectedFill
              : switch (line.kind) {
                  DiffKind.add => AppColors.diffAddBg,
                  DiffKind.del => AppColors.diffDelBg,
                  _ => Colors.transparent,
                },
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SelectionContainer.disabled(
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
                  switch (line?.kind) {
                    DiffKind.add => '+',
                    DiffKind.del => '\u2212',
                    _ => '',
                  },
                  style: _mono(switch (line?.kind) {
                    DiffKind.add => Desk.linesAdded,
                    DiffKind.del => Desk.linesRemoved,
                    _ => quiet,
                  })),
            ),
          ]),
        ),
        Expanded(
          child: ClipRect(
            child: line == null
                ? SizedBox(height: scale.scale(19))
                : ListenableBuilder(
                    listenable: side,
                    builder: (_, code) => Transform.translate(
                        offset: Offset(side.hasPixels ? -side.pixels : 0, 0),
                        child: code),
                    child: _PrLineSelection(
                      child: Text.rich(_codeOf(line),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.visible),
                    ),
                  ),
          ),
        ),
        SizedBox(width: split ? 8 : 14),
      ]),
    );
    if (line == null) return row;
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

  Widget _row(DiffLine line, int? index, ViewportOffset side) =>
      _cell(line, index, side, number: line.newLine ?? line.oldLine);

  /// A split row: the old side at the left, the new at the right.
  Widget _pair((DiffLine, int?)? old, (DiffLine, int?)? now,
          ViewportOffset side) =>
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
              child: _cell(old?.$1, old?.$2, side,
                  number: old?.$1.oldLine, split: true)),
          Container(width: 1, color: Desk.readerRing),
          Expanded(
              child: _cell(now?.$1, now?.$2, side,
                  number: now?.$1.newLine, split: true)),
        ]),
      );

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

  /// What goes under the line at [i]: its threads, pending comments and
  /// the comment box.
  void _under(List<Widget Function(ViewportOffset)> out, Iterable<int> at) {
    final r = _range;
    for (final i in at) {
      final line = widget.lines[i];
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
    }
    if (r != null && at.contains(r.$2)) {
      out.add((_) => KeyedSubtree(
          key: const ValueKey('pr-line-composer'), child: _composerBox()));
    }
  }

  List<Widget Function(ViewportOffset side)> _content() {
    final gaps = {for (final g in _gaps) g.index: g};
    final out = <Widget Function(ViewportOffset)>[];
    final split = _desk.split;
    if (widget.lines.isEmpty) {
      out.add((_) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            child: Text(
                'No textual changes (binary, renamed or too large to show).',
                style: sans(13.5, height: 20 / 13.5, color: Desk.time)),
          ));
    }
    // Side by side: removed lines pair with the added lines after them.
    final dels = <int>[];
    final adds = <int>[];
    void flush() {
      final n = math.max(dels.length, adds.length);
      for (var k = 0; k < n; k++) {
        final d = k < dels.length ? dels[k] : null;
        final a = k < adds.length ? adds[k] : null;
        out.add((side) => _pair(d == null ? null : (widget.lines[d], d),
            a == null ? null : (widget.lines[a], a), side));
        _under(out, [if (d != null) d, if (a != null) a]);
      }
      dels.clear();
      adds.clear();
    }

    for (final (i, line) in widget.lines.indexed) {
      if (line.kind == DiffKind.hunk) {
        if (split) flush();
        final gap = gaps[i];
        final opened = _opened[i];
        if (opened != null) {
          for (final l in opened) {
            out.add((side) =>
                split ? _pair((l, null), (l, null), side) : _row(l, null, side));
          }
        } else if (gap != null) {
          out.add((_) => _band(gap));
        }
        continue;
      }
      if (split) {
        switch (line.kind) {
          case DiffKind.del:
            if (adds.isNotEmpty) flush();
            dels.add(i);
          case DiffKind.add:
            adds.add(i);
          default:
            flush();
            out.add((side) => _pair((line, i), (line, i), side));
            _under(out, [i]);
        }
        continue;
      }
      out.add((side) => _row(line, i, side));
      _under(out, [i]);
    }
    if (split) flush();
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final side = _desk.side;
    final rows = _desk.shut ? const <Widget Function(ViewportOffset)>[] : _content();
    return SliverMainAxisGroup(slivers: [
      PinnedHeaderSliver(child: _desk.head),
      if (rows.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          sliver: SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) => rows[i](side),
          ),
        ),
    ]);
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
