import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'agents_sidebar_panel.dart';

/// Desktop roster tab: every agent and group, with the same live state rows
/// the sidebar shows.
class AllAgentsView extends StatefulWidget {
  const AllAgentsView({
    super.key,
    required this.client,
    required this.sessions,
    required this.onOpenAgent,
    required this.onOpenSession,
    this.lead,
    this.onOpenLead,
  });

  final SessionInfo? lead;
  final VoidCallback? onOpenLead;

  final DaemonClient client;
  final List<SessionInfo> sessions;
  final void Function(CoordinationAgent agent) onOpenAgent;
  final void Function(SessionInfo session) onOpenSession;

  @override
  State<AllAgentsView> createState() => _AllAgentsViewState();
}

class _AllAgentsViewState extends State<AllAgentsView> {
  late final _groupsEntry =
      widget.client.swr.entry<List<GroupSummary>>('groups-all-agents');
  int? _agentCount;
  int? _groupCount;
  var _seedAgentCountPending = true;

  @override
  void initState() {
    super.initState();
    _groupCount = _groupsEntry.data?.length;
    _groupsEntry.addListener(_onGroupsChanged);
  }

  @override
  void dispose() {
    _groupsEntry.removeListener(_onGroupsChanged);
    super.dispose();
  }

  void _onGroupsChanged() {
    final next = _groupsEntry.data?.length;
    if (!mounted || next == _groupCount) return;
    setState(() => _groupCount = next);
  }

  void _onAgentCountChanged(int count) {
    final seeded = _seedAgentCountPending;
    _seedAgentCountPending = false;
    if (seeded && count == 0) return;
    if (!mounted || count == _agentCount) return;
    setState(() => _agentCount = count);
  }

  String? get _subtitle {
    if (_agentCount == null && _groupCount == null) return null;
    final agents = _agentCount ?? 0;
    final groups = _groupCount ?? 0;
    return '$agents ${agents == 1 ? 'agent' : 'agents'} · '
        '$groups ${groups == 1 ? 'group' : 'groups'}';
  }

  Widget _list({required bool tabRoot}) {
    final list = ListView(
      padding: tabRoot
          ? const EdgeInsets.fromLTRB(24, 0, 24, 24)
          : EdgeInsets.fromLTRB(S.s16, S.s24, S.s16, S.s24),
      children: [
        if (!tabRoot)
          Padding(
            padding: EdgeInsets.only(left: S.s8, bottom: S.s16),
            child: Text('All agents and groups',
                style: sans(20,
                    height: 28 / 20,
                    weight: W.strong,
                    color: AppColors.fg1)),
          ),
        AgentsSidebarPanel(
          key: const ValueKey('all-agents-list'),
          embedded: true,
          client: widget.client,
          groupsKey: 'groups-all-agents',
          sessions: widget.sessions,
          lead: widget.lead,
          onOpenLead: widget.onOpenLead,
          onOpenAgent: widget.onOpenAgent,
          onOpenSession: widget.onOpenSession,
          onAgentCountChanged: _onAgentCountChanged,
        ),
      ],
    );
    if (tabRoot) return list;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: list,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabRoot = !kMobile && ShellPanelRoot.isRoot(context);
    if (!tabRoot) {
      return ColoredBox(
          color: AppColors.panelBg, child: _list(tabRoot: false));
    }
    return ColoredBox(
      color: AppColors.panelBg,
      child: Column(children: [
        DeskTabHeader(title: 'All agents and groups', subtitle: _subtitle),
        Expanded(child: _list(tabRoot: true)),
      ]),
    );
  }
}
