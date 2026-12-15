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
/// [awaitAgentBuild] below; ordinary coordination traffic must not refetch the
/// whole directory. Open-thread mutations do, because they change the counts
/// the home and agent badges render.
Swr<List<CoordinationAgent>> watchCoordinationAgents(
  DaemonClient client, {
  VoidCallback? onChange,
}) =>
    Swr<List<CoordinationAgent>>(
      client: client,
      key: coordinationAgentsSwrKey,
      fetch: client.coordinationAgents,
      revalidateOn: (event) => event['kind'] == 'open_thread',
      // Resume must never be skipped: closing and reopening the app is the
      // recovery path for an agent that finished building while it was away.
      dedupe: Duration.zero,
      onChange: onChange,
    );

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
