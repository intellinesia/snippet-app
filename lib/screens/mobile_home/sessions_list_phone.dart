import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../desk/desk_rows.dart' show deskLimitText;
import '../../models.dart';
import '../../needs_you.dart' show sessionStoppedStatus;
import '../../tap_detector.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../../mobile_kit.dart';
import '../session_list_row.dart'
    show projectLabel, sessionNeedsYou, diffLabel;
import '../shell_nav.dart' show sessionBusy;
import 'collapsing_root.dart';

/// SE-02 filters: All, Working, Needs you, Done.
enum SessionsFilter { all, working, needs, done }

/// Failed is shown only when the payload says so; today the daemon reports
/// status 'failed' or 'error' for a turn that ended badly.
bool sessionFailed(SessionInfo s) => sessionStoppedStatus(s.status);

bool sessionDone(SessionInfo s) =>
    !sessionNeedsYou(s) &&
    !sessionBusy(s) &&
    (s.settled || activeLimit(s.limit) == null);

/// Title rule: title, else "New session in FOLDER". The sessions payload
/// carries no first user message, so that middle step is not available.
String sessionRowTitle(SessionInfo s) {
  final t = s.title.trim();
  if (t.isNotEmpty) return t.length > 80 ? t.substring(0, 80) : t;
  final f = projectLabel(s);
  return f == 'No project' ? 'New session' : 'New session in $f';
}

String _sub(SessionInfo s) {
  final branch = (s.branch ?? '').trim();
  final base = branch.isNotEmpty ? branch : projectLabel(s);
  if (sessionFailed(s)) return 'Failed - $base';
  return base;
}

class SessionsListPrefs {
  static const sortKey = 'sessions_sort_name';
}

class QuietSessionsScreen extends StatefulWidget {
  const QuietSessionsScreen({
    super.key,
    required this.sessions,
    required this.agents,
    required this.onOpenSession,
    this.onSessionActions,
    this.swipeActions,
    this.onNew,
    this.selecting = false,
    this.selected = const {},
    this.onToggle,
    this.onExitSelect,
    this.onSelectAll,
    this.loading = false,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
  });

  /// Older sessions wait on the machine; [onLoadMore] fetches them when the
  /// list nears its end, and [loadingMore] shows a quiet row meanwhile.
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback? onLoadMore;
  final bool selecting;
  final bool loading;
  final Set<String> selected;
  final void Function(SessionInfo s)? onToggle;
  final VoidCallback? onExitSelect;
  final void Function(List<SessionInfo> shown)? onSelectAll;
  final VoidCallback? onNew;
  final List<SessionInfo> sessions;
  final List<CoordinationAgent> agents;
  final void Function(SessionInfo s) onOpenSession;
  final void Function(SessionInfo s)? onSessionActions;

  /// The actions a row shows when swiped left (pin, rename, delete).
  final List<SwipeAction> Function(SessionInfo s)? swipeActions;

  @override
  State<QuietSessionsScreen> createState() => _QuietSessionsScreenState();
}

class _QuietSessionsScreenState extends State<QuietSessionsScreen> {
  SessionsFilter _filter = SessionsFilter.all;
  bool _searching = false;
  bool _byName = false;
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _byName = p.getBool(SessionsListPrefs.sortKey) ?? false;
      });
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(SessionsListPrefs.sortKey, _byName);
    } catch (_) {}
  }

  void _openFilter() {
    showMkSheet<void>(context,
        title: 'Sort and show',
        builder: (_) => StatefulBuilder(builder: (ctx, set) {
              void apply(VoidCallback fn) {
                fn();
                set(() {});
                setState(() {});
                _save();
              }

              Widget opt(String label, bool on, VoidCallback tap) => Semantics(
                    selected: on,
                    child: MkGroupRow(
                      label: label,
                      chevron: false,
                      trailing: on
                          ? AppIcon('check', size: 20, color: AppColors.fg1)
                          : null,
                      onTap: () => apply(tap),
                    ),
                  );
              return Column(mainAxisSize: MainAxisSize.min, children: [
                // Scrolls so large text and landscape keep Done in reach.
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      MkGroup(flush: true, header: 'Sort', children: [
                        opt('Recent activity', !_byName,
                            () => _byName = false),
                        opt('Name', _byName, () => _byName = true),
                      ]),
                      MkGroup(flush: true, header: 'Show', children: [
                        for (final f in SessionsFilter.values)
                          opt(_filterLabel(f), _filter == f,
                              () => _filter = f),
                      ]),
                    ]),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text('Done',
                      style: sans(15, weight: W.label, color: AppColors.fg1)),
                ),
              ]);
            }));
  }

  String _agentName(SessionInfo s, Map<String, String> names) {
    final id = s.displayAgentId ?? '';
    return names[id] ?? (id.isEmpty ? 'Snippet' : id);
  }

  bool _inFilter(SessionInfo s, SessionsFilter f) => switch (f) {
        SessionsFilter.all => true,
        SessionsFilter.working => sessionBusy(s) && !sessionNeedsYou(s),
        SessionsFilter.needs => sessionNeedsYou(s),
        SessionsFilter.done => sessionDone(s),
      };

  /// Day bucket for the All sections: today, yesterday, then older.
  static String _dayBucket(int lastActive) {
    final d = DateTime.fromMillisecondsSinceEpoch(lastActive * 1000);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    if (day == today) return 'Earlier today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return 'Older';
  }

  @override
  Widget build(BuildContext context) {
    final names = {for (final a in widget.agents) a.id: a.shortName};
    final all = [...widget.sessions];
    int count(SessionsFilter f) => all.where((s) => _inFilter(s, f)).length;
    final q = _q.text.trim().toLowerCase();
    bool hit(SessionInfo s) =>
        q.isEmpty ||
        sessionRowTitle(s).toLowerCase().contains(q) ||
        _agentName(s, names).toLowerCase().contains(q);
    final shown = all.where((s) => _inFilter(s, _filter) && hit(s)).toList();
    if (_byName) {
      shown.sort((a, b) => sessionRowTitle(a)
          .toLowerCase()
          .compareTo(sessionRowTitle(b).toLowerCase()));
    } else {
      shown.sort((a, b) => b.lastActive.compareTo(a.lastActive));
    }

    final chips = _ChipRow(
      filter: _filter,
      counts: {for (final f in SessionsFilter.values) f: count(f)},
      onSelect: (f) => setState(() => _filter = f),
    );
    final children = <Widget>[
      if (widget.selecting)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 16, 4),
          child: Row(children: [
            IconBtn('x',
                size: 48,
                iconSize: 20,
                tooltip: 'Cancel',
                onTap: widget.onExitSelect),
            Expanded(
              child: Text(
                  widget.selected.isEmpty
                      ? 'Select sessions'
                      : '${widget.selected.length} selected',
                  style: sans(16, weight: W.label, color: AppColors.fg1)),
            ),
            TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onSelectAll?.call(shown),
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: _SelectAllText(),
              ),
            ),
          ]),
        ),
      // Search pins the chips under its field (searchContext); outside
      // search a non-All pick stays visible so the narrowing is never hidden.
      if (all.isNotEmpty && !_searching && _filter != SessionsFilter.all)
        chips,
      // A compact row, not a capsule: the list stays the page.
      if (widget.onNew != null && !widget.selecting && all.isNotEmpty &&
          !_searching)
        MkIndexRow(
          key: const ValueKey('sessions-start'),
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
                color: AppColors.surface2, shape: BoxShape.circle),
            child: Center(
                child: AppIcon('plus', size: 18, color: AppColors.fg2)),
          ),
          title: 'Start a session',
          semanticLabel: 'Start a session',
          onTap: widget.onNew,
        ),
    ];
    final dayStart = DateTime.now()
            .copyWith(hour: 0, minute: 0, second: 0, millisecond: 0)
            .millisecondsSinceEpoch ~/
        1000;
    final finishedToday = all
        .where((s) => sessionDone(s) && s.lastActive >= dayStart)
        .length;

    Widget? empty;
    if (widget.loading && all.isEmpty) {
      children.add(const PhoneListSkeleton(lead: BoneLead.ring));
    } else if (shown.isEmpty) {
      empty = q.isNotEmpty
          ? MkSearchEmpty(
              query: _q.text,
              scope: _filter == SessionsFilter.all
                  ? null
                  : _filterLabel(_filter),
              onClear: () => setState(_q.clear))
          : _Empty(
              none: all.isEmpty,
              filter: _filter,
              onNew: widget.onNew,
              onShowAll: () => setState(() => _filter = SessionsFilter.all),
            );
    } else if (_filter == SessionsFilter.all) {
      // All: needs-you first, then working, then the day buckets.
      void section(String label, List<SessionInfo> items) {
        if (items.isEmpty) return;
        children.add(MkIndexLabel(label,
            count: items.length, key: ValueKey('label-$label')));
        children.add(_rows(items, names));
      }

      section('Needs you',
          [for (final s in shown) if (sessionNeedsYou(s)) s]);
      section('Working',
          [for (final s in shown) if (sessionBusy(s) && !sessionNeedsYou(s)) s]);
      final rest = [
        for (final s in shown)
          if (!sessionBusy(s) && !sessionNeedsYou(s)) s
      ];
      for (final b in ['Earlier today', 'Yesterday', 'Older']) {
        section(b, [for (final s in rest) if (_dayBucket(s.lastActive) == b) s]);
      }
      if (rest.isNotEmpty && q.isEmpty) children.add(_finished(finishedToday));
    } else {
      children.add(_rows(shown, names));
      if (_filter == SessionsFilter.done && q.isEmpty) {
        children.add(_finished(finishedToday));
      }
    }
    return CollapsingRoot(
      title: 'Sessions',
      searchBar: _searching && !widget.selecting
          ? MkSearchBar(
              controller: _q,
              hint: 'Search sessions',
              onChanged: (_) => setState(() {}),
              onClose: _closeSearch)
          : null,
      searchContext: all.isNotEmpty ? chips : null,
      actions: [
        if (!widget.selecting) ...[
          MkIconTap('sliders-horizontal', 'Filter', _openFilter),
          MkIconTap('search', 'Search', () => setState(() => _searching = true)),
        ],
      ],
      child: MkIndexSheet(
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (widget.hasMore &&
                !widget.loadingMore &&
                n.metrics.axis == Axis.vertical &&
                n.metrics.extentAfter < 600) {
              widget.onLoadMore?.call();
            }
            return false;
          },
          child: MkScrollList(empty: empty, children: [
            ...children,
            if (empty == null && widget.loadingMore)
              const Center(
                  key: ValueKey('sessions-loading-more'),
                  child: LoadingInline(label: 'Loading more')),
          ]),
        ),
      ),
    );
  }

  // Search closes back to the list as it was: same filter, same place.
  void _closeSearch() => setState(() {
        _searching = false;
        _q.clear();
      });

  // The day's tally closes the finished rows, in the label's quiet ink.
  Widget _finished(int n) => n == 0
      ? const SizedBox.shrink()
      : Padding(
          key: const ValueKey('sessions-finished-today'),
          padding: const EdgeInsets.fromLTRB(24, 12, 20, 8),
          child: Text('$n finished today',
              style: sans(13, color: AppColors.fg3)),
        );

  // A section's rows build together, as the folder groups did.
  Widget _rows(List<SessionInfo> l, Map<String, String> names) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final s in l) _row(s, names)]);

  Widget _row(SessionInfo s, Map<String, String> names) {
    final sel = widget.selecting && widget.selected.contains(s.id);
    final row = _indexRow(s, names, sel);
    final actions = widget.selecting ? null : widget.swipeActions?.call(s);
    if (actions == null || actions.isEmpty) return row;
    return SwipeRow(
        key: ValueKey('swipe-${s.id}'), actions: actions, child: row);
  }

  Widget _indexRow(SessionInfo s, Map<String, String> names, bool sel) {
    return SessionIndexRow(
      session: s,
      owner: _agentName(s, names),
      selecting: widget.selecting,
      selected: sel,
      onTap: () =>
          widget.selecting ? widget.onToggle?.call(s) : widget.onOpenSession(s),
      onLongPress: widget.onSessionActions == null || widget.selecting
          ? null
          : () => widget.onSessionActions!(s),
    );
  }
}

class _SelectAllText extends StatelessWidget {
  const _SelectAllText();
  @override
  Widget build(BuildContext context) => Text('Select all',
      style: sans(13, weight: W.label, color: AppColors.fg1));
}

String _filterLabel(SessionsFilter f) => switch (f) {
      SessionsFilter.all => 'All',
      SessionsFilter.working => 'Working',
      SessionsFilter.needs => 'Needs you',
      SessionsFilter.done => 'Done',
    };

class _ChipRow extends StatelessWidget {
  const _ChipRow(
      {required this.filter, required this.counts, required this.onSelect});
  final SessionsFilter filter;
  final Map<SessionsFilter, int> counts;
  final ValueChanged<SessionsFilter> onSelect;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scaler = mq.textScaler.clamp(maxScaleFactor: 1.35);
    // Needs you shows only while something needs the user (or it is selected).
    final visible = [
      for (final f in SessionsFilter.values)
        if (f != SessionsFilter.needs || (counts[f] ?? 0) > 0 || f == filter) f,
    ];
    return MediaQuery(
      data: mq.copyWith(textScaler: scaler),
      child: MkFilterGroup<SessionsFilter>(
        padding: MK.filterPad,
        options: [
          for (final f in visible)
            MkFilter(f, _filterLabel(f), count: counts[f] ?? 0),
        ],
        selected: filter,
        onSelect: onSelect,
      ),
    );
  }
}

/// Index-family session row (spec section 3): title, then owner, mono
/// branch and the +/- diff in the diff tokens, with one status glyph at the
/// right edge. Amber only when the user must act.
class SessionIndexRow extends StatelessWidget {
  const SessionIndexRow({
    super.key,
    required this.session,
    required this.owner,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });
  final SessionInfo session;
  final String owner;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting, selected;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final needs = sessionNeedsYou(s);
    final busy = sessionBusy(s) && !needs;
    final failed = sessionFailed(s) && !busy;
    final title = sessionRowTitle(s);
    final branch = (s.branch ?? '').trim();
    final where = branch.isNotEmpty ? branch : projectLabel(s);
    final ch = s.changes ?? s.totalChanges;
    final hasDiff = ch != null && (ch.added > 0 || ch.removed > 0);
    final dot = TextSpan(
        text: ' \u00b7 ', style: TextStyle(color: AppColors.fg3));
    String n(int v) => v.toString().replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

    final meta = TextSpan(children: [
      TextSpan(text: owner),
      dot,
      TextSpan(
          text: where,
          style: branch.isNotEmpty ? mono(13, color: AppColors.fg3) : null),
      // A failed turn also needs you; its reason says what to do.
      if (failed) ...[
        dot,
        TextSpan(
            text: 'stopped, needs a restart',
            style: needs ? TextStyle(color: MK.amber) : null),
      ] else if (needs) ...[
        dot,
        TextSpan(text: 'needs you', style: TextStyle(color: MK.amber)),
      ] else if (hasDiff) ...[
        if (ch.added > 0) ...[
          dot,
          TextSpan(
              text: '+${n(ch.added)}',
              style: TextStyle(color: AppColors.diffAddFg)),
        ],
        if (ch.removed > 0) ...[
          dot,
          TextSpan(
              text: '\u2212${n(ch.removed)}',
              style: TextStyle(color: AppColors.diffDelFg)),
        ],
      ] else if (busy) ...[
        dot,
        const TextSpan(text: 'no changes yet'),
      ],
    ]);

    final limit =
        needs || busy || failed || s.settled ? null : activeLimit(s.limit);
    final limitText = limit == null ? null : deskLimitText(limit);
    final Widget glyph = selecting
        ? AppIcon(selected ? 'check-circle' : 'circle',
            size: 22,
            color: selected ? AppColors.fg1 : AppColors.fg3,
            filled: selected)
        : MkStateMark(
            needs
                ? MkState.needsYou
                : busy
                    ? MkState.working
                    : failed
                        ? MkState.failed
                        : MkState.done,
            size: 20);
    final stateWord = needs
        ? 'Needs you'
        : busy
            ? 'Working'
            : failed
                ? 'Failed'
                : 'Completed';
    return Semantics(
      selected: selected,
      child: MkIndexRow(
        title: title,
        metaWidget: limitText == null
            ? meta
            : TextSpan(text: limitText, style: TextStyle(color: MK.amber)),
        trailing: limitText != null && !selecting
            ? AppIcon('timer', size: 20, color: MK.amber)
            : glyph,
        onTap: onTap,
        onLongPress: onLongPress,
        semanticLabel: '$title, ${limitText ?? stateWord}, $owner, $where',
      ),
    );
  }
}

/// One session row: the state mark leads, title over a mono branch, time on
/// the right. No folder tiles.
class SessionRowPhone extends StatelessWidget {
  const SessionRowPhone({
    super.key,
    required this.session,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
    this.last = false,
  });
  final SessionInfo session;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting, selected, last;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final needs = sessionNeedsYou(s);
    final busy = sessionBusy(s) && !needs;
    final failed = sessionFailed(s) && !needs && !busy;
    final title = sessionRowTitle(s);
    final time = relativeTime(s.lastActive);
    final sub = _sub(s);
    final ch = s.changes ?? s.totalChanges;
    final diff = ch == null ? null : diffLabel(ch.added, ch.removed);

    Widget mark;
    if (selecting) {
      mark = AppIcon(selected ? 'check-circle' : 'circle',
          size: 24,
          color: selected ? AppColors.fg1 : AppColors.fg3,
          filled: selected);
    } else {
      mark = MkStateMark(needs
          ? MkState.needsYou
          : busy
              ? MkState.working
              : failed
                  ? MkState.failed
                  : MkState.done);
    }
    final stateWord = needs
        ? 'Needs you'
        : busy
            ? 'Working'
            : failed
                ? 'Failed'
                : 'Completed';
    // Board rows: iPhone 24 slot, 12 gap, 64 tall; Android tiles 40 slot,
    // 14 gap, 68 tall. The mark centres on the whole row.
    final a = kAndroidLook;
    final left = a ? 16.0 : MK.gutter;
    final markSlot = a ? 40.0 : 24.0, gap = a ? 14.0 : 12.0;
    final titleText = Text(title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: a ? mkRowTitle() : sans(15, weight: W.label, height: 1.4));
    final timeText = Text(time, style: mkTime().copyWith(height: 1.4));
    final subText = needs
        ? Text('Needs you',
            style: sans(13, weight: W.label, height: 1.4, color: MK.amber))
        : Text.rich(
            TextSpan(children: [
              TextSpan(text: sub),
              if (diff != null) ...[
                TextSpan(text: ' · ', style: TextStyle(color: AppColors.fg3)),
                TextSpan(text: diff),
              ],
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: mkMonoSub(),
          );
    return Semantics(
      button: true,
      selected: selected,
      label: '$title, $stateWord, $sub, $time',
      child: ExcludeSemantics(
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: a ? 68 : 64),
            // Passthrough keeps the min height so the content centres.
            child: Stack(fit: StackFit.passthrough, children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: left, vertical: 10),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: markSlot, child: Center(child: mark)),
                      SizedBox(width: gap),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (a)
                              titleText
                            else
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: titleText),
                                  const SizedBox(width: 8),
                                  timeText,
                                ],
                              ),
                            const SizedBox(height: 2),
                            subText,
                          ],
                        ),
                      ),
                      if (a) ...[
                        const SizedBox(width: 14),
                        Align(
                          alignment: Alignment.topCenter,
                          child: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: timeText),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (!last && !a)
                Positioned(
                    left: left + markSlot + gap,
                    right: left,
                    bottom: 0,
                    child: Container(height: 0.5, color: MK.hairline)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The working glyph on phone: the morph, the one working indicator.
class SpinnerGlyph extends StatelessWidget {
  const SpinnerGlyph({super.key, this.size = 14});
  final double size;
  @override
  Widget build(BuildContext context) => MkMorph(size: size);
}

class _Empty extends StatelessWidget {
  const _Empty(
      {required this.none,
      required this.filter,
      this.onNew,
      required this.onShowAll});
  final bool none;
  final SessionsFilter filter;
  final VoidCallback? onNew;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final (head, sub) = none
        ? ('No sessions', 'Start one from a folder on your computer.')
        : switch (filter) {
            SessionsFilter.working => (
                'Nothing working',
                'Sessions show here while an agent is on them.'
              ),
            SessionsFilter.needs => (
                'Nothing needs you',
                'Questions and approvals will appear here.'
              ),
            SessionsFilter.done => (
                'Nothing finished yet',
                'Completed sessions will collect here.'
              ),
            SessionsFilter.all => ('Nothing here', 'No sessions to show.'),
          };
    return MkIndexEmpty(
      title: head,
      mood: none ? EmptyMood.fresh : EmptyMood.resting,
      character: none ? '01' : '14',
      body: sub,
      actionLabel: none
          ? (onNew != null ? 'Start a session' : null)
          : filter == SessionsFilter.all
              ? null
              : 'Show all',
      actionKey: none ? null : const ValueKey('empty-show-all'),
      quiet: !none,
      onAction: none ? onNew : onShowAll,
    );
  }
}
