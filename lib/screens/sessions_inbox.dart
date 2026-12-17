import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../components.dart' show Spinner;
import '../menu_widgets.dart' show relativeTime;
import '../models.dart';
import '../panel.dart' show presentScreen, PanelStyle;
import '../platform.dart';
import '../shell_panel.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart'
    show AppIcon, HeaderAction, ShellPanelRoot;
import 'lead/lead_state.dart' show isDedicatedLeadSession, isInboxSessionRow;
import 'session_list_row.dart' show sessionNeedsYou, projectLabel;
import 'shell_nav.dart' show sessionBusy;

enum SessionsFilter { all, needsYou, running, mine }

enum _Group {
  needsYou('Needs you'),
  running('Running'),
  recent('Recent');

  const _Group(this.label);
  final String label;
}

/// Desktop Sessions page: a title with a one-line summary, filters with
/// counts, then one card per group (needs you, running, recent) of two-line
/// rows. Opening a row opens the session as a tab.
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

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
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
    return Container(
      height: 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(R.of(9)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (f, label) in filters)
          _FilterChip(
            label: label,
            count: _count(f, all),
            selected: _filter == f,
            onTap: () => setState(() => _filter = f),
          ),
      ]),
    );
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
    final tabRoot = !kMobile && ShellPanelRoot.isRoot(context);
    final pad = tabRoot ? 32.0 : 16.0;
    final needN = all.where(sessionNeedsYou).length;
    final runN = all.where((s) => !sessionNeedsYou(s) && sessionBusy(s)).length;
    final summary = all.isEmpty
        ? 'Nothing yet'
        : [
            if (needN > 0) '$needN need${needN == 1 ? 's' : ''} you',
            if (runN > 0) '$runN running',
            '${all.length} in all',
          ].join('  ·  ');

    final header = Padding(
      padding: EdgeInsets.fromLTRB(pad, tabRoot ? 28 : 16, pad, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Sessions',
                      style: sans(tabRoot ? 22 : 16,
                          weight: W.title,
                          spacing: -0.2,
                          color: AppColors.fg1)),
                  const SizedBox(height: 4),
                  Text(summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13, color: AppColors.fg3, tabular: true)),
                ]),
          ),
          if (widget.onNewSession != null)
            HeaderAction('New session', onTap: widget.onNewSession),
        ]),
        if (all.isNotEmpty) ...[
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
                scrollDirection: Axis.horizontal, child: _filters(all)),
          ),
        ],
      ]),
    );

    final Widget body;
    if (all.isEmpty) {
      body = _empty();
    } else if (list.isEmpty) {
      body = ListView(
        padding: EdgeInsets.fromLTRB(pad, 20, pad, 32),
        children: [_card([_filterEmpty()])],
      );
    } else {
      body = ListView(
        padding: EdgeInsets.fromLTRB(pad, 4, pad, 32),
        children: [
          for (final (group, rows) in groups) ..._section(group, rows),
        ],
      );
    }

    return ColoredBox(
      color: AppColors.bg,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [header, Expanded(child: body)]),
        ),
      ),
    );
  }

  Widget _card(List<Widget> children) {
    final radius = BorderRadius.circular(R.lg);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: radius,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children),
      ),
    );
  }

  List<Widget> _section(_Group group, List<SessionInfo> all) {
    // Long histories stay cheap: the count is real, the rows stop at 60.
    final rows = all.take(60).toList();
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 20, 2, 10),
        child: Row(children: [
          _groupMark(group),
          const SizedBox(width: 8),
          Text(group.label,
              style: sans(13.5, weight: W.label, color: AppColors.fg1)),
          const SizedBox(width: 8),
          Text('${all.length}',
              style: sans(12.5, color: AppColors.fg3, tabular: true)),
        ]),
      ),
      _card([
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Container(height: 1, color: AppColors.cardGap),
          SessionInboxRow(
            session: rows[i],
            agentName: _names[rows[i].displayAgentId] ?? '',
            onTap: () => widget.onOpen(rows[i]),
          ),
        ],
      ]),
    ];
  }

  static Widget _groupMark(_Group g) => switch (g) {
        _Group.needsYou => Container(
            width: 8,
            height: 8,
            decoration:
                BoxDecoration(color: AppColors.run, shape: BoxShape.circle)),
        _Group.running => AppIcon('activity', size: 14, color: AppColors.accent),
        _Group.recent => AppIcon('clock', size: 14, color: AppColors.fg3),
      };

  Widget _filterEmpty() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(switch (_filter) {
            SessionsFilter.needsYou => 'Nothing needs you right now',
            SessionsFilter.running => 'Nothing is running right now',
            SessionsFilter.mine => 'You haven\'t started a session yet',
            SessionsFilter.all => 'No sessions',
          }, style: sans(14, weight: W.label, color: AppColors.fg1)),
          const SizedBox(height: 6),
          Text('Sessions show up here as soon as they start.',
              style: sans(13, color: AppColors.fg3)),
        ]),
      );

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 60),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(R.of(12)),
                      ),
              alignment: Alignment.center,
              child: AppIcon('sessions', size: 20, color: AppColors.fg2),
            ),
            const SizedBox(height: 18),
            Text('No sessions yet',
                style: sans(16, weight: W.title, color: AppColors.fg1)),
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

class _FilterChip extends StatefulWidget {
  const _FilterChip(
      {required this.label,
      required this.count,
      required this.selected,
      required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_FilterChip> createState() => _FilterChipState();
}

class _FilterChipState extends State<_FilterChip> {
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
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on
                  ? AppColors.surface3
                  : _hover
                      ? AppColors.surface2
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(R.of(7)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(widget.label,
                  style: sans(13,
                      weight: on ? W.label : W.body,
                      color: on ? AppColors.fg1 : AppColors.fg2)),
              const SizedBox(width: 6),
              Text('${widget.count}',
                  style: sans(12, color: AppColors.fg3, tabular: true)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One session on the Sessions page: what it is and its latest line on the
/// left, then its project, agent, state and age as quiet columns. No avatar:
/// the agent is named in words.
class SessionInboxRow extends StatefulWidget {
  const SessionInboxRow(
      {super.key,
      required this.session,
      required this.agentName,
      required this.onTap});
  final SessionInfo session;
  final String agentName;
  final VoidCallback onTap;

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
    if (sessionBusy(s)) return 'Working…';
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
    if (secs < 60) return 'just now';
    final m = secs ~/ 60;
    if (m < 60) return '${m}m';
    final h = m ~/ 60;
    return '${h}h ${m % 60}m';
  }

  /// The state column: a tinted pill for live states, the change count or
  /// nothing for the rest.
  Widget _state() {
    final s = widget.session;
    Widget pill(String text, Color tone, {Widget? lead, Key? key}) =>
        Container(
          key: key,
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: tone.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(R.of(6)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (lead != null) ...[lead, const SizedBox(width: 6)],
            Text(text,
                style:
                    sans(12, weight: W.label, color: tone, tabular: true)),
          ]),
        );
    if (sessionNeedsYou(s)) {
      return pill(
        s.status == 'in_review' ? 'Review' : 'Needs you',
        AppColors.run,
        key: const ValueKey('session-needs-dot'),
        lead: Container(
          width: 6,
          height: 6,
          decoration:
              BoxDecoration(color: AppColors.run, shape: BoxShape.circle),
        ),
      );
    }
    if (sessionBusy(s)) {
      final since = s.runningSince;
      return pill(
        since == null ? 'Running' : 'Running ${_elapsed(since)}',
        AppColors.accent,
        lead: Spinner(size: 10, color: AppColors.accent),
      );
    }
    final c = s.shownChanges;
    if (c != null && (c.added > 0 || c.removed > 0)) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        Text('+${c.added}',
            style: sans(12, color: AppColors.ok, tabular: true)),
        const SizedBox(width: 6),
        Text('−${c.removed}',
            style: sans(12, color: AppColors.danger, tabular: true)),
      ]);
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final title = s.title.trim().isEmpty ? 'Untitled session' : s.title.trim();
    final who = widget.agentName.isNotEmpty
        ? widget.agentName
        : (s.agentManaged ? 'Agent' : 'You');
    final summary = _summary;
    final branch = (s.branch ?? '').trim();
    final meta = sans(12.5, color: AppColors.fg2);
    return Semantics(
      button: true,
      label: '$who, $title',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: LayoutBuilder(builder: (context, box) {
            final wide = box.maxWidth >= 760;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              constraints: const BoxConstraints(minHeight: 60),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              color: _hover ? AppColors.surface2 : Colors.transparent,
              child: Row(children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(13.5,
                                weight: W.label, color: AppColors.fg1)),
                        if (summary.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(12.5, color: AppColors.fg3)),
                        ],
                      ]),
                ),
                const SizedBox(width: 20),
                if (wide)
                  SizedBox(
                    width: 150,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(projectLabel(s),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: meta),
                          if (branch.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Row(children: [
                              AppIcon('git-branch',
                                  size: 11, color: AppColors.fg3),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(branch,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        sans(12, color: AppColors.fg3)),
                              ),
                            ]),
                          ],
                        ]),
                  ),
                SizedBox(
                  width: wide ? 120 : 96,
                  child: Text(who,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: meta),
                ),
                SizedBox(
                  width: 128,
                  child: Align(
                      alignment: Alignment.centerLeft, child: _state()),
                ),
                SizedBox(
                  width: 40,
                  child: Text(relativeTime(s.lastActive),
                      maxLines: 1,
                      textAlign: TextAlign.right,
                      style: sans(12.5, color: AppColors.fg3, tabular: true)),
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
    VoidCallback? onNewSession}) {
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
