import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../menu_widgets.dart' show relativeTime;
import '../models.dart';
import '../panel.dart' show presentScreen, PanelStyle;
import '../platform.dart';
import '../shell_panel.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../menu_widgets.dart' show appMenuItem, showAppMenu;
import '../toast.dart' show toast;
import '../components.dart' show LoadingInline;
import '../widgets.dart'
    show AppIcon, HeaderAction, ShellPanelRoot, middleClickOpen;
import 'lead/lead_state.dart' show isDedicatedLeadSession, isInboxSessionRow;
import 'session_list_row.dart' show sessionNeedsYou, projectLabel, compactCount;
import 'session_status_mark.dart';
import 'shell_nav.dart' show sessionBusy;
import '../app_activity.dart';

enum SessionsFilter { all, needsYou, running, mine }

/// A filter asked for from outside the page (the footer's needs-you count).
/// The open page picks it up at once; a page opened after reads it on start.
final ValueNotifier<SessionsFilter?> sessionsFilterRequest = ValueNotifier(null);

enum _Group {
  needsYou('Needs you'),
  running('Running'),
  recent('Recent');

  const _Group(this.label);
  final String label;
}

/// Desktop Sessions page, laid out like an issue list: a slim header with
/// quiet filter tabs, then full-width groups (needs you, running, recent),
/// each under a small header bar, of dense one-line rows. Up and down move
/// a cursor, Enter opens the row as a tab.
class SessionsInboxView extends StatefulWidget {
  const SessionsInboxView({
    super.key,
    required this.client,
    this.initial = const [],
    required this.onOpen,
    this.onNewSession,
  });

  final DaemonClient client;
  final List<SessionInfo> initial;
  final ValueChanged<SessionInfo> onOpen;
  final VoidCallback? onNewSession;

  @override
  State<SessionsInboxView> createState() => _SessionsInboxViewState();
}

class _SessionsInboxViewState extends State<SessionsInboxView> {
  late List<SessionInfo> _sessions = widget.initial;
  Map<String, String> _names = const {};
  SessionsFilter _filter = SessionsFilter.all;
  Timer? _poll;
  int _loadSeq = 0;

  /// Rows shown per group. It grows by a page as the list nears its end, so
  /// a long history scrolls on by itself instead of stopping.
  int _rowCap = _rowPage;
  final _scroll = ScrollController();

  void _onScroll() {
    if (!_scroll.hasClients || !_hasMore) return;
    if (_scroll.position.extentAfter < 600) {
      setState(() => _rowCap += _rowPage);
    }
  }

  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _takeFilter();
    sessionsFilterRequest.addListener(_onFilterRequest);
    unawaited(_load());
    _poll = ActivityPoll(const Duration(seconds: 5), (_) => _load());
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    sessionsFilterRequest.removeListener(_onFilterRequest);
    _poll?.cancel();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _takeFilter() {
    final f = sessionsFilterRequest.value;
    if (f == null) return;
    _filter = f;
    sessionsFilterRequest.value = null;
  }

  void _onFilterRequest() {
    if (sessionsFilterRequest.value == null || !mounted) return;
    setState(_takeFilter);
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    try {
      final all = await widget.client.sessions();
      if (!mounted || seq != _loadSeq) return;
      setState(() => _sessions = all);
    } catch (_) {}
    if (!mounted || seq != _loadSeq || _names.isNotEmpty) return;
    try {
      final agents = await widget.client.coordinationAgents();
      if (!mounted || seq != _loadSeq) return;
      setState(() => _names = {
            for (final a in agents)
              if (a.displayName.trim().isNotEmpty) a.id: a.displayName.trim(),
          });
    } catch (_) {}
  }

  bool _keep(SessionInfo s) => switch (_filter) {
        SessionsFilter.all => true,
        SessionsFilter.needsYou => sessionNeedsYou(s),
        SessionsFilter.running => !sessionNeedsYou(s) && sessionBusy(s),
        SessionsFilter.mine => !s.agentManaged,
      };

  int _count(SessionsFilter f, List<SessionInfo> all) => switch (f) {
        SessionsFilter.all => all.length,
        SessionsFilter.needsYou => all.where(sessionNeedsYou).length,
        SessionsFilter.running =>
          all.where((s) => !sessionNeedsYou(s) && sessionBusy(s)).length,
        SessionsFilter.mine => all.where((s) => !s.agentManaged).length,
      };

  Widget _filters(List<SessionInfo> all) {
    const filters = [
      (SessionsFilter.all, 'All'),
      (SessionsFilter.needsYou, 'Needs you'),
      (SessionsFilter.running, 'Running'),
      (SessionsFilter.mine, 'Mine'),
    ];
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final (f, label) in filters) ...[
        InboxFilterChip(
          label: label,
          count: _count(f, all),
          selected: _filter == f,
          onTap: () => setState(() {
            _filter = f;
            _cursor = -1;
            _rowCap = _rowPage;
          }),
        ),
        const SizedBox(width: 2),
      ],
    ]);
  }

  // ---- keyboard ---------------------------------------------------------

  /// Row under the keyboard cursor, -1 when none. Up and down (or k and j)
  /// move it, Enter opens it, Escape clears it.
  int _cursor = -1;
  final _focus = FocusNode(debugLabel: 'sessions-list');
  final Map<int, GlobalKey> _rowKeys = {};
  List<SessionInfo> _flat = const [];

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    int? next;
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.keyJ) {
      next = (_cursor + 1).clamp(0, _flat.length - 1);
    } else if (k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.keyK) {
      next = _cursor <= 0 ? 0 : _cursor - 1;
    } else if (k == LogicalKeyboardKey.enter && _cursor >= 0) {
      if (_cursor < _flat.length) widget.onOpen(_flat[_cursor]);
      return KeyEventResult.handled;
    } else if (k == LogicalKeyboardKey.escape && _cursor >= 0) {
      setState(() => _cursor = -1);
      return KeyEventResult.handled;
    }
    if (next == null || _flat.isEmpty) return KeyEventResult.ignored;
    setState(() => _cursor = next!);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _rowKeys[_cursor]?.currentContext;
      if (c != null) {
        Scrollable.ensureVisible(c,
            duration: const Duration(milliseconds: 90),
            alignmentPolicy: _cursor > 0
                ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
                : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
      }
    });
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final all = [
      for (final s in _sessions)
        if (!isDedicatedLeadSession(s.id) && !isInboxSessionRow(s)) s
    ];
    final list = [
      for (final s in all)
        if (_keep(s)) s
    ]..sort((a, b) => b.lastActive.compareTo(a.lastActive));
    final needs = [
      for (final s in list)
        if (sessionNeedsYou(s)) s
    ];
    final running = [
      for (final s in list)
        if (!sessionNeedsYou(s) && sessionBusy(s)) s
    ];
    final recent = [
      for (final s in list)
        if (!sessionNeedsYou(s) && !sessionBusy(s)) s
    ];
    final groups = [
      if (needs.isNotEmpty) (_Group.needsYou, needs),
      if (running.isNotEmpty) (_Group.running, running),
      if (recent.isNotEmpty) (_Group.recent, recent),
    ];
    _flat = [
      for (final (_, rows) in groups) ...rows.take(_rowCap),
    ];
    if (_cursor >= _flat.length) _cursor = _flat.length - 1;
    _hasMore = groups.any((g) => g.$2.length > _rowCap);
    // A short window can show every row with nothing to scroll: grow until
    // the list overflows or runs out.
    if (_hasMore) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _onScroll();
      });
    }
    final tabRoot = !kMobile && ShellPanelRoot.isRoot(context);
    final pad = tabRoot ? 24.0 : 14.0;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(pad, tabRoot ? 14 : 10, pad - 8, 10),
      child: Row(children: [
        Text('Sessions',
            style: sans(14.5, weight: W.title, color: AppColors.fg1)),
        const SizedBox(width: 16),
        if (all.isNotEmpty)
          Expanded(
            child: SingleChildScrollView(
                scrollDirection: Axis.horizontal, child: _filters(all)),
          )
        else
          const Spacer(),
        if (widget.onNewSession != null)
          HeaderAction('New session', onTap: widget.onNewSession),
      ]),
    );

    final Widget body;
    if (all.isEmpty) {
      body = _empty();
    } else if (list.isEmpty) {
      body = _filterEmpty();
    } else {
      var i = 0;
      body = ListView(
        controller: _scroll,
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          for (final (group, rows) in groups) ...[
            _groupHeader(group, rows.length, pad),
            for (final s in rows.take(_rowCap))
              Builder(builder: (_) {
                final at = i++;
                return SessionInboxRow(
                  key: _rowKeys.putIfAbsent(at, GlobalKey.new),
                  session: s,
                  agentName: _names[s.displayAgentId] ?? '',
                  selected: at == _cursor,
                  inset: pad,
                  onTap: () {
                    setState(() => _cursor = at);
                    widget.onOpen(s);
                  },
                  onContextMenu: (p) {
                    setState(() => _cursor = at);
                    _rowMenu(s, p);
                  },
                );
              }),
          ],
          if (_hasMore)
            const Center(
                key: ValueKey('sessions-loading-more'),
                child: LoadingInline(label: 'Loading more')),
        ],
      );
    }

    return ColoredBox(
      color: AppColors.bg,
      child: Focus(
        focusNode: _focus,
        autofocus: !kMobile,
        onKeyEvent: _onKey,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [header, Expanded(child: body)]),
      ),
    );
  }

  /// Right-click on a row: open it here or in a new tab, or copy its title.
  Future<void> _rowMenu(SessionInfo s, Offset point) async {
    final pick = await showAppMenu<String>(context,
        point: point,
        minWidth: 200,
        items: [
          appMenuItem(value: 'open', icon: 'right', label: 'Open'),
          appMenuItem(value: 'tab', icon: 'layers', label: 'Open in new tab'),
          appMenuItem(value: 'copy', icon: 'copy', label: 'Copy title'),
        ]);
    if (!mounted) return;
    switch (pick) {
      case 'open':
        widget.onOpen(s);
      case 'tab':
        middleClickOpen = true;
        widget.onOpen(s);
        middleClickOpen = false;
      case 'copy':
        await Clipboard.setData(ClipboardData(text: s.title.trim()));
        if (mounted) toast(context, 'Title copied');
    }
  }

  /// Long histories stay cheap: rows build a page at a time as you scroll.
  static const _rowPage = 60;

  /// A small header bar over each group: its mark, name and count, on a
  /// faint fill that runs the full width, as in an issue list.
  Widget _groupHeader(_Group group, int count, double pad) => Container(
        height: 34,
        margin: const EdgeInsets.only(top: 6),
        padding: EdgeInsets.symmetric(horizontal: pad),
        color: AppColors.surface1,
        child: Row(children: [
          SessionStatusMark(
              switch (group) {
                _Group.needsYou => SessionMark.needsYou,
                _Group.running => SessionMark.running,
                _Group.recent => SessionMark.done,
              },
              size: 14),
          const SizedBox(width: 10),
          Text(group.label,
              style: sans(13, weight: W.label, color: AppColors.fg1)),
          const SizedBox(width: 8),
          Text('$count',
              style: sans(12.5, color: AppColors.fg3, tabular: true)),
        ]),
      );

  Widget _filterEmpty() => Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 80),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
                switch (_filter) {
                  SessionsFilter.needsYou => 'Nothing needs you right now',
                  SessionsFilter.running => 'Nothing is running right now',
                  SessionsFilter.mine => 'You haven\'t started a session yet',
                  SessionsFilter.all => 'No sessions',
                },
                style: sans(14, weight: W.label, color: AppColors.fg1)),
            const SizedBox(height: 6),
            Text('Sessions show up here as soon as they start.',
                style: sans(13, color: AppColors.fg3)),
          ]),
        ),
      );

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 80),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AppIcon('sessions', size: 22, color: AppColors.fg3),
            const SizedBox(height: 16),
            Text('No sessions yet',
                style: sans(15, weight: W.title, color: AppColors.fg1)),
            const SizedBox(height: 6),
            Text('Start one here, from Home, or by mentioning an agent.',
                style: sans(13, color: AppColors.fg3)),
            if (widget.onNewSession != null) ...[
              const SizedBox(height: 18),
              HeaderAction('New session', onTap: widget.onNewSession),
            ],
          ]),
        ),
      );
}

/// A quiet filter tab with its count, shared by the Sessions and Artifacts
/// page headers.
class InboxFilterChip extends StatefulWidget {
  const InboxFilterChip(
      {super.key,
      required this.label,
      required this.count,
      required this.selected,
      required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<InboxFilterChip> createState() => _InboxFilterChipState();
}

class _InboxFilterChipState extends State<InboxFilterChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.selected;
    return Semantics(
      button: true,
      selected: on,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on
                  ? AppColors.surface3
                  : _hover
                      ? AppColors.surface2
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(R.of(6)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(widget.label,
                  style: sans(12.5,
                      weight: W.label,
                      color: on ? AppColors.fg1 : AppColors.fg3)),
              if (widget.count > 0) ...[
                const SizedBox(width: 6),
                Text('${widget.count}',
                    style: sans(12,
                        color: on ? AppColors.fg2 : AppColors.fgDisabled,
                        tabular: true)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// One session on the Sessions page, on one line, as in an issue list: a
/// status mark, the title with its latest line muted after it, then project,
/// agent and age as quiet columns on the right. No avatar, no card.
class SessionInboxRow extends StatefulWidget {
  const SessionInboxRow(
      {super.key,
      required this.session,
      required this.agentName,
      required this.onTap,
      this.selected = false,
      this.inset = 16,
      this.onContextMenu});
  final SessionInfo session;
  final String agentName;
  final VoidCallback onTap;

  /// Under the keyboard cursor.
  final bool selected;

  /// Left and right padding, so the row lines up with the page header.
  final double inset;

  /// Right-click, at this screen point.
  final void Function(Offset point)? onContextMenu;

  /// Every row is this tall.
  static const double height = 38;

  @override
  State<SessionInboxRow> createState() => _SessionInboxRowState();
}

class _SessionInboxRowState extends State<SessionInboxRow> {
  bool _hover = false;

  String get _summary {
    final s = widget.session;
    if (sessionNeedsYou(s)) {
      final a = s.attention;
      final t = '${a?['label'] ?? a?['text'] ?? ''}'.trim();
      if (t.isNotEmpty) return _plain(t);
      return s.status == 'in_review'
          ? 'Ready for your review'
          : 'Waiting for your answer';
    }
    final r = (s.resultSummary ?? '').trim();
    if (r.isNotEmpty) return _plain(r);
    if (sessionBusy(s)) {
      final since = s.runningSince;
      return since == null ? 'Working' : 'Working for ${_elapsed(since)}';
    }
    return '';
  }

  /// First line as plain text: links keep their label, marks are dropped.
  static String _plain(String md) => md
      .split('\n')
      .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '')
      .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'[`*]+'), '')
      .replaceFirst(RegExp(r'^\s*[#>]+\s*'), '')
      .trim();

  static String _elapsed(int since) {
    final secs = DateTime.now().millisecondsSinceEpoch ~/ 1000 - since;
    if (secs < 60) return 'under a minute';
    final m = secs ~/ 60;
    if (m < 60) return '${m}m';
    final h = m ~/ 60;
    return '${h}h ${m % 60}m';
  }

  SessionMark get _mark => sessionMarkOf(widget.session);

  /// The change count, when there is one: tiny, tabular and muted.
  Widget? _changes() {
    final c = widget.session.shownChanges;
    if (c == null || (c.added <= 0 && c.removed <= 0)) return null;
    // Big counts shorten to "14k"; the column is narrow, so anything still
    // too wide scales down rather than spilling past its edge.
    return FittedBox(
      key: const ValueKey('session-diff'),
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (c.added > 0)
          Text('+${compactCount(c.added)}',
              maxLines: 1,
              style: sans(12, color: AppColors.fg3, tabular: true)),
        if (c.added > 0 && c.removed > 0) const SizedBox(width: 5),
        if (c.removed > 0)
          Text('−${compactCount(c.removed)}',
              maxLines: 1,
              style: sans(12, color: AppColors.fgDisabled, tabular: true)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final title = s.title.trim().isEmpty ? 'Untitled session' : s.title.trim();
    // An agent we can't name stays blank rather than repeating "Agent" on
    // every row.
    final who = widget.agentName.isNotEmpty
        ? widget.agentName
        : (s.agentManaged ? '' : 'You');
    final summary = _summary;
    final meta = sans(12.5, color: AppColors.fg3);
    final mark = _mark;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: who.isEmpty ? title : '$who, $title',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTapUp: widget.onContextMenu == null
              ? null
              : (d) => widget.onContextMenu!(d.globalPosition),
          child: LayoutBuilder(builder: (context, box) {
            final wide = box.maxWidth >= 760;
            final changes = wide ? _changes() : null;
            // The title takes up to 42% of the row, but never the room the
            // fixed columns on the right need, so a narrow window doesn't
            // push the row past its edge.
            final fixed = widget.inset * 2 +
                14 + // status mark
                12 +
                10 + // gap before the latest line
                16 +
                (wide ? 72 + 20 + 140 : 0) +
                12 +
                (wide ? 110 : 90) +
                40;
            final titleMax =
                (box.maxWidth - fixed).clamp(0.0, box.maxWidth * 0.42);
            return AnimatedContainer(
              duration: const Duration(milliseconds: 80),
              height: SessionInboxRow.height,
              padding: EdgeInsets.symmetric(horizontal: widget.inset),
              color: widget.selected
                  ? AppColors.surface3
                  : _hover
                      ? AppColors.surface2
                      : Colors.transparent,
              child: Row(children: [
                SessionStatusMark(mark,
                    key: mark == SessionMark.needsYou
                        ? const ValueKey('session-needs-dot')
                        : null),
                const SizedBox(width: 12),
                Flexible(
                  flex: 0,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: titleMax),
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            sans(13.5, weight: W.label, color: AppColors.fg1)),
                  ),
                ),
                if (summary.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13, color: AppColors.fg3)),
                  ),
                ] else
                  const Spacer(),
                const SizedBox(width: 16),
                if (wide)
                  SizedBox(
                    width: 72,
                    child: Align(
                        alignment: Alignment.centerRight,
                        child: changes ?? const SizedBox.shrink()),
                  ),
                if (wide) ...[
                  const SizedBox(width: 20),
                  SizedBox(
                    width: 140,
                    child: Text(projectLabel(s),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: meta),
                  ),
                ],
                const SizedBox(width: 12),
                SizedBox(
                  width: wide ? 110 : 90,
                  child: Text(who,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: meta),
                ),
                SizedBox(
                  width: 40,
                  child: Text(relativeTime(s.lastActive),
                      maxLines: 1,
                      textAlign: TextAlign.right,
                      style: sans(12.5,
                          color: AppColors.fgDisabled, tabular: true)),
                ),
              ]),
            );
          }),
        ),
      ),
    );
  }
}

/// Opens the Sessions page as a main-area tab.
void openSessionsInbox(BuildContext c,
    {required DaemonClient client,
    List<SessionInfo> initial = const [],
    required ValueChanged<SessionInfo> onOpen,
    VoidCallback? onNewSession,
    SessionsFilter? filter}) {
  if (filter != null) sessionsFilterRequest.value = filter;
  presentScreen<void>(
    c,
    style: PanelStyle.drawer,
    purpose: ShellPanelPurpose.sessions,
    panelId: 'all-sessions',
    originClient: client,
    title: 'Sessions',
    builder: (_, __) => SessionsInboxView(
      client: client,
      initial: initial,
      onOpen: onOpen,
      onNewSession: onNewSession,
    ),
  );
}
