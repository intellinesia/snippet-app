import 'package:flutter/material.dart';

import 'platform.dart';
import 'toast.dart' show DesktopToasts;

/// One of a page's own buttons. Desktop notifications fold up rather than
/// sit over one.
class PageAction extends StatefulWidget {
  const PageAction({super.key, required this.child});
  final Widget child;

  static final _live = <_PageActionState>{};

  /// Whether a button on screen lies under [area], in window coordinates.
  static bool under(Rect area) => _live.any((s) => s._overlaps(area));

  @override
  State<PageAction> createState() => _PageActionState();
}

class _PageActionState extends State<PageAction> {
  bool _onScreen = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (kMobile) return;
    // A notification's own buttons sit outside the page.
    if (context.getInheritedWidgetOfExactType<DesktopToasts>() == null) return;
    // A page under another, or in a hidden tab, keeps its last position.
    _onScreen =
        TickerMode.valuesOf(context).enabled && Visibility.of(context);
    PageAction._live.add(this);
  }

  @override
  void dispose() {
    PageAction._live.remove(this);
    super.dispose();
  }

  bool _overlaps(Rect area) {
    if (!_onScreen || !mounted) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    return (box.localToGlobal(Offset.zero) & box.size).overlaps(area);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
