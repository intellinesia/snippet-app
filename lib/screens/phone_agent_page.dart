import 'dart:async';

import 'package:flutter/material.dart';

import '../agent_directory.dart' show coordinationAgentsSwrKey;
import '../api.dart';
import '../glass.dart' show StatusInset;
import '../mobile_kit.dart';
import '../models.dart';
import '../motion_routes.dart' show AppPageRoute;
import 'lead/coordination_agent_detail.dart';
import 'session_list_row.dart' show sessionNeedsYou;
import 'shell_nav.dart' show sessionBusy;

/// Phone agent page: the conversation itself. Tapping an agent anywhere goes
/// straight to its chat; who it is and its settings live behind the chat's
/// header, on the agent info page.
class PhoneAgentPage extends StatelessWidget {
  const PhoneAgentPage({
    super.key,
    required this.agent,
    required this.client,
    required this.onClose,
    this.chatFocusEventId,
  });

  final CoordinationAgent agent;
  final DaemonClient client;
  final VoidCallback onClose;
  final String? chatFocusEventId;

  @override
  Widget build(BuildContext context) => StatusInset.reclaim(
        context,
        CoordinationAgentDetail(
          key: const ValueKey('agent-detail'),
          agent: agent,
          client: client,
          embedded: false,
          focusEventId: chatFocusEventId,
          onClose: onClose,
        ),
      );
}

/// The one-word state a session row and the status line carry.
String sessionStateWord(SessionInfo s) {
  if (sessionNeedsYou(s)) return 'Needs you';
  if (!s.settled && sessionBusy(s)) return 'Working';
  if (s.settled) return 'Completed';
  return 'Idle';
}

/// Kit state mark for a session row: amber dot, morph, or a tick.
Widget sessionStateMark(SessionInfo s, {double size = 22}) =>
    switch (sessionStateWord(s)) {
      'Needs you' => MkStateMark(MkState.needsYou, size: size),
      'Working' => MkStateMark(MkState.working, size: size),
      _ => MkStateMark(MkState.done, size: size),
    };

String shortPath(String p) =>
    p.replaceFirst(RegExp(r'^/(home|Users)/[^/]+'), '~');

/// Opens an agent's conversation over the current screen.
Future<void> openPhoneAgentChat(
    BuildContext context, DaemonClient client, String agentId,
    {String? focusEventId, List<CoordinationAgent>? knownAgents}) async {
  CoordinationAgent? find(List<CoordinationAgent>? xs) =>
      xs?.where((x) => x.id == agentId).firstOrNull;
  var agent = find(knownAgents) ??
      find(client.swr.entry<List<CoordinationAgent>>(coordinationAgentsSwrKey).data);
  try {
    agent ??= find(await client.coordinationAgents());
  } catch (_) {}
  if (agent == null || !context.mounted) return;
  final a = agent;
  await Navigator.of(context).push<void>(AppPageRoute<void>(
    grow: true,
    builder: (page) => PhoneAgentPage(
      agent: a,
      client: client,
      chatFocusEventId: focusEventId,
      onClose: () => Navigator.of(page).pop(),
    ),
  ));
}
