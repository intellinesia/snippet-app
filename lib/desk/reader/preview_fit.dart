import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Shows as much of [child] as fits from the top, and ends at the bottom of
/// the last whole line of text, or the last whole row or block, so a preview
/// never shows half a line at its edge.
///
/// The child is laid out with its own height, as tall as it likes; only the
/// part above the cut is painted.
///
/// A heading drawn in one of [headings] is never the last thing shown: when
/// none of what follows it fits, the cut moves up above it.
class LineFitClip extends SingleChildRenderObjectWidget {
  const LineFitClip({super.key, this.headings = const {}, super.child});

  final Set<TextStyle> headings;

  @override
  RenderLineFitClip createRenderObject(BuildContext context) =>
      RenderLineFitClip()..headings = headings;

  @override
  void updateRenderObject(
          BuildContext context, RenderLineFitClip renderObject) =>
      renderObject.headings = headings;
}

class RenderLineFitClip extends RenderProxyBox {
  Set<TextStyle> _headings = const {};
  set headings(Set<TextStyle> v) {
    if (setEquals(v, _headings)) return;
    _headings = v;
    markNeedsPaint();
  }

  bool _isHeading(RenderParagraph o) {
    if (_headings.isEmpty) return false;
    var found = false;
    o.text.visitChildren((span) {
      final st = span is TextSpan ? span.style : null;
      // Matched by how it looks, since a sheet's styles come back merged.
      if (st != null &&
          _headings.any((h) =>
              h.fontSize == st.fontSize &&
              h.height == st.height &&
              h.fontWeight == st.fontWeight &&
              h.color == st.color)) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  /// Where the painted part ends, in this box.
  double _cut = 0;

  @visibleForTesting
  double get cut => _cut;

  @override
  void performLayout() {
    final c = constraints;
    child!.layout(BoxConstraints(minWidth: c.minWidth, maxWidth: c.maxWidth),
        parentUsesSize: true);
    size = c.constrain(Size(child!.size.width,
        c.maxHeight.isFinite ? c.maxHeight : child!.size.height));
  }

  /// The bottom of the lowest line that ends inside [height], moved up
  /// above a heading that would be left with nothing under it.
  double _lastWholeLine(double height) {
    // Every line and leaf: its bottom, and the top of a heading it is in.
    final ends = <({double bottom, double? headingTop})>[];
    void visit(RenderObject o) {
      if (o is RenderParagraph) {
        if (!o.hasSize) return;
        final at = o.getTransformTo(this);
        final text = o.text.toPlainText();
        final boxes = text.isEmpty
            ? const <TextBox>[]
            : o.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: text.length));
        final top = _isHeading(o)
            ? MatrixUtils.transformPoint(at, Offset.zero).dy
            : null;
        // Lines: the fragments of one line share a bottom.
        for (final b in boxes) {
          ends.add((
            bottom: MatrixUtils.transformPoint(at, Offset(0, b.bottom)).dy,
            headingTop: top
          ));
        }
        return;
      }
      var leaf = true;
      o.visitChildren((c) {
        leaf = false;
        visit(c);
      });
      // An empty gap between blocks shows nothing, so it is no end.
      final gap = o is RenderConstrainedBox || o is RenderLimitedBox;
      if (leaf && !gap && o is RenderBox && o.hasSize) {
        // A rule, a picture or an empty cell: whole, or not at all.
        final at = o.getTransformTo(this);
        ends.add((
          bottom: MatrixUtils.transformPoint(at, Offset(0, o.size.height)).dy,
          headingTop: null
        ));
      }
    }

    visit(child!);
    var limit = height + 0.5;
    for (var tries = 0; tries < 6; tries++) {
      ({double bottom, double? headingTop})? last;
      for (final e in ends) {
        if (e.bottom <= limit && (last == null || e.bottom > last.bottom)) {
          last = e;
        }
      }
      if (last == null) return 0;
      final top = last.headingTop;
      // Something below the heading fits: keep it. Otherwise end above it.
      if (top == null || top <= 0.5) return last.bottom;
      limit = top - 0.01;
    }
    return 0;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // Read once everything is laid out: lines are only known then.
    _cut = _lastWholeLine(size.height);
    if (_cut <= 0) return;
    layer = context.pushClipRect(needsCompositing, offset,
        Offset.zero & Size(size.width, _cut), super.paint,
        oldLayer: layer as ClipRectLayer?);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      position.dy <= _cut && super.hitTestChildren(result, position: position);
}

/// A preview often holds only the start of a file. Ends it at its last
/// whole line, closes a code block left open, and drops a table row, a bold
/// run or a link cut off partway, so nothing falls back to its raw marks.
String previewMarkdown(String text, {required bool cutShort}) {
  var t = text.replaceAll('\r', '');
  if (cutShort) {
    final nl = t.lastIndexOf('\n');
    if (nl > 0) t = t.substring(0, nl);
  }
  final lines = t.split('\n');
  var fenced = false;
  for (final l in lines) {
    if (RegExp(r'^\s{0,3}(```|~~~)').hasMatch(l)) fenced = !fenced;
  }
  if (fenced) {
    lines.add('```');
  } else if (cutShort && lines.isNotEmpty) {
    // A last line with an odd number of ** or an open [ was cut inside
    // its marks: leave it out.
    final last = lines.last;
    final stars = '**'.allMatches(last).length;
    final open = '['.allMatches(last).length > ']('.allMatches(last).length;
    if (stars.isOdd || open || '`'.allMatches(last).length.isOdd) {
      lines.removeLast();
    }
  }
  return lines.join('\n');
}

/// Long table cells shortened, so a small table keeps its shape: the table
/// runs on past the tile's edge rather than wrapping every word.
String shortenTableCells(String md, {int max = 26}) {
  final cell = RegExp(r'^\s*\|.*\|\s*$');
  return md.split('\n').map((l) {
    if (!cell.hasMatch(l) || RegExp(r'^\s*\|?[\s:|-]+\|?\s*$').hasMatch(l)) {
      return l;
    }
    final parts = l.trim().split('|');
    return [
      for (final p in parts)
        p.trim().length > max ? ' ${p.trim().substring(0, max - 1)}\u2026 ' : p
    ].join('|');
  }).join('\n');
}
