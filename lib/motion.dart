import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/material.dart';

import 'ambient_loop.dart';
import 'theme.dart';

/// Fades and lifts its child into place once, when it first mounts.
///
/// Rows of a list pass the time their list first painted as [since]: a row
/// that mounts well after that (scrolled into view, recycled) shows at rest
/// instead of animating again. [index] staggers the first screenful.
class Appear extends StatefulWidget {
  const Appear({
    super.key,
    required this.child,
    this.index = 0,
    this.since,
    this.offset = 8,
    this.enabled = true,
  });

  final Widget child;
  final int index;
  final DateTime? since;
  final double offset;
  final bool enabled;

  static const _window = Duration(milliseconds: 700);
  static const _step = Duration(milliseconds: 28);
  static const _maxStagger = 10;

  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> with SingleTickerProviderStateMixin {
  AnimationController? _c;
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    final since = widget.since;
    final fresh =
        since == null || DateTime.now().difference(since) < Appear._window;
    if (!widget.enabled || !fresh) return;
    final c = AnimationController(vsync: this, duration: Motion.base);
    _c = c;
    final delay = Appear._step * widget.index.clamp(0, Appear._maxStagger);
    if (delay == Duration.zero) {
      c.forward();
    } else {
      _delay = Timer(delay, () {
        if (mounted) c.forward();
      });
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) return widget.child;
    final curve = CurvedAnimation(parent: c, curve: Motion.enter);
    final faded = FadeTransition(opacity: curve, child: widget.child);
    if (reduceMotion(context)) return faded;
    return AnimatedBuilder(
      animation: curve,
      builder: (_, child) => Transform.translate(
        offset: Offset(0, widget.offset * (1 - curve.value)),
        child: child,
      ),
      child: faded,
    );
  }
}

/// Cross-fades between states of one area (loading, empty, content, or a
/// changed value). Give each state a distinct [stateKey].
class Swap extends StatelessWidget {
  const Swap({
    super.key,
    required this.stateKey,
    required this.child,
    this.duration,
    this.alignment = Alignment.topCenter,
    this.fill = false,
  });

  final Object stateKey;
  final Widget child;
  final Duration? duration;
  final AlignmentGeometry alignment;

  /// Stretch each state to the area's full size, for panels and pages.
  final bool fill;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: duration ?? Motion.fast,
        reverseDuration: Motion.quick,
        switchInCurve: Motion.enter,
        switchOutCurve: Motion.reverse,
        layoutBuilder: (current, previous) => Stack(
          alignment: alignment,
          fit: fill ? StackFit.expand : StackFit.loose,
          children: [...previous, if (current != null) current],
        ),
        child: KeyedSubtree(key: ValueKey(stateKey), child: child),
      );
}

/// Short text that cross-fades when its value changes: counts, status lines.
class SwapText extends StatelessWidget {
  const SwapText(this.text,
      {super.key, this.style, this.maxLines, this.overflow});

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.base,
        // Out first, then in: a cross-fade stacks two half-visible words.
        transitionBuilder: (child, a) => FadeTransition(
            opacity: CurvedAnimation(
                parent: a,
                curve: const Interval(0.5, 1, curve: Curves.easeOut)),
            child: child),
        layoutBuilder: (current, previous) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [...previous, if (current != null) current],
        ),
        child: Text(text,
            key: ValueKey(text),
            style: style,
            maxLines: maxLines,
            overflow: overflow),
      );
}

/// A soft highlight sweeping across its child, for text that is "in progress".
class Shimmer extends StatefulWidget {
  const Shimmer(
      {super.key, required this.child, required this.color, this.peak});

  final Widget child;
  final Color color;

  /// The sweep's brightest colour; a lighter [color] when not given.
  final Color? peak;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> {
  final _c = AmbientLoop(const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c.bind(context);
    if (reduceMotion(context)) {
      _c.stop();
    } else {
      _c.start();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) {
      return ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) => LinearGradient(
          colors: [widget.color, widget.color],
        ).createShader(rect),
        child: widget.child,
      );
    }
    final own = widget.peak;
    final base = own == null ? widget.color.withValues(alpha: 0.6) : widget.color;
    final peak = own ?? Color.lerp(widget.color, Colors.white, 0.55)!;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (_, child) {
          final x = -1.0 + 3.0 * _c.value;
          return ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) => LinearGradient(
              begin: Alignment(x - 1, 0),
              end: Alignment(x + 1, 0),
              colors: [base, peak, base],
              stops: const [0.3, 0.5, 0.7],
            ).createShader(rect),
            child: child,
          );
        },
      ),
    );
  }
}

/// A small ring that turns while work runs: a faint whole circle with a
/// brighter quarter going round it, the same length every frame. Still, with
/// the quarter at the top, when motion is reduced.
class LiveRing extends StatefulWidget {
  const LiveRing({super.key, this.size = 12, required this.color});
  final double size;
  final Color color;

  @override
  State<LiveRing> createState() => _LiveRingState();
}

class _LiveRingState extends State<LiveRing> {
  final _c = AmbientLoop(const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c.bind(context);
    if (reduceMotion(context)) {
      _c.stop();
    } else {
      _c.start();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: SizedBox.square(
          key: const ValueKey('live-ring'),
          dimension: widget.size,
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, __) => CustomPaint(
                painter: _RingPainter(
                    reduceMotion(context) ? 0 : _c.value, widget.color)),
          ),
        ),
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.turn, this.color);
  final double turn;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 1.6;
    final r = Offset.zero & size;
    final ring = r.deflate(stroke / 2);
    canvas.drawArc(
        ring,
        0,
        math.pi * 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = color.withValues(alpha: color.a * .25));
    canvas.drawArc(
        ring,
        -math.pi / 2 + turn * math.pi * 2,
        math.pi / 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.turn != turn || old.color != color;
}

/// Fades a tab in each time it becomes the shown one. The tree shape never
/// changes, so the tab keeps its state while hidden.
class TabEnter extends StatefulWidget {
  const TabEnter({super.key, required this.active, required this.child});

  final bool active;
  final Widget child;

  /// Set before activating a tab from back (-1) or forward (1) navigation;
  /// the next entrance slides that way, then it resets.
  static int direction = 0;

  @override
  State<TabEnter> createState() => _TabEnterState();
}

/// Whether the tab around this widget is the one on show. True outside tabs.
class TabShown extends InheritedWidget {
  const TabShown({super.key, required this.shown, required super.child});
  final bool shown;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabShown>()?.shown ?? true;

  @override
  bool updateShouldNotify(TabShown old) => old.shown != shown;
}

class _TabEnterState extends State<TabEnter>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: Motion.fast, value: 1);
  late final CurvedAnimation _curve =
      CurvedAnimation(parent: _c, curve: Motion.enter);
  // Starting from zero blanked the pane for the first, heaviest frame.
  late final Animation<double> _opacity =
      Tween<double>(begin: 0.7, end: 1).animate(_curve);
  int _dir = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) _play();
  }

  @override
  void didUpdateWidget(TabEnter old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _play();
  }

  void _play() {
    _dir = TabEnter.direction;
    TabEnter.direction = 0;
    _c.duration = Motion.fast;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // One tree shape either way, so toggling reduced motion keeps tab state.
    final still = reduceMotion(context);
    return AnimatedBuilder(
      animation: _curve,
      builder: (_, child) {
        final t = still ? 0.0 : 1 - _curve.value;
        return Transform.translate(
          offset: _dir == 0 ? Offset(0, 4 * t) : Offset(-8.0 * _dir * t, 0),
          child: child,
        );
      },
      child: FadeTransition(
          opacity: still ? kAlwaysCompleteAnimation : _opacity,
          child: TabShown(shown: widget.active, child: widget.child)),
    );
  }
}
