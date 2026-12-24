import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'media_views.dart';
import 'widgets.dart' show ShellPanelRoot;

enum ShellPanelPurpose {
  lanes,
  checkpoints,
  processes,
  files,
  file,
  task,
  tasks,
  agents,
  agent,
  conversation,
  inbox,
  artifact,
  canvas,
  artifacts,
  sessions,
  deliverables,
  pullRequests,
  autonomy,
  wakes,
  openThreads,
  memory,
  changes,
  git,
  generic,
}

/// Set by the desktop shell so panel content can open a session as a tab.
void Function(DaemonClient client, String sessionId, String title)?
    openSessionInTab;

class ShellPanelRequest {
  ShellPanelRequest(
      {required this.purpose,
      required this.id,
      required this.client,
      this.sessionId,
      this.title,
      this.sidePanel,
      this.iconAgentIds,
      this.icon,
      required this.builder});

  final ShellPanelPurpose purpose;
  final String id;
  final DaemonClient? client;
  final String? sessionId;
  final String? title;
  final Widget Function(BuildContext, VoidCallback) builder;

  /// Info docked in the shell's right panel beside this conversation; gets a
  /// callback that closes the conversation tab.
  final Widget Function(BuildContext context, VoidCallback closeTab)? sidePanel;

  /// Agents whose characters stand in for the tab icon (a group's members).
  final List<String>? iconAgentIds;

  /// The tab's icon, where the purpose alone says too little: a tool's own.
  final String? icon;

  /// Set by the shell: reveal or toggle [sidePanel].
  VoidCallback? showSide;
  VoidCallback? toggleSide;
  final Completer<Object?> dismissed = Completer<Object?>();
  final navigatorKey = GlobalKey<NavigatorState>();
  String get key {
    // Conversations belong to the instance, not the session that opened them.
    final scope = purpose == ShellPanelPurpose.conversation ? null : sessionId;
    return 'request|${client?.baseUrl}|$scope|${purpose.name}|$id';
  }

  String get label =>
      title ??
      switch (purpose) {
        ShellPanelPurpose.task => 'Task',
        ShellPanelPurpose.agents => 'Agents',
        ShellPanelPurpose.conversation => 'Conversation',
        ShellPanelPurpose.deliverables => 'Artifacts & files',
        ShellPanelPurpose.canvas => 'Canvas',
        ShellPanelPurpose.artifacts => 'Artifacts',
        ShellPanelPurpose.pullRequests => id.isEmpty ? 'Pull requests' : '#$id',
        ShellPanelPurpose.autonomy => 'Automated wakes',
        ShellPanelPurpose.wakes => 'Wakes',
        ShellPanelPurpose.openThreads => 'Open threads',
        ShellPanelPurpose.lanes => id.isEmpty ? 'Delegated lanes' : 'Lane',
        ShellPanelPurpose.file => id.split('/').last,
        ShellPanelPurpose.changes => 'Changes',
        ShellPanelPurpose.git => 'Git',
        ShellPanelPurpose.processes => 'Activity',
        _ => '${purpose.name[0].toUpperCase()}${purpose.name.substring(1)}',
      };
  void complete() {
    if (!dismissed.isCompleted) dismissed.complete();
  }
}

class ShellPanelScope extends InheritedWidget {
  const ShellPanelScope(
      {super.key,
      required this.open,
      this.client,
      this.sessionId,
      required super.child});
  final Future<Object?> Function(ShellPanelRequest) open;
  final DaemonClient? client;
  final String? sessionId;
  static ShellPanelScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellPanelScope>();
  @override
  bool updateShouldNotify(ShellPanelScope old) =>
      old.open != open || old.client != client || old.sessionId != sessionId;
}

class ShellPanelBody extends StatelessWidget {
  const ShellPanelBody(
      {super.key, required this.request, required this.onClose});
  final ShellPanelRequest request;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final host = ShellPanelScope.maybeOf(context)!;
    Widget body = Navigator(
      key: request.navigatorKey,
      pages: [
        MaterialPage<void>(
          key: ValueKey(request.key),
          child: Builder(
              builder: (context) => Material(
                  type: MaterialType.transparency,
                  child: request.builder(context, onClose))),
        )
      ],
      onDidRemovePage: (_) => onClose(),
    );
    final client = request.client;
    if (client != null) body = DaemonScope(client: client, child: body);
    return ShellPanelScope(
        open: host.open,
        client: client,
        sessionId: request.sessionId,
        child: ShellRequestScope(
            request: request,
            child: ShellPanelRoot(label: request.label, child: body)));
  }
}

/// The shell request a panel's content is hosted in, if any.
class ShellRequestScope extends InheritedWidget {
  const ShellRequestScope(
      {super.key, required this.request, required super.child});
  final ShellPanelRequest request;
  static ShellPanelRequest? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellRequestScope>()?.request;
  @override
  bool updateShouldNotify(ShellRequestScope old) => old.request != request;
}
