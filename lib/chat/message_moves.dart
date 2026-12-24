import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../platform.dart';

/// One message as a keyboard stop on desktop: Up and Down go between messages,
/// Tab goes through its links, and the menu key opens its menu.
class MessageStop extends StatefulWidget {
  const MessageStop({super.key, required this.onMenu, required this.child});

  /// Opens the message's menu at a screen point.
  final void Function(Offset point) onMenu;
  final Widget child;

  @override
  State<MessageStop> createState() => _MessageStopState();
}

/// Tab enters a chat once, at the message last visited or the lowest one.
class _StopNode extends FocusNode {
  _StopNode(this.owner) : super(debugLabel: 'message');
  final _MessageStopState owner;

  @override
  bool get skipTraversal =>
      // Focus also reads this while building, before rows have a place.
      SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks ||
      !owner._isEntry;
}

class _MessageStopState extends State<MessageStop> with KeyFocusMark {
  static final _all = <_MessageStopState>{};
  static final _last = Expando<_MessageStopState>();

  late final _node = _StopNode(this);
  final _body = GlobalKey();
  ScrollableState? _list;
  int _link = -1;
  List<Rect> _linkBoxes = const [];

  @override
  void initState() {
    super.initState();
    _all.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _list = Scrollable.maybeOf(context);
  }

  @override
  void dispose() {
    _all.remove(this);
    _node.dispose();
    super.dispose();
  }

  RenderBox? get _box {
    final box = _body.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    for (RenderObject? o = box; o != null; o = o.parent) {
      // A row kept alive off the list has no position.
      if (o.parentData case final SliverMultiBoxAdaptorParentData row) {
        return row.layoutOffset == null ? null : box;
      }
    }
    return box;
  }

  double get _top => _box?.localToGlobal(Offset.zero).dy ?? 0;

  static List<_MessageStopState> _inList(ScrollableState? list) => [
        for (final s in _all)
          if (s._list == list && s._box != null) s
      ]..sort((a, b) => a._top.compareTo(b._top));

  bool get _isEntry {
    final list = _list;
    if (list == null) return true;
    final last = _last[list];
    if (last != null && last.mounted && last._list == list) return last == this;
    final all = _inList(list);
    return all.isEmpty || all.last == this;
  }

  /// Where the list shows on screen.
  (double, double)? get _window {
    final box = _list?.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final top = box.localToGlobal(Offset.zero).dy;
    return (top, top + box.size.height);
  }

  static double _towards(ScrollPosition at, bool down, double by) =>
      (at.pixels + (down == axisDirectionIsReversed(at.axisDirection) ? -by : by))
          .clamp(at.minScrollExtent, at.maxScrollExtent);

  KeyEventResult _move(bool down) {
    final list = _list, window = _window, box = _box;
    if (list == null || window == null || box == null) {
      return KeyEventResult.ignored;
    }
    final position = list.position;
    // Read to the end of a long message before leaving it.
    final top = _top, bottom = top + box.size.height;
    final hidden = down ? bottom - window.$2 : window.$1 - top;
    if (hidden > 1 && box.size.height > window.$2 - window.$1) {
      position.jumpTo(_towards(position, down, hidden.clamp(0, 120)));
      return KeyEventResult.handled;
    }
    final all = _inList(list);
    final next = all.indexOf(this) + (down ? 1 : -1);
    if (next >= 0 && next < all.length) {
      all[next]._enter(down);
    } else {
      _reach(list, down, all.toSet());
    }
    return KeyEventResult.handled;
  }

  /// The next message is past what the list has built, behind a long run of
  /// work, so scroll until it is there.
  static Future<void> _reach(
      ScrollableState list, bool down, Set<_MessageStopState> known) async {
    for (var i = 0; i < 40 && list.mounted; i++) {
      final at = list.position;
      final to = _towards(at, down, at.viewportDimension * .8);
      if (to == at.pixels) return;
      at.jumpTo(to);
      await WidgetsBinding.instance.endOfFrame;
      if (!list.mounted) return;
      final fresh = [
        for (final s in _inList(list))
          if (!known.contains(s)) s
      ];
      if (fresh.isEmpty) continue;
      return (down ? fresh.first : fresh.last)._enter(down);
    }
  }

  void _enter(bool down) {
    _node.requestFocus();
    Scrollable.ensureVisible(context,
        alignment: down ? 1 : 0,
        alignmentPolicy: down
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  /// Links are part of the text, so nothing else can focus them.
  List<(TapGestureRecognizer, List<Rect>)> _links() {
    final root = _box;
    if (root == null) return const [];
    final out = <(TapGestureRecognizer, List<Rect>)>[];
    void visit(RenderObject o) {
      if (o is RenderParagraph) {
        var at = 0;
        final spot = o.getTransformTo(root);
        o.text.visitChildren((span) {
          final size = span is TextSpan ? (span.text?.length ?? 0) : 1;
          if (span is TextSpan &&
              size > 0 &&
              span.recognizer is TapGestureRecognizer) {
            final tap = span.recognizer! as TapGestureRecognizer;
            final boxes = [
              for (final b in o.getBoxesForSelection(
                  TextSelection(baseOffset: at, extentOffset: at + size)))
                MatrixUtils.transformRect(spot, b.toRect())
            ];
            if (out.isNotEmpty && identical(out.last.$1, tap)) {
              out.last.$2.addAll(boxes);
            } else if (boxes.isNotEmpty) {
              out.add((tap, boxes));
            }
          }
          at += size;
          return true;
        });
      }
      o.visitChildren(visit);
    }

    visit(root);
    return out;
  }

  void _showLink(int i, [List<Rect> boxes = const []]) {
    if (i == _link && i < 0) return;
    setState(() {
      _link = i;
      _linkBoxes = boxes;
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.contextMenu ||
        (k == LogicalKeyboardKey.f10 && keys.isShiftPressed)) {
      final box = _box;
      if (box == null) return KeyEventResult.ignored;
      widget.onMenu(box.localToGlobal(box.size.center(Offset.zero)));
      return KeyEventResult.handled;
    }
    // A field or menu inside the message has its own arrows.
    if (node.hasFocus &&
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null) {
      return KeyEventResult.ignored;
    }
    if (!keys.isShiftPressed && k == LogicalKeyboardKey.arrowUp) {
      return _move(false);
    }
    if (!keys.isShiftPressed && k == LogicalKeyboardKey.arrowDown) {
      return _move(true);
    }
    if (!_node.hasPrimaryFocus) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.tab) {
      final links = _links();
      final next = _link + (keys.isShiftPressed ? -1 : 1);
      if (next < 0 || next >= links.length) {
        final back = _link == 0 && keys.isShiftPressed;
        _showLink(-1);
        return back ? KeyEventResult.handled : KeyEventResult.ignored;
      }
      _showLink(next, links[next].$2);
      return KeyEventResult.handled;
    }
    if (_link >= 0 &&
        (k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter)) {
      final links = _links();
      if (_link < links.length) links[_link].$1.onTap?.call();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void focusChanged(bool within) {
    super.focusChanged(within);
    final list = _list;
    if (within && list != null) _last[list] = this;
    if (!within) _showLink(-1);
  }

  @override
  Widget build(BuildContext context) {
    if (kMobile) return widget.child;
    final shown = keyFocus && _node.hasFocus;
    return Focus(
      focusNode: _node,
      onFocusChange: focusChanged,
      onKeyEvent: _onKey,
      child: Stack(clipBehavior: Clip.none, children: [
        KeyedSubtree(key: _body, child: widget.child),
        if (shown)
          Positioned(
            left: -8,
            top: 2,
            bottom: 2,
            width: 2,
            child: ColoredBox(color: Desk.focusRing),
          ),
        if (shown)
          for (final r in _linkBoxes)
            Positioned.fromRect(
              rect: r.inflate(2),
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Desk.focusRing, width: 2)),
                ),
              ),
            ),
      ]),
    );
  }
}
