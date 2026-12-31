import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';

import '../api.dart' show DaemonClient;
import 'package:flutter/services.dart';

import '../desk_tokens.dart';
import '../theme.dart';
import '../keyboard_moves.dart' show movingByKeyboard;
import '../menu_widgets.dart' show appMenuItem, showAppMenu;
import '../widgets.dart' show AppIcon;
import 'desk_button.dart' show DeskButton;
import 'desk_layout.dart' show kDeskTopInset;
import 'desk_note.dart' show DeskNote;
import 'desk_lights.dart' show deskTopClear;
import 'desk_lines.dart' show DeskLate, DeskLineLoading, DeskLineNote;
import 'desk_list_model.dart';
import 'desk_press.dart';
import 'desk_rail.dart' show deskFocusRing;
import 'desk_rows.dart';
import 'desk_status_row.dart' show deskCount, DeskProfileMark;
import 'desk_seam.dart';
import 'desk_tip.dart';
import '../fill_decoration.dart';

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

/// The middle column: search, filters and one list.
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
    required this.onMenu,
    this.onRename,
    required this.onDecide,
    required this.onRetry,
    required this.onShowAll,
    this.onFace,
    this.offline = false,
    this.loading = false,
    this.error,
    this.picking,
    this.renamingId,
    this.renameField,
    this.draftIds = const {},
    this.onNearEnd,
    this.client,
  });

  /// The machine, for the profile marks on session rows.
  final DaemonClient? client;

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
  final void Function(DeskItem item, Offset point) onMenu;
  final ValueChanged<DeskItem>? onRename;
  final Future<bool> Function(DeskItem item, bool approve) onDecide;
  final VoidCallback onRetry;

  /// Drops the filter and the picked face.
  final VoidCallback onShowAll;

  /// Shows the sessions of one agent: its `agent:<id>` key.
  final ValueChanged<String>? onFace;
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

  bool _pointed = false, _focused = false;

  /// Where each row was when the pointer or the keyboard came in. A refresh
  /// must not move a row someone is about to press.
  List<DeskSection>? _held;

  @override
  void didUpdateWidget(DeskList old) {
    super.didUpdateWidget(old);
    if ((old.filter != widget.filter ||
            old.only != widget.only ||
            old.face != widget.face) &&
        _scroll.hasClients) {
      _scroll.jumpTo(0);
    }
    if (old.filter != widget.filter ||
        old.only != widget.only ||
        old.face != widget.face ||
        (old.picking == null) != (widget.picking == null) ||
        !setEquals(_pinned(old), _pinned(widget))) {
      _held = null;
    }
  }

  static Set<String> _pinned(DeskList list) => {
        for (final i in list.items)
          if (i.pinnedAt != null) i.key
      };

  void _hold({bool? pointed, bool? focused}) {
    final was = _pointed || _focused;
    _pointed = pointed ?? _pointed;
    _focused = focused ?? _focused;
    if (was && !_pointed && !_focused) setState(() => _held = null);
  }

  void _renameFocused() {
    final item = _focusedItem();
    if (item != null && item.isSession) widget.onRename?.call(item);
  }

  DeskItem? _focusedItem() {
    final at = FocusManager.instance.primaryFocus?.context;
    return at?.findAncestorWidgetOfExactType<DeskListRow>()?.item ??
        at?.findAncestorWidgetOfExactType<DeskNeedsCard>()?.item;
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
    final on = _nodes.entries.where((e) => e.value.hasFocus).firstOrNull?.key;
    final at = on == null ? 0 : math.max(0, _order.indexOf(on));
    _order = keys;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!listEquals(DeskSeam.instance.order.value, _order)) {
        DeskSeam.instance.order.value = _order;
      }
      final live = _order.toSet();
      var lost = false;
      _nodes.removeWhere((key, node) {
        if (live.contains(key)) return false;
        lost = lost || node.hasFocus;
        node.dispose();
        return true;
      });
      // The row the keyboard was on is gone, so its neighbour takes over.
      if (lost && _order.isNotEmpty) {
        _node(_order[at.clamp(0, _order.length - 1)]).requestFocus();
      }
    });
  }

  /// Up and Down step from row to row, whatever inside the row has focus.
  void _step(int by) {
    if (_order.isEmpty) return;
    final key = _focusedItem()?.key;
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

  bool get _agentsPage =>
      widget.filter == DeskFilter.chats && widget.picking == null;

  @override
  Widget build(BuildContext context) {
    final picking = widget.picking;
    final shown = deskFiltered(widget.items,
        filter: picking != null ? DeskFilter.sessions : widget.filter,
        only: widget.only,
        face: widget.face);
    final fresh = _agentsPage
        ? deskAgentSections(shown)
        : deskSections(shown, DateTime.now());
    final sections = _pointed || _focused && movingByKeyboard.value
        ? _held = deskHeldSections(_held ?? fresh, fresh)
        : fresh;
    _publish([
      for (final s in sections)
        for (final i in s.items) i.key
    ]);

    return CallbackShortcuts(
      bindings: {
        if (widget.renamingId == null) ...{
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
          const SingleActivator(LogicalKeyboardKey.f2): _renameFocused,
        },
        if (picking != null)
          const SingleActivator(LogicalKeyboardKey.escape): picking.onDone,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The section's name and New on top, as the mockup has them, then
          // search under them.
          Padding(
            padding: EdgeInsets.fromLTRB(
                16 + deskTopClear(context), kDeskTopInset, 10, 0),
            child: picking?.bar ??
                // The header keeps its height with the smaller New, so the
                // title stays level with the Mac's window buttons.
                ConstrainedBox(
                  constraints:
                      const BoxConstraints(minHeight: kDeskHeaderHeight),
                  child: Row(children: [
                    Expanded(child: _heading()),
                    const SizedBox(width: 4),
                    DeskNew(onTap: widget.onNew),
                  ]),
                ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 10, 0),
            child: DeskSearch(onTap: widget.onSearch),
          ),
          if (widget.offline) _Offline(onRetry: widget.onRetry),
          const SizedBox(height: 4),
          Expanded(
            child: MouseRegion(
              onEnter: (_) => _hold(pointed: true),
              onExit: (_) => _hold(pointed: false),
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (on) => _hold(focused: on),
                child: _body(sections),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String get _title => switch (widget.filter) {
        DeskFilter.chats => 'Agents',
        DeskFilter.needsYou => 'Needs you',
        _ => 'Sessions',
      };

  /// Which sessions show, when it is not the usual active ones.
  String? get _narrowed => widget.filter != DeskFilter.sessions
      ? null
      : switch (widget.only) {
          DeskSessionsOnly.every => 'Settled too',
          DeskSessionsOnly.running => 'Running',
          DeskSessionsOnly.mine => 'Mine',
        };

  /// The section's name, what narrows it, and the agent it is narrowed to.
  Widget _heading() {
    final sessions =
        widget.filter == DeskFilter.all || widget.filter == DeskFilter.sessions;
    final face = widget.face == null
        ? null
        : widget.items.where((i) => i.key == widget.face).firstOrNull;
    final title = Text(_title,
        key: const ValueKey('desk-list-title'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: deskListTitleStyle());
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 30),
      child: Row(children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: sessions
                ? Builder(
                    builder: (anchor) => DeskPress(
                      key: const ValueKey('desk-filter-sessions'),
                      label: [
                        _title,
                        if (_narrowed != null) _narrowed!,
                        'Change which sessions show'
                      ].join(', '),
                      onTap: () => _sessionsMenu(anchor),
                      builder: (context, state) => Container(
                        padding: const EdgeInsets.fromLTRB(6, 3, 4, 3),
                        decoration: BoxDecoration(
                            color: state.hover ? Desk.hoverFill : null,
                            borderRadius: BorderRadius.circular(7)),
                        foregroundDecoration: deskFocusRing(state.focus, 7),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(child: title),
                          if (_narrowed case final n?) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(n,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: sans(13, color: Desk.secondText)),
                            ),
                          ],
                          const SizedBox(width: 3),
                          AppIcon('down', size: 13, color: Desk.secondText),
                        ]),
                      ),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(left: 6), child: title),
          ),
        ),
        if (face != null)
          DeskPress(
            key: const ValueKey('desk-face-chip'),
            label: 'Showing ${face.title} only. Show everyone',
            onTap: widget.onShowAll,
            builder: (context, state) => Container(
              height: 24,
              padding: const EdgeInsets.fromLTRB(8, 0, 6, 0),
              decoration: BoxDecoration(
                  color: state.hover ? Desk.hoverFill : Desk.searchFill,
                  borderRadius: BorderRadius.circular(12)),
              foregroundDecoration: deskFocusRing(state.focus, 12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(face.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12.5, color: Desk.listTitle)),
                ),
                const SizedBox(width: 4),
                AppIcon('close', size: 12, color: Desk.secondText),
              ]),
            ),
          ),
      ]),
    );
  }

  Future<void> _sessionsMenu(BuildContext anchor) async {
    final now = (widget.filter, widget.only);
    final pick = await showAppMenu<(DeskFilter, DeskSessionsOnly)>(anchor,
        anchor: anchor,
        items: [
          for (final (value, label) in const [
            ((DeskFilter.all, DeskSessionsOnly.every), 'Active'),
            ((DeskFilter.sessions, DeskSessionsOnly.running), 'Running'),
            ((DeskFilter.sessions, DeskSessionsOnly.mine), 'Mine'),
            ((DeskFilter.sessions, DeskSessionsOnly.every), 'Settled too'),
          ])
            appMenuItem(
                value: value,
                label: label,
                selected: now == value ||
                    value.$1 == DeskFilter.all && now.$1 == DeskFilter.all),
        ]);
    if (pick != null && mounted) widget.onFilter(pick.$1, pick.$2);
  }

  Widget _body(List<DeskSection> sections) {
    if (sections.isEmpty) {
      if (widget.error != null) {
        return _note(widget.error!, DeskRetry(onTap: widget.onRetry));
      }
      if (widget.loading) {
        return const DeskLate(child: DeskLineLoading('Loading sessions'));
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
              // The page's own name is the heading already.
              if (n == 0 && e.label == _title) {
                return SizedBox(key: _entryKey(e), height: 6);
              }
              return DeskSectionLabel(e.label, key: _entryKey(e));
            }
            final item = e as DeskItem;
            final last =
                n + 1 == entries.length || entries[n + 1] is DeskSection;
            final card = item.ask != null &&
                widget.picking == null &&
                widget.filter == DeskFilter.needsYou;
            return Padding(
              key: _entryKey(e),
              padding: EdgeInsets.only(
                  bottom: last
                      ? 0
                      : card
                          ? 6
                          : 1),
              child: card
                  ? _card(item)
                  : _agentsPage
                      ? _row(_agentRow(item))
                      : _row(item),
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
        offline: widget.offline,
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
      // A session's title starts at the left edge; under it, the agent's
      // small face, then the model it runs on, then its status.
      mark: item.session == null
          ? null
          : DeskProfileMark(
              client: widget.client, profile: item.session!.profile, size: 14),
      onOpen: () =>
          picking != null ? picking.onToggle(id!) : widget.onOpen(item),
      onOpenNew: () => widget.onOpenNew(item),
      onMenu: (p) => widget.onMenu(item, p),
    );
  }

  /// An agent is one plain row under Agents, with no sessions under it.
  /// When one of its sessions waits on you, its row says so; the session
  /// itself is under Needs you, and Show sessions in its menu lists them all.
  DeskItem _agentRow(DeskItem agent) {
    final id = agent.agent?.id;
    if (agent.ask != null || id == null || agent.group != null) return agent;
    final asking = widget.items.where((i) =>
        i.session != null &&
        i.ask != null &&
        deskListed(i.session!) &&
        i.agents.contains(id));
    if (asking.isEmpty) return agent;
    final ask = asking.reduce((a, b) => a.at >= b.at ? a : b).ask;
    return DeskItem(
      key: agent.key,
      title: agent.title,
      preview: agent.preview,
      faces: agent.faces,
      at: agent.at,
      ask: ask,
      unread: agent.unread,
      newCount: agent.newCount,
      pinnedAt: agent.pinnedAt,
      agents: agent.agents,
      agent: agent.agent,
      attention: agent.attention,
    );
  }

  Widget _empty() {
    final everything = widget.filter == DeskFilter.all &&
        widget.only == DeskSessionsOnly.every &&
        widget.face == null;
    final (icon, title, body) = switch (widget.filter) {
      DeskFilter.needsYou => (
          'check-circle',
          'Nothing needs you',
          'Questions and reviews from your agents land here.'
        ),
      DeskFilter.chats => (
          'chat',
          'No chats yet',
          'Message an agent and the chat shows up here.'
        ),
      DeskFilter.sessions when widget.only == DeskSessionsOnly.running => (
          'activity',
          'Nothing is running',
          'Sessions show here while they work.'
        ),
      DeskFilter.sessions when widget.only == DeskSessionsOnly.mine => (
          'sessions',
          'No sessions of your own yet',
          'Sessions you start show up here.'
        ),
      _ => ('sessions', 'No sessions yet', 'Start one and it shows up here.'),
    };
    final start = everything ||
        widget.face == null && widget.filter == DeskFilter.sessions;
    // A calm block in the list's upper part, with one thing to do.
    return Semantics(
      liveRegion: true,
      child: DeskNote.list(title, body,
          icon: icon,
          action: start
              ? DeskButton('New session', onTap: widget.onNewSession)
              : DeskButton('Show all', onTap: widget.onShowAll)),
    );
  }

  Widget _note(String text, Widget action) => Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(left: 10, top: 6),
          child: Semantics(
              liveRegion: true, child: DeskLineNote(text, action: action)),
        ),
      );
}

/// The list's search button; opens the command palette.
class DeskSearch extends StatefulWidget {
  const DeskSearch({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  State<DeskSearch> createState() => _DeskSearchState();
}

class _DeskSearchState extends State<DeskSearch> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DeskPress(
        key: const ValueKey('desk-search'),
        label: 'Search or jump to',
        focusNode: _focus,
        // Closing search gives focus back to whatever had it.
        onTap: () {
          _focus.requestFocus();
          widget.onTap();
        },
        builder: (context, state) => AnimatedContainer(
          duration: deskFade(context),
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: FillDecoration(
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

/// The height of a list's top row: its title, and New or Refresh.
const double kDeskHeaderHeight = 36;

/// The name at the top of every list, in one size and weight.
TextStyle deskListTitleStyle() =>
    sans(15, weight: W.label, color: Desk.listTitleStrong)
        .copyWith(fontWeight: FontWeight.w500);

/// A list's top row: its name where every list has it, level with the Mac's
/// window buttons, and at most one small button at its end.
/// The top row of a list: its name at the left and its few buttons, as
/// round icons, at the right. Search opens in this row, in place of the name
/// and buttons, so nothing under it moves. Every list shares it, so the name,
/// the icons and the row under it sit in the same places in each.
class DeskListHeader extends StatelessWidget {
  const DeskListHeader(this.title,
      {super.key,
      this.titleKey,
      this.action,
      this.actions = const [],
      this.search});
  final String title;
  final Key? titleKey;

  /// One button; the same as a one-item [actions].
  final Widget? action;
  final List<Widget> actions;

  /// The open search field, shown in place of the name and buttons.
  final Widget? search;

  @override
  Widget build(BuildContext context) {
    final buttons = [...actions, if (action != null) action!];
    return Padding(
      padding:
          EdgeInsets.fromLTRB(16 + deskTopClear(context), kDeskTopInset, 10, 0),
      child: SizedBox(
        height: kDeskHeaderHeight,
        child: search != null
            ? Center(child: SizedBox(height: 30, child: search))
            : Row(children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Semantics(
                        header: true,
                        child: Text(title,
                            key: titleKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: deskListTitleStyle()),
                      ),
                    ),
                  ),
                ),
                for (final b in buttons) ...[const SizedBox(width: 2), b],
              ]),
      ),
    );
  }
}

/// The second row of a list: its filter pills, and at the right end the
/// button that adds one, in line with the icons above it. In a narrow list
/// the pills scroll under a soft edge before the button is cut off.
class DeskPillsBar extends StatelessWidget {
  const DeskPillsBar({super.key, this.pills = const [], this.end, this.child});
  final List<Widget> pills;
  final Widget? end;

  /// Shown in place of the pills, as while rows are picked.
  final Widget? child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 10, 0),
        child: SizedBox(
          height: 30,
          child: child ??
              Row(children: [
                Expanded(child: DeskPillsRow(children: pills)),
                if (end != null) ...[const SizedBox(width: 4), end!],
              ]),
        ),
      );
}

/// The filter pills on one line. When they don't fit they scroll sideways,
/// and the end that runs on fades out.
class DeskPillsRow extends StatefulWidget {
  const DeskPillsRow({super.key, required this.children});
  final List<Widget> children;

  @override
  State<DeskPillsRow> createState() => _DeskPillsRowState();
}

class _DeskPillsRowState extends State<DeskPillsRow> {
  final _scroll = ScrollController();
  bool _start = false, _end = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _measure(ScrollMetrics m) {
    final start = m.pixels > 0.5, end = m.pixels < m.maxScrollExtent - 0.5;
    if (start != _start || end != _end) {
      setState(() {
        _start = start;
        _end = end;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final row = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _measure(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _measure(n.metrics),
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: Row(spacing: 2, children: widget.children),
        ),
      ),
    );
    if (!_start && !_end) return row;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) => LinearGradient(
        colors: [
          _start ? Colors.transparent : Colors.black,
          Colors.black,
          Colors.black,
          _end ? Colors.transparent : Colors.black,
        ],
        stops: const [0, 0.1, 0.88, 1],
      ).createShader(r),
      child: row,
    );
  }
}

/// A round icon button in a list's header rows: New, Search, Filter,
/// Refresh. It has no words, so its name shows on hover.
class DeskHeaderIcon extends StatelessWidget {
  const DeskHeaderIcon(this.icon,
      {super.key,
      required this.label,
      required this.onTap,
      this.on = false,
      this.shortcut,
      this.pressKey});
  final String icon;
  final String label;
  final void Function(BuildContext anchor) onTap;
  final bool on;
  final String? shortcut;
  final Key? pressKey;

  @override
  Widget build(BuildContext context) => DeskTip(
        title: label,
        state: shortcut,
        below: true,
        child: DeskPress(
          key: pressKey,
          label: label,
          selected: on,
          onTap: () => onTap(context),
          builder: (context, state) => AnimatedContainer(
            duration: deskFade(context),
            width: 30,
            height: 30,
            decoration: FillDecoration(
                color: on
                    ? Desk.selectedFill
                    : state.hover
                        ? Desk.hoverFill
                        : Desk.hoverFill.fade(0),
                borderRadius: BorderRadius.circular(Desk.pillRadius(30))),
            foregroundDecoration:
                deskFocusRing(state.focus, Desk.pillRadius(30)),
            child: Center(
              child: AppIcon(icon,
                  size: 16, color: on ? Desk.onSelected : Desk.railText),
            ),
          ),
        ),
      );
}

/// The add (or refresh) button of a list's header: a [DeskHeaderIcon].
class DeskNew extends StatelessWidget {
  const DeskNew(
      {super.key,
      required this.onTap,
      this.label = 'New',
      this.icon = 'plus',
      this.shortcut});
  final void Function(BuildContext anchor) onTap;
  final String label;
  final String icon;
  final String? shortcut;

  @override
  Widget build(BuildContext context) => DeskHeaderIcon(icon,
      pressKey: const ValueKey('desk-new'),
      label: label,
      shortcut: shortcut,
      onTap: onTap);
}

/// One filter under the search.
/// A count after a filter's name: smaller, lighter and muted, so the name
/// reads first and the number reads as a number.
TextStyle deskCountStyle({required bool selected}) => sans(12,
    height: 20 / 12,
    tabular: true,
    color: selected
        ? Desk.onSelected.withValues(alpha: 0.62)
        : Desk.secondText.withValues(alpha: 0.8));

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
      label: count == null ? label : '$label, ${deskCount(count!)}',
      selected: selected,
      onTap: onTap,
      onMenu: onMenu,
      builder: (context, state) => AnimatedContainer(
        duration: deskFade(context),
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: FillDecoration(
            color: selected
                ? Desk.selectedFill
                : state.hover
                    ? Desk.hoverFill
                    : (Desk.glass
                        ? Colors.transparent
                        : AppColors.windowChrome),
            borderRadius: BorderRadius.circular(Desk.pillRadius(30))),
        foregroundDecoration: deskFocusRing(state.focus, Desk.pillRadius(30)),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(label, style: style),
                if (count != null) ...[
                  const SizedBox(width: 5),
                  Text(deskCount(count!),
                      style: deskCountStyle(selected: selected)),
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
              child: Text('Offline. Showing the last update.',
                  style: sans(13, height: 20 / 13, color: Desk.secondText)),
            ),
            DeskRetry(onTap: onRetry),
          ]),
        ),
      );
}

/// Try a failed load again.
class DeskRetry extends StatelessWidget {
  const DeskRetry({super.key, this.label = 'Retry', required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DeskPress(
        label: label,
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
            child: Text(label,
                style: sans(13.5, weight: W.label, color: Desk.onSelected)),
          ),
        ),
      );
}
