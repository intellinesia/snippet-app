import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Closes a floating panel on Escape wherever focus is. Whatever has focus
/// goes first, so an open menu or preview closes before the panel does.
class EscapeCloses extends StatefulWidget {
  const EscapeCloses(
      {super.key,
      this.active = true,
      required this.onClose,
      required this.child});
  final bool active;
  final VoidCallback onClose;
  final Widget child;

  static KeyEvent? _used;

  /// Global key handlers run before this and cannot stop it, so they say when
  /// a press was theirs.
  static void used(KeyEvent event) => _used = event;

  @override
  State<EscapeCloses> createState() => _EscapeClosesState();
}

class _EscapeClosesState extends State<EscapeCloses> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addLateKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_onKey);
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (!widget.active ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        identical(event, EscapeCloses._used) ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return KeyEventResult.ignored;
    }
    widget.onClose();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
