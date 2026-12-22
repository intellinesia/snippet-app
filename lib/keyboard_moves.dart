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
    if (e is PointerDownEvent) value = false;
  }

  bool _onKey(KeyEvent e) {
    _leavingField = false;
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
