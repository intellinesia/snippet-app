import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../desk/desk_tip.dart';
import '../gesture_physics.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import '../mobile_kit.dart' show MkGlass, MkGroup, kAndroidLook;
import '../tap_detector.dart';

/// Round 7 composer tokens, local so the theme file stays with its owner.
abstract final class C7 {
  static Color get row => AppColors.surface3;
  static Color get rowHi => Color.alphaBlend(
      AppColors.fg1.withValues(alpha: 0.07), AppColors.surface3);
  static double get pill => kMobile ? 56 : 52;
  static double get pillRadius => kMobile ? 28 : 26;
  // Board: 44 slots inside the phone field on both platforms (48 on Android).
  static double get btn => kMobile ? (kAndroidLook ? 48 : 44) : 40;
  static const double ends = 20;
  static const double inner = 4;
  static double get field => kMobile ? 15.5 : 16;
  // Phone spec: 15 on a 21 line; desktop keeps 22.
  static double get line => kMobile ? 21 : 22;
  static const SpringDescription morph =
      SpringDescription(mass: 1, stiffness: 700, damping: 46);
  static const SpringDescription tray =
      SpringDescription(mass: 1, stiffness: 450, damping: 38);
}

enum ComposerAction { mic, send, stop }

/// Mic, send and stop as one button that morphs between them on a spring.
class ComposerMorphButton extends StatefulWidget {
  const ComposerMorphButton({
    super.key,
    required this.action,
    this.enabled = true,
    this.busy = false,
    this.onTap,
    this.onLongPress,
    this.label,
  });

  final ComposerAction action;

  /// Overrides the spoken name, e.g. "Send voice note".
  final String? label;
  final bool enabled;
  final bool busy;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<ComposerMorphButton> createState() => _ComposerMorphButtonState();
}

class _ComposerMorphButtonState extends State<ComposerMorphButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _v = AnimationController.unbounded(
      vsync: this, value: widget.action.index.toDouble());

  @override
  void didUpdateWidget(ComposerMorphButton old) {
    super.didUpdateWidget(old);
    final to = widget.action.index.toDouble();
    if (old.action == widget.action) return;
    if (reduceMotion(context)) {
      _v.value = to;
    } else {
      springTo(_v, to, _v.velocity, spring: C7.morph, epsilon: 0.002);
    }
  }

  @override
  void dispose() {
    _v.dispose();
    super.dispose();
  }

  String get _label => switch (widget.action) {
        ComposerAction.mic => 'Record',
        ComposerAction.send => 'Send',
        ComposerAction.stop => 'Stop',
      };

  @override
  Widget build(BuildContext context) {
    final on = widget.enabled && widget.onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: widget.label ?? _label,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: on
            ? () {
                if (widget.action != ComposerAction.mic) {
                  HapticFeedback.selectionClick();
                }
                widget.onTap!();
              }
            : null,
        onLongPress: on && widget.onLongPress != null
            ? () {
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              }
            : null,
        child: AnimatedBuilder(
          animation: _v,
          builder: (context, _) => _paint(_v.value, on),
        ),
      ),
    );
  }

  Widget _paint(double v, bool on) {
    double w(int i) => (1 - (v - i).abs()).clamp(0.0, 1.0);
    final mic = w(0), send = w(1), stop = w(2);
    final sendFill = on ? AppColors.accentFill : C7.rowHi;
    final sendInk = on ? AppColors.accentFg : AppColors.fg3;
    final fill = Color.lerp(
        Color.lerp(sendFill.withValues(alpha: 0), sendFill, send)!,
        AppColors.fg1,
        stop)!;
    final ink = Color.lerp(
        Color.lerp(AppColors.fg2, sendInk, send)!, AppColors.bg, stop)!;
    return Container(
      width: C7.btn,
      height: C7.btn,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: Stack(alignment: Alignment.center, children: [
        if (mic > 0)
          Opacity(
            opacity: mic,
            child: Transform.scale(
                scale: 0.6 + 0.4 * mic,
                child: AppIcon('mic', size: 22, color: AppColors.fg2)),
          ),
        if (send > 0)
          Opacity(
            opacity: send,
            child: Transform.rotate(
              angle: (v - 1) * math.pi / 2,
              child: Transform.scale(
                scale: 0.6 + 0.4 * send,
                child: widget.busy
                    ? Spinner(size: 16, color: ink)
                    : AppIcon('arrow-up', size: 19, color: ink),
              ),
            ),
          ),
        if (stop > 0)
          Opacity(
            opacity: stop,
            child: Transform.scale(
              scale: 0.4 + 0.6 * stop,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: ink,
                  borderRadius: BorderRadius.circular(7 + (3 - 7) * stop),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// A bare 40px circular icon button, the pill's plus and mic.
class ComposerBareButton extends StatelessWidget {
  const ComposerBareButton(this.icon,
      {super.key,
      required this.label,
      required this.onTap,
      this.color,
      this.fill,
      this.size = 22,
      this.target});

  final String icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final Color? fill;
  final double size;

  /// Touch-target diameter; defaults to [C7.btn].
  final double? target;

  @override
  Widget build(BuildContext context) {
    if (kMobile) {
      final targetD = target ?? C7.btn;
      final faceD = fill == null ? targetD : 36.0;
      return Semantics(
        button: true,
        label: label,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () {
              tapHaptic();
              onTap();
            },
            child: SizedBox.square(
              dimension: targetD,
              child: Center(
                child: Container(
                  key: ValueKey('composer-bare-face-$icon'),
                  width: faceD,
                  height: faceD,
                  decoration: fill == null
                      ? null
                      : BoxDecoration(color: fill, shape: BoxShape.circle),
                  child: Center(
                      child: AppIcon(icon,
                          size: size, color: color ?? AppColors.fg2)),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final w = Semantics(
      button: true,
      label: label,
      child: Material(
        color: fill ?? Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () {
            tapHaptic();
            onTap();
          },
          child: SizedBox.square(
            dimension: target ?? C7.btn,
            child: Center(
                child:
                    AppIcon(icon, size: size, color: color ?? AppColors.fg2)),
          ),
        ),
      ),
    );
    return IconName(label, child: w);
  }
}

/// The flat Duet pill every composer state sits in.
class ComposerPillSurface extends StatelessWidget {
  const ComposerPillSurface(
      {super.key,
      required this.child,
      this.highlight = false,
      this.fill,
      this.radius,
      this.quiet = false,
      this.clip = false});

  /// Clips what's inside to the pill's inside edge, following its rounded
  /// corners, so a row that scrolls sideways (the phone's attachments) ends
  /// at the edge instead of running past it.
  final bool clip;

  final Widget child;
  final bool highlight;
  final Color? fill;
  final double? radius;

  /// Variant C transcript composer: a flat s2 capsule with a hairline edge
  /// instead of the iPhone glass or the Android tonal field.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    // Board: a 56 glass capsule on iPhone; a 52 filled s3 field on Android.
    if (kMobile && fill == null && !highlight) {
      if (quiet) {
        final edge = Border.all(color: AppColors.border2, width: 1);
        if (clip) {
          // The hairline drawn over the clipped content, so anything that
          // reaches the edge sits inside it. Same size as without the clip.
          return Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(28),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              border: edge,
            ),
            child: child,
          );
        }
        return Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(28),
            border: edge,
          ),
          child: child,
        );
      }
      final r = radius ?? (kAndroidLook ? 26.0 : C7.pillRadius);
      Widget body = Container(
        constraints: BoxConstraints(minHeight: kAndroidLook ? 52 : 56),
        padding:
            EdgeInsets.symmetric(horizontal: 6, vertical: kAndroidLook ? 2 : 6),
        child: child,
      );
      if (clip) {
        body = ClipRRect(borderRadius: BorderRadius.circular(r), child: body);
      }
      return kAndroidLook
          ? DecoratedBox(
              decoration: BoxDecoration(
                  color: AppColors.surface3,
                  borderRadius: BorderRadius.circular(r)),
              child: body)
          : MkGlass(radius: r, child: body);
    }
    final ring =
        highlight ? Border.all(color: AppColors.accent, width: 1.5) : null;
    final round = BorderRadius.circular(radius ?? C7.pillRadius);
    return Container(
      constraints: BoxConstraints(minHeight: C7.pill),
      // With the clip the ring is drawn over the content, so the padding
      // takes its width to keep the same size.
      padding: EdgeInsets.all(clip && highlight ? 5.5 : 4),
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        color: fill ?? (kMobile ? AppColors.surface2 : C7.row),
        borderRadius: round,
        border: clip ? null : ring,
      ),
      foregroundDecoration: clip && ring != null
          ? BoxDecoration(borderRadius: round, border: ring)
          : null,
      child: child,
    );
  }
}

/// Voice in the pill: discard, timer, wave, then stop or send.
class ComposerVoicePill extends StatelessWidget {
  const ComposerVoicePill({
    super.key,
    required this.recording,
    required this.time,
    required this.wave,
    required this.playing,
    required this.onDiscard,
    required this.onPlay,
    required this.onStop,
    required this.onSend,
    this.sending = false,
    this.onSeek,
    this.onMore,
  });

  final bool recording;
  final String time;
  final Widget wave;
  final bool playing;
  final bool sending;
  final VoidCallback onDiscard;
  final VoidCallback onPlay;
  final VoidCallback onStop;
  final VoidCallback onSend;
  final ValueChanged<double>? onSeek;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final bar = SizedBox(height: 28, child: wave);
    Widget track = bar;
    if (!recording && onSeek != null) {
      // Wraps [bar], not [track]: the builder runs later, when track is this
      // LayoutBuilder itself, which recursed until the stack overflowed.
      track = LayoutBuilder(
        builder: (_, c) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) =>
              onSeek!((d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0)),
          onHorizontalDragUpdate: (d) =>
              onSeek!((d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0)),
          child: SizedBox(height: C7.btn, child: Center(child: bar)),
        ),
      );
    }
    final timer = Row(mainAxisSize: MainAxisSize.min, children: [
      // Phone spec CH-09: no red anywhere; the timer alone says it is live.
      if (recording) ...[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
              color: kMobile ? AppColors.fg1 : AppColors.danger,
              shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
      ],
      Text(time,
          style: sans(kMobile ? 15 : 14,
              weight: kMobile ? FontWeight.w500 : null,
              tabular: true,
              color: recording ? AppColors.fg1 : AppColors.fg3)),
    ]);
    // The same pill the composer uses, so recording never changes the frame.
    return ComposerPillSurface(
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        ComposerBareButton('x', label: 'Discard', onTap: onDiscard),
        if (!recording)
          ComposerBareButton(playing ? 'pause' : 'play',
              label: playing ? 'Pause' : 'Play',
              onTap: onPlay,
              color: AppColors.fg1,
              size: 18),
        if (recording && kMobile)
          // Phone: timer, wave and hint move together under the finger.
          Expanded(
            child: _HintFade(
              builder: (shown) => _SlideToCancel(
                onCancel: onDiscard,
                builder: (dx, progress, armed) {
                  // The hint shows for the first second, then leaves the wave
                  // alone; sliding brings it back.
                  final hintOn = math.max(shown, progress > 0 ? 1.0 : 0.0);
                  final hint = armed ? 'Release to cancel' : 'Slide to cancel';
                  final style = sans(13,
                      height: 18 / 13,
                      weight: armed ? FontWeight.w500 : null,
                      color: armed ? AppColors.fg1 : AppColors.fg2);
                  final tp = TextPainter(
                      text: TextSpan(text: hint, style: style),
                      textDirection: TextDirection.ltr,
                      maxLines: 1)
                    ..layout();
                  final labelW = tp.width + 16;
                  tp.dispose();
                  // Timer and wave ride the finger; the hint glides to the
                  // left edge instead, so "Release to cancel" stays readable.
                  return Row(children: [
                    Transform.translate(
                      offset: Offset(dx, 0),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: timer),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: SizedBox(
                          height: 28,
                          child: Stack(children: [
                            Positioned.fill(
                              child: Transform.translate(
                                offset: Offset(dx, 0),
                                child: Opacity(
                                  opacity: (1 - 1.6 * progress).clamp(0.0, 1.0),
                                  child: hintOn <= 0
                                      ? wave
                                      : ShaderMask(
                                          blendMode: BlendMode.dstIn,
                                          shaderCallback: (r) => _hintGap(
                                              r, (labelW + 16) * hintOn),
                                          child: wave,
                                        ),
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment(-progress, 0),
                              child: IgnorePointer(
                                child: Opacity(
                                  opacity: hintOn,
                                  child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        AppIcon('chevron-left',
                                            size: 14, color: style.color),
                                        const SizedBox(width: 2),
                                        Text(hint, maxLines: 1, style: style),
                                      ]),
                                ),
                              ),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ]);
                },
              ),
            ),
          )
        else ...[
          if (recording)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: timer),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: track,
            ),
          ),
        ],
        if (!recording)
          Padding(padding: const EdgeInsets.only(right: 4), child: timer),
        if (recording)
          ComposerBareButton('pause',
              label: 'Stop and review', onTap: onStop, size: 18)
        else if (onMore != null)
          ComposerBareButton('mic', label: 'Record more', onTap: onMore!),
        const SizedBox(width: 4),
        ComposerMorphButton(
          action: ComposerAction.send,
          label: 'Send voice note',
          busy: sending,
          enabled: !sending,
          onTap: onSend,
        ),
      ]),
    );
  }
}

/// Gives [builder] 1 for the first second of a recording, then eases to 0.
class _HintFade extends StatefulWidget {
  const _HintFade({required this.builder});
  final Widget Function(double shown) builder;

  @override
  State<_HintFade> createState() => _HintFadeState();
}

class _HintFadeState extends State<_HintFade>
    with SingleTickerProviderStateMixin {
  // One second shown, then a 360ms fade; a ticker, not a timer, so nothing
  // is left pending when the pill goes away.
  static const _fade = Interval(1000 / 1360, 1, curve: Curves.easeOut);
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1360))
    ..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: _c,
      builder: (_, __) => widget.builder(1 - _fade.transform(_c.value)));
}

/// Clears a soft gap in the middle of the wave for the centred hint.
Shader _hintGap(Rect r, double gap) {
  final w = r.width <= 0 ? 1.0 : r.width;
  final a = ((w - gap) / 2 / w).clamp(0.0, 0.5);
  final b = (a + 8 / w).clamp(0.0, 0.5);
  const on = Color(0xFFFFFFFF), off = Color(0x00FFFFFF);
  return LinearGradient(
    colors: const [on, on, off, off, on, on],
    stops: [0, a, b, 1 - b, 1 - a, 1],
  ).createShader(r);
}

/// Horizontal drag that slides its content left with the finger and cancels
/// once released past the threshold; short of it the content springs back.
class _SlideToCancel extends StatefulWidget {
  const _SlideToCancel({required this.onCancel, required this.builder});

  final VoidCallback onCancel;
  final Widget Function(double dx, double progress, bool armed) builder;

  @override
  State<_SlideToCancel> createState() => _SlideToCancelState();
}

class _SlideToCancelState extends State<_SlideToCancel>
    with SingleTickerProviderStateMixin {
  static const double maxThreshold = 96;
  // Built in initState: a lazy controller first touched in dispose() looked up
  // TickerMode on a deactivated element.
  late final AnimationController _back;
  double _dx = 0;
  double _from = 0;
  bool _armed = false;

  @override
  void initState() {
    super.initState();
    _back = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 200))
      ..addListener(() => setState(() => _dx = _from * (1 - _ease())));
  }

  double _ease() => Curves.easeOutCubic.transform(_back.value);

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _update(double delta, double threshold) {
    _back.stop();
    setState(() {
      _dx = math.min(0.0, _dx + delta);
      final armed = -_dx >= threshold;
      if (armed != _armed) {
        _armed = armed;
        if (armed) HapticFeedback.mediumImpact();
      }
    });
  }

  void _end() {
    if (_armed) {
      setState(() {
        _dx = 0;
        _armed = false;
      });
      widget.onCancel();
      return;
    }
    _from = _dx;
    _back.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, c) {
      final threshold = math.min(maxThreshold, c.maxWidth * 0.35);
      final progress = (-_dx / threshold).clamp(0.0, 1.0);
      return GestureDetector(
        key: const ValueKey('voice-slide-cancel'),
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => _update(d.delta.dx, threshold),
        onHorizontalDragEnd: (_) => _end(),
        onHorizontalDragCancel: _end,
        child: ClipRect(child: widget.builder(_dx, progress, _armed)),
      );
    });
  }
}

/// A Duet group: rows on their own surface, 2px apart, rounder at the ends.
class ComposerGroup extends StatelessWidget {
  const ComposerGroup({super.key, required this.children, this.ends = C7.ends});

  final List<Widget> children;
  final double ends;

  @override
  Widget build(BuildContext context) {
    // Phone: the platform's grouped list, as in every other sheet.
    if (kMobile) return MkGroup(flush: true, children: children);
    final n = children.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < n; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(i == 0 ? ends : C7.inner),
              bottom: Radius.circular(i == n - 1 ? ends : C7.inner),
            ),
            child: children[i],
          ),
        ],
      ],
    );
  }
}
