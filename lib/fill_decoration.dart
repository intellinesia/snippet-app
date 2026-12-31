import 'dart:ui' show lerpDouble;

import 'package:flutter/painting.dart';

/// Mixes two fills the way they look on screen: through their premultiplied
/// colour, so a fade between a solid fill and a see-through wash of another
/// colour (the Mac's 7% white hover over a dark panel) passes only through
/// shades between the two, never through a pale half-opaque plate.
///
/// Straight [Color.lerp] mixes the colour and the opacity on their own: half
/// way from a solid near-black to 7% white it paints a half-opaque mid grey,
/// far brighter than either end, for a frame or two. That was the white flash
/// on hover.
Color? lerpFill(Color? a, Color? b, double t) {
  if (a == null && b == null) return null;
  // A missing fill is no fill: the other one's colour at no opacity.
  final from = a ?? b!.withValues(alpha: 0);
  final to = b ?? a!.withValues(alpha: 0);
  final alpha = lerpDouble(from.a, to.a, t)!.clamp(0.0, 1.0);
  if (alpha == 0) return to.withValues(alpha: 0);
  double ch(double x, double y) =>
      ((lerpDouble(x * from.a, y * to.a, t)!) / alpha).clamp(0.0, 1.0);
  return Color.from(
    alpha: alpha,
    red: ch(from.r, to.r),
    green: ch(from.g, to.g),
    blue: ch(from.b, to.b),
    colorSpace: to.colorSpace,
  );
}

/// A [BoxDecoration] whose fill fades with [lerpFill], for anything that
/// animates its fill: hover, press, selection and focus. Everything else
/// fades as a [BoxDecoration] does.
class FillDecoration extends BoxDecoration {
  const FillDecoration({
    super.color,
    super.image,
    super.border,
    super.borderRadius,
    super.boxShadow,
    super.gradient,
    super.backgroundBlendMode,
    super.shape,
  });

  FillDecoration.from(BoxDecoration d)
      : super(
          color: d.color,
          image: d.image,
          border: d.border,
          borderRadius: d.borderRadius,
          boxShadow: d.boxShadow,
          gradient: d.gradient,
          backgroundBlendMode: d.backgroundBlendMode,
          shape: d.shape,
        );

  static FillDecoration? _mix(BoxDecoration? a, BoxDecoration? b, double t) {
    final plain = BoxDecoration.lerp(a, b, t);
    if (plain == null) return null;
    return FillDecoration(
      color: lerpFill(a?.color, b?.color, t),
      image: plain.image,
      border: plain.border,
      borderRadius: plain.borderRadius,
      boxShadow: plain.boxShadow,
      gradient: plain.gradient,
      backgroundBlendMode: plain.backgroundBlendMode,
      shape: plain.shape,
    );
  }

  @override
  BoxDecoration scale(double factor) =>
      FillDecoration.from(super.scale(factor));

  @override
  BoxDecoration? lerpFrom(Decoration? a, double t) {
    if (a == null) return _mix(null, this, t);
    if (a is BoxDecoration) return _mix(a, this, t);
    return super.lerpFrom(a, t);
  }

  @override
  BoxDecoration? lerpTo(Decoration? b, double t) {
    if (b == null) return _mix(this, null, t);
    if (b is BoxDecoration) return _mix(this, b, t);
    return super.lerpTo(b, t);
  }
}

/// A [ShapeDecoration] whose fill fades with [lerpFill], as
/// [FillDecoration] does for boxes.
class FillShapeDecoration extends ShapeDecoration {
  const FillShapeDecoration({super.color, required super.shape, super.shadows});

  static FillShapeDecoration? _mix(
      ShapeDecoration? a, ShapeDecoration? b, double t) {
    final plain = ShapeDecoration.lerp(a, b, t);
    if (plain == null) return null;
    return FillShapeDecoration(
        color: lerpFill(a?.color, b?.color, t),
        shape: plain.shape,
        shadows: plain.shadows);
  }

  @override
  ShapeDecoration? lerpFrom(Decoration? a, double t) {
    if (a == null || a is ShapeDecoration) {
      return _mix(a as ShapeDecoration?, this, t);
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeDecoration? lerpTo(Decoration? b, double t) {
    if (b == null || b is ShapeDecoration) {
      return _mix(this, b as ShapeDecoration?, t);
    }
    return super.lerpTo(b, t);
  }
}
