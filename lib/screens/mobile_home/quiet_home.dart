import '../new_menu.dart' show NewKind;
import 'collapsing_root.dart';
export 'sessions_list_phone.dart';
import 'package:flutter/material.dart';

import '../../chat/agent_cluster.dart' show GroupGlyph;
import '../../crew_status.dart';
import '../../models.dart';
import '../../presence.dart';
import '../../tap_detector.dart';
import '../../motion_column.dart';
import '../../theme.dart';
import '../open_threads_screen.dart' show openThreadsTitle;
import '../../widgets.dart';
import '../../mobile_kit.dart';
import '../agent_card.dart' show agentMessagePreview;
import '../shell_nav.dart' show sessionBusy;
import '../../pins.dart';
import 'agent_pin_sheet.dart';
import 'agents_home.dart';
import 'lead_phone.dart';
import 'home_data.dart';
import 'groups_group.dart' show groupRowLine;
import 'home_style.dart' show homeAge;
import 'needs_you_pager.dart' show askText;

/// Quiet Home and Sessions: two calm lists, no hero, no shader, no cards.
/// Both read the same sessions; Home shows only what matters now.
class _IconTap extends StatelessWidget {
  const _IconTap(this.icon, this.label, this.onTap);
  final String icon, label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
              width: kAndroidLook ? 48 : 44,
              height: kAndroidLook ? 48 : 44,
              child: Center(
                  child: AppIcon(icon,
                      size: kAndroidLook ? 22 : 19, color: AppColors.fg1))),
        ),
      );
}

/// Follow-ups in the header: the list icon with a count. The count turns
/// amber while any follow-up waits on you; with none open it is the bare
/// icon, so the way in is always in the same place.
class _FollowUpsButton extends StatelessWidget {
  const _FollowUpsButton(
      {required this.open, required this.asked, required this.onTap});
  final int open, asked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    final waiting = open - asked;
    return Semantics(
      key: const ValueKey('home-followups'),
      button: true,
      label: [
        openThreadsTitle,
        if (asked > 0) '$asked ${asked == 1 ? 'needs' : 'need'} you',
        if (waiting > 0) '$waiting waiting',
      ].join(', '),
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: a ? 48 : 44,
          height: a ? 48 : 44,
          child: Stack(clipBehavior: Clip.none, children: [
            Center(
                child: AppIcon('list-checks',
                    size: a ? 22 : 19, color: AppColors.fg1)),
            Positioned(
              right: a ? 3 : 1,
              top: a ? 5 : 3,
              child: AnimatedSwitcher(
                duration: Motion.fast,
                transitionBuilder: (c, an) =>
                    ScaleTransition(scale: an, child: c),
                child: open == 0
                    ? const SizedBox.shrink()
                    : AnimatedContainer(
                        key: const ValueKey('home-followups-count'),
                        duration: Motion.fast,
                        constraints:
                            const BoxConstraints(minWidth: 18, minHeight: 18),
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: asked > 0 ? MK.amber : AppColors.accent,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: AppColors.bg, width: 2),
                        ),
                        child: Text(open > 99 ? '99+' : '$open',
                            maxLines: 1,
                            style: sans(10.5,
                                color: asked > 0
                                    ? AppColors.bg
                                    : AppColors.accentFg)),
                      ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

String _agentName(SessionInfo s, Map<String, String> names) {
  final id = s.displayAgentId ?? '';
  return names[id] ?? (id.isEmpty ? 'Snippet' : id);
}

enum HomeFilter { all, working, needs, pinned }

class QuietHomeScreen extends StatefulWidget {
  const QuietHomeScreen({
    super.key,
    required this.sessions,
    required this.agents,
    required this.onOpenSession,
    required this.onOpenSessions,
    required this.onSettings,
    required this.onSearch,
    this.onNew,
    this.onNewMenu,
    this.onNewAgent,
    this.onOpenAgent,
    this.onOpenChat,
    this.onOpenAttention,
    this.onOpenLead,
    this.onAllAgents,
    this.onOpenThreads,
    this.openThreadsCount,
    this.unread = const {},
    this.onArtifacts,
    this.onProfile,
    this.onDecide,
    this.offline,
    this.agentsLoading = false,
    this.agentsError,
    this.onRetryAgents,
    this.groups = const [],
    this.onOpenGroup,
    this.pinHost,
    this.presence,
  });

  final Widget? offline;
  final List<SessionInfo> sessions;
  final List<CoordinationAgent> agents;
  final void Function(SessionInfo s) onOpenSession;
  final VoidCallback onOpenSessions;
  final VoidCallback onSettings;
  final VoidCallback onSearch;
  final VoidCallback? onNew;
  final void Function(BuildContext anchor)? onNewMenu;
  final VoidCallback? onNewAgent;

  /// The agent's profile page: the face on its row opens it.
  final void Function(CoordinationAgent a)? onOpenAgent;

  /// The conversation with the agent: the row body opens it. Without it the
  /// row falls back to the profile.
  final void Function(CoordinationAgent a)? onOpenChat;
  final void Function(CoordinationAgent a, AgentAttentionItem item)?
      onOpenAttention;
  final VoidCallback? onOpenLead;
  final VoidCallback? onAllAgents;

  /// Opens the Open threads list; the home row shows only with a count.
  final VoidCallback? onOpenThreads;

  /// Rows the Open threads list actually shows; the directory's own tally
  /// can count threads the list hides.
  final Future<int> Function()? openThreadsCount;

  /// Agent id to unread messages in your chat with it.
  final Map<String, int> unread;
  final VoidCallback? onArtifacts;
  final void Function(CoordinationAgent a)? onProfile;
  final List<GroupSummary> groups;
  final void Function(GroupSummary g)? onOpenGroup;
  final Future<bool> Function(SessionInfo s, bool approve)? onDecide;

  /// The agent/group directory is still loading: the empty state must not
  /// claim there are no agents yet.
  final bool agentsLoading;

  /// The directory failed with nothing cached; shows a retry instead of
  /// the empty state.
  final String? agentsError;
  final VoidCallback? onRetryAgents;

  /// Host the pins are stored under; null means nothing is pinned.
  final String? pinHost;

  /// Live presence events, when the host has a client store to pass through.
  final PresenceStore? presence;
  int get groupCount => groups.length;

  @override
  State<QuietHomeScreen> createState() => _QuietHomeScreenState();
}

class _HomeAgent {
  _HomeAgent(this.agent, this.state, this.line, this.activityMs, this.since);
  final CoordinationAgent agent;
  final CrewState state;
  final String line;
  final int activityMs;

  /// Unix seconds the current work started; null when not working.
  final int? since;
}

class _QuietHomeScreenState extends State<QuietHomeScreen> {
  HomeFilter _filter = HomeFilter.all;
  bool _showAllWorking = false;
  bool _showAllRecent = false;

  /// Sessions whose approval was just answered here, hidden until the
  /// server's update says they no longer ask.
  final Set<String> _answered = {};
  int? _openCount;
  int _openKey = -1;

  // Re-counts the listed rows whenever the directory's tally moves.
  void _syncOpenCount(int tally) {
    final fetch = widget.openThreadsCount;
    if (fetch == null || tally == _openKey) return;
    _openKey = tally;
    fetch().then((n) {
      if (mounted && _openKey == tally) setState(() => _openCount = n);
    }, onError: (_) {
      if (mounted && _openKey == tally) setState(() => _openCount = tally);
    });
  }

  @override
  void initState() {
    super.initState();
    Pins.instance.addListener(_pins);
  }

  @override
  void dispose() {
    Pins.instance.removeListener(_pins);
    super.dispose();
  }

  void _pins() {
    if (mounted) setState(() {});
  }

  bool _pinned(CoordinationAgent a) =>
      widget.pinHost != null &&
      Pins.instance.isPinned(Pins.agent, a.id, host: widget.pinHost!);

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final names = {for (final a in w.agents) a.id: a.shortName};
    final groupTitles = {for (final g in w.groups) g.id: g.title};
    final asks = needsYouItems(w.sessions, agents: w.agents);
    final rows = agentRows(w.agents, w.sessions, presence: w.presence);
    final lead = w.agents.where((a) => a.isLead).firstOrNull;
    final nowS = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    List<SessionInfo> mine(CoordinationAgent a) => [
          for (final s in w.sessions)
            if (s.displayAgentId == a.id) s
        ]..sort((x, y) => y.lastActive.compareTo(x.lastActive));
    int activity(CoordinationAgent a) {
      final s = mine(a).firstOrNull?.lastActive ?? 0;
      final said = a.lastMessage?.at?.millisecondsSinceEpoch ?? 0;
      final desk = a.presence?.since?.millisecondsSinceEpoch ?? 0;
      return [s * 1000, said, desk].reduce((x, y) => x > y ? x : y);
    }

    final all = <_HomeAgent>[];
    for (final r in [...rows.needs, ...rows.working, ...rows.asleep]) {
      final ms = mine(r.agent);
      final busy = ms.where((s) => !s.settled && sessionBusy(s)).firstOrNull;
      all.add(_HomeAgent(
          r.agent,
          r.state,
          r.state == CrewState.working
              ? (busy?.title.trim().isNotEmpty == true
                  ? busy!.title.trim()
                  : r.line)
              : r.line,
          activity(r.agent),
          r.state == CrewState.working
              ? (busy?.runningSince ?? busy?.lastActive)
              : null));
    }
    if (lead != null) {
      final ls = w.sessions.where((s) => s.displayAgentId == 'lead').toList();
      final busy = ls.any((s) => !s.settled && sessionBusy(s));
      all.add(_HomeAgent(
          lead,
          lead.nextAttention != null
              ? CrewState.needsYou
              : busy
                  ? CrewState.working
                  : CrewState.standingBy,
          lead.lastMessage?.text ?? 'Orchestrator',
          activity(lead),
          busy ? nowS : null));
    }
    // Lead leads its section, so the four-tile and three-row cuts never hide it.
    int leadFirst(_HomeAgent a, _HomeAgent b) =>
        (a.agent.isLead ? 0 : 1).compareTo(b.agent.isLead ? 0 : 1);
    // Lead is not a row on the phone Agents home (boss, PR #356): it is
    // reached through the hero card and the composer.
    final working = [
      for (final a in all)
        if (a.state == CrewState.working && !a.agent.isLead) a
    ]..sort((a, b) {
        final l = leadFirst(a, b);
        return l != 0 ? l : (a.since ?? nowS).compareTo(b.since ?? nowS);
      });
    // The directory carries no creation time, so an agent with no activity
    // at all is treated as just created: it ranks above every active one
    // instead of sinking below the cut. Ties keep directory order.
    final order = {for (final (i, a) in w.agents.indexed) a.id: i};
    final recent = [
      for (final a in all)
        if (a.state == CrewState.standingBy && !a.agent.isLead) a
    ]..sort((a, b) {
        final l = leadFirst(a, b);
        if (l != 0) return l;
        final na = a.activityMs == 0, nb = b.activityMs == 0;
        if (na != nb) return na ? -1 : 1;
        final t = b.activityMs.compareTo(a.activityMs);
        return t != 0
            ? t
            : (order[a.agent.id] ?? 0).compareTo(order[b.agent.id] ?? 0);
      });
    final pinned = [
      for (final a in all)
        if (_pinned(a.agent) && !a.agent.isLead) a
    ];

    _answered.removeWhere((id) => !asks.any((a) => a.session.id == id));
    // An answered approval leaves at once; the server's update follows.
    // If the answer fails to send, the card comes back.
    void decide(SessionInfo session, bool ok) {
      setState(() => _answered.add(session.id));
      w.onDecide!(session, ok).then((sent) {
        if (!sent && mounted) setState(() => _answered.remove(session.id));
      }, onError: (_) {
        if (mounted) setState(() => _answered.remove(session.id));
      });
    }

    final pager = <AskCardData>[
      for (final a in asks)
        if (!_answered.contains(a.session.id))
          AskCardData(
              id: a.session.id,
              agentId: a.agentId,
              name: _agentName(a.session, names),
              time: relativeTime(a.session.lastActive),
              text: askText(a).ask,
              onTap: () => w.onOpenSession(a.session),
              // Approvals answer in place; questions open the session to reply.
              // Anything without an answer renders as a plain row.
              primary: a.kind == AskKind.approval && w.onDecide != null
                  ? 'Go ahead'
                  : (a.kind == AskKind.question ? 'Answer' : null),
              secondary: a.kind == AskKind.approval && w.onDecide != null
                  ? 'Not yet'
                  : null,
              onPrimary: a.kind == AskKind.approval && w.onDecide != null
                  ? () => decide(a.session, true)
                  : null,
              onSecondary: a.kind == AskKind.approval && w.onDecide != null
                  ? () => decide(a.session, false)
                  : null),
    ];

    // Agents waiting on you with no session ask of their own: the pager has
    // no card for them, so they take a row in Needs you. An agent with a
    // card is not listed twice.
    final evidenceCounts = {
      for (final agent in w.agents) agent.id: agent.externalAttention?.length,
    };
    final carded = {
      for (final ask in asks)
        if ((evidenceCounts[ask.agentId] ?? 1) <= 1) ask.agentId,
    };
    final needsAgents = [
      for (final a in all)
        if (a.state == CrewState.needsYou && !carded.contains(a.agent.id)) a
    ]..sort((a, b) => b.activityMs.compareTo(a.activityMs));
    final needsCount = pager.length + needsAgents.length;

    final looseOpen = w.agents.fold<int>(0, (n, a) => n + a.looseOpen);
    final looseAsked = w.agents.fold<int>(0, (n, a) => n + a.looseAsked);
    _syncOpenCount(looseOpen + looseAsked);
    final openCount =
        w.openThreadsCount == null ? looseOpen + looseAsked : (_openCount ?? 0);
    Widget root(Widget list, {bool composer = false}) => CollapsingRoot(
        title: 'Agents',
        create: const {NewKind.agent, NewKind.group},
        actions: [
          if (w.onOpenThreads != null)
            _FollowUpsButton(
                open: openCount,
                asked: openCount == 0 ? 0 : looseAsked,
                onTap: w.onOpenThreads!),
          _IconTap('search', 'Search', w.onSearch),
          _IconTap('settings', 'Settings', w.onSettings),
        ],
        child: MkIndexSheet(
          child: Stack(fit: StackFit.expand, children: [
            list,
            if (composer && w.onOpenLead != null)
              MkIndexComposerDock(
                child:
                    MkIndexComposer(hint: 'Message Lead', onTap: w.onOpenLead),
              ),
          ]),
        ));
    if (all.isEmpty && w.groups.isEmpty) {
      final Widget empty;
      if (w.agentsLoading) {
        empty = const Center(child: DelayedSpinner(size: 20));
      } else if (w.agentsError != null) {
        empty = MkIndexEmpty(
            mood: EmptyMood.error,
            title: "Couldn't load agents",
            body: 'Check that your Mac is on, then try again.',
            actionLabel: 'Retry',
            onAction: w.onRetryAgents);
      } else {
        empty = MkIndexEmpty(
            title: 'No agents yet',
            body: 'Create one to start delegating work.',
            actionLabel: 'New agent',
            actionKey: const ValueKey('empty-new-agent'),
            onAction: w.onNewAgent ?? w.onNew);
      }
      return root(MkScrollList(
        empty: empty,
        children: [SmoothSlot(child: w.offline)],
      ));
    }

    String status(_HomeAgent a) {
      if (a.state == CrewState.working) {
        final age = homeAge(a.since ?? nowS);
        return 'Working · ${age == 'now' ? '1m' : age}';
      }
      return a.state == CrewState.needsYou ? 'Needs you' : 'Idle';
    }

    int unreadOf(CoordinationAgent a) => w.unread[a.id] ?? 0;
    // Press and hold an agent row to pin or unpin it.
    VoidCallback? hold(CoordinationAgent a) => w.pinHost == null
        ? null
        : () => showAgentPinSheet(context, a, host: w.pinHost!);
    void open(CoordinationAgent a) {
      if (a.isLead && w.onOpenLead != null) {
        w.onOpenLead!();
      } else if (w.onOpenChat != null) {
        w.onOpenChat!(a);
      } else {
        w.onOpenAgent?.call(a);
      }
    }

    // One quiet index row per agent: face, name and the newest message as
    // its meta line. The state glyph carries Working/Needs you at the edge.
    Widget agentRow(_HomeAgent a,
        {required Key rowKey,
        required String meta,
        required MkState state,
        int unread = 0,
        Key? unreadKey}) {
      final time = a.activityMs == 0 ? '' : relativeTime(a.activityMs ~/ 1000);
      final preview = agentMessagePreview(a.agent, groupTitles: groupTitles);
      final attention =
          state == MkState.needsYou ? a.agent.nextAttention : null;
      final detail = attention?.label ?? (preview.isNotEmpty ? preview : meta);
      final line = [
        if (time.isNotEmpty) time,
        if (detail.isNotEmpty) detail,
      ].join(' \u00b7 ');
      return MkIndexRow(
        key: rowKey,
        leading: agentFace(a.agent.id, 36),
        onLeadingTap: w.onOpenAgent == null || w.onOpenChat == null
            ? null
            : () => w.onOpenAgent!(a.agent),
        leadingLabel: '${a.agent.shortName} profile',
        title: a.agent.shortName,
        meta: line,
        // An idle mark draws nothing, so it keeps no slot: the preview
        // runs to the edge like a group row's.
        trailing: unread == 0 && state == MkState.idle
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: [
                if (unread > 0)
                  MkUnreadBadge(count: unread, badgeKey: unreadKey),
                if (unread > 0 && state != MkState.idle)
                  const SizedBox(width: 8),
                if (state != MkState.idle) MkStateMark(state, size: 20),
              ]),
        semanticLabel: [a.agent.shortName, status(a)].join(', '),
        onTap: () {
          if (attention != null && w.onOpenAttention != null) {
            w.onOpenAttention!(a.agent, attention);
          } else {
            open(a.agent);
          }
        },
        onLongPress: hold(a.agent),
      );
    }

    final f = _filter;
    final body = <Widget>[];
    final delegating = [
      for (final s in w.sessions)
        if (s.ownerAgentId == 'lead' &&
            s.workerAgentId != null &&
            !s.settled &&
            sessionBusy(s))
          s
    ];
    final hero =
        f == HomeFilter.all && delegating.isNotEmpty && w.onOpenLead != null;
    // The hero card is Lead's one surface on All; no second row or tile.
    bool listed(_HomeAgent a) => !(hero && a.agent.isLead);
    if (hero) {
      body.add(KeyedSubtree(
          key: const ValueKey('home-lead-card'),
          child: LeadHomeCard(
              running: delegating.length, onTap: () => w.onOpenLead!())));
    }
    // A whole-list empty state, centred in the space under the filters.
    Widget? empty = f == HomeFilter.needs && needsCount == 0
        ? const MkIndexEmpty(
            mood: EmptyMood.done,
            title: 'Nothing needs you',
            body: 'Questions and approvals will appear here.',
          )
        : null;
    if (f == HomeFilter.all || f == HomeFilter.needs) {
      if (pager.isNotEmpty) {
        body.add(const SizedBox(key: ValueKey('home-asks-gap'), height: 4));
        body.add(AskPager(key: const ValueKey('home-asks'), items: pager));
      }
      if (needsAgents.isNotEmpty) {
        body.add(
            const MkIndexLabel('Needs you', key: ValueKey('home-label-needs')));
        for (final a in needsAgents) {
          body.add(agentRow(a,
              rowKey: ValueKey('home-needs-${a.agent.id}'),
              meta: 'Needs you',
              state: MkState.needsYou,
              unread: unreadOf(a.agent),
              unreadKey: ValueKey('home-unread-${a.agent.id}')));
        }
      }
    }
    // Follow-ups live in the header (the list icon with its count).
    if (f == HomeFilter.all || f == HomeFilter.working) {
      final tiles = working.where(listed).toList();
      if (tiles.isNotEmpty) {
        body.add(
            const MkIndexLabel('Working', key: ValueKey('home-label-working')));
        final shown = _showAllWorking || f == HomeFilter.working
            ? tiles
            : tiles.take(4).toList();
        for (final a in shown) {
          body.add(agentRow(a,
              rowKey: ValueKey('home-working-${a.agent.id}'),
              meta: status(a),
              state: MkState.working,
              unread: a.agent.isLead ? 0 : unreadOf(a.agent)));
        }
        if (shown.length < tiles.length) {
          body.add(TextLink('Show ${tiles.length - shown.length} more',
              () => setState(() => _showAllWorking = true),
              key: const ValueKey('home-working-more')));
        }
      } else if (f == HomeFilter.working) {
        empty = const MkIndexEmpty(
            mood: EmptyMood.resting,
            title: 'No agents working',
            body: 'Agents show here while they work on something.');
      }
    }
    if (f == HomeFilter.pinned) {
      if (pinned.isEmpty) {
        empty = const MkIndexEmpty(
            title: 'Nothing pinned yet',
            body: 'Press and hold an agent to pin it here.');
      } else {
        body.add(MkIndexLabel('Pinned',
            count: pinned.length, key: const ValueKey('home-label-pinned')));
        for (final a in pinned) {
          body.add(agentRow(a,
              rowKey: ValueKey('home-pinned-${a.agent.id}'),
              meta: status(a),
              state: a.state == CrewState.working
                  ? MkState.working
                  : a.state == CrewState.needsYou
                      ? MkState.needsYou
                      : MkState.idle,
              unread: a.agent.isLead ? 0 : unreadOf(a.agent)));
        }
      }
    }
    if (f == HomeFilter.all) {
      // Agents first, then their groups in a section of their own.
      // Lead, when standing by, sits above the three most recent workers;
      // the rest expand in place, as Working does past its four tiles.
      final idleWorkers = recent.where((a) => !a.agent.isLead).toList();
      final shownWorkers =
          _showAllRecent ? idleWorkers : idleWorkers.take(3).toList();
      final shownRecent = [
        ...recent.where((a) => a.agent.isLead && listed(a)),
        ...shownWorkers,
      ];
      final rows = [
        for (final a in shownRecent)
          agentRow(a,
              rowKey: ValueKey('home-recent-${a.agent.id}'),
              meta: '',
              state: MkState.idle,
              unread: a.agent.isLead ? 0 : unreadOf(a.agent),
              unreadKey: ValueKey('home-unread-${a.agent.id}')),
      ];
      if (rows.isNotEmpty) {
        body.add(
            const MkIndexLabel('Agents', key: ValueKey('home-label-agents')));
        body.addAll(rows);
        if (shownWorkers.length < idleWorkers.length) {
          body.add(TextLink(
              'Show ${idleWorkers.length - shownWorkers.length} more',
              () => setState(() => _showAllRecent = true),
              key: const ValueKey('home-recent-more')));
        }
      }
      final groups = sortedGroups(w.groups);
      if (groups.isNotEmpty) {
        body.add(
            const MkIndexLabel('Groups', key: ValueKey('home-label-groups')));
        for (final g in groups) {
          final n = g.members.length;
          final line = groupRowLine(g, (id) => names[id] ?? agentIdTitle(id));
          final at = groupActivityAt(g);
          final ago =
              at == null ? '' : relativeTime(at.millisecondsSinceEpoch ~/ 1000);
          body.add(MkIndexRow(
            key: ValueKey('home-group-${g.id}'),
            leading: GroupGlyph(size: 36, ids: g.faceIds, count: n),
            title: g.title.isEmpty ? 'Group' : g.title,
            meta: [
              if (ago.isNotEmpty) ago,
              if (line.text.isNotEmpty) line.text,
            ].join(' \u00b7 '),
            trailing: g.unread > 0
                ? MkUnreadBadge(
                    count: g.unread, badgeKey: ValueKey('group-unread-${g.id}'))
                : null,
            semanticLabel:
                '${g.title.isEmpty ? 'Group' : g.title}, ${g.unread} unread',
            onTap: w.onOpenGroup == null ? null : () => w.onOpenGroup!(g),
          ));
        }
      }
    }

    return root(
        CustomScrollView(slivers: [
          SliverList(
            delegate: SliverChildListDelegate([
              SmoothSlot(child: w.offline),
              // Board: the shared filter group, counts on Working and Needs you.
              MkFilterGroup<HomeFilter>(
                padding: MK.filterPad,
                options: [
                  const MkFilter(HomeFilter.all, 'All'),
                  MkFilter(HomeFilter.working, 'Working',
                      count: working.isEmpty ? null : working.length),
                  MkFilter(HomeFilter.needs, 'Needs you',
                      count: needsCount == 0 ? null : needsCount),
                  const MkFilter(HomeFilter.pinned, 'Pinned'),
                ],
                selected: f,
                onSelect: (v) => setState(() => _filter = v),
              ),
              // Asks, rows and sections come and go with an ease, and the
              // rows under them slide, instead of the list jumping. A new
              // filter is a new list, so it swaps without the ease.
              MotionColumn(key: ValueKey(f), children: body),
            ]),
          ),
          if (empty != null)
            MkFillEmpty(child: empty)
          else
            SliverToBoxAdapter(
                child: SizedBox(
                    height: w.onOpenLead != null
                        ? MkIndexComposer.clearance(context)
                        : MK.bottomClearance(context) + 16)),
        ]),
        composer: true);
  }
}
