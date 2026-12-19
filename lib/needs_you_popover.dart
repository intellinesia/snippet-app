import 'package:flutter/material.dart';

import 'api.dart';
import 'crew_status.dart';
import 'mochi.dart';
import 'models.dart';
import 'notification_text.dart';
import 'screens/session_list_row.dart' show sessionNeedsYou;
import 'session_quick_send.dart';
import 'theme.dart';
import 'widgets.dart';

/// Opens, above the sidebar's amber dot, everything that waits on you:
/// each ask with who it is from, what it asks, and its actions right there.
Future<void> showNeedsYouPopover(
  BuildContext anchor, {
  required DaemonClient client,
  required List<SessionInfo> sessions,
  required List<CoordinationAgent> agents,
  required void Function(SessionInfo) onOpenSession,
  required void Function(CoordinationAgent, AgentAttentionItem?) onOpenAgent,
}) =>
    showAnchoredPanel<void>(
      anchor,
      width: 380,
      maxHeight: 520,
      above: true,
      child: NeedsYouList(
        client: client,
        sessions: sessions,
        agents: agents,
        onOpenSession: onOpenSession,
        onOpenAgent: onOpenAgent,
      ),
    );

/// The list inside the popover. The same sessions and agents the dot counts.
class NeedsYouList extends StatelessWidget {
  const NeedsYouList({
    super.key,
    required this.client,
    required this.sessions,
    required this.agents,
    required this.onOpenSession,
    required this.onOpenAgent,
  });

  final DaemonClient client;
  final List<SessionInfo> sessions;
  final List<CoordinationAgent> agents;
  final void Function(SessionInfo) onOpenSession;
  final void Function(CoordinationAgent, AgentAttentionItem?) onOpenAgent;

  void _close(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).maybePop();

  @override
  Widget build(BuildContext context) {
    final waiting = [
      for (final s in sessions)
        if (sessionNeedsYou(s)) s
    ]..sort((a, b) => b.lastActive.compareTo(a.lastActive));
    final owners = {
      for (final s in waiting)
        if (crewOwner(s) != null) crewOwner(s)!
    };
    final byId = {for (final a in agents) a.id: a};
    final asking = [
      for (final a in agents)
        if (a.needsYouCount > 0 && !owners.contains(a.id)) a
    ];
    final count = waiting.length + asking.length;
    String nameFor(SessionInfo s) {
      final owner = crewOwner(s) ?? s.displayAgentId;
      final agent = owner == null ? null : byId[owner];
      if (agent != null) return agent.humanName;
      return owner == null || owner.isEmpty ? 'Snippet' : _title(owner);
    }

    final rows = <Widget>[
      for (final s in waiting)
        _SessionAsk(
          key: ValueKey('needs-you-session-${s.id}'),
          session: s,
          name: nameFor(s),
          client: client,
          onOpen: () {
            _close(context);
            onOpenSession(s);
          },
        ),
      for (final a in asking)
        _AgentAsk(
          key: ValueKey('needs-you-agent-${a.id}'),
          agent: a,
          onOpen: (item) {
            _close(context);
            onOpenAgent(a, item);
          },
        ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(children: [
            Container(
              width: 6,
              height: 6,
              decoration:
                  BoxDecoration(color: AppColors.run, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                count == 0
                    ? 'Nothing needs you'
                    : count == 1
                        ? '1 thing needs you'
                        : '$count things need you',
                style: sans(13, weight: W.label, color: AppColors.fg1),
              ),
            ),
          ]),
        ),
        Flexible(
          child: rows.isEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Text('You are all caught up.',
                      style: sans(12.5, color: AppColors.fg3)),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Container(
                        height: AppColors.hairline, color: AppColors.paneLine),
                  ),
                  itemBuilder: (_, i) => rows[i],
                ),
        ),
      ],
    );
  }
}

String _title(String id) =>
    id.isEmpty ? id : id[0].toUpperCase() + id.substring(1).replaceAll('-', ' ');

/// Who is asking: the agent's tile, its name, where, and when.
class _AskHead extends StatelessWidget {
  const _AskHead(
      {required this.agentId, required this.name, this.where, this.when});

  final String agentId;
  final String name;
  final String? where;
  final String? when;

  @override
  Widget build(BuildContext context) => Row(children: [
        AgentMochi(agentId.isEmpty ? 'snippet' : agentId, size: 22),
        const SizedBox(width: 8),
        Flexible(
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(12.5, weight: W.label, color: AppColors.fg1)),
        ),
        if (where != null && where!.isNotEmpty) ...[
          Text('  ·  ', style: sans(12, color: AppColors.fg3)),
          Expanded(
            child: Text(where!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(12, color: AppColors.fg3)),
          ),
        ] else
          const Spacer(),
        if (when != null && when!.isNotEmpty) ...[
          const SizedBox(width: 8),
          Text(when!, style: sans(11.5, color: AppColors.fg3, tabular: true)),
        ],
      ]);
}

/// A session waiting on an approval or an answer, with the buttons for it.
class _SessionAsk extends StatefulWidget {
  const _SessionAsk({
    super.key,
    required this.session,
    required this.name,
    required this.client,
    required this.onOpen,
  });

  final SessionInfo session;
  final String name;
  final DaemonClient client;
  final VoidCallback onOpen;

  @override
  State<_SessionAsk> createState() => _SessionAskState();
}

class _SessionAskState extends State<_SessionAsk> {
  String? _pressed;
  String? _done;

  Map<String, dynamic> get _attention =>
      widget.session.attention ?? const <String, dynamic>{};

  Future<void> _send(String key, QuickAction action, String outcome) async {
    if (_pressed != null) return;
    setState(() => _pressed = key);
    final ok = await quickSend(
        client: widget.client, session: widget.session.id, action: action);
    if (!mounted) return;
    setState(() {
      _pressed = null;
      if (ok) _done = outcome;
    });
    if (!ok) toast(context, 'Could not reach the session', danger: true);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final a = _attention;
    final type = '${a['type'] ?? ''}'.toLowerCase();
    final approval = approvalOf(a);
    final choices = answerChoices(a);
    final text = '${a['text'] ?? ''}'.trim();
    final String headline;
    String? code;
    if (approval != null) {
      headline = approval.headline('${a['tool'] ?? ''}');
      final shown = approval.shownCommand.trim();
      code = shown.isEmpty ? null : shown;
    } else if (type == 'question') {
      headline = text.isEmpty ? 'Has a question for you' : text;
    } else {
      headline = text.isEmpty ? 'Waiting for you' : text;
    }
    final when = s.lastActive > 0 ? relativeTime(s.lastActive) : null;

    final List<Widget> actions;
    if (_done != null) {
      actions = [
        AppIcon('check', size: 13, color: AppColors.ok),
        const SizedBox(width: 6),
        Text(_done!, style: sans(12.5, color: AppColors.fg2)),
        const Spacer(),
        _open(),
      ];
    } else if (approval != null) {
      actions = [
        Btn('Approve',
            key: const ValueKey('needs-you-approve'),
            small: true,
            busy: _pressed == 'approve',
            onTap: () => _send(
                'approve', const QuickApprove(via: 'popover'), 'Approved')),
        const SizedBox(width: 6),
        Btn('Deny',
            key: const ValueKey('needs-you-deny'),
            small: true,
            variant: BtnVariant.surface,
            busy: _pressed == 'deny',
            onTap: () =>
                _send('deny', const QuickDeny(via: 'popover'), 'Denied')),
        const Spacer(),
        _open(),
      ];
    } else if (type == 'question' &&
        choices.isNotEmpty &&
        choices.length <= maxChoiceButtons &&
        a['more'] is! int) {
      actions = [
        Expanded(
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (i, c) in choices.indexed)
              Btn(c.$1,
                  key: ValueKey('needs-you-answer-$i'),
                  small: true,
                  variant: BtnVariant.surface,
                  busy: _pressed == 'answer-$i',
                  onTap: () => _send(
                      'answer-$i',
                      QuickAnswer(answerText(a, choiceAnswer(c)),
                          via: 'popover'),
                      'Answered: ${c.$1}')),
          ]),
        ),
        const SizedBox(width: 6),
        _open(),
      ];
    } else {
      actions = [
        const Spacer(),
        Btn(type == 'question' ? 'Answer' : 'Open',
            key: const ValueKey('needs-you-open'),
            small: true,
            variant: BtnVariant.surface,
            onTap: widget.onOpen),
      ];
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AskHead(
              agentId: crewOwner(s) ?? s.displayAgentId ?? 'snippet',
              name: widget.name,
              where: s.title,
              when: when),
          const SizedBox(height: 8),
          Text(headline,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: sans(13, height: 18 / 13, color: AppColors.fg1)),
          if (code != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(R.of(6)),
              ),
              child: Text(code,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: mono(11.5, color: AppColors.fg2)),
            ),
          ],
          const SizedBox(height: 10),
          Row(children: actions),
        ],
      ),
    );
  }

  Widget _open() => Btn('Open',
      key: const ValueKey('needs-you-open'),
      small: true,
      variant: BtnVariant.ghost,
      onTap: widget.onOpen);
}

/// An agent with open asks of its own (reviews, desk questions): each one
/// named, with a way to open it.
class _AgentAsk extends StatelessWidget {
  const _AgentAsk({super.key, required this.agent, required this.onOpen});

  final CoordinationAgent agent;
  final void Function(AgentAttentionItem?) onOpen;

  @override
  Widget build(BuildContext context) {
    final items = agent.externalAttention?.toList() ?? const [];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AskHead(agentId: agent.id, name: agent.humanName),
          const SizedBox(height: 6),
          if (items.isEmpty)
            Row(children: [
              Expanded(
                child: Text('Needs you',
                    style: sans(13, color: AppColors.fg1)),
              ),
              Btn('Open',
                  key: const ValueKey('needs-you-open'),
                  small: true,
                  variant: BtnVariant.surface,
                  onTap: () => onOpen(null)),
            ])
          else
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  Expanded(
                    child: Text(item.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13, color: AppColors.fg1)),
                  ),
                  const SizedBox(width: 8),
                  Btn('Open',
                      key: const ValueKey('needs-you-open'),
                      small: true,
                      variant: BtnVariant.surface,
                      onTap: () => onOpen(item)),
                ]),
              ),
        ],
      ),
    );
  }
}
