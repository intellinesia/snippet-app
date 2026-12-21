import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../mochi.dart';
import '../theme.dart';
import '../widgets.dart';

/// One agent's character, or up to three of a group's drawn as a cluster.
class DeskFaces extends StatelessWidget {
  const DeskFaces(
      {super.key,
      required this.ids,
      required this.size,
      this.group = false,
      required this.groupFace,
      required this.groupSize});

  final List<String> ids;

  /// A single face.
  final double size;
  final bool group;

  /// Each face in a cluster, and the box the cluster fills.
  final double groupFace;
  final Size groupSize;

  @override
  Widget build(BuildContext context) {
    if (!group) {
      return AgentMochi(ids.isEmpty ? 'snippet' : ids.first,
          size: size, tile: false);
    }
    final shown = ids.take(3).toList();
    if (shown.isEmpty) {
      return SizedBox.fromSize(
        size: groupSize,
        child: Center(
            child: AppIcon('users', size: groupFace, color: Desk.secondText)),
      );
    }
    final right = groupSize.width - groupFace;
    final bottom = groupSize.height - groupFace;
    final spots = switch (shown.length) {
      1 => [Offset(right / 2, bottom / 2)],
      2 => [Offset(0, bottom / 2), Offset(right, bottom / 2)],
      _ => [Offset.zero, Offset(right, 0), Offset(right / 2, bottom)],
    };
    return SizedBox.fromSize(
      size: groupSize,
      child: Stack(children: [
        for (final (i, id) in shown.indexed)
          Positioned(
              left: spots[i].dx,
              top: spots[i].dy,
              child: AgentMochi(id, size: groupFace, tile: false)),
      ]),
    );
  }
}

/// The working arc: one turn every 1.2 seconds, still with reduced motion.
class DeskArc extends StatefulWidget {
  const DeskArc({super.key, required this.size, required this.color});
  final double size;
  final Color color;

  @override
  State<DeskArc> createState() => _DeskArcState();
}

class _DeskArcState extends State<DeskArc> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _turn
        ..stop()
        ..value = 0;
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: RotationTransition(
          turns: _turn,
          child: AppIcon('working', size: widget.size, color: widget.color),
        ),
      );
}

enum DeskBadge { none, working, needsYou }

/// The mark on a rail face. Needs you is always a hand on amber, no number.
class DeskFaceBadge extends StatelessWidget {
  const DeskFaceBadge({super.key, required this.badge, required this.ground});
  final DeskBadge badge;

  /// The fill behind the face, so the arc sits in a cut-out of it.
  final Color ground;

  @override
  Widget build(BuildContext context) {
    if (badge == DeskBadge.none) return const SizedBox.shrink();
    final needs = badge == DeskBadge.needsYou;
    return Container(
      width: 17,
      height: 17,
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: needs ? Desk.amber : ground, shape: BoxShape.circle),
      child: needs
          ? AppIcon('hand', size: 11, color: Desk.amberInk)
          : DeskArc(size: 11, color: Desk.badgeIcon),
    );
  }
}
