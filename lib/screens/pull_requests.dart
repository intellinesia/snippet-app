import 'package:flutter/material.dart';

import '../api.dart';
import '../github_models.dart';
import '../desk/prs/prs_model.dart' show appendPrs, prFilters;
import '../mobile_kit.dart';
import '../panel.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'pull_request_detail.dart';

/// Open a session repository's pull requests: a side-pane tab on desktop, a
/// full screen on a phone.
Future<void> openPullRequests(
  BuildContext context, {
  required DaemonClient client,
  required String session,
  required GithubStatus status,
  int? number,
}) {
  return presentScreen<void>(
    context,
    style: PanelStyle.drawer,
    maxWidth: 1100,
    purpose: ShellPanelPurpose.pullRequests,
    originClient: client,
    originSessionId: session,
    builder: (_, close) => PullRequestsScreen(
        client: client,
        session: session,
        status: status,
        openNumber: number,
        listInside: true,
        onClose: close),
  );
}

Future<void> openPullRequest(
  BuildContext context, {
  required DaemonClient client,
  required String session,
  required GithubStatus status,
  required int number,
}) {
  if (kMobile) {
    return openPullRequests(context,
        client: client, session: session, status: status, number: number);
  }
  return presentScreen<void>(
    context,
    style: PanelStyle.drawer,
    maxWidth: 1100,
    purpose: ShellPanelPurpose.pullRequests,
    panelId: '$number',
    originClient: client,
    originSessionId: session,
    builder: (_, close) => DesktopPrDetailScreen(
        client: client, session: session, number: number, status: status),
  );
}

String _ago(String iso) {
  final t = DateTime.tryParse(iso);
  if (t == null) return '';
  return relativeTime(t.millisecondsSinceEpoch ~/ 1000);
}

class PullRequestsScreen extends StatefulWidget {
  const PullRequestsScreen({
    super.key,
    required this.client,
    required this.session,
    required this.status,
    this.onClose,
    this.openNumber,
    this.listInside = false,
  });

  final DaemonClient client;

  /// Empty on desktop when opened from the rail, with no session behind it.
  final String session;
  final GithubStatus status;
  final VoidCallback? onClose;
  final int? openNumber;

  /// Desktop: the list shows beside the reader, not in the rail's place.
  final bool listInside;

  @override
  State<PullRequestsScreen> createState() => _PullRequestsScreenState();
}

class _PullRequestsScreenState extends State<PullRequestsScreen> {
  String _filter = 'open';
  List<PrSummary>? _prs;
  String? _next;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!kMobile) return;
    _load();
    final n = widget.openNumber;
    if (n != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openNumber(n);
      });
    }
  }

  Future<void> _load() async {
    setState(() => _error = null);
    final filter = _filter;
    try {
      final page = await widget.client.githubPrPage(widget.session, filter);
      if (mounted && filter == _filter) {
        setState(() {
          _prs = page.prs;
          _next = page.next;
        });
      }
    } catch (e) {
      if (mounted && filter == _filter) setState(() => _error = thrownText(e));
    }
  }

  Future<void> _loadMore() async {
    final cursor = _next;
    if (cursor == null || _loadingMore) return;
    final filter = _filter;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.client
          .githubPrPage(widget.session, filter, cursor: cursor);
      if (!mounted || filter != _filter) return;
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

  Future<void> _open(PrSummary pr) => _openNumber(pr.number);

  Future<void> _openNumber(int number) async {
    await Navigator.of(context).push(PrRoute<void>(
      builder: (_) => PullRequestScreen(
        client: widget.client,
        session: widget.session,
        number: number,
        status: widget.status,
      ),
    ));
    if (mounted) _load();
  }

  (String, Color) _stateIcon(PrSummary pr) => switch (pr.state) {
        'MERGED' => ('git-commit', AppColors.accent),
        'CLOSED' => ('x-circle', AppColors.fg3),
        _ => ('git-pull-request-arrow', pr.draft ? AppColors.fg3 : AppColors.fg2),
      };

  Widget? _checksPill(PrSummary pr) => switch (rollup(pr.checks)) {
        ChecksState.passing => prPill('Checks passed', AppColors.ok),
        ChecksState.failing => prPill('Checks failing', AppColors.danger),
        ChecksState.pending => prPill('Checks running', AppColors.busy),
        ChecksState.none => null,
      };

  Widget? _reviewPill(PrSummary pr) => switch (pr.reviewDecision) {
        'APPROVED' => prPill('Approved', AppColors.ok),
        'CHANGES_REQUESTED' => prPill('Changes requested', AppColors.danger),
        _ => null,
      };

  Widget _row(PrSummary pr) {
    final (icon, ink) = _stateIcon(pr);
    final a = kAndroidLook;
    final pills = [
      for (final w in [_checksPill(pr), _reviewPill(pr)])
        if (w != null) w,
    ];
    final who = pr.author == widget.status.viewer && pr.author.isNotEmpty
        ? 'you'
        : pr.author;
    return MkGroupRow(
      key: ValueKey('pr-${pr.number}'),
      label: pr.title,
      subtitle:
          '#${pr.number} · $who · ${_ago(pr.updatedAt)}${pr.draft ? ' · draft' : ''}',
      leading: Container(
        width: a ? 40 : 30,
        height: a ? 40 : 30,
        decoration: BoxDecoration(
          color: AppColors.surface3,
          shape: a ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: a ? null : BorderRadius.circular(9),
        ),
        child: Center(child: AppIcon(icon, size: a ? 19 : 17, color: ink)),
      ),
      trailing: pills.isEmpty
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < pills.length; i++) ...[
                  if (i > 0) const SizedBox(height: 4),
                  pills[i],
                ],
              ]),
      chevron: false,
      onTap: () => _open(pr),
    );
  }

  List<Widget> _body(List<PrSummary> prs) {
    MkGroup group(List<PrSummary> list, [String? header]) =>
        MkGroup(header: header, children: [for (final p in list) _row(p)]);
    if (_filter != 'open') return [group(prs)];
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
    if (groups.length == 1) return [group(prs)];
    return [for (final (label, list) in groups) group(list, label)];
  }

  Widget _empty() => EmptyState(
        icon: 'git-pull-request-arrow',
        title: switch (_filter) {
          'review' => 'Nothing to review',
          'mine' => 'No pull requests of yours',
          'closed' => 'No closed pull requests',
          _ => 'No open pull requests',
        },
        body: switch (_filter) {
          'review' => 'Requests for your review will appear here.',
          'mine' => 'Pull requests you open will appear here.',
          _ => 'Pull requests on this repository will appear here.',
        },
      );

  @override
  Widget build(BuildContext context) {
    if (!kMobile) {
      return DesktopPullRequests(
        client: widget.client,
        session: widget.session.isEmpty ? null : widget.session,
        status: widget.session.isEmpty ? null : widget.status,
        openNumber: widget.openNumber,
        listInside: widget.listInside,
      );
    }
    final prs = _prs;
    final Widget body;
    if (_error != null || prs == null || prs.isEmpty) {
      body = SliverFillRemaining(
        hasScrollBody: false,
        child: _error != null
            ? EmptyState(
                icon: 'alert-triangle',
                title: 'Couldn\'t load pull requests',
                body: _error!,
              )
            : prs == null
                ? Center(child: DelayedSpinner(size: 22))
                : _empty(),
      );
    } else {
      body = SliverList.list(children: [
        ..._body(prs),
        if (_next != null) prLoadMore(_loadingMore, _loadMore),
      ]);
    }
    return Material(
      color: AppColors.pageBg,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => prNearEnd(n, _loadMore),
        child: MkPage(
          title: 'Pull requests',
          onBack: widget.onClose ?? () => Navigator.maybePop(context),
          onRefresh: _load,
          filters: MkFilterGroup<String>(
            options: [for (final (k, l) in prFilters) MkFilter(k, l)],
            selected: _filter,
            onSelect: _pick,
          ),
          slivers: [body],
        ),
      ),
    );
  }
}
