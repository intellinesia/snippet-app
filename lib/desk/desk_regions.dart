import 'package:flutter/material.dart';

import '../keyboard_moves.dart';

/// The parts of the window F6 goes through, in order.
enum DeskPlace { rail, list, reader, composer, panel }

final _regions = <_DeskRegionState>[];

/// Puts the keyboard in the next part of the window that can take it, or the
/// one before. False when there is nowhere to go.
bool moveDeskRegion({bool back = false}) {
  final open = [for (final r in _regions) if (r._reachable) r];
  if (open.isEmpty) return false;
  // Two of one kind keep the order they opened in.
  final order = {for (final (i, r) in open.indexed) r: i};
  open.sort((a, b) {
    final place = a.widget.place.index.compareTo(b.widget.place.index);
    return place != 0 ? place : order[a]!.compareTo(order[b]!);
  });
  final focus = FocusManager.instance.primaryFocus;
  final from = focus == null ? null : _regionOf(focus);
  final at = from == null ? -1 : open.indexOf(from);
  final to = at < 0
      ? (back ? open.length - 1 : 0)
      : (at + (back ? -1 : 1)) % open.length;
  if (at >= 0) from!._last = focus;
  final node = open[to]._entry;
  if (node == null) return false;
  node.requestFocus();
  movingByKeyboard.value = true;
  return true;
}

/// The innermost region around [node].
_DeskRegionState? _regionOf(FocusNode node) {
  for (final n in [node, ...node.ancestors]) {
    for (final r in _regions) {
      if (identical(r._node, n)) return r;
    }
  }
  return null;
}

/// One part of the window F6 stops at. A region inside another is its own stop.
class DeskRegion extends StatefulWidget {
  const DeskRegion(this.place, {super.key, required this.child});
  final DeskPlace place;
  final Widget child;

  @override
  State<DeskRegion> createState() => _DeskRegionState();
}

class _DeskRegionState extends State<DeskRegion> {
  final _node = FocusNode(
      debugLabel: 'desk region', canRequestFocus: false, skipTraversal: true);

  /// Where the keyboard was when it left.
  FocusNode? _last;

  @override
  void initState() {
    super.initState();
    _regions.add(this);
  }

  @override
  void dispose() {
    _regions.remove(this);
    _node.dispose();
    super.dispose();
  }

  bool get _reachable {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    var shown = true;
    context.visitAncestorElements((e) {
      if (e.widget case Offstage(offstage: true)) shown = false;
      return shown;
    });
    return shown && _entry != null;
  }

  FocusNode? get _entry {
    final own = [
      for (final n in _node.traversalDescendants)
        if (_regionOf(n) == this) n
    ];
    if (own.contains(_last)) return _last;
    // The message box starts in its field, not on the button before it.
    return own
            .where((n) =>
                widget.place == DeskPlace.composer &&
                n.context?.findAncestorWidgetOfExactType<EditableText>() !=
                    null)
            .firstOrNull ??
        own.firstOrNull;
  }

  @override
  Widget build(BuildContext context) => Focus(
      focusNode: _node,
      canRequestFocus: false,
      skipTraversal: true,
      // Its own label would join the names of everything inside.
      includeSemantics: false,
      child: widget.child);
}
