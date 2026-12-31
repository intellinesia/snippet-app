import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../mochi.dart';
import '../theme.dart';
import '../widgets.dart';

/// One agent's character, or up to three of a group's drawn as a cluster. A
/// group with one agent pairs its face with the group mark.
class DeskFaces extends StatelessWidget {
  const DeskFaces(
      {super.key,
      required this.ids,
      required this.size,
      this.group = false,
      this.clearCorner = false,
      required this.groupFace,
      required this.groupSize});

  final List<String> ids;

  /// A single face.
  final double size;
  final bool group;

  /// Keeps a group's faces out of the top right, where a count can sit.
  final bool clearCorner;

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
    // Alone, a face would read as that agent's own chat.
    final alone = shown.length == 1;
    final spots = switch (alone ? 2 : shown.length) {
      2 when clearCorner => [Offset(0, bottom), Offset(right, bottom)],
      2 => [Offset(0, bottom / 2), Offset(right, bottom / 2)],
      _ when clearCorner => [
          const Offset(4, 0),
          Offset(0, bottom),
          Offset(right, bottom)
        ],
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
        if (alone)
          Positioned(
              left: spots[1].dx,
              top: spots[1].dy,
              child: SizedBox.square(
                  dimension: groupFace,
                  child: Center(
                      child: AppIcon('users',
                          size: groupFace * 6 / 7, color: Desk.secondText)))),
      ]),
    );
  }
}

/// A still dot for something at work.
class DeskWorkingDot extends StatelessWidget {
  const DeskWorkingDot({super.key, required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
      dimension: 8,
      child: DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle)));
}

enum DeskBadge { none, unread, working, error, needsYou }

/// The one mark on a rail face, the most pressing of what it could say. Never
/// a number.
class DeskFaceBadge extends StatelessWidget {
  const DeskFaceBadge({super.key, required this.badge, required this.ground});
  final DeskBadge badge;

  /// The fill behind the face, so the dot sits in a cut-out of it.
  final Color ground;

  @override
  Widget build(BuildContext context) {
    if (badge == DeskBadge.none) return const SizedBox.shrink();
    final needs = badge == DeskBadge.needsYou;
    final size = needs || badge == DeskBadge.error ? 17.0 : 12.0;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: needs ? Desk.amber : ground, shape: BoxShape.circle),
      child: switch (badge) {
        DeskBadge.needsYou =>
          AppIcon('hand', size: 11, color: Desk.amberInk),
        DeskBadge.error =>
          AppIcon('alert-circle', size: 14, color: AppColors.danger),
        DeskBadge.unread => SizedBox.square(
            dimension: 8,
            child: DecoratedBox(
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Desk.badgeIcon, width: 1.5)))),
        _ => DeskWorkingDot(color: Desk.badgeIcon),
      },
    );
  }
}
