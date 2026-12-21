import 'package:flutter/material.dart';

import 'api.dart';
import 'models.dart';

/// A session asking the user to approve something or answer a question.
bool deskAsk(SessionInfo s) {
  if (s.settled) return false;
  final t = '${s.attention?['type'] ?? ''}'.toLowerCase();
  return t == 'approval' || t == 'question';
}

/// Desktop: the sessions waiting on the user, published by the shell so the
/// pane can carry the compact needs-you strip.
class DeskAttentionScope extends InheritedWidget {
  const DeskAttentionScope({
    super.key,
    required this.client,
    required this.asks,
    required this.onOpen,
    required super.child,
  });

  final DaemonClient? client;
  final List<SessionInfo> asks;
  final void Function(SessionInfo) onOpen;

  static List<SessionInfo> asksFrom(List<SessionInfo>? all) => [
        ...?all?.where(deskAsk)
      ]..sort((a, b) => b.lastActive.compareTo(a.lastActive));

  static DeskAttentionScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DeskAttentionScope>();

  @override
  bool updateShouldNotify(DeskAttentionScope old) {
    if (client != old.client || asks.length != old.asks.length) return true;
    for (var i = 0; i < asks.length; i++) {
      if (_askKey(asks[i]) != _askKey(old.asks[i])) return true;
    }
    return false;
  }
}

String _askKey(SessionInfo s) => '${s.id}|${s.attention}';
