part of 'pull_request_detail.dart';

(String, Color) _prStateIcon(PrSummary pr) => switch (pr.state) {
      'MERGED' => ('git-commit', AppColors.accent),
      'CLOSED' => ('x-circle', AppColors.danger),
      _ =>
        pr.draft ? ('git-branch', AppColors.fg3) : ('git-branch', AppColors.ok),
    };

class PrListPanel extends StatefulWidget {
  const PrListPanel({
    super.key,
    required this.client,
    required this.session,
    required this.status,
    required this.selected,
    required this.onSelect,
  });

  final DaemonClient client;
  final String session;
  final GithubStatus status;
  final int? selected;
  final ValueChanged<int> onSelect;

  @override
  State<PrListPanel> createState() => _PrListPanelState();
}

class _PrListPanelState extends State<PrListPanel> {
  String _filter = 'open';
  List<PrSummary>? _prs;
  String? _next;
  bool _loadingMore = false;
  String? _error;
  String _query = '';
  int _loadGen = 0;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PrListPanel old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    final filter = _filter;
    final session = widget.session;
    final gen = ++_loadGen;
    try {
      final page = await widget.client.githubPrPage(widget.session, filter);
      if (!mounted ||
          gen != _loadGen ||
          filter != _filter ||
          session != widget.session) {
        return;
      }
      setState(() {
        _prs = page.prs;
        _next = page.next;
      });
    } catch (e) {
      if (mounted &&
          gen == _loadGen &&
          filter == _filter &&
          session == widget.session) {
        setState(() => _error = thrownText(e));
      }
    }
  }

  Future<void> _loadMore() async {
    final cursor = _next;
    if (cursor == null || _loadingMore) return;
    final filter = _filter;
    final gen = _loadGen;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.client
          .githubPrPage(widget.session, filter, cursor: cursor);
      if (!mounted || gen != _loadGen || filter != _filter) return;
      setState(() {
        _prs = appendPrs(_prs, page.prs);
        _next = page.next;
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _pick(String key) {
    if (key == _filter) return;
    setState(() {
      _filter = key;
      _prs = null;
      _next = null;
    });
    _load();
  }

  List<PrSummary> get _visible {
    final q = _query.trim().toLowerCase();
    final prs = _prs ?? const <PrSummary>[];
    if (q.isEmpty) return prs;
    return prs
        .where((p) =>
            p.title.toLowerCase().contains(q) ||
            '#${p.number}'.contains(q) ||
            p.author.toLowerCase().contains(q) ||
            p.head.toLowerCase().contains(q))
        .toList();
  }

  Widget _filterBar() => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        child: SizedBox(
          height: PaneRow.pill,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: prFilters.length,
            separatorBuilder: (_, __) => const SizedBox(width: 2),
            itemBuilder: (_, i) {
              final (key, label) = prFilters[i];
              final on = _filter == key;
              return TapDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _pick(key),
                child: Container(
                  height: PaneRow.pill,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: on ? PaneRow.plate : null,
                    borderRadius: BorderRadius.circular(PaneRow.radius),
                  ),
                  child: Text(label,
                      maxLines: 1,
                      style: sans(PaneRow.label,
                          color: on ? PaneRow.labelOn : PaneRow.labelOff)),
                ),
              );
            },
          ),
        ),
      );

  Widget _row(PrSummary pr) {
    final selected = pr.number == widget.selected;
    final (icon, ink) = _prStateIcon(pr);
    final meta = <InlineSpan>[
      TextSpan(text: '#${pr.number} · ${pr.author} · ${prAgo(pr.updatedAt)}'),
    ];
    void state(String label, Color tone) {
      meta.add(TextSpan(
          text: ' · $label',
          style: sans(12, color: tone.withValues(alpha: 0.9))));
    }

    switch (rollup(pr.checks)) {
      case ChecksState.passing:
        state('checks passed', AppColors.ok);
      case ChecksState.failing:
        state('checks failing', AppColors.danger);
      case ChecksState.pending:
        state('checks running', AppColors.busy);
      case ChecksState.none:
    }
    switch (pr.reviewDecision) {
      case 'APPROVED':
        state('approved', AppColors.ok);
      case 'CHANGES_REQUESTED':
        state('changes requested', AppColors.danger);
    }
    final titleInk = Color.lerp(AppColors.fg1, AppColors.fg2, 0.3)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 2),
      child: Material(
        color: selected ? PaneRow.plate : Colors.transparent,
        borderRadius: BorderRadius.circular(PaneRow.radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(PaneRow.radius),
          hoverColor: AppColors.hoverPlate,
          onTap: () => widget.onSelect(pr.number),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: AppIcon(icon, size: 14, color: ink),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(pr.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(13, color: titleInk)),
                      const SizedBox(height: 3),
                      Text.rich(
                        TextSpan(
                            style: sans(12, color: AppColors.fg3),
                            children: meta),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 6),
        child: Text(text, style: sans(11.5, color: AppColors.fg3)),
      );

  Widget _group(List<PrSummary> list) =>
      Column(children: [for (final p in list) _row(p)]);

  List<Widget> _rows(List<PrSummary> prs) {
    if (_filter != 'open' || _query.trim().isNotEmpty) return [_group(prs)];
    final me = widget.status.viewer;
    final review =
        prs.where((p) => p.author != me && p.reviewers.contains(me)).toList();
    final mine = prs.where((p) => p.author == me).toList();
    final others =
        prs.where((p) => !review.contains(p) && !mine.contains(p)).toList();
    final groups = [
      ('Needs your review', review),
      ('Yours', mine),
      ('Others', others),
    ].where((g) => g.$2.isNotEmpty).toList();
    if (groups.length == 1) return [_group(prs)];
    return [
      for (final (label, list) in groups) ...[
        _label(label),
        _group(list),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final prs = _prs;
    final visible = _visible;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.of(8)),
          ),
          child: Row(children: [
            AppIcon('search', size: 13, color: AppColors.fg3),
            SizedBox(width: S.s8),
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                style: sans(13, color: AppColors.fg1),
                cursorColor: AppColors.accent,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: 'Filter by title, number, author',
                  hintStyle: sans(13, color: AppColors.fg3),
                ),
              ),
            ),
          ]),
        ),
      ),
      _filterBar(),
      Expanded(
        child: _error != null
            ? prMessage(shownError(_error!))
            : prs == null
                ? Center(child: Spinner(size: 16, color: AppColors.fg3))
                : visible.isEmpty
                    ? prMessage(_query.trim().isNotEmpty
                        ? 'Nothing matches.'
                        : switch (_filter) {
                            'review' => 'Nothing waiting on your review.',
                            'mine' => 'You have no open pull requests.',
                            'closed' => 'No closed pull requests.',
                            _ => 'No open pull requests.',
                          })
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (n) => prNearEnd(n, _loadMore),
                          child: ListView(
                            padding: EdgeInsets.only(bottom: S.s16),
                            children: [
                              ..._rows(visible),
                              if (_next != null)
                                prLoadMore(_loadingMore, _loadMore),
                            ],
                          ),
                        ),
                      ),
      ),
    ]);
  }
}

class PrSidebarList extends StatefulWidget {
  const PrSidebarList({
    super.key,
    required this.client,
    required this.session,
    required this.onOpen,
  });

  final DaemonClient client;
  final String session;
  final ValueChanged<int> onOpen;

  @override
  State<PrSidebarList> createState() => _PrSidebarListState();
}

class _PrSidebarListState extends State<PrSidebarList> {
  GithubStatus? _status;
  bool _checked = false;
  int? _selected;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(PrSidebarList old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) {
      setState(() {
        _status = null;
        _checked = false;
        _selected = null;
      });
      _check();
    }
  }

  Future<void> _check() async {
    final session = widget.session;
    final status = await widget.client.githubStatus(session);
    if (!mounted || session != widget.session) return;
    setState(() {
      _status = status != null && status.available ? status : null;
      _checked = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (!_checked) {
      return Center(child: Spinner(size: 16, color: AppColors.fg3));
    }
    if (status == null) {
      return prMessage(
          'Pull requests need the GitHub CLI installed and signed in, in a GitHub repository.');
    }
    return PrListPanel(
      client: widget.client,
      session: widget.session,
      status: status,
      selected: _selected,
      onSelect: (n) {
        setState(() => _selected = n);
        widget.onOpen(n);
      },
    );
  }
}
