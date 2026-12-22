import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../desk_tokens.dart';
import '../../github_models.dart';
import '../../platform.dart';
import '../../text_size.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_list.dart' show DeskFilterChip, DeskNew, DeskRetry;
import '../desk_list_model.dart' show DeskItem;
import '../desk_press.dart';
import '../desk_rail.dart' show deskFocusRing;
import '../desk_rows.dart';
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

  @override
  void dispose() {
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
            SizedBox(height: kMacOS ? kMacTitlebar : 0),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 0),
              child: Row(children: [
                Expanded(child: _Search(text: m.query, onChanged: m.search)),
                const SizedBox(width: 4),
                DeskNew(
                    label: 'Refresh',
                    icon: 'refresh',
                    onTap: (_) => unawaited(m.load())),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 10, 0),
              child: Wrap(spacing: 2, runSpacing: 2, children: [
                for (final (key, label) in prFilters)
                  DeskFilterChip(
                    key: ValueKey('prs-filter-$key'),
                    label: label,
                    count: key == 'open' ? m.openCount : null,
                    selected: m.filter == key,
                    onTap: () => m.pick(key),
                  ),
              ]),
            ),
            Expanded(child: _body(context, m)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, PrsModel m) {
    if (m.repos.isEmpty) {
      if (m.loading) return Center(child: DelayedSpinner(size: 18));
      final failed = m.error;
      return _Note(
        title:
            failed == null ? 'No pull requests' : "Couldn't load pull requests",
        body: failed ?? 'Open a session in a GitHub repo to see them here.',
        action: failed == null ? null : DeskRetry(onTap: m.load),
      );
    }
    final shown = [
      for (final r in m.repos)
        if (r.error != null || r.prs == null || m.visible(r).isNotEmpty) r
    ];
    if (shown.isEmpty) {
      return _Note(
        title: m.query.trim().isNotEmpty
            ? 'Nothing matches'
            : switch (m.filter) {
                'review' => 'Nothing to review',
                'mine' => 'No pull requests of yours',
                'closed' => 'No closed pull requests',
                _ => 'No open pull requests',
              },
        body: m.query.trim().isNotEmpty
            ? 'Try a title, number, author or branch.'
            : switch (m.filter) {
                'review' => 'Requests for your review appear here.',
                'mine' => 'Pull requests you open appear here.',
                _ => 'Your repos have none right now.',
              },
      );
    }
    final entries = <Widget>[
      for (final r in shown) ...[
        DeskSectionLabel(r.label, key: ValueKey('prs-repo-${r.key}')),
        if (r.prs == null && r.error == null)
          const SizedBox(
              height: 54, child: Center(child: DelayedSpinner(size: 16))),
        for (final p in m.visible(r)) _row(m, r, p),
        if (r.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
            child: Row(children: [
              Expanded(
                  child: Text(r.error!, style: deskRowSecond(Desk.secondText))),
              const SizedBox(width: 10),
              DeskRetry(onTap: () => unawaited(m.retry(r))),
            ]),
          )
        else if (r.next != null)
          _More(busy: r.loadingMore, onTap: () => unawaited(m.more(r))),
      ],
    ];
    return ListView.builder(
      key: ValueKey('prs-list-${m.filter}'),
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
      itemCount: entries.length,
      itemBuilder: (_, i) => entries[i],
    );
  }

  Widget _row(PrsModel m, PrRepo repo, PrSummary pr) {
    final ref = PrRef(repo.key, pr.number);
    final selected = m.selected == ref;
    final state = prRowState(pr);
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
        face: SizedBox(
          width: scaledChrome(context, 24),
          child: Center(
            child: AppIcon('pull-request',
                size: 20, color: selected ? Desk.onSelected : Desk.listTitle),
          ),
        ),
        second: (context, color, lit) {
          final style = deskRowSecond(color);
          return Row(children: [
            Text('#${pr.number}', style: style),
            const SizedBox(width: 8),
            Expanded(
              child: Text(state,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: style),
            ),
            if (!lit && age.isNotEmpty) ...[
              const SizedBox(width: 16),
              Text(age, style: style),
            ],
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
        onOpen: () => m.select(ref),
      ),
    );
  }
}

/// The list's search look, typed into in place: it narrows the rows below.
class _Search extends StatefulWidget {
  const _Search({required this.text, required this.onChanged});
  final String text;
  final ValueChanged<String> onChanged;

  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  late final _text = TextEditingController(text: widget.text);
  final _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = sans(14, color: Desk.listText);
    return ListenableBuilder(
      listenable: _focus,
      builder: (context, field) => Container(
        constraints: BoxConstraints(minHeight: scaledChrome(context, 36)),
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
            color: Desk.searchFill, borderRadius: BorderRadius.circular(10)),
        foregroundDecoration: deskFocusRing(_focus.hasFocus, 10),
        child: Row(children: [
          AppIcon('search', size: 16, color: Desk.railText),
          const SizedBox(width: 9),
          Expanded(child: field!),
        ]),
      ),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            _text.clear();
            widget.onChanged('');
            _focus.unfocus();
          },
        },
        child: TextField(
          key: const ValueKey('prs-search'),
          controller: _text,
          focusNode: _focus,
          onChanged: widget.onChanged,
          style: style,
          cursorWidth: 1.5,
          cursorColor: Desk.listText,
          decoration: InputDecoration(
            isCollapsed: true,
            border: InputBorder.none,
            hintText: 'Search pull requests',
            hintStyle: style.copyWith(color: Desk.railText),
          ),
        ),
      ),
    );
  }
}

class _More extends StatelessWidget {
  const _More({required this.busy, required this.onTap});
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DeskPress(
        label: 'Show more',
        enabled: !busy,
        onTap: onTap,
        builder: (context, state) => Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.only(left: 45),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
              color: state.hover ? Desk.hoverFill : null,
              borderRadius: BorderRadius.circular(9)),
          foregroundDecoration: deskFocusRing(state.focus, 9),
          child: Text(busy ? 'Loading' : 'Show more',
              style: sans(13.5, weight: W.label, color: Desk.secondText)),
        ),
      );
}

class _Note extends StatelessWidget {
  const _Note({required this.title, required this.body, this.action});
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(26, 212, 20, 24),
        child: Column(children: [
          Text(title,
              textAlign: TextAlign.center,
              style: sans(15.5, height: 22 / 15.5, color: Desk.listText)
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(body,
              textAlign: TextAlign.center,
              style: sans(13.5, height: 20 / 13.5, color: Desk.secondText)),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
      );
}
