part of '../../screens/pull_request_detail.dart';

/// The Pull requests screen: every recent repo's list beside the selected one.
class DesktopPullRequests extends StatefulWidget {
  const DesktopPullRequests({
    super.key,
    required this.client,
    this.session,
    this.status,
    this.openNumber,
    this.listInside = false,
  });

  final DaemonClient client;

  /// Where it was opened from; null from the rail.
  final String? session;
  final GithubStatus? status;
  final int? openNumber;

  /// Shown somewhere other than the rail's own tab, so the list comes along.
  final bool listInside;

  @override
  State<DesktopPullRequests> createState() => _DesktopPullRequestsState();
}

class _DesktopPullRequestsState extends State<DesktopPullRequests> {
  static const _place = 'prs';

  late final _model = PrsModel(
    client: widget.client,
    origin: widget.session,
    originStatus: widget.status,
    number: widget.openNumber,
  );
  late final ({String place, WidgetBuilder list}) _tool =
      (place: _place, list: (_) => PrsList(model: _model));
  bool _wide = false;

  /// In [DesktopPullRequests.listInside], the list was asked for again.
  bool _back = false;

  @override
  void initState() {
    super.initState();
    unawaited(_model.load());
    _claim();
  }

  @override
  void didUpdateWidget(DesktopPullRequests old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session || old.openNumber != widget.openNumber) {
      _model.reopen(widget.session, widget.status, widget.openNumber);
    }
    _claim();
  }

  /// Other tools write the same hooks, so they are taken again each time the
  /// shell rebuilds this tab as the one on show.
  void _claim() {
    if (widget.listInside) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final hidden =
          context.findAncestorWidgetOfExactType<Offstage>()?.offstage ?? false;
      if (hidden) return;
      DeskSeam.instance.toolList.value = _tool;
      _full(_wide);
    });
  }

  void _full(bool wide) {
    final full = DeskSeam.instance.fullWidth;
    if (wide) {
      full.value = _place;
    } else if (full.value == _place) {
      full.value = null;
    }
  }

  void _setWide(bool wide) {
    _wide = wide;
    if (!widget.listInside) _full(wide);
  }

  @override
  void dispose() {
    final wide = _wide;
    final tool = _tool;
    // The list is still in the tree here, so it goes once the frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final seam = DeskSeam.instance;
      if (seam.toolList.value == tool) seam.toolList.value = null;
      if (wide && seam.fullWidth.value == _place) seam.fullWidth.value = null;
      _model.dispose();
    });
    super.dispose();
  }

  void _step(int by) {
    final to = _model.neighbour(by);
    if (to != null) _model.select(to);
  }

  Widget _reader({VoidCallback? onBack}) {
    final ref = _model.selected;
    final repo = ref == null ? null : _model.repoOf(ref);
    final status = repo?.status;
    if (ref == null || repo == null || status == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const ReaderHeader(title: 'Pull requests'),
        Expanded(
          child: _model.settling
              ? const DeskPageSkeleton()
              : _model.order.isEmpty
                  ? DeskUnlisted(
                      child: _model.failed ||
                              _model.repos.any((r) => r.error != null)
                          ? DeskNote(
                              "Couldn't load pull requests", prCheckAgain,
                              icon: 'wifi-off',
                              action: DeskRetry(
                                  onTap: () => unawaited(_model.load())))
                          : const DeskNote('No pull requests', null,
                              icon: 'git-pull-request-arrow'))
                  : const DeskNote(
                      'No pull request selected', 'Pick one from the list.',
                      icon: 'git-pull-request-arrow'),
        ),
      ]);
    }
    return _PrReader(
      key: ValueKey('pr-${ref.repo}#${ref.number}'),
      client: widget.client,
      session: repo.session,
      number: ref.number,
      status: status,
      onPrevious: _model.neighbour(-1) == null ? null : () => _step(-1),
      onNext: _model.neighbour(1) == null ? null : () => _step(1),
      steps: true,
      onBack: onBack,
      onWide: _setWide,
      onChanged: _model.load,
    );
  }

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.surface1,
        child: ListenableBuilder(
          listenable: _model,
          builder: (context, _) {
            if (!widget.listInside) return _reader();
            return LayoutBuilder(builder: (context, box) {
              final list = ColoredBox(
                  color: AppColors.windowChrome, child: PrsList(model: _model));
              if (box.maxWidth >= kDeskListWidth + 480) {
                return Row(children: [
                  SizedBox(width: kDeskListWidth, child: list),
                  Expanded(child: _reader()),
                ]);
              }
              if (_model.selected == null || _back) {
                return Listener(onPointerUp: (_) => _leaveList(), child: list);
              }
              return _reader(onBack: () => setState(() => _back = true));
            });
          },
        ),
      );

  void _leaveList() {
    final before = _model.selected;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _back && _model.selected != before) {
        setState(() => _back = false);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// One pull request in a tab or panel of its own.
class DesktopPrDetailScreen extends StatelessWidget {
  const DesktopPrDetailScreen({
    super.key,
    required this.client,
    required this.session,
    required this.number,
    required this.status,
  });

  final DaemonClient client;
  final String session;
  final int number;
  final GithubStatus status;

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.surface1,
        child: _PrReader(
          client: client,
          session: session,
          number: number,
          status: status,
        ),
      );
}

class _PrReader extends StatefulWidget {
  const _PrReader({
    super.key,
    required this.client,
    required this.session,
    required this.number,
    required this.status,
    this.steps = false,
    this.onPrevious,
    this.onNext,
    this.onBack,
    this.onWide,
    this.onChanged,
  });

  final DaemonClient client;
  final String session;
  final int number;
  final GithubStatus status;

  /// Previous and next belong to a list; without one they only step files.
  final bool steps;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onBack;

  /// The list should make room, for files.
  final ValueChanged<bool>? onWide;
  final Future<void> Function()? onChanged;

  @override
  State<_PrReader> createState() => _PrReaderState();
}

enum _PrTab { conversation, commits, files }

class _PrReaderState extends State<_PrReader> {
  PrDetail? _pr;
  Map<String, List<DiffLine>>? _diff;
  bool _diffFailed = false;
  String? _diffOid;
  bool _failed = false;
  bool _busy = false;
  bool _sending = false;
  bool _preview = false;
  bool _details = false;
  _PrTab _tab = _PrTab.conversation;
  String? _path;

  PrCommit? _commit;
  Map<String, List<DiffLine>>? _commitDiff;
  bool _commitFailed = false;
  String? _commitPath;

  final _comment = TextEditingController();
  final _commentFocus = FocusNode();

  String get _key =>
      '${widget.client.baseUrl}|${widget.session}|${widget.number}';
  String get _draftKey => 'pr|${widget.status.repo}#${widget.number}';
  List<PendingComment> get _pending => _pendingByPr.putIfAbsent(_key, () => []);
  Set<String> get _viewed => _viewedByPr.putIfAbsent(_key, () => {});
  bool get _open => _pr?.summary.state == 'OPEN';

  @override
  void initState() {
    super.initState();
    _comment.text = Drafts.instance.of(_draftKey)?.text ?? '';
    _comment.addListener(_saveDraft);
    _load();
  }

  @override
  void dispose() {
    final wide = widget.onWide;
    if (wide != null && _wide) {
      WidgetsBinding.instance.addPostFrameCallback((_) => wide(false));
    }
    _comment.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  void _saveDraft() =>
      Drafts.instance.save(_draftKey, Draft(text: _comment.text));

  bool get _wide => _tab == _PrTab.files || _commit != null;

  void _go(_PrTab tab, {String? path}) {
    setState(() {
      _tab = tab;
      _commit = null;
      if (path != null) _path = path;
    });
    widget.onWide?.call(_wide);
  }

  Future<void> _loadDiff() async {
    try {
      final diff =
          await widget.client.githubPrDiff(widget.session, widget.number);
      if (!mounted) return;
      setState(() {
        _diff = parseUnifiedDiff(diff);
        _diffFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _diffFailed = true);
    }
  }

  Future<void> _load() async {
    if (_diffOid == null && _diff == null) _loadDiff();
    try {
      final pr = await widget.client.githubPr(widget.session, widget.number);
      if (!mounted) return;
      if (_diffOid != null && _diffOid != pr.headOid) _loadDiff();
      setState(() {
        _diffOid = pr.headOid;
        _pr = pr;
        _failed = false;
        if (!pr.files.any((f) => f.path == _path)) {
          _path = _prFileOrder(pr.files).firstOrNull?.path;
        }
      });
    } catch (e) {
      if (!mounted) return;
      _pr == null
          ? setState(() => _failed = true)
          : toast(context, thrownText(e), danger: true);
    }
  }

  Future<void> _reload() async {
    await _load();
    await widget.onChanged?.call();
  }

  Future<void> _postComment() async {
    final text = _comment.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.client.commentOnPr(widget.session, widget.number, text);
      if (!mounted) return;
      _comment.clear();
      _preview = false;
      await _load();
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _review(BuildContext anchor) async {
    final submitted = await submitPrReviewFlow(context,
        anchor: anchor,
        client: widget.client,
        session: widget.session,
        number: widget.number,
        pending: _pending,
        isAuthor: _pr?.summary.author == widget.status.viewer);
    if (submitted && mounted) {
      setState(() {});
      await _reload();
    }
  }

  Future<void> _openCommit(PrCommit c) async {
    setState(() {
      _commit = c;
      _commitDiff = null;
      _commitFailed = false;
      _commitPath = null;
    });
    widget.onWide?.call(true);
    try {
      final d = parseUnifiedDiff(
          await widget.client.githubCommitDiff(widget.session, c.oid));
      if (!mounted || _commit != c) return;
      setState(() {
        _commitDiff = d;
        _commitPath = _prFileOrder(_filesOf(d)).firstOrNull?.path;
      });
    } catch (_) {
      if (mounted && _commit == c) setState(() => _commitFailed = true);
    }
  }

  static List<PrFile> _filesOf(Map<String, List<DiffLine>> diff) => [
        for (final e in diff.entries)
          PrFile(
              path: e.key,
              additions: e.value.where((l) => l.kind == DiffKind.add).length,
              deletions: e.value.where((l) => l.kind == DiffKind.del).length,
              changeType: 'MODIFIED'),
      ];

  Future<void> _menu(BuildContext anchor) async {
    final s = _pr!.summary;
    final open = s.state == 'OPEN';
    final action = await showAppMenu<String>(
      context,
      anchor: anchor,
      items: [
        if (open && !s.draft)
          appMenuRow<String>(
              value: 'draft', icon: 'git-branch', label: 'Convert to draft'),
        if (open && s.draft)
          appMenuRow<String>(
              value: 'ready', icon: 'eye', label: 'Mark ready for review'),
        if (open)
          appMenuRow<String>(
              value: 'close', icon: 'x-circle', label: 'Close pull request'),
        if (s.state == 'CLOSED')
          appMenuRow<String>(
              value: 'reopen', icon: 'refresh', label: 'Reopen pull request'),
        appMenuRow<String>(value: 'reload', icon: 'refresh', label: 'Refresh'),
        appMenuRow<String>(value: 'copy', icon: 'copy', label: 'Copy link'),
        appMenuRow<String>(
            value: 'github', icon: 'globe', label: 'Open on GitHub'),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'reload':
        return _load();
      case 'github':
        launchUrl(Uri.parse(s.url), mode: LaunchMode.externalApplication);
        return;
      case 'copy':
        Clipboard.setData(ClipboardData(text: s.url));
        toast(context, 'Link copied');
        return;
      case 'close':
        final ok = await confirmAction(context,
            title: 'Close #${s.number}?',
            body: 'It can be reopened later; the branch stays.',
            confirmLabel: 'Close pull request');
        if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await widget.client.prState(widget.session, widget.number, action);
      await _reload();
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Previous and next: files while files are on show, else pull requests.
  (VoidCallback?, VoidCallback?) get _steppers {
    final List<PrFile> files;
    final String? at;
    final ValueChanged<String> go;
    if (_commit != null) {
      files = _prFileOrder(_filesOf(_commitDiff ?? const {}));
      at = _commitPath;
      go = (p) => setState(() => _commitPath = p);
    } else if (_tab == _PrTab.files) {
      files = _prFileOrder(_pr?.files ?? const []);
      at = _path;
      go = (p) => setState(() => _path = p);
    } else {
      return (widget.onPrevious, widget.onNext);
    }
    final i = files.indexWhere((f) => f.path == at);
    return (
      i > 0 ? () => go(files[i - 1].path) : null,
      i >= 0 && i + 1 < files.length ? () => go(files[i + 1].path) : null,
    );
  }

  Widget _tabButton(_PrTab tab, String label) {
    final on = _tab == tab;
    return ReaderPressable(
      key: ValueKey('pr-tab-${tab.name}'),
      label: label,
      selected: on,
      radius: Desk.buttonRadius(30),
      fill: on ? Desk.tabSelected : null,
      hoverFill: Desk.tabSelected.fade( on ? 1 : 0.5),
      onTap: () => _go(tab),
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(label,
              style: sans(13.5,
                  height: 20 / 13.5,
                  weight: W.label,
                  tabular: true,
                  color: on ? Desk.onSelected : Desk.readerHeaderText)),
        ),
      ),
    );
  }

  Widget _header() {
    final pr = _pr;
    final (previous, next) = _steppers;
    final steps = widget.steps || _wide;
    final leading = [
      if (widget.onBack != null)
        ReaderIconButton('arrow-left',
            tooltip: 'All pull requests', onTap: widget.onBack),
      if (steps) ...[
        ReaderIconButton('chevron-up',
            key: const ValueKey('reader-previous'),
            tooltip: _wide ? 'Previous file' : 'Previous',
            onTap: previous),
        ReaderIconButton('chevron-down',
            key: const ValueKey('reader-next'),
            tooltip: _wide ? 'Next file' : 'Next',
            onTap: next),
      ],
    ];
    final pending = _pending.length;
    final tabs = pr == null
        ? const SizedBox()
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: 2, children: [
              _tabButton(_PrTab.conversation, 'Conversation'),
              _tabButton(
                  _PrTab.commits,
                  pr.commits.isEmpty
                      ? 'Commits'
                      : 'Commits ${pr.commits.length}'),
              _tabButton(_PrTab.files,
                  pr.files.isEmpty ? 'Files' : 'Files ${pr.files.length}'),
            ]),
          );
    return ReaderHeader(
      leading: leading.isEmpty ? const [SizedBox.shrink()] : leading,
      child: LayoutBuilder(builder: (context, box) {
        // Short of room, the tabs take a line of their own.
        final cramped =
            pr != null && box.maxWidth < 560 * desktopTextScale(context);
        final row = Row(children: [
          for (final (i, w) in leading.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            w,
          ],
          SizedBox(width: leading.isEmpty ? 2 : 10),
          Expanded(child: cramped ? const SizedBox() : tabs),
          if (pr != null) ...[
            if (_open) ...[
              const SizedBox(width: 10),
              Builder(
                builder: (anchor) => _PrButton(
                    pending == 0 ? 'Review' : 'Finish review ($pending)',
                    key: const ValueKey('pr-review'),
                    primary: !prMergeIsNext(pr),
                    onTap: _busy ? null : () => _review(anchor)),
              ),
            ],
            const SizedBox(width: 10),
            Builder(
                builder: (anchor) => ReaderIconButton('more-horizontal',
                    tooltip: 'More',
                    onTap: _busy ? null : () => _menu(anchor))),
            const SizedBox(width: 10),
            ReaderIconButton('panel-right',
                key: const ValueKey('reader-side-panel'),
                tooltip: _details ? 'Hide side panel' : 'Show side panel',
                selected: _details,
                onTap: () => setState(() => _details = !_details)),
          ],
        ]);
        if (!cramped) return row;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [row, const SizedBox(height: 6), tabs]),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final pr = _pr;
    final Widget body;
    if (pr == null) {
      body = !_failed
          ? const DeskPageSkeleton()
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text("Couldn't load this pull request",
                      style: readerStrong(15.5, height: 22 / 15.5)),
                  const SizedBox(height: 3),
                  Text(prCheckAgain,
                      textAlign: TextAlign.center,
                      style: sans(13.5, height: 20 / 13.5, color: Desk.time)),
                  const SizedBox(height: 16),
                  _PrButton('Retry', onTap: () {
                    setState(() => _failed = false);
                    _load();
                  }),
                ]),
              ),
            );
    } else if (_commit != null) {
      body = _commitView(_commit!);
    } else {
      body = switch (_tab) {
        _PrTab.conversation => _conversation(pr),
        _PrTab.commits => _commits(pr),
        _PrTab.files => _files(pr),
      };
    }
    return ReaderBox.wrap(
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _header(),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final panel = pr != null && _details ? _sidePanel(pr) : null;
            // The chat's rule: beside the text only while that keeps 520.
            final docks = box.maxWidth - _panelWidth >= 520;
            return Stack(children: [
              Positioned.fill(
                  right: panel != null && docks ? _panelWidth : 0, child: body),
              if (panel != null)
                Positioned(
                    top: 0,
                    bottom: 0,
                    right: 0,
                    width: math.min(_panelWidth, box.maxWidth),
                    child: panel),
            ]);
          }),
        ),
      ]),
    );
  }

  Widget _files(PrDetail pr) {
    final diff = _diff;
    if (diff == null) {
      return _diffFailed
          ? prMessage("Couldn't load the diff for this pull request.")
          : const Center(child: DelayedSpinner(size: 18));
    }
    return _PrFilesView(
      files: pr.files,
      diff: diff,
      path: _path,
      onPath: (p) => setState(() => _path = p),
      client: widget.client,
      session: widget.session,
      number: widget.number,
      draftKey: _key,
      url: pr.summary.url,
      threads: pr.threads,
      pending: _pending,
      viewed: _viewed,
      canComment: _open,
      onPendingChanged: () => setState(() {}),
      onThreadsChanged: _load,
    );
  }

  Widget _commits(PrDetail pr) {
    if (pr.commits.isEmpty) return prMessage('No commits.');
    final commits = pr.commits.reversed.toList();
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
      itemCount: commits.length,
      itemBuilder: (_, i) => ChatMeasure(
          child: SizedBox(
              width: double.infinity, child: _commitRow(commits[i]))),
    );
  }

  /// One dense line per commit, as a row in a Mac list: the headline,
  /// who and when quiet after it, the short id at the right. Copy shows
  /// on hover, and the row opens the commit.
  Widget _commitRow(PrCommit c) {
    final short = c.oid.length > 7 ? c.oid.substring(0, 7) : c.oid;
    final age = prAgo(c.date);
    return DeskPress(
      key: ValueKey('pr-commit-${c.oid}'),
      label: '${c.headline}, ${c.author}, $age, $short',
      onTap: () => _openCommit(c),
      // The icon starts on the page's left line and the id ends on its
      // right one; the hover fill reaches a little past both.
      builder: (context, state) => Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: -8,
          right: -8,
          top: 0,
          bottom: 0,
          child: AnimatedContainer(
            duration: deskFade(context),
            decoration: BoxDecoration(
                color: AppColors.surface3
                    .withValues(alpha: state.hover ? 0.5 : 0),
                borderRadius: BorderRadius.circular(7)),
            foregroundDecoration: deskFocusRing(state.focus, 7),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 34),
          child: Row(children: [
            AppIcon('git-commit', size: 13, color: Desk.readerIcon),
            const SizedBox(width: 10),
            // One run of text, so the id stays at the right edge.
            Expanded(
              child: Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: c.headline,
                        style:
                            sans(13, height: 18 / 13, color: AppColors.fg1)),
                    TextSpan(
                        text:
                            '   ${[c.author, age].where((s) => s.isNotEmpty).join('  ')}',
                        style: sans(12, height: 18 / 12, color: Desk.time)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            Opacity(
              opacity: state.hover || state.focus ? 1 : 0,
              child: ReaderIconButton('copy',
                  tooltip: 'Copy commit id',
                  iconSize: 14,
                  onTap: () => _copyId(c)),
            ),
            const SizedBox(width: 6),
            Text(short, style: codeMono(12, spacing: 0, color: Desk.time)),
          ]),
        ),
      ]),
    );
  }

  void _copyId(PrCommit c) {
    Clipboard.setData(ClipboardData(text: c.oid));
    toast(
        context, 'Copied ${c.oid.length > 7 ? c.oid.substring(0, 7) : c.oid}');
  }

  Widget _commitView(PrCommit c) {
    final diff = _commitDiff;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ReaderIconButton('arrow-left',
              key: const ValueKey('pr-commit-back'),
              tooltip: 'All commits',
              onTap: () => _go(_PrTab.commits)),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.headline, style: readerStrong(15, height: 20 / 15)),
                    if (c.body.trim().isNotEmpty)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: SingleChildScrollView(
                          child: Text(c.body.trim(),
                              style: sans(13.5,
                                  height: 20 / 13.5, color: Desk.time)),
                        ),
                      ),
                  ]),
            ),
          ),
          const SizedBox(width: 10),
          ReaderIconButton('copy',
              tooltip: 'Copy commit id', iconSize: 16, onTap: () => _copyId(c)),
        ]),
      ),
      Expanded(
        child: _commitFailed
            ? prMessage("Couldn't load this commit. $prCheckAgain")
            : diff == null
                ? const Center(child: DelayedSpinner(size: 18))
                : _PrFilesView(
                    files: _filesOf(diff),
                    diff: diff,
                    path: _commitPath,
                    onPath: (p) => setState(() => _commitPath = p),
                    client: widget.client,
                    session: widget.session,
                    number: widget.number,
                    draftKey: '$_key|${c.oid}',
                  ),
      ),
    ]);
  }

  Widget _conversation(PrDetail pr) {
    final s = pr.summary;
    return Column(children: [
      Expanded(
        child: SingleChildScrollView(
          key: const ValueKey('pr-conversation'),
          padding: const EdgeInsets.fromLTRB(24, 30, 24, 14),
          child: ChatMeasure(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: SelectableText(s.title,
                      style: readerStrong(20,
                          height: 27 / 20, spacing: -0.02 * 20)),
                ),
                const SizedBox(height: 4),
                _metaLine(pr),
                const SizedBox(height: 14),
                _PrStateCard(
                  key: const ValueKey('pr-state'),
                  client: widget.client,
                  session: widget.session,
                  pr: pr,
                  status: widget.status,
                  onDone: _reload,
                ),
                const SizedBox(height: 18),
                _PrPost(
                  name: s.author,
                  time: _agoWords(pr.createdAt),
                  child: pr.body.trim().isEmpty
                      ? Text('No description provided.',
                          style: readerBody(color: Desk.time, bubble: true))
                      : PrCommentBody(pr.body, reader: true),
                ),
                for (final w in _timeline(pr)) ...[
                  const SizedBox(height: 14),
                  w,
                ],
              ],
            ),
          ),
        ),
      ),
      if (_open || s.state == 'CLOSED') _composer(),
    ]);
  }

  /// Who opened it and when, the branches and the size, on one quiet line.
  Widget _metaLine(PrDetail pr) {
    final s = pr.summary;
    final quiet = sans(12.5, height: 18 / 12.5, color: Desk.time);
    final branch = mono(12, spacing: 0, height: 18 / 12, color: AppColors.fg2);
    final n = pr.files.length;
    return Text.rich(
      TextSpan(style: quiet, children: [
        TextSpan(text: '#${s.number}  ${s.author} opened ${_agoWords(pr.createdAt)}  ·  '),
        TextSpan(text: s.head, style: branch),
        const TextSpan(text: ' into '),
        TextSpan(text: s.base, style: branch),
        const TextSpan(text: '  ·  '),
        TextSpan(
            text: '+${_grouped(s.additions)}',
            style: TextStyle(color: Desk.linesAdded)),
        TextSpan(
            text: ' \u2212${_grouped(s.deletions)}',
            style: TextStyle(color: Desk.linesRemoved)),
        TextSpan(
          text: ' in $n ${n == 1 ? 'file' : 'files'}',
          recognizer: TapGestureRecognizer()..onTap = () => _go(_PrTab.files),
          mouseCursor: SystemMouseCursors.click,
        ),
      ]),
    );
  }

  static String _agoWords(String iso) {
    final age = prAgo(iso);
    return age.isEmpty || !RegExp(r'^\d').hasMatch(age) ? age : '$age ago';
  }

  static String _grouped(int n) =>
      '$n'.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

  List<(String, String)> _reviews(PrDetail pr) => prReviewStates(pr);

  Widget _reviewer(String who, String state, {bool inline = false}) =>
      ConstrainedBox(
        constraints: BoxConstraints(minHeight: inline ? 28 : 44),
        child: Row(
            mainAxisSize: inline ? MainAxisSize.min : MainAxisSize.max,
            children: [
              _PrFace(who, size: inline ? 20 : 28),
              SizedBox(width: inline ? 8 : 12),
              Flexible(
                fit: inline ? FlexFit.loose : FlexFit.tight,
                child: Text(who,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(inline ? 12.5 : 14.5,
                        weight: W.label, color: AppColors.fg1)),
              ),
              const SizedBox(width: 8),
              Flexible(
                  child: Text(state,
                      style: sans(inline ? 12 : 13.5,
                          color: state == 'Changes requested'
                              ? AppColors.danger
                              : Desk.time))),
            ]),
      );

  List<Widget> _timeline(PrDetail pr) {
    final byReview = <String, List<PrThread>>{};
    for (final t in pr.threads) {
      final id = t.comments.isEmpty ? '' : t.comments.first.reviewId;
      if (id.isNotEmpty) byReview.putIfAbsent(id, () => []).add(t);
    }
    return [
      for (final e in pr.timeline)
        if (e.kind == PrEventKind.comment)
          _PrPost(
              name: e.author,
              time: _agoWords(e.at),
              child: PrCommentBody(e.body, reader: true))
        else if (e.kind == PrEventKind.review)
          _reviewPost(e, byReview[e.reviewId] ?? const []),
    ];
  }

  Widget _reviewPost(PrEvent e, List<PrThread> threads) {
    final files = threads.map((t) => t.path.split('/').last).toSet().join(', ');
    return _PrPost(
      name: e.author,
      note: switch (e.reviewState) {
        'APPROVED' => 'approved these changes',
        'CHANGES_REQUESTED' => 'requested changes',
        'DISMISSED' => 'had a review dismissed',
        _ => 'reviewed',
      },
      time: _agoWords(e.at),
      child: e.body.trim().isEmpty && threads.isEmpty
          ? null
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (e.body.trim().isNotEmpty) PrCommentBody(e.body, reader: true),
              if (threads.isNotEmpty) ...[
                const SizedBox(height: 8),
                DeskPress(
                  label:
                      '${threads.length} ${threads.length == 1 ? 'comment' : 'comments'} on $files',
                  onTap: () => _go(_PrTab.files, path: threads.first.path),
                  builder: (context, state) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon('message', size: 12, color: Desk.readerIcon),
                        const SizedBox(width: 6),
                        Text(
                            '${threads.length} ${threads.length == 1 ? 'comment' : 'comments'} on $files',
                            style: sans(12,
                                    height: 18 / 12,
                                    color: state.hover
                                        ? AppColors.fg1
                                        : AppColors.fg2)
                                .copyWith(
                                    decoration: state.hover
                                        ? TextDecoration.underline
                                        : null)),
                      ]),
                ),
              ],
            ]),
    );
  }

  void _wrap(String mark, [String? close]) {
    final sel = _comment.selection.isValid
        ? _comment.selection
        : TextSelection.collapsed(offset: _comment.text.length);
    final picked = sel.textInside(_comment.text);
    final body = picked.isEmpty ? 'text' : picked;
    final at = sel.start + mark.length;
    _comment.value = TextEditingValue(
      text: '${sel.textBefore(_comment.text)}$mark$body${close ?? mark}'
          '${sel.textAfter(_comment.text)}',
      selection: TextSelection(baseOffset: at, extentOffset: at + body.length),
    );
    _commentFocus.requestFocus();
  }

  void _prefix(String mark) {
    final text = _comment.text;
    final at = _comment.selection.isValid
        ? _comment.selection
        : TextSelection.collapsed(offset: text.length);
    final start = at.start == 0 ? 0 : text.lastIndexOf('\n', at.start - 1) + 1;
    final lines = text.substring(start, at.end).split('\n');
    final block = lines.map((l) => '$mark$l').join('\n');
    _comment.value = TextEditingValue(
      text: text.replaceRange(start, at.end, block),
      selection: TextSelection.collapsed(offset: start + block.length),
    );
    _commentFocus.requestFocus();
  }

  Future<void> _format(BuildContext anchor) async {
    final pick = await showAppMenu<String>(anchor, anchor: anchor, items: [
      for (final (value, icon, label) in [
        ('bold', 'text', 'Bold'),
        ('italic', 'text', 'Italic'),
        ('code', 'code', 'Code'),
        ('list', 'list', 'List'),
        ('quote', 'message', 'Quote'),
        ('preview', 'eye', _preview ? 'Hide preview' : 'Preview'),
      ])
        appMenuRow<String>(value: value, icon: icon, label: label),
    ]);
    switch (pick) {
      case 'bold':
        _wrap('**');
      case 'italic':
        _wrap('_');
      case 'code':
        final many = _comment.selection.isValid &&
            _comment.selection.textInside(_comment.text).contains('\n');
        many ? _wrap('```\n', '\n```') : _wrap('`');
      case 'list':
        _prefix('- ');
      case 'quote':
        _prefix('> ');
      case 'preview':
        setState(() => _preview = !_preview);
    }
  }

  Widget _composer() => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 18),
        child: ChatMeasure(
          child: ListenableBuilder(
            listenable: _comment,
            builder: (context, _) {
              final ready = _comment.text.trim().isNotEmpty && !_sending;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_preview)
                    Container(
                      key: const ValueKey('pr-comment-preview'),
                      constraints: BoxConstraints(
                          maxHeight: ReaderBox.heightOf(context) * 0.3),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                          color: Desk.yourFill,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Desk.yourEdge)),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(18, 13, 18, 15),
                        child: _comment.text.trim().isEmpty
                            ? Text('Nothing to preview',
                                style: readerBody(color: Desk.time, bubble: true))
                            : PrCommentBody(_comment.text, reader: true),
                      ),
                    ),
                  DeskComposerCard(
                    attach: Builder(
                        builder: (anchor) => DeskRoundPlus(
                            tooltip: 'Formatting',
                            onTap: () => _format(anchor))),
                    field: CallbackShortcuts(
                      bindings: {
                        for (final key in const [
                          SingleActivator(LogicalKeyboardKey.enter),
                          SingleActivator(LogicalKeyboardKey.enter, meta: true),
                          SingleActivator(LogicalKeyboardKey.enter,
                              control: true),
                        ])
                          key: _postComment,
                      },
                      child: TextField(
                        key: const ValueKey('pr-comment'),
                        controller: _comment,
                        focusNode: _commentFocus,
                        minLines: 1,
                        maxLines: null,
                        cursorWidth: 1.5,
                        cursorColor: AppColors.fg1,
                        style: DeskComposerCard.fieldStyle,
                        decoration: DeskComposerCard.decoration(
                            'Comment on this pull request'),
                      ),
                    ),
                    action: DeskSendButton(
                        busy: _sending, onTap: ready ? _postComment : null),
                  ),
                ],
              );
            },
          ),
        ),
      );

  static const double _panelWidth = 336;

  /// Reviewers and every check, beside whichever tab is open.
  Widget _sidePanel(PrDetail pr) {
    final reviews = _reviews(pr);
    final checks = pr.summary.checks;
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 2),
          child: Text(text,
              style:
                  sans(13, height: 18 / 13, weight: W.label, color: Desk.time)),
        );
    Widget none(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(text, style: sans(14, height: 20 / 14, color: Desk.time)));
    return Container(
      key: const ValueKey('pr-side-panel'),
      decoration: BoxDecoration(
          color: AppColors.surface1,
          border: Border(left: BorderSide(color: Desk.panelEdge))),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          label('Reviewers'),
          if (reviews.isEmpty) none('No reviewers'),
          for (final (who, state) in reviews) _reviewer(who, state),
          label('Checks'),
          if (checks.isEmpty) none('No checks'),
          for (final c in checks) _prCheckRow(c, _panelRow),
        ]),
      ),
    );
  }

  Widget _panelRow(String icon, String label, String detail,
          {bool warn = false, VoidCallback? onTap, Widget? trailing}) =>
      ReaderPressable(
        onTap: onTap,
        radius: 10,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            AppIcon(icon,
                size: 18, color: warn ? AppColors.danger : Desk.readerIcon),
            const SizedBox(width: 12),
            Expanded(
                child: Text(label,
                    style:
                        sans(14.5, height: 20 / 14.5, color: AppColors.fg1))),
            const SizedBox(width: 8),
            Flexible(
                child: Text(detail,
                    textAlign: TextAlign.right,
                    style: sans(13.5, height: 20 / 13.5, color: Desk.time))),
          ]),
        ),
      );
}

/// A GitHub account's initial, in place of the face an agent would have.
class _PrFace extends StatelessWidget {
  const _PrFace(this.login, {this.size = 32});
  final String login;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration:
              BoxDecoration(color: Desk.secondaryFill, shape: BoxShape.circle),
          child: Text(login.isEmpty ? '?' : login[0].toUpperCase(),
              textScaler: TextScaler.noScaling,
              style: readerStrong(size * 13 / 32, height: 1)),
        ),
      );
}

/// A message in the conversation, laid out as the chat's.
class _PrPost extends StatelessWidget {
  const _PrPost({required this.name, this.time = '', this.note, this.child});
  final String name;
  final String time;

  /// What they did, for a review.
  final String? note;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    // The chats' form: a small face, the name and what they did on one
    // quiet line, the words under it.
    final quiet = sans(12, height: 18 / 12, color: Desk.time);
    // The page's own lines: the face from the title's line, centred where
    // the status ring is, and the name and words close beside it.
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: kPrText,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
              width: kPrLead,
              child: Center(
                  child: Transform.translate(
                      offset: const Offset(0, -1),
                      child: _PrFace(name, size: 20)))),
        ),
      ),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(name,
                    style: sans(12.5,
                        height: 18 / 12.5,
                        weight: W.label,
                        color: AppColors.fg1)),
                if (note != null) Text(note!, style: quiet),
                if (time.isNotEmpty) Text(time, style: quiet),
              ]),
          if (child != null) ...[
            const SizedBox(height: 2),
            SelectionArea(child: child!),
          ],
        ]),
      ),
    ]);
  }
}

/// Everyone asked or heard from, with where they stand.
List<(String, String)> prReviewStates(PrDetail pr) {
    final said = <String, String>{};
    for (final e in pr.timeline.where((e) => e.kind == PrEventKind.review)) {
      // A later remark does not undo an approval or a request for changes.
      if (e.reviewState != 'COMMENTED' || !said.containsKey(e.author)) {
        said[e.author] = e.reviewState;
      }
    }
    return [
      for (final r in {...pr.summary.reviewers, ...said.keys})
        if (r.isNotEmpty)
          (
            r,
            pr.summary.reviewers.contains(r)
                ? 'Waiting'
                : switch (said[r]) {
                    'APPROVED' => 'Approved',
                    'CHANGES_REQUESTED' => 'Changes requested',
                    'DISMISSED' => 'Dismissed',
                    _ => 'Commented',
                  }
          ),
    ];
  }


/// A pull request page's two lines: the faces and the status ring start on
/// the title's line in a column as wide as the ring, and the words start a
/// small gap after it.
const double kPrLead = 26;
const double kPrText = kPrLead + 10;
