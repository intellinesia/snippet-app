import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desk_tokens.dart';
import 'keyboard_moves.dart';
import 'platform.dart';

/// A GestureDetector that shows the hand cursor while it has a tap handler.
class TapDetector extends GestureDetector {
  TapDetector(
      {super.key,
      super.child,
      super.onTapDown,
      super.onTapUp,
      super.onTap,
      super.onTapMove,
      super.onTapCancel,
      super.onSecondaryTap,
      super.onSecondaryTapDown,
      super.onSecondaryTapUp,
      super.onSecondaryTapCancel,
      super.onTertiaryTapDown,
      super.onTertiaryTapUp,
      super.onTertiaryTapCancel,
      super.onDoubleTapDown,
      super.onDoubleTap,
      super.onDoubleTapCancel,
      super.onLongPressDown,
      super.onLongPressCancel,
      super.onLongPress,
      super.onLongPressStart,
      super.onLongPressMoveUpdate,
      super.onLongPressUp,
      super.onLongPressEnd,
      super.onSecondaryLongPressDown,
      super.onSecondaryLongPressCancel,
      super.onSecondaryLongPress,
      super.onSecondaryLongPressStart,
      super.onSecondaryLongPressMoveUpdate,
      super.onSecondaryLongPressUp,
      super.onSecondaryLongPressEnd,
      super.onTertiaryLongPressDown,
      super.onTertiaryLongPressCancel,
      super.onTertiaryLongPress,
      super.onTertiaryLongPressStart,
      super.onTertiaryLongPressMoveUpdate,
      super.onTertiaryLongPressUp,
      super.onTertiaryLongPressEnd,
      super.onVerticalDragDown,
      super.onVerticalDragStart,
      super.onVerticalDragUpdate,
      super.onVerticalDragEnd,
      super.onVerticalDragCancel,
      super.onHorizontalDragDown,
      super.onHorizontalDragStart,
      super.onHorizontalDragUpdate,
      super.onHorizontalDragEnd,
      super.onHorizontalDragCancel,
      super.onForcePressStart,
      super.onForcePressPeak,
      super.onForcePressUpdate,
      super.onForcePressEnd,
      super.onPanDown,
      super.onPanStart,
      super.onPanUpdate,
      super.onPanEnd,
      super.onPanCancel,
      super.onScaleStart,
      super.onScaleUpdate,
      super.onScaleEnd,
      super.behavior,
      super.excludeFromSemantics,
      super.dragStartBehavior,
      super.trackpadScrollCausesScale,
      super.trackpadScrollToScaleFactor,
      super.supportedDevices});

  @override
  Widget build(BuildContext context) {
    final inner = super.build(context);
    if (onTap == null && onTapUp == null && onDoubleTap == null) return inner;
    final tap = MouseRegion(cursor: SystemMouseCursors.click, child: inner);
    // Android takes hardware keyboards; the ring only shows once one is used.
    if (onTap == null || defaultTargetPlatform == TargetPlatform.iOS) {
      return tap;
    }
    return _KeyFocus(onActivate: onTap!, child: tap);
  }
}

/// Keyboard focus: Tab reaches the target, Enter or Space taps it, and
/// a 2 pt ring sits 2 pt outside it, only while navigating by keyboard.
class _KeyFocus extends StatefulWidget {
  const _KeyFocus({required this.onActivate, required this.child});
  final VoidCallback onActivate;
  final Widget child;

  @override
  State<_KeyFocus> createState() => _KeyFocusState();
}

class _KeyFocusState extends State<_KeyFocus>
    with KeyFocusMark, KeyFocusRing {
  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: focusChanged,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent &&
            (e.logicalKey == LogicalKeyboardKey.enter ||
                e.logicalKey == LogicalKeyboardKey.space)) {
          widget.onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child:
          Stack(fit: StackFit.passthrough, clipBehavior: Clip.none, children: [
        widget.child,
        if (keyRing)
          Positioned(
            left: -4,
            top: -4,
            right: -4,
            bottom: -4,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Desk.focusRing, width: 2),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Phone-only 44pt hit area around a smaller visual; desktop is unchanged.
class HitArea extends StatelessWidget {
  const HitArea({super.key, required this.child, this.alignment = Alignment.centerLeft});
  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => !kMobile
      ? child
      : ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Align(
              alignment: alignment,
              widthFactor: 1,
              heightFactor: 1,
              child: child),
        );
}
