import 'package:flutter/widgets.dart';

/// Whether a chat shows agents' faces. A group chat does, to say who is
/// talking; a chat with one agent does not, since there is only that agent
/// and the agents it messages, and their names say enough. Sidebars, tabs,
/// tasks and headers keep their faces either way.
class ChatFaces extends InheritedWidget {
  const ChatFaces(
      {super.key, required this.show, this.plain = false, required super.child});

  final bool show;

  /// The agent's messages sit as plain text with no bubble, as in a session.
  final bool plain;

  /// Whether the agent's messages here have no bubble.
  static bool plainOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatFaces>()?.plain ?? false;

  /// Faces show unless a chat says it has one agent.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatFaces>()?.show ?? true;

  @override
  bool updateShouldNotify(ChatFaces old) =>
      show != old.show || plain != old.plain;
}
