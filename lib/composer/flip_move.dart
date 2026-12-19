// Smooth moves between two layouts of the same controls.
//
// The phone composer switches layout when a draft wraps: the field takes the
// full width and attach, voice and send drop to a footer row. Each control
// is built afresh in its new place, so without help it jumps there in one
// frame. [FlipScope] remembers where each [FlipMove] was painted, relative
// to the scope, and when a control turns up somewhere else it is painted at
// its old spot first and slides to the new one.
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';

/// Holds the last painted position of every [FlipMove] beneath it,
/// measured from the scope's bottom-left corner (the composer is docked at
/// its bottom edge). Moves animate only in the frame [mode] changes, so the
/// field growing a line inside one layout does not set anything sliding.
class FlipScope extends StatefulWidget {
  const FlipScope({super.key, required this.mode, required this.child});
  final Object? mode;
  final Widget child;

  @override
  State<FlipScope> createState() => _FlipScopeState();
}

class _FlipScopeState extends State<FlipScope> {
  final _anchor = GlobalKey();
  final Map<Object, Offset> _last = {};
  final Map<Object, int> _live = {};
  bool _armed = false;

  @override
  void didUpdateWidget(FlipScope old) {
    super.didUpdateWidget(old);
    if (old.mode != widget.mode) {
      _armed = true;
      SchedulerBinding.instance.addPostFrameCallback((_) => _armed = false);
    }
  }

  RenderBox? get _box => _anchor.currentContext?.findRenderObject() as RenderBox?;

  void _arrive(Object id) => _live[id] = (_live[id] ?? 0) + 1;

  // A control's old element is unmounted before its new one paints, so its
  // position is kept until the frame is over, then dropped if it is gone.
  void _leave(Object id) {
    _live[id] = (_live[id] ?? 1) - 1;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if ((_live[id] ?? 0) <= 0) {
        _live.remove(id);
        _last.remove(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) => _FlipInherited(
        state: this,
        child: KeyedSubtree(key: _anchor, child: widget.child),
      );
}

class _FlipInherited extends InheritedWidget {
  const _FlipInherited({required this.state, required super.child});
  final _FlipScopeState state;
  @override
  bool updateShouldNotify(_FlipInherited old) => old.state != state;
}

/// A control that slides from where it was to where it is now when the
/// layout around it changes. [id] names the control within its [FlipScope].
class FlipMove extends StatefulWidget {
  const FlipMove(
      {super.key, required this.id, required this.child, this.fade = false});
  final Object id;
  final Widget child;

  /// Instead of sliding, show it in its new place right away and bring it up
  /// from a low opacity. For the text field, whose lines reflow to the new
  /// width at once, so sliding it would run the text under the buttons.
  final bool fade;

  @override
  State<FlipMove> createState() => _FlipMoveState();
}

class _FlipMoveState extends State<FlipMove>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: Motion.base);
  _FlipScopeState? _scope;
  Object? _id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s =
        context.dependOnInheritedWidgetOfExactType<_FlipInherited>()?.state;
    if (s != _scope || widget.id != _id) {
      if (_scope != null && _id != null) _scope!._leave(_id!);
      _scope = s;
      _id = widget.id;
      _scope?._arrive(widget.id);
    }
  }

  @override
  void dispose() {
    if (_scope != null && _id != null) _scope!._leave(_id!);
    _c.dispose();
    super.dispose();
  }

  void _start() {
    if (!mounted) return;
    if (reduceMotion(context)) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => _FlipBox(
        scope: _scope,
        id: widget.id,
        fade: widget.fade,
        progress: _c,
        onMoved: () =>
            SchedulerBinding.instance.addPostFrameCallback((_) => _start()),
        child: widget.child,
      );
}

class _FlipBox extends SingleChildRenderObjectWidget {
  const _FlipBox({
    required this.scope,
    required this.id,
    required this.fade,
    required this.progress,
    required this.onMoved,
    super.child,
  });
  final _FlipScopeState? scope;
  final Object id;
  final bool fade;
  final AnimationController progress;
  final VoidCallback onMoved;

  @override
  _RenderFlip createRenderObject(BuildContext context) =>
      _RenderFlip(scope, id, progress, onMoved)..fade = fade;

  @override
  void updateRenderObject(BuildContext context, _RenderFlip r) => r
    ..scope = scope
    ..id = id
    ..fade = fade
    ..onMoved = onMoved;
}

class _RenderFlip extends RenderProxyBox {
  _RenderFlip(this.scope, this.id, this._progress, this.onMoved) {
    _progress.addListener(markNeedsPaint);
  }

  _FlipScopeState? scope;
  Object id;
  VoidCallback onMoved;
  bool fade = false;
  final AnimationController _progress;

  // Where the move started from, relative to where the control is now.
  Offset _from = Offset.zero;
  // True from the frame a move is found until its animation has started.
  bool _pending = false;

  Offset get _shift {
    if (fade || _from == Offset.zero) return Offset.zero;
    final t = _pending ? 0.0 : Motion.enter.transform(_progress.value);
    return _from * (1 - t);
  }

  @override
  void dispose() {
    _progress.removeListener(markNeedsPaint);
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final s = scope;
    final anchor = s?._box;
    if (s != null && anchor != null && anchor.attached && child != null) {
      final now = MatrixUtils.transformPoint(
              getTransformTo(anchor), Offset.zero) -
          Offset(0, anchor.size.height);
      final was = s._last[id];
      s._last[id] = now;
      if (s._armed && was != null && (was - now).distance > 0.5) {
        // Start from where it is drawn right now, so a second move during
        // the first carries on without a jump.
        _from = was - now + _shift;
        _pending = true;
        onMoved();
      } else if (_pending && _progress.isAnimating) {
        _pending = false;
      }
    }
    if (_pending && _progress.isAnimating) _pending = false;
    final shift = _shift;
    if (child != null) {
      if (fade && _from != Offset.zero) {
        final t = _pending ? 0.0 : Motion.enter.transform(_progress.value);
        final a = (0.3 + 0.7 * t).clamp(0.0, 1.0);
        if (a < 1) {
          context.pushOpacity(
              offset, (a * 255).round(), (c, o) => c.paintChild(child!, o));
        } else {
          context.paintChild(child!, offset);
        }
      } else {
        context.paintChild(child!, offset + shift);
      }
    }
    if (!_progress.isAnimating && _progress.value >= 1 && !_pending) {
      _from = Offset.zero;
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      super.hitTestChildren(result, position: position - _shift);
}
