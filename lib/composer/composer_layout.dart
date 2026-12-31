import '../desk/reader/density.dart';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

enum ComposerSlot { attach, field, controls }

/// The text between its buttons while it fits on one line, then across the
/// whole box with the buttons on a line of their own.
class ComposerLayout
    extends SlottedMultiChildRenderObjectWidget<ComposerSlot, RenderBox> {
  const ComposerLayout({
    super.key,
    required this.attach,
    required this.field,
    required this.controls,
    required this.line,
    required this.row,
  });

  final Widget? attach;
  final Widget field;
  final Widget controls;

  /// The height of one line of text, and of the row of buttons.
  final double line;
  final double row;

  @override
  Iterable<ComposerSlot> get slots => ComposerSlot.values;

  @override
  Widget? childForSlot(ComposerSlot slot) => switch (slot) {
        ComposerSlot.attach => attach,
        ComposerSlot.field => field,
        ComposerSlot.controls => controls,
      };

  @override
  RenderComposerLayout createRenderObject(BuildContext context) =>
      RenderComposerLayout(line, row);

  @override
  void updateRenderObject(
          BuildContext context, RenderComposerLayout renderObject) =>
      renderObject
        ..line = line
        ..row = row;
}

class RenderComposerLayout extends RenderBox
    with SlottedContainerRenderObjectMixin<ComposerSlot, RenderBox> {
  RenderComposerLayout(this._line, this._row);

  double _line, _row;
  set line(double v) {
    if (v == _line) return;
    _line = v;
    markNeedsLayout();
  }

  set row(double v) {
    if (v == _row) return;
    _row = v;
    markNeedsLayout();
  }

  static const _side = 6.0, _gap = 8.0;

  /// From the + button's edge to the words: 12 from the glyph itself.
  static const _plusGap = 6.0;

  RenderBox? get _attach => childForSlot(ComposerSlot.attach);
  RenderBox get _field => childForSlot(ComposerSlot.field)!;
  RenderBox get _controls => childForSlot(ComposerSlot.controls)!;

  void _put(RenderBox child, double x, double y) =>
      (child.parentData! as BoxParentData).offset = Offset(x, y);

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final loose = BoxConstraints(maxWidth: width);
    final attach = _attach, field = _field, controls = _controls;
    attach?.layout(loose, parentUsesSize: true);
    controls.layout(loose, parentUsesSize: true);
    // The words start a short step after the + glyph; the + keeps its
    // whole click area.
    final left = attach == null
        ? _side
        : attach.size.width + (kTightChat ? _plusGap : 4);
    final right = controls.size.width;
    final inline = math.max(0.0, width - left - _gap - right);
    final row = math.max(
        _row, math.max(attach?.size.height ?? 0, controls.size.height));
    final wraps = field.getMinIntrinsicHeight(inline) > _line * 1.5;

    final double height;
    if (wraps) {
      field.layout(
          BoxConstraints(
              minWidth: math.max(0, width - 2 * _side),
              maxWidth: math.max(0, width - 2 * _side),
              maxHeight: math.max(
                  _line, constraints.maxHeight - row - _gap - _side)),
          parentUsesSize: true);
      _put(field, _side, _side);
      height = _side + field.size.height + _gap + row;
    } else {
      field.layout(BoxConstraints(minWidth: inline, maxWidth: inline),
          parentUsesSize: true);
      height = math.max(row, field.size.height);
      _put(field, left, (height - field.size.height) / 2);
    }
    if (attach != null) {
      _put(attach, 0, height - row + (row - attach.size.height) / 2);
    }
    _put(controls, width - right,
        height - row + (row - controls.size.height) / 2);
    size = constraints.constrain(Size(width, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(
          child, offset + (child.parentData! as BoxParentData).offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in children) {
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, at) => child.hitTest(result, position: at),
      );
      if (hit) return true;
    }
    return false;
  }
}
