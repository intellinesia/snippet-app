import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/resize_band.dart';

/// How far a press reaches [target], walking out from its centre. This is the
/// area that answers, whatever is painted.
Size hitReach(WidgetTester tester, RenderBox target) {
  final centre = target.localToGlobal(target.size.center(Offset.zero));
  bool hits(Offset p) =>
      tester.hitTestOnBinding(p).path.any((h) => h.target == target);
  double run(Offset step) {
    var n = 0.0;
    while (n < 60 && hits(centre + step * (n + 0.25))) {
      n += 0.5;
    }
    return n;
  }

  if (!hits(centre)) return Size.zero;
  return Size(run(const Offset(-1, 0)) + run(const Offset(1, 0)),
      run(const Offset(0, -1)) + run(const Offset(0, 1)));
}

/// The box that takes the press for [finder]: itself or what it stands in.
RenderBox tapBox(WidgetTester tester, Finder finder) {
  final inside =
      find.descendant(of: finder, matching: find.byType(RawGestureDetector));
  final around = find.ancestor(of: finder, matching: _tappable);
  final at = inside.evaluate().isNotEmpty ? inside : around;
  return tester.renderObject<RenderBox>(at.first);
}

final _tappable = find.byElementPredicate((e) {
  if (e.widget is! RawGestureDetector) return false;
  var taps = false;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is! GestureDetector) return w is! RawGestureDetector;
    taps = w.onTap != null || w.onTapUp != null;
    return false;
  });
  return taps;
});

/// Every reachable tap target on screen under 28 either way. Text links and
/// lines of code are as high as their line; a [ResizeBand] is measured apart.
List<String> smallTargets(WidgetTester tester) {
  final view =
      Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  final out = <String>[];
  for (final e in _tappable.evaluate()) {
    if (e.findAncestorWidgetOfExactType<EditableText>() != null ||
        e.findAncestorWidgetOfExactType<ResizeBand>() != null) {
      continue;
    }
    final box = e.renderObject;
    if (box is! RenderBox || !box.hasSize) continue;
    if (!view.contains(box.localToGlobal(box.size.center(Offset.zero)))) {
      continue;
    }
    final reach = hitReach(tester, box);
    if (reach == Size.zero || (reach.width >= 28 && reach.height >= 28)) {
      continue;
    }
    final words = <String>[];
    void read(Element x) {
      final w = x.widget;
      if (w is Text) words.add(w.data ?? w.textSpan?.toPlainText() ?? '');
      x.visitChildren(read);
    }

    read(e);
    out.add('${reach.width}x${reach.height} "${words.join(' ')}"');
  }
  return out;
}
