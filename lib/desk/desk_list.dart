import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../desk_tokens.dart';
import '../theme.dart';
import '../components.dart' show ListSkeleton;
import '../menu_widgets.dart' show appMenuItem, showAppMenu;
import '../widgets.dart' show AppIcon, Btn;
import 'desk_faces.dart';
import 'desk_layout.dart' show kDeskTopInset;
import 'desk_list_model.dart';
import 'desk_press.dart';
import 'desk_rail.dart' show deskFocusRing;
import 'desk_rows.dart';
import 'desk_seam.dart';
import 'desk_tip.dart';

/// Picking several sessions at once.
class DeskPicking {
  const DeskPicking(
      {required this.ids,
      required this.onToggle,
      required this.onDone,
      required this.bar});
  final Set<String> ids;
  final ValueChanged<String> onToggle;
  final VoidCallback onDone;

  /// The count and actions, in place of the filters.
  final Widget bar;
}

/// The middle column: search, filters and one list of sessions and chats.
class DeskList extends StatefulWidget {
  const DeskList({
    super.key,
    required this.items,
    this.selectedKey,
    this.filter = DeskFilter.all,
    this.only = DeskSessionsOnly.every,
    this.face,
    required this.onFilter,
    required this.onSearch,
    required this.onNew,
    required this.onNewSession,
    required this.onOpen,
    required this.onOpenNew,
    required this.onReply,
    this.onPin,
    required this.onMenu,
    required this.onDecide,
    required this.onRetry,
    this.offline = false,
    this.loading = false,
    this.error,
    this.picking,
    this.renamingId,
    this.renameField,
    this.draftIds = const {},
    this.onNearEnd,
  });

  final List<DeskItem> items;
  final String? selectedKey;
  final DeskFilter filter;
  final DeskSessionsOnly only;

  /// The rail face the list is narrowed to.
  final String? face;
  final void Function(DeskFilter filter, DeskSessionsOnly only) onFilter;
  final VoidCallback onSearch;
  final void Function(BuildContext anchor) onNew;
  final VoidCallback onNewSession;
  final ValueChanged<DeskItem> onOpen;
  final ValueChanged<DeskItem> onOpenNew;
  final ValueChanged<DeskItem> onReply;
  final ValueChanged<DeskItem>? onPin;
  final void Function(DeskItem item, Offset point) onMenu;
  final Future<bool> Function(DeskItem item, bool approve) onDecide;
  final VoidCallback onRetry;
  final bool offline;

  /// Nothing to show yet.
  final bool loading;
  final String? error;
  final DeskPicking? picking;
  final String? renamingId;
  final Widget? renameField;
  final Set<String> draftIds;
  final VoidCallback? onNearEnd;

  @override
  State<DeskList> createState() => _DeskListState();
}

class _DeskListState extends State<DeskList> {
  final _scroll = ScrollController();
  final _nodes = <String, FocusNode>{};
  List<String> _order = const [];

  @override
  void didUpdateWidget(DeskList old) {
    super.didUpdateWidget(old);
    if ((old.filter != widget.filter ||
            old.only != widget.only ||
            old.face != widget.face) &&
        _scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _node(String key) =>
      _nodes.putIfAbsent(key, () => FocusNode(debugLabel: key));

  void _publish(List<String> keys) {
    _order = keys;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!listEquals(DeskSeam.instance.order.value, _order)) {
        DeskSeam.instance.order.value = _order;
      }
      final live = _order.toSet();
      _nodes.removeWhere((key, node) {
        if (live.contains(key)) return false;
        node.dispose();
        return true;
      });
    });
  }

  /// Up and Down step from row to row, whatever inside the row has focus.
  void _step(int by) {
    if (_order.isEmpty) return;
    final focused = FocusManager.instance.primaryFocus?.context;
    final key = (focused?.findAncestorWidgetOfExactType<DeskListRow>()?.item ??
            focused?.findAncestorWidgetOfExactType<DeskNeedsCard>()?.item)
        ?.key;
    final at = key == null ? -1 : _order.indexOf(key);
    final next = at < 0 ? 0 : (at + by).clamp(0, _order.length - 1);
    final node = _node(_order[next]);
    node.requestFocus();
    final target = node.context;
    if (target == null) return;
    if (next == 0) {
      _scroll.jumpTo(0);
      return;
    }
    Scrollable.ensureVisible(target,
        alignmentPolicy: by > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  @override
  Widget build(BuildContext context) {
    final picking = widget.picking;
    final shown = deskFiltered(widget.items,
        filter: picking != null ? DeskFilter.sessions : widget.filter,
        only: widget.only,
        face: widget.face);
    final sections = deskSections(shown, DateTime.now());
    _publish([
      for (final s in sections)
        for (final i in s.items) i.key
    ]);

    return CallbackShortcuts(
      bindings: {
        if (widget.renamingId == null) ...{
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
        },
        if (picking != null)
          const SingleActivator(LogicalKeyboardKey.escape): picking.onDone,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, kDeskTopInset, 10, 0),
            child: Row(children: [
              Expanded(child: DeskSearch(onTap: widget.onSearch)),
              const SizedBox(width: 4),
              DeskNew(onTap: widget.onNew),
            ]),
          ),
          if (widget.offline) _Offline(onRetry: widget.onRetry),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 10, 0),
            child: picking?.bar ?? _filters(),
          ),
          Expanded(child: _body(sections)),
        ],
      ),
    );
  }

  Widget _filters() {
    final needs = widget.items.where((i) => i.ask != null).length;
    final sessions =
        widget.items.where((i) => i.isSession && !i.settled).length;
    final only = widget.only;
    Widget chip(DeskFilter f, String label,
            {int? count, void Function(Offset)? onMenu}) =>
        DeskFilterChip(
          key: ValueKey('desk-filter-${f.name}'),
          label: label,
          // A picked face leaves the counts out: they are for everything.
          count: widget.face == null ? count : null,
          selected: widget.filter == f,
          onTap: () => widget.onFilter(f, DeskSessionsOnly.every),
          onMenu: onMenu,
        );
    return Wrap(spacing: 2, runSpacing: 2, children: [
      chip(DeskFilter.all, 'All'),
      chip(DeskFilter.chats, 'Chats'),
      chip(
          DeskFilter.sessions,
          widget.filter != DeskFilter.sessions
              ? 'Sessions'
              : switch (only) {
                  DeskSessionsOnly.every => 'Sessions',
                  DeskSessionsOnly.running => 'Sessions: Running',
                  DeskSessionsOnly.mine => 'Sessions: Mine',
                },
          count:
              only == DeskSessionsOnly.every && sessions > 0 ? sessions : null,
          onMenu: _sessionsMenu),
      chip(DeskFilter.needsYou, 'Needs you', count: needs > 0 ? needs : null),
    ]);
  }

  Future<void> _sessionsMenu(Offset point) async {
    final pick = await showAppMenu<DeskSessionsOnly>(context,
        point: point,
        minWidth: 180,
        items: [
          for (final (only, label) in const [
            (DeskSessionsOnly.every, 'All sessions'),
            (DeskSessionsOnly.running, 'Running'),
            (DeskSessionsOnly.mine, 'Mine'),
          ])
            appMenuItem(
                value: only,
                label: label,
                selected: widget.filter == DeskFilter.sessions &&
                    widget.only == only),
        ]);
    if (pick != null && mounted) widget.onFilter(DeskFilter.sessions, pick);
  }

  Widget _body(List<DeskSection> sections) {
    if (sections.isEmpty) {
      if (widget.error != null) {
        return Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 40, 20, 0),
            child: Semantics(
              liveRegion: true,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(widget.error!,
                    textAlign: TextAlign.center,
                    style:
                        sans(13.5, height: 20 / 13.5, color: Desk.secondText)),
                const SizedBox(height: 12),
                DeskRetry(onTap: widget.onRetry),
              ]),
            ),
          ),
        );
      }
      if (widget.loading) {
        return const Align(
            alignment: Alignment.topCenter, child: ListSkeleton(rows: 8));
      }
      return _empty();
    }
    final entries = <Object>[
      for (final s in sections) ...[
        s,
        ...s.items,
      ],
    ];
    final index = <Key, int>{
      for (final (n, e) in entries.indexed) _entryKey(e): n,
    };
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        _nearEnd(n.metrics);
        return false;
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          _nearEnd(n.metrics);
          return false;
        },
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
          itemCount: entries.length,
          findChildIndexCallback: (key) => index[key],
          itemBuilder: (context, n) {
            final e = entries[n];
            if (e is DeskSection) {
              return DeskSectionLabel(e.label, key: _entryKey(e));
            }
            final item = e as DeskItem;
            final last =
                n + 1 == entries.length || entries[n + 1] is DeskSection;
            final card = item.ask != null && widget.picking == null;
            return Padding(
              key: _entryKey(e),
              padding: EdgeInsets.only(
                  bottom: last
                      ? 0
                      : card
                          ? 6
                          : 1),
              child: card ? _card(item) : _row(item),
            );
          },
        ),
      ),
    );
  }

  static Key _entryKey(Object e) => e is DeskSection
      ? ValueKey('desk-section-${e.label}')
      : ValueKey('desk-row-${(e as DeskItem).key}');

  void _nearEnd(ScrollMetrics m) {
    if (m.extentAfter < 600) widget.onNearEnd?.call();
  }

  Widget? _rename(DeskItem i) =>
      i.isSession && i.session!.id == widget.renamingId
          ? widget.renameField
          : null;

  Widget _card(DeskItem item) => DeskNeedsCard(
        item: item,
        selected: item.key == widget.selectedKey,
        renameField: _rename(item),
        focusNode: _node(item.key),
        onOpen: () => widget.onOpen(item),
        onOpenNew: () => widget.onOpenNew(item),
        onDecide: (ok) => widget.onDecide(item, ok),
        onMenu: (p) => widget.onMenu(item, p),
      );

  Widget _row(DeskItem item) {
    final picking = widget.picking;
    final id = item.session?.id;
    return DeskListRow(
      item: item,
      selected: item.key == widget.selectedKey,
      checked: picking?.ids.contains(id),
      draft: widget.draftIds.contains(id),
      lines: widget.filter == DeskFilter.sessions,
      renameField: _rename(item),
      focusNode: _node(item.key),
      onOpen: () =>
          picking != null ? picking.onToggle(id!) : widget.onOpen(item),
      onOpenNew: () => widget.onOpenNew(item),
      onReply: () => widget.onReply(item),
      onPin: widget.onPin == null ? null : () => widget.onPin!(item),
      onMenu: (p) => widget.onMenu(item, p),
    );
  }

  Widget _empty() {
    final needs = widget.filter == DeskFilter.needsYou;
    final (title, body) = switch (widget.filter) {
      DeskFilter.needsYou => (
          'Nothing needs you',
          'Approvals and questions appear here.'
        ),
      _ when widget.face != null => (
          'Nothing here yet',
          'Sessions and messages appear here.'
        ),
      DeskFilter.sessions => switch (widget.only) {
          DeskSessionsOnly.running => (
              'Nothing is running right now',
              'Sessions show up here as soon as they start.'
            ),
          DeskSessionsOnly.mine => (
              "You haven't started a session yet",
              'Sessions show up here as soon as they start.'
            ),
          DeskSessionsOnly.every => (
              'No sessions yet',
              'Start one here, or by mentioning an agent.'
            ),
        },
      DeskFilter.chats => (
          'No chats yet',
          'Pick an agent on the left to start one.'
        ),
      DeskFilter.all => (
          'Nothing here yet',
          'Sessions and messages appear here.'
        ),
    };
    final start = widget.face == null &&
        (widget.filter == DeskFilter.all ||
            widget.filter == DeskFilter.sessions &&
                widget.only != DeskSessionsOnly.running);
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 212, 20, 24),
        child: Column(children: [
          if (needs) ...[
            const DeskFaces(
                ids: ['lead'], size: 56, groupFace: 0, groupSize: Size.zero),
            const SizedBox(height: 16),
          ],
          Text(title,
              textAlign: TextAlign.center,
              style: sans(15.5, height: 22 / 15.5, color: Desk.listText)
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(body,
              textAlign: TextAlign.center,
              style: sans(13.5, height: 20 / 13.5, color: Desk.secondText)),
          if (start) ...[
            const SizedBox(height: 16),
            Btn('New session',
                icon: 'plus', small: true, onTap: widget.onNewSession),
          ],
        ]),
      ),
    );
  }
}

/// The list's search button; opens the command palette.
class DeskSearch extends StatelessWidget {
  const DeskSearch({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DeskPress(
        key: const ValueKey('desk-search'),
        label: 'Search or jump to',
        onTap: onTap,
        builder: (context, state) => AnimatedContainer(
          duration: deskFade(context),
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
              color: Desk.searchFill, borderRadius: BorderRadius.circular(10)),
          foregroundDecoration: deskFocusRing(state.focus, 10),
          child: Row(children: [
            AppIcon('search', size: 16, color: Desk.railText),
            const SizedBox(width: 9),
            Expanded(
              child: Text('Search or jump to',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(14, color: Desk.railText)),
            ),
          ]),
        ),
      );
}

/// The square button beside the search.
class DeskNew extends StatelessWidget {
  const DeskNew(
      {super.key, required this.onTap, this.label = 'New', this.icon = 'plus'});
  final void Function(BuildContext anchor) onTap;
  final String label;
  final String icon;

  @override
  Widget build(BuildContext context) => DeskTip(
        title: label,
        below: true,
        child: DeskPress(
          key: const ValueKey('desk-new'),
          label: label,
          onTap: () => onTap(context),
          builder: (context, state) => AnimatedContainer(
            duration: deskFade(context),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            decoration: BoxDecoration(
                color: state.hover ? Desk.hoverFill : AppColors.windowChrome,
                borderRadius: BorderRadius.circular(10)),
            foregroundDecoration: deskFocusRing(state.focus, 10),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: AppIcon(icon, size: 19, color: Desk.listText),
            ),
          ),
        ),
      );
}

/// One filter under the search.
class DeskFilterChip extends StatelessWidget {
  const DeskFilterChip({
    super.key,
    required this.label,
    this.count,
    required this.selected,
    required this.onTap,
    this.onMenu,
  });

  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset point)? onMenu;

  @override
  Widget build(BuildContext context) {
    final style = sans(13.5,
        weight: W.label, color: selected ? Desk.onSelected : Desk.railText);
    return DeskPress(
      label: count == null ? label : '$label, $count',
      selected: selected,
      onTap: onTap,
      onMenu: onMenu,
      builder: (context, state) => AnimatedContainer(
        duration: deskFade(context),
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
            color: selected
                ? Desk.selectedFill
                : state.hover
                    ? Desk.hoverFill
                    : AppColors.windowChrome,
            borderRadius: BorderRadius.circular(9)),
        foregroundDecoration: deskFocusRing(state.focus, 9),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label, style: style),
            if (count != null) ...[
              const SizedBox(width: 6),
              Text('$count', style: style),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Shown only while the machine cannot be reached.
class _Offline extends StatelessWidget {
  const _Offline({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(26, 8, 10, 0),
          child: Row(children: [
            Expanded(
              child: Text('Offline',
                  style: sans(13.5, weight: W.label, color: Desk.listText)),
            ),
            DeskRetry(onTap: onRetry),
          ]),
        ),
      );
}

/// Try a failed load again.
class DeskRetry extends StatelessWidget {
  const DeskRetry({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DeskPress(
        label: 'Retry',
        onTap: onTap,
        builder: (context, state) => Container(
          constraints: const BoxConstraints(minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
              color: state.hover ? Desk.rowSelected : Desk.selectedFill,
              borderRadius: BorderRadius.circular(9)),
          foregroundDecoration: deskFocusRing(state.focus, 9),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text('Retry',
                style: sans(13.5, weight: W.label, color: Desk.onSelected)),
          ),
        ),
      );
}
