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
    final spots = switch (shown.length) {
      1 => [Offset(right / 2, bottom / 2)],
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

enum DeskBadge { none, working, needsYou }

/// The mark on a rail face. Needs you is always a hand on amber, no number.
class DeskFaceBadge extends StatelessWidget {
  const DeskFaceBadge({super.key, required this.badge, required this.ground});
  final DeskBadge badge;

  /// The fill behind the face, so the dot sits in a cut-out of it.
  final Color ground;

  @override
  Widget build(BuildContext context) {
    if (badge == DeskBadge.none) return const SizedBox.shrink();
    final needs = badge == DeskBadge.needsYou;
    return Container(
      width: needs ? 17 : 12,
      height: needs ? 17 : 12,
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: needs ? Desk.amber : ground, shape: BoxShape.circle),
      child: needs
          ? AppIcon('hand', size: 11, color: Desk.amberInk)
          : DeskWorkingDot(color: Desk.badgeIcon),
    );
  }
}

/// How many messages in a face's chat are unread.
class DeskUnreadBadge extends StatelessWidget {
  const DeskUnreadBadge({super.key, required this.count});
  static const double height = 17;
  final int count;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        constraints: const BoxConstraints(minWidth: height),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: Desk.stripNameWorking,
            borderRadius: BorderRadius.circular(8.5)),
        // The strip's names grow with large text; a badge on a face cannot.
        child: Text(count > 99 ? '99+' : '$count',
            maxLines: 1,
            textScaler: TextScaler.noScaling,
            style: sans(12,
                weight: FontWeight.w600, height: 1, color: Desk.stripFill)),
      );
}
