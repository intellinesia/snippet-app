import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A name and a quieter value after it on one line, as a menu row's profile
/// and its model. The name always gets its room first; the value takes what
/// is left at the line's end and gives way, shortened by [FitText] or left
/// out when too little is left to read.
class NameValueLine extends MultiChildRenderObjectWidget {
  NameValueLine({
    super.key,
    required Widget name,
    required Widget value,
    this.gap = 8,
    this.leastValue = 24,
  }) : super(children: [name, value]);

  final double gap;

  /// Less room than this and the value is left out.
  final double leastValue;

  @override
  RenderNameValueLine createRenderObject(BuildContext context) =>
      RenderNameValueLine(gap: gap, leastValue: leastValue);

  @override
  void updateRenderObject(
      BuildContext context, RenderNameValueLine renderObject) {
    renderObject
      ..gap = gap
      ..leastValue = leastValue;
  }
}

class _LineParentData extends ContainerBoxParentData<RenderBox> {}

class RenderNameValueLine extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LineParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _LineParentData> {
  RenderNameValueLine({required double gap, required double leastValue})
      : _gap = gap,
        _leastValue = leastValue;

  double _gap;
  set gap(double v) {
    if (v == _gap) return;
    _gap = v;
    markNeedsLayout();
  }

  double _leastValue;
  set leastValue(double v) {
    if (v == _leastValue) return;
    _leastValue = v;
    markNeedsLayout();
  }

  /// Whether the value had room this layout.
  bool get showsValue => _shows;
  bool _shows = true;

  RenderBox get _name => firstChild!;
  RenderBox get _value => childAfter(firstChild!)!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LineParentData) {
      child.parentData = _LineParentData();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _name.getMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _name.getMaxIntrinsicWidth(height) +
      _gap +
      _value.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) => math.max(
      _name.getMinIntrinsicHeight(width), _value.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) => math.max(
      _name.getMaxIntrinsicHeight(width), _value.getMaxIntrinsicHeight(width));

  (Size, Size, bool, double) _measure(
      BoxConstraints c, Size Function(RenderBox, BoxConstraints) lay) {
    final most = c.maxWidth.isFinite
        ? c.maxWidth
        : computeMaxIntrinsicWidth(double.infinity);
    final n =
        lay(_name, BoxConstraints(maxWidth: most, maxHeight: c.maxHeight));
    final room = most - n.width - _gap;
    var shows = room >= _leastValue;
    final v = lay(_value,
        BoxConstraints(maxWidth: shows ? room : 0, maxHeight: c.maxHeight));
    if (v.width <= 0) shows = false;
    return (n, v, shows, most);
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final (n, v, shows, most) =
        _measure(constraints, (b, c) => b.getDryLayout(c));
    return constraints
        .constrain(Size(most, math.max(n.height, shows ? v.height : 0)));
  }

  @override
  void performLayout() {
    final (n, v, shows, most) = _measure(constraints, (b, c) {
      b.layout(c, parentUsesSize: true);
      return b.size;
    });
    _shows = shows;
    size = constraints
        .constrain(Size(most, math.max(n.height, shows ? v.height : 0)));
    (_name.parentData! as _LineParentData).offset =
        Offset(0, (size.height - n.height) / 2);
    (_value.parentData! as _LineParentData).offset =
        Offset(size.width - v.width, (size.height - v.height) / 2);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.paintChild(
        _name, (_name.parentData! as _LineParentData).offset + offset);
    if (_shows) {
      context.paintChild(
          _value, (_value.parentData! as _LineParentData).offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [if (_shows) _value, _name]) {
      final at = (child.parentData! as _LineParentData).offset;
      final hit = result.addWithPaintOffset(
          offset: at,
          position: position,
          hitTest: (r, p) => child.hitTest(r, position: p));
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(_name);
    if (_shows) visitor(_value);
  }
}

/// One line of text that fits its room by shortening itself: in full where
/// it fits; a path to its last part ("…/last"); then cut in the middle, so
/// both ends of a long id still show. A screen reader hears it in full.
class FitText extends LeafRenderObjectWidget {
  const FitText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  RenderFitText createRenderObject(BuildContext context) => RenderFitText(
        text: text,
        style: style,
        scaler: MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling,
        direction: Directionality.maybeOf(context) ?? TextDirection.ltr,
      );

  @override
  void updateRenderObject(BuildContext context, RenderFitText renderObject) {
    renderObject
      ..text = text
      ..style = style
      ..scaler = MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling
      ..direction = Directionality.maybeOf(context) ?? TextDirection.ltr;
  }
}

/// The ways [text] can be shortened, longest first.
@visibleForTesting
String fitTextTo(String text, bool Function(String) fits) {
  if (fits(text)) return text;
  final slash = text.lastIndexOf('/');
  final last =
      slash >= 0 && slash < text.length - 1 ? text.substring(slash + 1) : text;
  if (last != text && fits('…/$last')) return '…/$last';
  // The most characters that fit around an ellipsis in the middle.
  String cut(int keep) {
    final head = (keep + 1) ~/ 2, tail = keep ~/ 2;
    return '${last.substring(0, head)}…${last.substring(last.length - tail)}';
  }

  var lo = 0, hi = last.length - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    fits(cut(mid)) ? lo = mid : hi = mid - 1;
  }
  return lo < 2 ? '' : cut(lo);
}

class RenderFitText extends RenderBox {
  RenderFitText({
    required String text,
    required TextStyle style,
    required TextScaler scaler,
    required TextDirection direction,
  })  : _text = text,
        _style = style,
        _scaler = scaler,
        _direction = direction;

  String _text;
  set text(String v) {
    if (v == _text) return;
    _text = v;
    markNeedsLayout();
    markNeedsSemanticsUpdate();
  }

  TextStyle _style;
  set style(TextStyle v) {
    if (v == _style) return;
    _style = v;
    markNeedsLayout();
  }

  TextScaler _scaler;
  set scaler(TextScaler v) {
    if (v == _scaler) return;
    _scaler = v;
    markNeedsLayout();
  }

  TextDirection _direction;
  set direction(TextDirection v) {
    if (v == _direction) return;
    _direction = v;
    markNeedsLayout();
  }

  TextPainter? _shown;

  /// The words shown now, and whether they are shorter than the text.
  String get shownText => _shownText;
  String _shownText = '';
  bool get isCut => _shownText != _text;

  TextPainter _paint(String s) => TextPainter(
        text: TextSpan(text: s, style: _style),
        textScaler: _scaler,
        textDirection: _direction,
        maxLines: 1,
      )..layout();

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) {
    final p = _paint(_text);
    final w = p.width;
    p.dispose();
    return w;
  }

  @override
  double computeMinIntrinsicHeight(double width) => _lineHeight();
  @override
  double computeMaxIntrinsicHeight(double width) => _lineHeight();

  double _lineHeight() {
    final p = _paint('Ag');
    final h = p.height;
    p.dispose();
    return h;
  }

  (String, Size) _fit(double room) {
    TextPainter? last;
    final s = fitTextTo(_text, (c) {
      last?.dispose();
      last = _paint(c);
      return last!.width <= room + 0.01;
    });
    last?.dispose();
    if (s.isEmpty) return ('', Size.zero);
    final p = _paint(s);
    final size = Size(p.width, p.height);
    p.dispose();
    return (s, size);
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      constraints.constrain(_fit(constraints.maxWidth).$2);

  @override
  void performLayout() {
    final (s, fitted) = _fit(constraints.maxWidth);
    _shownText = s;
    _shown?.dispose();
    _shown = s.isEmpty ? null : _paint(s);
    size = constraints.constrain(fitted);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _shown?.paint(context.canvas, offset);
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..label = _text
      ..textDirection = _direction;
  }

  @override
  void dispose() {
    _shown?.dispose();
    super.dispose();
  }
}
