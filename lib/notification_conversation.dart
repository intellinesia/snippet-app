import 'dart:async';

import 'package:flutter/material.dart';
import 'api.dart';
import 'models.dart';
import 'screens/agent_messaging.dart';
import 'screens/group_messaging.dart' show openGroupThread;
import 'screens/phone_agent_page.dart' show openPhoneAgentChat;

Future<bool> openNotificationConversation(
  BuildContext context,
  DaemonClient client,
  String threadId, {
  String? focusEventId,
  bool directViaProfile = false,
  List<GroupSummary> knownGroups = const [],
  List<CoordinationAgent>? knownAgents,
  Future<List<DirectThreadSummary>>? knownDirects,
}) async {
  // Only exact matches can bypass the live lookup. Archived rooms and new
  // conversations may not be present in the calling screen's lists.
  if (threadId.startsWith('group:')) {
    final id = threadId.substring('group:'.length);
    GroupSummary? match(List<GroupSummary> groups) =>
        groups.where((g) => g.id == id || g.id == threadId).firstOrNull;
    final group = match(knownGroups) ?? match(await client.groupsIncludingArchived());
    if (group == null || !context.mounted) return false;
    openGroupThread(context,
        client: client, group: group, focusEventId: focusEventId);
    return true;
  }
  DirectThreadSummary? match(List<DirectThreadSummary> threads) => threads
      .where((t) => t.threadId == threadId && t.peerKind == 'agent')
      .firstOrNull;
  final cached = knownDirects == null ? null : match(await knownDirects);
  if (!context.mounted) return false;
  final thread = cached ?? match(await client.directThreads());
  if (thread == null || !context.mounted) return false;
  if (directViaProfile) {
    unawaited(openPhoneAgentChat(context, client, thread.peerId,
        focusEventId: focusEventId, knownAgents: knownAgents));
  } else {
    openAgentThread(context,
        client: client,
        agentId: thread.peerId,
        agentName: thread.title,
        initialUnread: thread.unread,
        focusEventId: focusEventId);
  }
  return true;
}

/// Reopens a conversation tab saved by its panel id: `group:<group id>` for a
/// group, otherwise the agent id of a direct chat.
Future<bool> reopenConversation(BuildContext context, DaemonClient client,
    String panelId, String title) async {
  if (panelId.startsWith('group:')) {
    return openNotificationConversation(context, client, panelId);
  }
  openAgentThread(context, client: client, agentId: panelId, agentName: title);
  return true;
}
