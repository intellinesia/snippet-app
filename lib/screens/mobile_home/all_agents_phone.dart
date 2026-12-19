import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../chat/signal_row.dart' show profileMeta;
import '../../crew_status.dart';
import '../../markdown_preview.dart' show markdownPreviewSpan;
import '../../mobile_kit.dart';
import 'agent_pin_sheet.dart';
import '../../mochi.dart';
import '../../models.dart';
import '../../tap_detector.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../agent_card.dart' show agentMessagePreview;
import '../agent_attention_navigation.dart';
import '../group_messaging.dart' show openGroupThread;
import '../shell_nav.dart' show sessionBusy;
import 'agents_home.dart';
import 'collapsing_root.dart';
import 'home_data.dart';

enum AllFilter { all, working, idle, asking }

/// All agents (HM-04): a pushed page with back, state chips, full-bleed rows.
class QuietAgentsScreen extends StatefulWidget {
  const QuietAgentsScreen({
    super.key,
    required this.client,
    required this.agents,
    required this.sessions,
    required this.onOpenAgent,
    required this.onOpenLead,
    this.onOpenSession,
    this.onBack,
    this.groups,
    this.initialGroups = false,
  });

  final void Function(SessionInfo s)? onOpenSession;
  final DaemonClient client;
  final List<CoordinationAgent> agents;
  final List<SessionInfo> sessions;
  final void Function(CoordinationAgent a) onOpenAgent;
  final VoidCallback onOpenLead;
  final VoidCallback? onBack;

  /// Groups to show; when null they are fetched from the client.
  final List<GroupSummary>? groups;
  final bool initialGroups;

  @override
  State<QuietAgentsScreen> createState() => _QuietAgentsScreenState();
}

class _Line {
  _Line(this.agent, this.state, this.line, this.model);
  final CoordinationAgent agent;
  final CrewState state;
  final String line, model;
}

class _QuietAgentsScreenState extends State<QuietAgentsScreen> {
  List<GroupSummary> _groups = const [];
  Map<String, InferenceProfile> _profiles = const {};
  final _q = TextEditingController();
  AllFilter _filter = AllFilter.all;
  bool _groupsSegment = false;
  bool _searching = false;
  bool _expanded = false;

  static const _fold = 8;

  @override
  void initState() {
    super.initState();
    _groupsSegment = widget.initialGroups;
    if (widget.groups != null) {
      _groups = widget.groups!;
    } else {
      widget.client.groups().then((g) {
        if (mounted) setState(() => _groups = g);
      }).catchError((_) {});
    }
    widget.client.getConfig().then((cfg) {
      if (mounted) {
        setState(() => _profiles = {for (final p in cfg.profiles) p.name: p});
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim().toLowerCase();
    final rows = agentRows(widget.agents, widget.sessions);
    final groupTitles = {for (final g in _groups) g.id: g.title};
    String preview(CoordinationAgent a, String fallback) {
      final line = agentMessagePreview(a, groupTitles: groupTitles);
      return line.isEmpty ? fallback : line;
    }

    final lead = widget.agents.where((a) => a.isLead).firstOrNull;
    String model(CoordinationAgent a) =>
        profileMeta(_profiles, a.deskProfile ?? a.profile).label.toLowerCase();
    final leadBusy = lead != null &&
        widget.sessions.any(
            (s) => s.displayAgentId == 'lead' && !s.settled && sessionBusy(s));
    final everyone = <_Line>[
      for (final r in [...rows.needs, ...rows.working, ...rows.asleep])
        _Line(r.agent, r.state, preview(r.agent, r.line), model(r.agent)),
      if (lead != null)
        _Line(
            lead,
            leadBusy ? CrewState.working : CrewState.standingBy,
            preview(lead, lead.lastMessage?.text ?? 'Orchestrator'),
            model(lead)),
    ];
    int n(CrewState s) => everyone.where((l) => l.state == s).length;
    final working = n(CrewState.working),
        idle = n(CrewState.standingBy),
        asking = n(CrewState.needsYou);
    final groups = sortedGroups(_groups);
    final shownAgents = [
      for (final l in everyone)
        if ((q.isEmpty || l.agent.displayName.toLowerCase().contains(q)) &&
            switch (_filter) {
              AllFilter.all => true,
              AllFilter.working => l.state == CrewState.working,
              AllFilter.idle => l.state == CrewState.standingBy,
              AllFilter.asking => l.state == CrewState.needsYou,
            })
          l
    ];
    final shownGroups = [
      for (final g in groups)
        if (q.isEmpty || g.title.toLowerCase().contains(q)) g
    ];
    final a = kAndroidLook;
    final Widget chips = _groupsSegment
        ? MkFilterGroup<bool>(
            padding: MK.filterPad,
            options: [
              const MkFilter(false, 'Agents'),
              MkFilter(true, 'Groups', count: groups.length),
            ],
            selected: true,
            onSelect: (v) => setState(() => _groupsSegment = v),
          )
        : MkFilterGroup<AllFilter>(
            padding: MK.filterPad,
            options: [
              MkFilter(AllFilter.all, 'All', count: everyone.length),
              MkFilter(AllFilter.working, 'Working', count: working),
              MkFilter(AllFilter.idle, 'Idle', count: idle),
              MkFilter(AllFilter.asking, 'Needs you', count: asking),
            ],
            selected: _filter,
            onSelect: (f) => setState(() => _filter = f),
          );
    final children = <Widget>[
      if (!_searching) chips,
    ];
    Widget? empty;
    void clear() => setState(_q.clear);

    if (_groupsSegment) {
      if (shownGroups.isEmpty) {
        empty = q.isNotEmpty
            ? MkSearchEmpty(query: _q.text, scope: 'Groups', onClear: clear)
            : const EmptyState(
                title: 'No groups yet',
                body: 'Groups appear here when agents work together.',
                mood: EmptyMood.fresh);
      }
      final workingIds = {
        for (final l in everyone)
          if (l.state == CrewState.working) l.agent.id
      };
      if (shownGroups.isNotEmpty) {
        children.add(const SizedBox(height: 8));
        children.add(MkList(children: [
          for (var i = 0; i < shownGroups.length; i++)
            () {
              final g = shownGroups[i];
              final members = g.members.length;
              final active =
                  g.members.where((m) => workingIds.contains(m.id)).length;
              final at = groupActivityAt(g);
              final roster =
                  '$members ${members == 1 ? 'member' : 'members'}, $active active';
              return MkRow(
                title: g.title.isEmpty ? 'Group' : g.title,
                leading: groupMark(40, radius: 14),
                time: at == null
                    ? null
                    : relativeTime(at.millisecondsSinceEpoch ~/ 1000),
                subtitle: (g.preview ?? '').isEmpty ? roster : g.preview,
                divider: i < shownGroups.length - 1,
                onTap: () =>
                    openGroupThread(context, client: widget.client, group: g),
              );
            }(),
        ]));
      }
    } else {
      if (shownAgents.isNotEmpty) children.add(const MkSection('Agents'));
      if (shownAgents.isEmpty) {
        empty = q.isNotEmpty
            ? MkSearchEmpty(
                query: _q.text,
                scope: switch (_filter) {
                  AllFilter.all => null,
                  AllFilter.working => 'Working',
                  AllFilter.idle => 'Idle',
                  AllFilter.asking => 'Needs you',
                },
                onClear: clear)
            : switch (_filter) {
                AllFilter.working => const EmptyState(
                    title: 'No agents working',
                    body: 'Agents show here while they work on something.',
                    mood: EmptyMood.resting),
                AllFilter.asking => const EmptyState(
                    title: 'Nothing needs you',
                    body: 'Questions and approvals will appear here.',
                    mood: EmptyMood.done),
                AllFilter.idle => const EmptyState(
                    title: 'No idle agents',
                    body: 'Every agent is busy or waiting on you.',
                    mood: EmptyMood.resting),
                AllFilter.all => const EmptyState(
                    title: 'No agents yet',
                    body: 'Create one to start delegating work.'),
              };
      }
      final folded = !_expanded && q.isEmpty && shownAgents.length > _fold + 1;
      final visible = folded ? shownAgents.take(_fold).toList() : shownAgents;
      if (visible.isNotEmpty) {
        children.add(MkList(children: [
          for (var i = 0; i < visible.length; i++)
            () {
              final l = visible[i];
              final busy = l.state == CrewState.working;
              final ask = l.state == CrewState.needsYou;
              final sub = [
                if (l.model.isNotEmpty) l.model,
                if (l.line.isNotEmpty) l.line
              ].join(' · ');
              return MkRow(
                title: l.agent.shortName,
                leading: AgentMochi(l.agent.id, size: 40),
                subtitleWidget: sub.isEmpty
                    ? null
                    : Text.rich(markdownPreviewSpan(sub, mkRowSub()),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: ask
                    ? const MkStateMark(MkState.needsYou)
                    : busy
                        ? const MkStateMark(MkState.working)
                        : null,
                divider: i < visible.length - 1 || folded,
                onTap: () {
                  void openAgent() => l.agent.isLead
                      ? widget.onOpenLead()
                      : widget.onOpenAgent(l.agent);
                  if (ask && l.agent.nextAttention != null) {
                    unawaited(openAgentAttentionList(
                        context, widget.client, l.agent,
                        sessions: widget.sessions,
                        onSession: widget.onOpenSession,
                        onFallback: openAgent));
                  } else {
                    openAgent();
                  }
                },
                onLongPress: () => showAgentPinSheet(context, l.agent,
                    host: widget.client.baseUrl),
              );
            }(),
        ]));
      }
      if (folded) {
        children.add(_Fold('Show ${shownAgents.length - _fold} more',
            () => setState(() => _expanded = true)));
      }
    }
    return CollapsingRoot(
      title: 'All agents',
      searchBar: _searching
          ? MkSearchBar(
              controller: _q,
              hint: 'Search agents and groups',
              onChanged: (_) => setState(() {}),
              onClose: () => setState(() {
                    _searching = false;
                    _q.clear();
                  }))
          : null,
      searchContext: chips,
      leading: MkIconButton(
          icon: a ? 'arrow-left' : 'chevron-left',
          label: 'Back',
          onTap: widget.onBack ?? () => Navigator.maybePop(context)),
      actions: [
        MkIconButton(
            icon: 'users',
            label: 'Groups',
            bare: !a,
            onTap: () => setState(() => _groupsSegment = !_groupsSegment)),
        MkIconButton(
            icon: 'search',
            label: 'Search',
            bare: !a,
            onTap: () => setState(() => _searching = true)),
      ],
      child: MkScrollList(empty: empty, children: children),
    );
  }
}

class _Fold extends StatelessWidget {
  const _Fold(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: kAndroidLook ? 28 : MK.gutter),
              child: Row(children: [
                Text(label,
                    style: sans(14, weight: W.label, color: AppColors.fg3)),
                const SizedBox(width: 6),
                AppIcon('chevron-down', size: 16, color: AppColors.fg3),
              ]),
            ),
          ),
        ),
      );
}
