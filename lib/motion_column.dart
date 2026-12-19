// A column whose children ease in and out instead of popping.
//
// List screens rebuild from fresh data: an approval arrives, is answered and
// goes; an agent moves from Agents to Working and back. A plain list swaps
// those rows in one frame and everything under them jumps. [MotionColumn]
// matches children by key between builds. A new child grows from nothing
// and fades in; a child that is gone fades and shrinks away before it is
// dropped; the rows under both slide with the changing height.
import 'package:flutter/widgets.dart';

import 'theme.dart';

class MotionColumn extends StatefulWidget {
  const MotionColumn({
    super.key,
    required this.children,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
  });

  /// Give each child a key that names what it shows, so a row keeps its
  /// place as rows around it come and go. A child without one is matched
  /// by its type and how many of that type came before it.
  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  State<MotionColumn> createState() => _MotionColumnState();
}

class _Entry {
  _Entry(this.key, this.child, this.c);
  final Key key;
  Widget child;
  final AnimationController c;
  bool leaving = false;
}

class _MotionColumnState extends State<MotionColumn>
    with TickerProviderStateMixin {
  List<_Entry> _entries = [];

  static List<(Key, Widget)> _keyed(List<Widget> children) {
    final seen = <Type, int>{};
    return [
      for (final w in children)
        (
          w.key ??
              ValueKey(
                  '${w.runtimeType}#${seen[w.runtimeType] = (seen[w.runtimeType] ?? -1) + 1}'),
          w
        ),
    ];
  }

  AnimationController _controller(double value) => AnimationController(
        vsync: this,
        value: value,
        // In and out take the same time on mirrored curves, so when one row
        // leaves as another arrives the height between them moves one way.
        duration: Motion.base,
      );

  @override
  void initState() {
    super.initState();
    // The first build shows everything at once: nothing is arriving yet.
    _entries = [
      for (final (k, w) in _keyed(widget.children))
        _Entry(k, w, _controller(1)),
    ];
  }

  @override
  void didUpdateWidget(MotionColumn old) {
    super.didUpdateWidget(old);
    final reduce = reduceMotion(context);
    final byKey = {for (final e in _entries) e.key: e};
    final next = <_Entry>[];
    final kept = <Key>{};
    for (final (k, w) in _keyed(widget.children)) {
      final e = byKey[k];
      if (e != null) {
        e.child = w;
        if (e.leaving) {
          e.leaving = false;
          e.c.forward();
        }
        next.add(e);
      } else {
        final c = _controller(reduce ? 1 : 0);
        if (!reduce) c.forward();
        next.add(_Entry(k, w, c));
      }
      kept.add(k);
    }
    // A child that is gone stays where it was, after the nearest earlier
    // child that is still here, until it has shrunk away.
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (kept.contains(e.key)) continue;
      if (reduce || e.child is MotionInstantExit) {
        e.c.dispose();
        continue;
      }
      if (!e.leaving) {
        e.leaving = true;
        e.c.reverse().whenCompleteOrCancel(() {
          if (!mounted || !e.leaving) return;
          setState(() => _entries.remove(e));
          e.c.dispose();
        });
      }
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        final p = next.indexOf(_entries[j]);
        if (p >= 0) {
          at = p + 1;
          break;
        }
      }
      next.insert(at, e);
    }
    _entries = next;
  }

  @override
  void dispose() {
    for (final e in _entries) {
      e.c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: widget.crossAxisAlignment,
        children: [
          for (final e in _entries)
            KeyedSubtree(
              key: _Slot(e.key),
              child: _Ease(
                controller: e.c,
                stretch: widget.crossAxisAlignment == CrossAxisAlignment.stretch,
                child: e.child,
              ),
            ),
        ],
      );
}

/// The slot around a child: matched by the child's key, but not equal to
/// it, so a finder for the child's key still finds just the child.
class _Slot extends LocalKey {
  const _Slot(this.inner);
  final Key inner;
  @override
  bool operator ==(Object other) => other is _Slot && other.inner == inner;
  @override
  int get hashCode => Object.hash(_Slot, inner);
}

class _Ease extends StatelessWidget {
  const _Ease(
      {required this.controller, required this.stretch, required this.child});
  final AnimationController controller;
  final bool stretch;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Height eases over the whole move; the content fades in once there is
    // room for it, and fades out first on the way out.
    final size = CurvedAnimation(
        parent: controller,
        curve: Motion.enter,
        reverseCurve: Motion.enter.flipped);
    final fade = CurvedAnimation(
        parent: controller,
        curve: const Interval(0.3, 1, curve: Curves.easeOut),
        reverseCurve: const Interval(0.4, 1, curve: Curves.easeIn));
    return AnimatedBuilder(
      animation: controller,
      // Align hands its child a loose width; a stretched column keeps each
      // child at full width, so a chip row still starts at the left edge.
      child: stretch
          ? ConstrainedBox(
              constraints: const BoxConstraints(minWidth: double.infinity),
              child: child)
          : child,
      // The same widgets at rest and in motion, so a row's state survives
      // the end of its animation; at rest nothing is clipped.
      builder: (context, child) => ClipRect(
        clipBehavior: controller.value >= 1 ? Clip.none : Clip.hardEdge,
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: size.value.clamp(0.0, 1.0),
          child: Opacity(opacity: fade.value.clamp(0.0, 1.0), child: child),
        ),
      ),
    );
  }
}

/// A [MotionColumn] child that leaves at once instead of easing out: for a
/// row that runs its own exit, such as a swiped-away Dismissible, which must
/// be gone from the tree as soon as it reports the swipe.
class MotionInstantExit extends StatelessWidget {
  const MotionInstantExit({required Key key, required this.child})
      : super(key: key);
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
