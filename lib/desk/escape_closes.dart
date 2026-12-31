import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Closes a floating panel on Escape wherever focus is. Whatever has focus
/// goes first, so an open menu or preview closes before the panel does.
///
/// [child] holds the panel and what it floats over. The press is caught on its
/// way up from there because a text field would keep it; the late handler
/// covers focus anywhere else.
class EscapeCloses extends StatefulWidget {
  const EscapeCloses(
      {super.key,
      required this.active,
      required this.onClose,
      required this.child});

  /// Asked at the press: is a floating panel showing?
  final ValueGetter<bool> active;
  final VoidCallback onClose;
  final Widget child;

  /// Set by global key handlers, which run first and cannot stop a press, when
  /// they used this one.
  static bool taken = false;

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
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        EscapeCloses.taken ||
        !widget.active() ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return KeyEventResult.ignored;
    }
    // A text field's own menu closes first.
    final field = primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    // ignore: invalid_use_of_visible_for_testing_member
    if (field?.selectionOverlay?.toolbarIsVisible ?? false) {
      return KeyEventResult.ignored;
    }
    widget.onClose();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: (_, event) => _onKey(event),
      child: widget.child);
}
