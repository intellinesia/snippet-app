import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';
import 'swr.dart';

/// Shared SWR key for the coordination-agent directory.
///
/// Every Agents surface watches this one entry, so an agent built anywhere in
/// the app appears everywhere the moment the build completes. The entry is per
/// [DaemonClient], and therefore per daemon.
const coordinationAgentsSwrKey = 'coordination-agents';

/// Watch the live coordination-agent directory.
///
/// SWR already refreshes on cold start, app resume and socket reconnect. Agent
/// build completion is asynchronous, so creation flows additionally use
/// [awaitAgentBuild] below. Revalidate pending evidence for follow-ups, asks
/// and review transitions, not ephemeral typing or tool presence frames.
Swr<List<CoordinationAgent>> watchCoordinationAgents(
  DaemonClient client, {
  VoidCallback? onChange,
}) =>
    Swr<List<CoordinationAgent>>(
      client: client,
      key: coordinationAgentsSwrKey,
      fetch: client.coordinationAgents,
      revalidateOn: _attentionChanged,
      // Resume must never be skipped: closing and reopening the app is the
      // recovery path for an agent that finished building while it was away.
      dedupe: Duration.zero,
      onChange: onChange,
    );

bool _attentionChanged(Map<String, dynamic> frame) {
  final kind = frame['kind'];
  if (const {'open_thread', 'agent_attention', 'waiting', 'running',
    'idle', 'done', 'error'}.contains(kind)) {
    return true;
  }
  if (kind != 'coordination_event') return false;
  final event = frame['event'];
  if (event is! Map) return false;
  final type = event['event_type'];
  if (const {'task.in_review', 'task.reported', 'task.verdict',
    'task.report_superseded', 'task.state_updated', 'task.updated'
  }.contains(type)) {
    return true;
  }
  final payload = event['payload'];
  if (payload is! Map) return false;
  // A question, answer, or reaction can open or clear a pending desk ask.
  if (type == 'direct_message.sent' || type == 'group.message') {
    return event['actor_kind'] == 'human' ||
        payload.containsKey('question') ||
        payload.containsKey('open_ask') || payload['kind'] == 'question';
  }
  return false;
}

/// Force the shared directory to revalidate now.
Future<void> refreshCoordinationAgents(DaemonClient client) => client.swr
    .entry<List<CoordinationAgent>>(coordinationAgentsSwrKey)
    .revalidate(client.coordinationAgents, force: true);

/// Wait for an asynchronous agent-build task to finish, then refresh the
/// shared directory. Returns true when the task reached a terminal state.
///
/// `POST /agents/build` returns the build task id immediately; registration
/// happens later inside Lead's build run. Polling `/agents` blindly cannot tell
/// a still-running build apart from a stale list, especially when the cached
/// list is empty, so completion follows the task itself.
Future<bool> awaitAgentBuild(
  DaemonClient client,
  String buildId, {
  Duration interval = const Duration(seconds: 3),
  Duration timeout = const Duration(minutes: 10),
  Future<void> Function(Duration delay)? pause,
}) async {
  if (buildId.trim().isEmpty) return false;
  final wait = pause ?? (d) => Future<void>.delayed(d);
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await wait(interval);
    try {
      final task = await client.getTask(buildId);
      if (!task.status.isTerminal) continue;
      await refreshCoordinationAgents(client);
      return true;
    } catch (_) {
      // The task row can lag the accepted build response briefly; keep polling.
    }
  }
  return false;
}

/// Fire-and-forget completion watcher used by the create-agent forms.
void watchAgentBuild(DaemonClient client, String? buildId) {
  if (buildId == null || buildId.isEmpty) return;
  unawaited(awaitAgentBuild(client, buildId));
}
