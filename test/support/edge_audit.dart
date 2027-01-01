import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/work_mark.dart';
import 'package:snippet/widgets.dart' show AppIcon;

/// One thing that sits off a page's edges or off its row's centre line.
class EdgeIssue {
  EdgeIssue(this.what, this.problem, this.by);
  final String what;
  final String problem;
  final double by;
  @override
  String toString() => '$what: $problem by ${by.toStringAsFixed(1)}';
}

/// Why a widget may sit outside the edges. Each named exception carries a
/// reason, so the list reads as a decision, not a loophole.
class EdgeExemption {
  const EdgeExemption(this.reason, this.matches);
  final String reason;
  final bool Function(Element e) matches;
}

/// Measures every visible piece of words, icon and working mark inside
/// [within]: whether it starts left of [left], ends right of [right], or,
/// for an icon or mark beside words in a row, sits off the centre line of
/// the words' first line. [exempt] names what may.
List<EdgeIssue> edgeAudit(
  WidgetTester t, {
  required Finder within,
  required double left,
  required double right,
  List<EdgeExemption> exempt = const [],
  double slack = 0.5,
  double centreSlack = 1.5,
  bool Function(Rect r)? region,
}) {
  final issues = <EdgeIssue>[];
  final screen = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
  bool skip(Element e) {
    for (final x in exempt) {
      if (x.matches(e)) return true;
    }
    return false;
  }

  String name(Element e) => switch (e.widget) {
        RichText(:final text) => '"${_short(text.toPlainText())}"',
        AppIcon(:final name) => 'icon $name',
        WorkMark(:final state) => 'mark ${state.name}',
        _ => e.widget.runtimeType.toString(),
      };

  for (final type in [RichText, AppIcon, WorkMark]) {
    for (final e in find
        .descendant(of: within, matching: find.byType(type))
        .evaluate()) {
      final b = e.renderObject;
      if (b is! RenderBox || !b.attached || !b.hasSize || b.size.isEmpty) {
        continue;
      }
      if (e.widget is RichText &&
          ((e.widget as RichText).text.toPlainText().trim().isEmpty ||
              _inside<AppIcon>(e))) {
        continue;
      }
      final whole = b.localToGlobal(Offset.zero) & b.size;
      // Out of view (scrolled away, or a page off screen) is not on show;
      // what a clip or a fade cuts off is not either.
      if (!whole.overlaps(screen)) continue;
      final r = _shown(b, whole);
      if (r == null) continue;
      if (region != null && !region(r)) continue;
      if (skip(e)) continue;
      // Text measures its laid-out lines, not its box: a right-aligned or
      // centred line's box can be wider than its words.
      var box = r;
      if (b is RenderParagraph) {
        final boxes = b.getBoxesForSelection(TextSelection(
            baseOffset: 0, extentOffset: b.text.toPlainText().length));
        if (boxes.isNotEmpty) {
          var u = boxes.first.toRect();
          for (final x in boxes) {
            u = u.expandToInclude(x.toRect());
          }
          box = u.shift(whole.topLeft).intersect(r);
        }
      }
      // An icon pushed into a bigger box (a 44pt button) draws its glyph
      // centred at its own size: measure the glyph.
      if (e.widget is AppIcon) {
        RenderBox? glyph;
        void down(Element x) {
          if (glyph != null) return;
          if (x.widget is Icon && x.renderObject is RenderBox) {
            glyph = x.renderObject as RenderBox;
            return;
          }
          x.visitChildren(down);
        }

        e.visitChildren(down);
        final g = glyph;
        if (g != null && g.hasSize) {
          box = (g.localToGlobal(Offset.zero) & g.size).intersect(r);
        }
      }
      if (box.left < left - slack) {
        issues.add(EdgeIssue(name(e), 'starts left of the edge', left - box.left));
      }
      if (box.right > right + slack) {
        issues.add(EdgeIssue(name(e), 'ends right of the edge', box.right - right));
      }
      // An icon or a mark beside words: on their first line's centre.
      if (e.widget is! RichText) {
        final words = _wordsBeside(e);
        if (words != null) {
          final wb = words.renderObject as RenderParagraph;
          final top = wb.localToGlobal(Offset.zero).dy;
          final line = wb.getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 1));
          if (line.isNotEmpty) {
            final mid = top + line.first.toRect().center.dy;
            final off = (r.center.dy - mid).abs();
            if (off > centreSlack) {
              issues.add(EdgeIssue(name(e),
                  'off the centre of "${_short(wb.text.toPlainText())}"', off));
            }
          }
        }
      }
    }
  }
  return issues;
}

String _short(String s) {
  final one = s.replaceAll('\n', ' ').trim();
  return one.length > 40 ? '${one.substring(0, 40)}…' : one;
}

// What of [r] is painted: nothing under an Offstage or faded out, and only
// the part inside every clip above it. Null when none of it shows.
Rect? _shown(RenderBox b, Rect r) {
  var out = r;
  RenderObject? o = b;
  while (o != null) {
    if (o is RenderOffstage && o.offstage) return null;
    if (o is RenderOpacity && o.opacity == 0) return null;
    if (o is RenderAnimatedOpacity && o.opacity.value == 0) return null;
    final clips = o is RenderClipRect ||
        o is RenderClipRRect ||
        o is RenderClipPath ||
        o is RenderViewport ||
        o is RenderShaderMask ||
        (o is RenderFlex && o.clipBehavior != Clip.none);
    if (clips && !identical(o, b)) {
      final c = o as RenderBox;
      if (c.hasSize) {
        final cr = c.localToGlobal(Offset.zero) & c.size;
        if (!cr.overlaps(out)) return null;
        out = out.intersect(cr);
      }
    }
    o = o.parent;
  }
  return out;
}

// The words that start a row beside [icon]: the first text after it in the
// nearest horizontal Flex that holds both.
Element? _wordsBeside(Element icon) {
  Element? flex;
  Element? child;
  icon.visitAncestorElements((a) {
    if (a.widget is Flex && (a.widget as Flex).direction == Axis.horizontal) {
      flex = a;
      return false;
    }
    child = a;
    return true;
  });
  if (flex == null) return null;
  Element? found;
  var after = false;
  flex!.visitChildElements((c) {
    if (found != null) return;
    if (identical(c, child) || _holds(c, icon)) {
      after = true;
      return;
    }
    if (!after) return;
    found = _firstParagraph(c);
  });
  return found;
}

bool _holds(Element a, Element b) {
  var yes = false;
  b.visitAncestorElements((x) {
    if (identical(x, a)) {
      yes = true;
      return false;
    }
    return true;
  });
  return yes;
}

Element? _firstParagraph(Element e) {
  if (e.renderObject is RenderParagraph && e.widget is RichText) return e;
  Element? hit;
  e.visitChildElements((c) {
    hit ??= _firstParagraph(c);
  });
  return hit;
}

bool _inside<T extends Widget>(Element e) {
  var yes = false;
  e.visitAncestorElements((a) {
    if (a.widget is T) {
      yes = true;
      return false;
    }
    return true;
  });
  return yes;
}

/// A piece set in the middle of what holds it, such as an empty or error
/// state, or a centred preview: centred on its nearest Center or Align.
final centredExemption = EdgeExemption(
    'a centred empty state, error or preview is placed by its middle, not '
    'by the page\u2019s edge', (e) {
  final b = e.renderObject;
  if (b is! RenderBox || !b.hasSize) return false;
  final mid = b.localToGlobal(b.size.center(Offset.zero)).dx;
  var hit = false;
  e.visitAncestorElements((a) {
    final w = a.widget;
    final centred = w is Center ||
        (w is Align && w.alignment == Alignment.center) ||
        (w is Column && w.crossAxisAlignment == CrossAxisAlignment.center) ||
        (w is Text && w.textAlign == TextAlign.center) ||
        (w is RichText && w.textAlign == TextAlign.center);
    if (centred) {
      final ab = a.renderObject;
      if (ab is RenderBox && ab.hasSize) {
        final am = ab.localToGlobal(ab.size.center(Offset.zero)).dx;
        if ((am - mid).abs() < 2) {
          hit = true;
          return false;
        }
      }
    }
    return true;
  });
  return hit;
});
