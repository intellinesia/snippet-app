import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart' show AppIcon;

/// One action behind a swiped row: an icon over a short word.
class SwipeAction {
  const SwipeAction(this.icon, this.label, this.onTap,
      {this.danger = false, this.key});
  final String icon;
  final String label;
  final VoidCallback onTap;

  /// Shown in the danger colour. The action itself still asks or offers undo.
  final bool danger;
  final Key? key;
}

/// A phone row that slides left to show up to three actions beside it, each
/// a rounded tile with an icon over its word. One row is open at a time;
/// tapping the row or scrolling away closes it. Desktop keeps its menus, so
/// there the row is returned as it is.
class SwipeRow extends StatefulWidget {
  const SwipeRow({super.key, required this.actions, required this.child});

  final List<SwipeAction> actions;
  final Widget child;

  @override
  State<SwipeRow> createState() => _SwipeRowState();
}

/// The open row, so opening another closes it.
final ValueNotifier<Object?> _openRow = ValueNotifier<Object?>(null);

class _SwipeRowState extends State<SwipeRow>
    with SingleTickerProviderStateMixin {
  static const _tile = 76.0;
  static const _gap = 6.0;
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 220));
  final _id = Object();
  bool _crossed = false;

  double get _reach =>
      widget.actions.length * (_tile + _gap) + _gap + 4;

  @override
  void initState() {
    super.initState();
    _openRow.addListener(_others);
  }

  void _others() {
    if (_openRow.value != _id && _c.value > 0) _close();
  }

  @override
  void dispose() {
    _openRow.removeListener(_others);
    if (_openRow.value == _id) _openRow.value = null;
    _c.dispose();
    super.dispose();
  }

  void _close() {
    if (reduceMotion(context)) {
      _c.value = 0;
    } else {
      _c.animateTo(0, curve: Curves.easeOutCubic);
    }
    if (_openRow.value == _id) _openRow.value = null;
  }

  void _open() {
    _openRow.value = _id;
    if (reduceMotion(context)) {
      _c.value = 1;
    } else {
      _c.animateTo(1, curve: Curves.easeOutCubic);
    }
  }

  void _update(DragUpdateDetails d) {
    if (_c.value == 0 && d.delta.dx > 0) return;
    _c.value = (_c.value - d.delta.dx / _reach).clamp(0.0, 1.0);
    // A light tick as the row passes the point where it stays open.
    final past = _c.value > 0.45;
    if (past != _crossed) {
      _crossed = past;
      if (past) HapticFeedback.selectionClick();
    }
  }

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (v < -400 || (v <= 400 && _c.value > 0.45)) {
      _open();
    } else {
      _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kMobile || widget.actions.isEmpty) return widget.child;
    return LayoutBuilder(builder: (context, box) {
      return RawGestureDetector(
        gestures: {
          _RowDrag: GestureRecognizerFactoryWithHandlers<_RowDrag>(
            () => _RowDrag(),
            (r) => r
              ..onStart = (_) {
                _openRow.value = _id;
              }
              ..onUpdate = _update
              ..onEnd = _end
              ..onCancel = _close,
          ),
        },
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            final dx = -_reach * _c.value;
            return Stack(clipBehavior: Clip.hardEdge, children: [
              if (_c.value > 0)
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Opacity(
                        opacity: Curves.easeOut.transform(_c.value),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          for (final a in widget.actions) ...[
                            const SizedBox(width: _gap),
                            _Tile(
                              action: a,
                              onTap: () {
                                _close();
                                a.onTap();
                              },
                            ),
                          ],
                        ]),
                      ),
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(dx, 0),
                child: _c.value == 0
                    ? child
                    : TapDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _close,
                        child: AbsorbPointer(child: child),
                      ),
              ),
            ]);
          },
          child: widget.child,
        ),
      );
    });
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.action, required this.onTap});
  final SwipeAction action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = action.danger ? AppColors.danger : AppColors.fg1;
    return Semantics(
      button: true,
      label: action.label,
      excludeSemantics: true,
      child: TapDetector(
        key: action.key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: _SwipeRowState._tile,
          constraints: const BoxConstraints(minHeight: 56),
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: action.danger ? AppColors.dangerBg : AppColors.surface2,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppIcon(action.icon, size: 18, color: fg),
              const SizedBox(height: 4),
              Text(action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12.5, color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A sideways drag that leaves the screen's left edge to the system's back
/// swipe, and only wins when the finger moves mostly sideways.
class _RowDrag extends HorizontalDragGestureRecognizer {
  @override
  bool isPointerAllowed(PointerEvent event) {
    if (event.position.dx < 28) return false;
    return super.isPointerAllowed(event);
  }
}
