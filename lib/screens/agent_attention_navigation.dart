import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../mobile_kit.dart';
import '../motion_routes.dart';
import '../notification_conversation.dart';
import '../platform.dart';
import '../widgets.dart';
import 'open_threads_screen.dart';
import 'tasks/task_common.dart';

Future<void> openAgentAttentionList(
  BuildContext context,
  DaemonClient client,
  CoordinationAgent agent, {
  required Iterable<SessionInfo> sessions,
  required void Function(SessionInfo)? onSession,
  required VoidCallback onFallback,
}) async {
  final items = agent.externalAttention ?? const <AgentAttentionItem>[];
  if (items.isEmpty) {
    onFallback();
    return;
  }
  final picked = items.length == 1
      ? items.single
      : await showAppSheet<AgentAttentionItem>(
          context,
          title: 'Needs you',
          subtitle: agent.humanName,
          child: Builder(
            builder: (sheetContext) => MkGroup(
              flush: true,
              children: [
                for (final (index, item) in items.indexed)
                  MkGroupRow(
                    label: item.label,
                    subtitle:
                        sessions
                            .where((session) => session.id == item.sessionId)
                            .firstOrNull
                            ?.title ??
                        '${index + 1} of ${items.length}',
                    onTap: () => Navigator.of(sheetContext).pop(item),
                  ),
              ],
            ),
          ),
        );
  if (picked != null && context.mounted) {
    await openAgentAttention(
      context,
      client,
      agent,
      picked,
      sessions: sessions,
      onSession: onSession,
      onFallback: onFallback,
    );
  }
}

/// Open the exact evidence the daemon says is pending; never substitute
/// an unrelated recent message just because it belongs to the same agent.
Future<void> openAgentAttention(
  BuildContext context,
  DaemonClient client,
  CoordinationAgent agent,
  AgentAttentionItem item, {
  required Iterable<SessionInfo> sessions,
  required void Function(SessionInfo)? onSession,
  required VoidCallback onFallback,
}) async {
  if (item.kind == 'task_review' && item.taskId != null) {
    openTaskDetail(context, client, item.taskId!);
    return;
  }
  if (item.threadId != null && item.eventId != null) {
    try {
      if (await openNotificationConversation(
        context,
        client,
        item.threadId!,
        focusEventId: item.eventId,
        directViaProfile: kMobile,
      )) {
        return;
      }
    } catch (_) {
      // Report the unresolved destination instead of quietly opening another ask.
    }
    if (!context.mounted) return;
    if (item.kind != 'loose_end') {
      toast(context, "Can't open that question");
      return;
    }
  }
  if (item.kind == 'loose_end') {
    Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (_) => OpenThreadsScreen(client: client, owner: agent.id),
      ),
    );
    return;
  }
  final session = sessions.where((s) => s.id == item.sessionId).firstOrNull;
  if (session != null && onSession != null) {
    onSession(session);
    return;
  }
  onFallback();
}
