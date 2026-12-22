import 'package:flutter/material.dart';

/// The notification host and the composers beneath it share window coordinates.
class ComposerBounds extends ChangeNotifier {
  final _rects = <Object, Rect>{};

  void _update(Object key, Rect? rect) {
    if (_rects[key] == rect) return;
    if (rect == null) {
      _rects.remove(key);
    } else {
      _rects[key] = rect;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _rects.clear();
    super.dispose();
  }

  double clearance(Rect reader) {
    var top = reader.bottom;
    for (final rect in _rects.values) {
      if (rect.overlaps(reader) && rect.top < top) top = rect.top;
    }
    return reader.bottom - top;
  }
}

class ComposerScope extends InheritedWidget {
  const ComposerScope({super.key, required this.bounds, required super.child});
  final ComposerBounds bounds;

  @override
  bool updateShouldNotify(ComposerScope oldWidget) =>
      bounds != oldWidget.bounds;
}

class ComposerRegion extends StatefulWidget {
  const ComposerRegion({super.key, required this.child});
  final Widget child;

  @override
  State<ComposerRegion> createState() => _ComposerRegionState();
}

class _ComposerRegionState extends State<ComposerRegion> {
  ComposerBounds? _owner;
  bool _queued = false;
  bool _visible = false;

  void _schedule() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      _owner?._update(
          this,
          _visible && box is RenderBox && box.attached && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : null);
    });
  }

  void _release() {
    final owner = _owner;
    WidgetsBinding.instance
        .addPostFrameCallback((_) => owner?._update(this, null));
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final next =
        context.dependOnInheritedWidgetOfExactType<ComposerScope>()?.bounds;
    if (_owner != next) {
      _release();
      _owner = next;
    }
    _visible = TickerMode.valuesOf(context).enabled;
    MediaQuery.sizeOf(context);
    _schedule();
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _schedule();
        return false;
      },
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
  }
}
