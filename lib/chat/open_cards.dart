import 'package:flutter/widgets.dart';

import '../motion.dart' show TabShown;

/// Remembers which cards the reader opened in one chat, so a card scrolled out
/// of sight is still open on return. Leaving the chat closes them all.
class OpenCards extends StatefulWidget {
  const OpenCards({
    super.key,
    required this.chat,
    this.onMoving,
    required this.child,
  });

  /// A different chat starts with every card closed.
  final Object chat;

  /// True while a card opens or closes, so the list can hold its top still.
  final ValueChanged<bool>? onMoving;
  final Widget child;

  static OpenCardsState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OpenCardsScope>()?.state;

  @override
  State<OpenCards> createState() => OpenCardsState();
}

class OpenCardsState extends State<OpenCards> {
  final _open = <Object>{};
  final _jumped = <(Object, Object)>{};
  bool _shown = true;

  /// Changes each time the chat is left.
  int visit = 0;

  bool isOpen(Object id) => _open.contains(id);

  void remember(Object id, bool open) =>
      open ? _open.add(id) : _open.remove(id);

  /// Whether this jump still has to open card [id]; each jump does so once.
  bool takeJump(Object jump, Object id) => _jumped.add((jump, id));

  void moving(bool now) => widget.onMoving?.call(now);

  void _leave() {
    _open.clear();
    _jumped.clear();
    visit++;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TabShown.of(context);
    if (_shown && !shown) _leave();
    _shown = shown;
  }

  @override
  void didUpdateWidget(OpenCards old) {
    super.didUpdateWidget(old);
    if (old.chat != widget.chat) _leave();
  }

  @override
  Widget build(BuildContext context) =>
      _OpenCardsScope(state: this, visit: visit, child: widget.child);
}

class _OpenCardsScope extends InheritedWidget {
  const _OpenCardsScope(
      {required this.state, required this.visit, required super.child});
  final OpenCardsState state;
  final int visit;

  @override
  bool updateShouldNotify(_OpenCardsScope old) =>
      old.visit != visit || old.state != state;
}

/// Marks one row as the target of a jump from a reply, a link or a search.
/// Each new [jump] value opens the cards inside it once.
class CardJump extends InheritedWidget {
  const CardJump({super.key, required this.jump, required super.child});
  final Object? jump;

  static Object? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardJump>()?.jump;

  @override
  bool updateShouldNotify(CardJump old) => old.jump != jump;
}

/// Marks what sits in a desktop message bubble: the bubble is the card, so
/// blocks inside draw no edge or fill of their own, and text is a step smaller.
class InBubble extends InheritedWidget {
  const InBubble({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<InBubble>() != null;

  @override
  bool updateShouldNotify(InBubble old) => false;
}

/// Holds everything inside in full: what the user wrote never closes.
class KeepOpen extends InheritedWidget {
  const KeepOpen({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KeepOpen>() != null;

  @override
  bool updateShouldNotify(KeepOpen old) => false;
}
