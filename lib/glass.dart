import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'theme.dart';
import 'mobile_kit.dart' show MkThreadCap;

class GlassStyle {
  static bool get light => AppColors.bg.computeLuminance() > 0.18;

  static Color get fill {
    final alpha = ThemeManager.instance.resolved.translucency.glassFill.current;
    return light
        ? AppColors.surface1.withValues(alpha: alpha)
        : AppColors.surface2.withValues(alpha: alpha);
  }

  static Color get edgeColor => AppColors.fg1
      .withValues(alpha: ThemeManager.instance.resolved.border.glassEdgeAlpha);
}

/// Surface for elements floating over content: a near-opaque tinted,
/// hairline-bordered fill. [radius] null means a circle. There is no blur
/// behind it: blur cost a full-size offscreen texture per surface.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius,
    this.tint,
    this.border = true,
  });

  final Widget child;
  final BorderRadius? radius;
  final Color? tint;
  final bool border;

  @override
  Widget build(BuildContext context) {
    final fill = tint ?? GlassStyle.fill;
    final w = DecoratedBox(
      decoration: BoxDecoration(
        color: fill.withValues(alpha: 0.96),
        shape: radius == null ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: radius,
        border: border ? Border.all(color: GlassStyle.edgeColor) : null,
      ),
      child: child,
    );
    return radius == null
        ? ClipOval(child: w)
        : ClipRRect(borderRadius: radius!, child: w);
  }
}

/// The status bar height a [SafeArea] took away, so frost can still reach under it.
class StatusInset extends InheritedWidget {
  const StatusInset(
      {super.key, required this.top, this.bottom = 0, required super.child});

  final double top;

  /// The bottom inset the host's SafeArea consumed; 0 when it left it.
  final double bottom;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StatusInset>()?.top ?? 0;

  static double bottomOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StatusInset>()?.bottom ?? 0;

  /// Lays [child] out as if the host had not consumed the status bar: it
  /// reaches up behind it and sees that height as its own top padding.
  static Widget reclaim(BuildContext context, Widget child) {
    final mq = MediaQuery.of(context);
    final eaten = mq.padding.top > 0 ? 0.0 : of(context);
    if (eaten == 0) return child;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        top: -eaten,
        left: 0,
        right: 0,
        bottom: 0,
        child: MediaQuery(
          data: mq.copyWith(padding: mq.padding.copyWith(top: eaten)),
          child: StatusInset(
              top: 0, bottom: bottomOf(context), child: child),
        ),
      ),
    ]);
  }

  /// For a page: its own top padding, or the inset its host passes down
  /// when the page sits under the host's SafeArea.
  static double page(BuildContext context) {
    final pad = MediaQuery.paddingOf(context).top;
    return pad > 0 ? pad : of(context);
  }

  @override
  bool updateShouldNotify(StatusInset oldWidget) =>
      top != oldWidget.top || bottom != oldWidget.bottom;
}

/// The frosted strip a chat header floats on; the transcript scrolls under it.
class GlassTopFrame extends StatelessWidget {
  const GlassTopFrame(
      {super.key, required this.child, this.color, this.thread = false});

  /// Phone chat: the header layer ends where the rounded thread begins.
  final bool thread;

  final Widget child;
  final Color? color;

  /// Room the transcript leaves at its top so the newest-first scroll can
  /// still reach the oldest row from under the header.
  static const double inset = 52;
  static const double fade = 12;

  static final ValueNotifier<int> _settled = ValueNotifier(0);

  /// Call when a page that may hold a header stops moving.
  static void reflow() => _settled.value++;

  @override
  Widget build(BuildContext context) {
    final bg = color ?? AppColors.bg;
    final up = StatusInset.of(context);
    // Quiet v10: the status bar and header sit on solid ground, no blur;
    // a 24pt eased fade on the content side is the only transition.
    return Stack(clipBehavior: Clip.none, children: [
      if (thread)
        Positioned(
          top: -up,
          left: 0,
          right: 0,
          bottom: fade - MkThreadCap.reach,
          child: IgnorePointer(child: MkThreadCap.paint(bg)),
        )
      else
        Positioned(
          top: -up,
          left: 0,
          right: 0,
          bottom: -(24 - fade),
          child: IgnorePointer(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: ColoredBox(color: bg)),
                  Container(
                    height: 24,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0, 0.5, 1],
                        colors: [
                          bg,
                          bg.withValues(alpha: 0.6),
                          bg.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ]),
          ),
        ),
      Padding(
          padding: const EdgeInsets.only(bottom: fade),
          child: child),
    ]);
  }
}

/// Fades a scrolling body out under a floating header without painting a fill,
/// so a see-through desktop window stays see-through.
class TopFadeMask extends StatelessWidget {
  const TopFadeMask(
      {super.key, required this.clear, this.fade = 16, required this.child});

  final double clear;
  final double fade;
  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) {
          final h = r.height <= 0 ? 1.0 : r.height;
          final a = (clear / h).clamp(0.0, 1.0);
          final b = ((clear + fade) / h).clamp(a, 1.0);
          return LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0, a, b, 1],
            colors: const [
              Colors.transparent,
              Colors.transparent,
              Colors.white,
              Colors.white,
            ],
          ).createShader(r);
        },
        child: child,
      );
}

/// A [TopFadeMask] that ramps only while its scrollable child has content
/// hidden above, so a line sliced by the pane's top edge reads as softened and
/// the first row is untouched at rest.
class ScrolledTopFadeMask extends StatefulWidget {
  const ScrolledTopFadeMask({super.key, this.fade = 32, required this.child});

  final double fade;
  final Widget child;

  @override
  State<ScrolledTopFadeMask> createState() => _ScrolledTopFadeMaskState();
}

class _ScrolledTopFadeMaskState extends State<ScrolledTopFadeMask> {
  bool _hidden = false;

  bool _sync(ScrollMetrics m) {
    if (m.axis != Axis.vertical) return false;
    // A reversed list grows upward, so what sits above is "after".
    final above =
        m.axisDirection == AxisDirection.up ? m.extentAfter : m.extentBefore;
    final hidden = m.hasContentDimensions && above > 0.5;
    if (hidden == _hidden || !mounted) return false;
    // Metrics can change mid-layout (a list growing under a taller composer);
    // a rebuild then waits for the frame to finish.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hidden != hidden) setState(() => _hidden = hidden);
      });
    } else {
      setState(() => _hidden = hidden);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => n.depth == 0 && _sync(n.metrics),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) => n.depth == 0 && _sync(n.metrics),
          // Keep the mask mounted so toggling it never remounts the list.
          child: TopFadeMask(
              clear: 0, fade: _hidden ? widget.fade : 0, child: widget.child),
        ),
      );
}

