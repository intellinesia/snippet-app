import 'package:flutter/material.dart';

import '../mochi.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'chat_style.dart';

/// The group mark (G1): the lead face with a member count badge.
///
/// A single id is a plain disc; two or more show the first face and the
/// count of everyone in the group, you included, in an s3 badge on phones.
class AgentCluster extends StatelessWidget {
  const AgentCluster(
      {super.key, required this.ids, required this.size, this.count});

  final List<String> ids;
  final double size;

  /// Members shown on the badge; defaults to the agents plus you.
  final int? count;

  @override
  Widget build(BuildContext context) {
    if (ids.length < 2) {
      return AgentDisc(id: ids.isEmpty ? '' : ids.first, size: size);
    }
    final n = count ?? ids.length + 1;
    return Semantics(
      label: 'Group, $n members',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(
              child: bareOnPhone(AgentMochi(ids.first, size: size))),
          // On a small face a count large enough to read would cover it.
          if (kMobile && size >= 40)
            Positioned(
                right: -size * 0.06,
                bottom: -size * 0.06,
                child: _CountBadge(count: n)),
        ]),
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: AppColors.surface3,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.bg, width: 2),
      ),
      alignment: Alignment.center,
      // Large text shrinks to the fixed badge rather than spilling out of it.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('$count',
            maxLines: 1,
            style:
                sans(12, height: 1, weight: W.label, color: AppColors.fg1)),
      ),
    );
  }
}

/// The quiet group mark: the people glyph in fg2 straight on the screen,
/// no plate, the way agent faces sit.
class GroupGlyph extends StatelessWidget {
  const GroupGlyph({super.key, required this.size, this.ids, this.count});
  final double size;

  /// The group's agents: with them the glyph is the G1 face (plus count).
  final List<String>? ids;
  final int? count;

  @override
  Widget build(BuildContext context) => (ids?.isNotEmpty ?? false)
      ? AgentCluster(ids: ids!, size: size, count: count)
      : SizedBox.square(
        key: const ValueKey('group-glyph'),
        dimension: size,
        child: Center(
          child: AppIcon('users', size: size * 0.57, color: AppColors.fg2),
        ),
      );
}
