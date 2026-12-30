import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../keyboard_moves.dart';
import '../platform.dart';
import '../theme.dart';

/// Hover and selection fade.
const Duration kDeskFade = Duration(milliseconds: 100);

Duration deskFade(BuildContext context) =>
    reduceMotion(context) ? Duration.zero : kDeskFade;

/// What a pressable part of the desktop shell looks like right now.
class DeskPressState {
  const DeskPressState({this.hover = false, this.focus = false});
  final bool hover;

  /// Reached with the keyboard.
  final bool focus;
  bool get lit => hover || focus;
}

/// Click, Enter, middle click, right-click and the menu key for one target.
class DeskPress extends StatefulWidget {
  const DeskPress({
    super.key,
    required this.builder,
    required this.onTap,
    this.onMiddle,
    this.onMenu,
    this.label,
    this.selected,
    this.focusNode,
    this.enabled = true,
    this.onFocus,
  });

  final Widget Function(BuildContext context, DeskPressState state) builder;
  final VoidCallback onTap;
  final VoidCallback? onMiddle;

  /// Opens the target's menu at a screen point.
  final void Function(Offset point)? onMenu;

  /// Spoken in place of the child's own text.
  final String? label;
  final bool? selected;
  final FocusNode? focusNode;
  final bool enabled;
  final ValueChanged<bool>? onFocus;

  @override
  State<DeskPress> createState() => _DeskPressState();
}

class _DeskPressState extends State<DeskPress>
    with KeyFocusMark, KeyFocusRing {
  bool _hover = false;

  void _menuFromKeys() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    widget.onMenu!(box.localToGlobal(box.size.center(Offset.zero)));
  }

  @override
  Widget build(BuildContext context) {
    final body = FocusableActionDetector(
      enabled: widget.enabled,
      focusNode: widget.focusNode,
      mouseCursor:
          widget.enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onFocusChange: (v) {
        focusChanged(v);
        widget.onFocus?.call(v);
      },
      shortcuts: {
        if (widget.onMenu != null) ...const {
          SingleActivator(LogicalKeyboardKey.contextMenu): _MenuIntent(),
          SingleActivator(LogicalKeyboardKey.f10, shift: true): _MenuIntent(),
        },
        // The shell reads the held key and reuses the active tab.
        if (widget.onMiddle != null)
          for (final key in const [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.numpadEnter
          ])
            SingleActivator(key, meta: kMacOS, control: !kMacOS):
                const ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap();
          return null;
        }),
        _MenuIntent: CallbackAction<_MenuIntent>(onInvoke: (_) {
          _menuFromKeys();
          return null;
        }),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        onTertiaryTapUp:
            widget.onMiddle == null ? null : (_) => widget.onMiddle!(),
        onSecondaryTapUp: widget.onMenu == null
            ? null
            : (d) => widget.onMenu!(d.globalPosition),
        child: ExcludeSemantics(
          excluding: widget.label != null,
          child: widget.builder(
              context,
              // Hover and key focus share a fill, so only the one last used
              // shows.
              DeskPressState(
                  hover: _hover && !movingByKeyboard.value, focus: keyRing)),
        ),
      ),
    );
    return MergeSemantics(
      child: Semantics(
        button: true,
        enabled: widget.enabled,
        selected: widget.selected,
        label: widget.label,
        child: body,
      ),
    );
  }
}

class _MenuIntent extends Intent {
  const _MenuIntent();
}
