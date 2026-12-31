import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether focus was last moved by key, so whether its outline shows. Flutter's
/// own highlight mode is always on for a desktop with a mouse.
final movingByKeyboard = KeyboardMoves._();

class KeyboardMoves extends ChangeNotifier implements ValueListenable<bool> {
  KeyboardMoves._();

  static final _arrows = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
  };

  bool _value = false;
  bool _leavingField = false;

  @override
  bool get value => _value;
  set value(bool to) {
    _leavingField = false;
    if (to == _value) return;
    _value = to;
    notifyListeners();
  }

  Offset? _since;

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      HardwareKeyboard.instance.addHandler(_onKey);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
      FocusManager.instance.addListener(_onFocus);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    final had = hasListeners;
    super.removeListener(listener);
    if (!had || hasListeners) return;
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    FocusManager.instance.removeListener(_onFocus);
    _value = _leavingField = false;
  }

  void _onPointer(PointerEvent e) {
    if (e is PointerDownEvent) {
      value = false;
    } else if (e is PointerHoverEvent && _value) {
      // The mouse takes over from the keys once it really moves, so hover
      // and focus never mark two things at once.
      final from = _since ??= e.position;
      if ((e.position - from).distance > 4) {
        _since = null;
        value = false;
      }
    }
  }

  bool _onKey(KeyEvent e) {
    _leavingField = false;
    _since = null;
    if (e is KeyUpEvent) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return false;
    }
    if (e.logicalKey == LogicalKeyboardKey.tab) {
      value = true;
    } else if (_arrows.contains(e.logicalKey)) {
      final typing = FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>() !=
          null;
      // In a field these move the cursor, unless they take focus out of it.
      if (typing) {
        _leavingField = true;
      } else {
        value = true;
      }
    }
    return false;
  }

  void _onFocus() {
    if (_leavingField) value = true;
  }
}

/// For a target that marks keyboard focus: pass its focus changes to
/// [focusChanged] and draw the mark while [keyFocus] is true.
mixin KeyFocusMark<T extends StatefulWidget> on State<T> {
  bool _within = false;

  bool get keyFocus => _within && movingByKeyboard.value;

  void focusChanged(bool within) {
    if (!mounted || within == _within) return;
    setState(() => _within = within);
  }

  void _moved() {
    if (_within && mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    movingByKeyboard.addListener(_moved);
  }

  @override
  void dispose() {
    movingByKeyboard.removeListener(_moved);
    super.dispose();
  }
}

/// A [KeyFocusMark] that outlines itself. Only the innermost one around the
/// focus does, so a row stays plain while a button inside it is focused.
mixin KeyFocusRing<T extends StatefulWidget> on KeyFocusMark<T> {
  bool _own = false;

  bool get keyRing => keyFocus && _own;

  @override
  void focusChanged(bool within) {
    if (within != _within) {
      final focus = FocusManager.instance;
      within
          ? focus.addListener(_checkOwn)
          : focus.removeListener(_checkOwn);
    }
    super.focusChanged(within);
    _checkOwn();
  }

  void _checkOwn() {
    if (!mounted) return;
    final at = FocusManager.instance.primaryFocus?.context;
    final own = at != null &&
        at.mounted &&
        at.findAncestorStateOfType<KeyFocusRing>() == this;
    if (own != _own) setState(() => _own = own);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_checkOwn);
    super.dispose();
  }
}

/// Rebuilds with whether the keyboard is on something inside, for controls that
/// otherwise wait for the mouse to show.
class KeyFocusWithin extends StatefulWidget {
  const KeyFocusWithin({super.key, required this.builder});
  final Widget Function(BuildContext context, bool focused) builder;

  @override
  State<KeyFocusWithin> createState() => _KeyFocusWithinState();
}

class _KeyFocusWithinState extends State<KeyFocusWithin> with KeyFocusMark {
  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: focusChanged,
        child: widget.builder(context, keyFocus),
      );
}

/// For a target that marks hover and keyboard focus with the same fill: only
/// one of them shows, the one last used, so a mouse resting on one row and
/// the keys on another never light both.
mixin OneLit<T extends StatefulWidget> on State<T> {
  bool lit(bool hover, bool focus) =>
      movingByKeyboard.value ? focus : hover;

  /// Focus that may be marked: only while it moves by key. Flutter's own
  /// highlight counts a click or a panel's opening as focus too.
  bool keyed(bool focus) => focus && movingByKeyboard.value;

  void _moved() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    movingByKeyboard.addListener(_moved);
  }

  @override
  void dispose() {
    movingByKeyboard.removeListener(_moved);
    super.dispose();
  }
}
