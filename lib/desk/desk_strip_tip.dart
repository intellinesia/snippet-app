import 'dart:async';

import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../theme.dart';

/// The full name, and what it is doing, beside a strip item. It has its own
/// overlay because the app turns Flutter's tooltips off everywhere.
class DeskStripTip extends StatefulWidget {
  const DeskStripTip(
      {super.key, required this.title, this.state, required this.child});
  final String title;
  final String? state;
  final Widget child;

  static const wait = Duration(milliseconds: 400);

  @override
  State<DeskStripTip> createState() => _DeskStripTipState();
}

class _DeskStripTipState extends State<DeskStripTip> {
  final _portal = OverlayPortalController();
  Timer? _timer;
  bool _hover = false;
  bool _focus = false;

  void _update({bool? hover, bool? focus}) {
    _hover = hover ?? _hover;
    _focus = focus ?? _focus;
    _timer?.cancel();
    if (_hover || _focus) {
      _timer = Timer(DeskStripTip.wait, () {
        if (mounted) _portal.show();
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
                delegate: _Beside(_target(overlay)),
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
              onFocusChange: (on) => _update(
                  focus: on &&
                      FocusManager.instance.highlightMode ==
                          FocusHighlightMode.traditional),
              child: widget.child,
            ),
          ),
        ),
      );
}

class _Beside extends SingleChildLayoutDelegate {
  _Beside(this.target);
  final Rect target;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) =>
      BoxConstraints(maxWidth: 280, maxHeight: box.maxHeight - 16);

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
      target.right + 4,
      (target.center.dy - child.height / 2)
          .clamp(8.0, size.height - child.height - 8));

  @override
  bool shouldRelayout(_Beside old) => old.target != target;
}

class _Tip extends StatelessWidget {
  const _Tip({required this.title, this.state});
  final String title;
  final String? state;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('desk-strip-tip'),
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
                    .copyWith(fontWeight: FontWeight.w600)),
            if (state != null)
              Text(state!,
                  style: sans(13, height: 18 / 13, color: Desk.tipSecond)),
          ],
        ),
      );
}
