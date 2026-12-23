import 'package:flutter/material.dart';

import '../theme.dart';

/// The edge of a column the user drags. A pull anywhere in the band moves it;
/// the pointer, the line and the double-click belong to the edge itself, so a
/// click beside it still reaches what lies under the band.
class ResizeBand extends StatefulWidget {
  const ResizeBand({
    super.key,
    this.edge = Alignment.center,
    this.clearTop = 0,
    this.line = true,
    this.color,
    this.onHover,
    this.onStart,
    this.onDrag,
    this.onEnd,
    this.onReset,
  });

  static const double width = 28;
  static const double grip = 8;

  /// Where the edge stands in the band.
  final Alignment edge;

  /// Height at the top left to tabs that are dragged themselves.
  final double clearTop;
  final bool line;

  /// The line while the edge is under the pointer.
  final Color? color;
  final ValueChanged<bool>? onHover;
  final VoidCallback? onStart;

  /// Pointer travel since the last call.
  final ValueChanged<double>? onDrag;
  final VoidCallback? onEnd;
  final VoidCallback? onReset;

  @override
  State<ResizeBand> createState() => _ResizeBandState();
}

class _ResizeBandState extends State<ResizeBand> {
  bool _hover = false;
  bool _drag = false;

  void _setHover(bool v) {
    setState(() => _hover = v);
    widget.onHover?.call(v);
  }

  void _setDrag(bool v) {
    setState(() => _drag = v);
    (v ? widget.onStart : widget.onEnd)?.call();
  }

  Widget _pull({Widget? child}) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onHorizontalDragStart: (_) => _setDrag(true),
        onHorizontalDragUpdate: (d) => widget.onDrag?.call(d.delta.dx),
        onHorizontalDragEnd: (_) => _setDrag(false),
        onDoubleTap: child == null ? null : widget.onReset,
        child: child,
      );

  @override
  Widget build(BuildContext context) => SizedBox(
        width: ResizeBand.width,
        child: Stack(children: [
          Positioned.fill(top: widget.clearTop, child: _pull()),
          Positioned.fill(
            child: Align(
              alignment: widget.edge,
              child: SizedBox(
                width: ResizeBand.grip,
                height: double.infinity,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  onEnter: (_) => _setHover(true),
                  onExit: (_) => _setHover(false),
                  child: _pull(
                    child: Align(
                      alignment: widget.edge,
                      child: SizedBox(
                        width: 2,
                        height: double.infinity,
                        child: ColoredBox(
                            color: widget.line && (_hover || _drag)
                                ? widget.color ?? AppColors.border2
                                : Colors.transparent),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      );
}
