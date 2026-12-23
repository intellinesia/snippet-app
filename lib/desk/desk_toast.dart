import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../theme.dart';
import '../widgets.dart' show AppIcon;
import 'desk_rail.dart' show deskFocusRing;
import 'reader/reader_header.dart' show ReaderPressable;

/// The surface of every desktop toast. [builder] is told while the pointer or
/// the keyboard is on it, when Close takes the place of the age.
class DeskToast extends StatefulWidget {
  const DeskToast({
    super.key,
    required this.builder,
    required this.onClose,
    this.onOpen,
    this.focusNode,
    this.label,
  });

  final Widget Function(BuildContext context, bool inside) builder;
  final VoidCallback onClose;
  final VoidCallback? onOpen;
  final FocusNode? focusNode;
  final String? label;

  @override
  State<DeskToast> createState() => _DeskToastState();
}

class _DeskToastState extends State<DeskToast> with KeyFocusMark, KeyFocusRing {
  bool _hover = false;
  bool _focused = false;

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    // Only the toast itself: its buttons keep their own Enter.
    if (node.hasPrimaryFocus &&
        widget.onOpen != null &&
        (e.logicalKey == LogicalKeyboardKey.enter ||
            e.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      widget.onOpen!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: widget.onOpen == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Focus(
          focusNode: widget.focusNode,
          onKeyEvent: _key,
          onFocusChange: (v) {
            focusChanged(v);
            setState(() => _focused = v);
          },
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: widget.label,
            onTap: widget.onOpen,
            onDismiss: widget.onClose,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onOpen,
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border2),
                    boxShadow: Desk.toastShadow),
                foregroundDecoration: deskFocusRing(keyRing, 12),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                child: widget.builder(context, _hover || _focused),
              ),
            ),
          ),
        ),
      );
}

class DeskToastClose extends StatelessWidget {
  const DeskToastClose({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: 'Close',
        onTap: onTap,
        radius: 6,
        fill: AppColors.surface3,
        hoverFill: Desk.rowSelected,
        child: SizedBox.square(
          dimension: 22,
          child: Center(child: AppIcon('x', size: 12, color: Desk.readerIcon)),
        ),
      );
}

/// Undo and the like: an underlined word at the end of a toast.
class DeskToastLink extends StatelessWidget {
  const DeskToastLink(this.label, {super.key, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: label,
        onTap: onTap,
        radius: 6,
        child: Container(
          constraints: const BoxConstraints(minHeight: 22),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(label,
              style: sans(13,
                      height: 18 / 13, weight: W.label, color: AppColors.fg1)
                  .copyWith(
                      decoration: TextDecoration.underline,
                      decorationColor: Desk.linkUnderline)),
        ),
      );
}
