import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../desk_tokens.dart';
import '../../github_models.dart';
import '../../text_size.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_list.dart'
    show
        DeskFilterChip,
        DeskHeaderIcon,
        DeskListHeader,
        DeskNew,
        DeskPillsBar,
        DeskRetry;
import '../desk_list_model.dart' show DeskItem;
import '../desk_note.dart';
import '../desk_rows.dart';
import '../desk_seam.dart';
import '../desk_search_field.dart';
import 'pr_checks_ring.dart';
import 'prs_model.dart';

int _seconds(String iso) =>
    (DateTime.tryParse(iso)?.millisecondsSinceEpoch ?? 0) ~/ 1000;

/// The Pull requests list: search, filters, then a section for each repo.
class PrsList extends StatefulWidget {
  const PrsList({super.key, required this.model});
  final PrsModel model;

  @override
  State<PrsList> createState() => _PrsListState();
}

class _PrsListState extends State<PrsList> {
  final _nodes = <PrRef, FocusNode>{};
  final _searchFocus = FocusNode(debugLabel: 'prs-search');
  bool _searchOpen = false;

  @override
  void dispose() {
    _searchFocus.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _step(int by) {
    final order = widget.model.order;
    if (order.isEmpty) return;
    final at = order.indexWhere((r) => _nodes[r]?.hasFocus ?? false);
    final node =
        _nodes[order[at < 0 ? 0 : (at + by).clamp(0, order.length - 1)]];
    if (node?.context == null) return;
    node!.requestFocus();
    Scrollable.ensureVisible(node.context!,
        alignmentPolicy: by > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final m = widget.model;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Its name with search and refresh, then the pills, as Tasks.
            DeskListHeader('Pull requests',
                search: _searchOpen || m.query.isNotEmpty
                    ? DeskSearchField(
                        fieldKey: const ValueKey('prs-search'),
                        hint: 'Search pull requests',
                        text: m.query,
                        focusNode: _searchFocus,
                        onClose: () {
                          setState(() => _searchOpen = false);
                          m.search('');
                        },
                        onChanged: m.search)
                    : null,
                actions: [
                  DeskHeaderIcon('search',
                      pressKey: const ValueKey('prs-search-open'),
                      label: 'Search pull requests',
                      onTap: (_) {
                        setState(() => _searchOpen = true);
                        WidgetsBinding.instance.addPostFrameCallback(
                            (_) => _searchFocus.requestFocus());
                      }),
                  DeskNew(
                      label: 'Refresh',
                      icon: 'refresh',
                      onTap: (_) => unawaited(m.load())),
                ]),
            DeskPillsBar(pills: [
              for (final (key, label) in prFilters)
                DeskFilterChip(
                  key: ValueKey('prs-filter-$key'),
                  label: label,
                  count: key == 'open' ? m.openCount : null,
                  selected: !m.choosing && m.filter == key,
                  onTap: () => m.pick(key),
                ),
            ]),
            const SizedBox(height: 6),
            Expanded(child: _body(context, m)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, PrsModel m) {
    // One loading state for the whole list, until every repo has answered
    // or the slow cut-off; then the rows come in together.
    if (m.gathering || (m.repos.isEmpty && m.loading)) {
      return const DeskListSkeleton(
          key: ValueKey('prs-gathering'), faces: false);
    }
    if (m.repos.isEmpty) {
      return DeskNote.list(
        m.failed ? "Couldn't load pull requests" : 'No pull requests',
        m.failed
            ? prCheckAgain
            : 'Open a session in a GitHub repo to see them here.',
        icon: m.failed ? 'wifi-off' : 'git-pull-request-arrow',
        action: m.failed ? DeskRetry(onTap: m.load) : null,
      );
    }
    final shown = [
      for (final r in m.repos)
        if (r.error != null || r.prs == null || m.visible(r).isNotEmpty) r
    ];
    if (shown.isEmpty) {
      return DeskNote.list(
        m.query.trim().isNotEmpty
            ? 'Nothing matches'
            : switch (m.filter) {
                'review' => 'Nothing to review',
                'mine' => 'No pull requests of yours',
                'closed' => 'No closed pull requests',
                _ => 'No open pull requests',
              },
        m.query.trim().isNotEmpty
            ? 'Try a title, number, author or branch.'
            : switch (m.filter) {
                'review' => 'Requests for your review appear here.',
                'mine' => 'Pull requests you open appear here.',
                _ => 'Your repos have none right now.',
              },
        icon: m.query.trim().isNotEmpty ? 'search' : 'git-pull-request-arrow',
      );
    }
    final still = reduceMotion(context);
    final entries = <Widget>[
      for (final r in shown) ...[
        // Names sit close together from the start; a small sign beside one
        // only when its rows are slow, and no space is kept for them.
        _RepoLabel(r.label,
            key: ValueKey('prs-repo-${r.key}'),
            loading: r.prs == null && r.error == null),
        // A repo slower than the cut-off brings its rows in on its own,
        // sliding in under its name.
        AnimatedSize(
          key: ValueKey('prs-block-${r.key}'),
          duration: still ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _FadeIn(
            key: ValueKey('prs-rows-${r.key}'),
            still: still,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final p in m.visible(r)) _row(m, r, p)]),
          ),
        ),
        if (r.error != null)
          Padding(
            key: ValueKey('prs-failed-${r.key}'),
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
            child: Row(children: [
              Expanded(
                  child: Text(r.error!, style: deskRowSecond(Desk.secondText))),
              const SizedBox(width: 10),
              DeskRetry(onTap: () => unawaited(m.retry(r))),
            ]),
          )
        else if (r.next != null)
          // The shared Show more: the rows' width, its words centred.
          DeskMoreButton('Show more',
              key: ValueKey('prs-more-${r.key}'),
              busy: r.loadingMore, onTap: () => unawaited(m.more(r))),
      ],
    ];
    // The whole list fades in once when it first has rows.
    return _FadeIn(
      key: ValueKey('prs-list-in-${m.filter}'),
      still: still,
      // A plain list, so each repo keeps its own state (its loading sign's
      // delay, its rows' fade) when a repo above it comes or goes.
      child: ListView(
        key: ValueKey('prs-list-${m.filter}'),
        padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
        children: entries,
      ),
    );
  }

  Widget _row(PrsModel m, PrRepo repo, PrSummary pr) {
    final ref = PrRef(repo.key, pr.number);
    final selected = m.selected == ref;
    final state = prRowState(pr);
    final failed = prRowWarn(pr);
    final at = _seconds(pr.updatedAt);
    final age = relativeTime(at);
    return Padding(
      key: ValueKey('pr-${repo.key}-${pr.number}'),
      padding: const EdgeInsets.only(bottom: 1),
      child: DeskListRow(
        item: DeskItem(key: 'pr:${repo.key}#${pr.number}', title: pr.title),
        selected: selected,
        focusNode: _nodes.putIfAbsent(ref, () => FocusNode()),
        spoken: [pr.title, '#${pr.number}', state, age]
            .where((s) => s.isNotEmpty)
            .join(', '),
        // The checks as a ring around the mark: no words unless one failed.
        face: SizedBox(
          width: scaledChrome(context, 24),
          child: Center(
            child: PrChecksRing(
              checks: pr.state == 'OPEN' ? pr.checks : const [],
              size: scaledChrome(context, 24),
              stroke: 1.75,
              child: AppIcon('pull-request',
                  size: 13, color: selected ? Desk.onSelected : Desk.listTitle),
            ),
          ),
        ),
        second: (context, color, lit) {
          final style = deskRowSecond(color);
          final said = Row(children: [
            Text('#${pr.number}', style: style),
            const SizedBox(width: 8),
            Expanded(
                child: DeskSecondStatus(state,
                    style: failed ? deskRowSecond(AppColors.danger) : style)),
          ]);
          return DeskSecondLine(said: said, facts: [
            if (!lit && age.isNotEmpty) Text(age, style: style),
          ]);
        },
        buttons: [
          if (pr.url.isNotEmpty)
            DeskRowButton(
                'external-link',
                'Open on GitHub',
                () => launchUrl(Uri.parse(pr.url),
                    mode: LaunchMode.externalApplication)),
        ],
        onOpen: () {
          m.select(ref);
          DeskSeam.instance.closeListOver?.call();
        },
      ),
    );
  }
}

/// A repo's name over its rows, set as the desktop's section labels are,
/// with a small loading sign beside the name only while its rows are slow.
class _RepoLabel extends StatelessWidget {
  const _RepoLabel(this.label, {super.key, required this.loading});
  final String label;
  final bool loading;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        label: loading ? '$label, loading' : label,
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 2),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 30),
            child: Row(children: [
              Text(label,
                  style: sans(13.5, weight: W.label, color: Desk.listTitle)),
              if (loading) ...[
                const SizedBox(width: 8),
                DelayedSpinner(
                    size: 11,
                    color: Desk.secondText,
                    delay: const Duration(milliseconds: 300)),
              ],
            ]),
          ),
        ),
      );
}

/// Fades its child in once, when it first appears.
class _FadeIn extends StatefulWidget {
  const _FadeIn({super.key, required this.child, required this.still});
  final Widget child;
  final bool still;

  @override
  State<_FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<_FadeIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 220))
    ..value = widget.still ? 1 : 0
    ..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
      opacity: CurvedAnimation(parent: _c, curve: Curves.easeOut),
      child: widget.child);
}

