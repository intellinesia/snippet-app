import '../name_value_line.dart' show RenderFitText;
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../platform.dart';
import '../theme.dart';

/// A name in full, and a line under it, beside or [below] its target. It has
/// its own
/// overlay because the app turns Flutter's tooltips off everywhere.
class DeskTip extends StatefulWidget {
  const DeskTip(
      {super.key,
      required this.title,
      this.state,
      this.below = false,
      required this.child});
  final String title;
  final String? state;
  final bool below;
  final Widget child;

  @override
  State<DeskTip> createState() => _DeskTipState();
}

/// Whether [o] already shows its words in full: then a tip would only say
/// them again. A control showing only an icon, or a count, or a name cut
/// short, still gets its tip, so the full name can be read.
@visibleForTesting
bool wordsShown(RenderObject? o) {
  final letter = RegExp(r'\p{L}', unicode: true);
  var words = false, cut = false;
  void visit(RenderObject r) {
    if (cut) return;
    if (r is RenderFitText) {
      words = true;
      if (r.isCut) cut = true;
      return;
    }
    if (r is RenderParagraph) {
      if (!r.hasSize || !letter.hasMatch(r.text.toPlainText())) return;
      words = true;
      if (r.didExceedMaxLines ||
          r.getMaxIntrinsicWidth(double.infinity) > r.size.width + 0.5) {
        cut = true;
      }
      return;
    }
    r.visitChildren(visit);
  }

  if (o != null) visit(o);
  return words && !cut;
}

/// ⌘ or Ctrl with [key], as this machine writes it.
String deskShortcut(String key) => kMacOS ? '⌘ $key' : 'Ctrl+$key';

/// The name of a button that shows only an icon, and its [shortcut].
class IconName extends StatelessWidget {
  const IconName(this.name,
      {super.key,
      this.shortcut,
      this.excludeFromSemantics = false,
      required this.child});
  final String name;
  final String? shortcut;

  /// For a [child] that already says its own name.
  final bool excludeFromSemantics;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (kMobile) {
      return Tooltip(
          message: name,
          excludeFromSemantics: excludeFromSemantics,
          child: child);
    }
    // A tooltip alone is a hint to a screen reader, not the button's name.
    final named = Tooltip(
        message: name, excludeFromSemantics: true, child: child);
    return DeskTip(
        title: name,
        state: shortcut,
        below: true,
        child: excludeFromSemantics
            ? named
            : Semantics(label: name, child: named));
  }
}

class _DeskTipState extends State<DeskTip> with KeyFocusMark {
  final _portal = OverlayPortalController();
  Timer? _timer;
  bool _hover = false;
  bool _keyed = false;

  @override
  void initState() {
    super.initState();
    movingByKeyboard.addListener(_onKeyed);
  }

  /// Focus can already be here when the first key says it was a keyboard move.
  void _onKeyed() {
    if (keyFocus != _keyed) _update();
  }

  void _update({bool? hover}) {
    _hover = hover ?? _hover;
    _keyed = keyFocus;
    _timer?.cancel();
    if (_hover || _keyed) {
      _timer = Timer(const Duration(milliseconds: 400), () {
        if (mounted && !wordsShown(context.findRenderObject())) _portal.show();
      });
    } else if (_portal.isShowing) {
      _portal.hide();
    }
  }

  void _dismiss() {
    _timer?.cancel();
    if (_portal.isShowing) _portal.hide();
  }

  @override
  void dispose() {
    movingByKeyboard.removeListener(_onKeyed);
    _timer?.cancel();
    super.dispose();
  }

  Rect _target(BuildContext overlay) {
    final box = context.findRenderObject() as RenderBox?;
    final over = Overlay.of(overlay).context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return Rect.zero;
    return box.localToGlobal(Offset.zero, ancestor: over) & box.size;
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (overlay) => Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: CustomSingleChildLayout(
                delegate: _Beside(_target(overlay), widget.below),
                child: _Tip(title: widget.title, state: widget.state),
              ),
            ),
          ),
        ),
        child: MouseRegion(
          onEnter: (_) => _update(hover: true),
          onExit: (_) => _update(hover: false),
          child: Listener(
            onPointerDown: (_) => _dismiss(),
            onPointerSignal: (_) => _dismiss(),
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (on) {
                focusChanged(on);
                _update();
              },
              child: widget.child,
            ),
          ),
        ),
      );
}

class _Beside extends SingleChildLayoutDelegate {
  _Beside(this.target, this.below);
  final Rect target;
  final bool below;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) => BoxConstraints(
      maxWidth: below ? 360 : 280, maxHeight: box.maxHeight - 16);

  @override
  Offset getPositionForChild(Size size, Size child) {
    if (below) {
      final under = target.bottom + 4;
      final fits = under + child.height + 8 <= size.height;
      return Offset(math.min(target.left, size.width - child.width - 8),
          fits ? under : target.top - child.height - 4);
    }
    return Offset(
        target.right + 4,
        (target.center.dy - child.height / 2)
            .clamp(8.0, size.height - child.height - 8));
  }

  @override
  bool shouldRelayout(_Beside old) =>
      old.target != target || old.below != below;
}

class _Tip extends StatelessWidget {
  const _Tip({required this.title, this.state});
  final String title;
  final String? state;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('desk-tip'),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
        decoration: BoxDecoration(
          color: Desk.tipFill,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Desk.tipEdge),
          boxShadow: Desk.readerShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: sans(13.5, height: 19 / 13.5, color: Desk.onSelected)
                    .copyWith(fontWeight: FontWeight.w500)),
            if (state != null)
              Text(state!,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, height: 18 / 13, color: Desk.tipSecond)),
          ],
        ),
      );
}
