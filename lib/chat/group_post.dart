import 'package:flutter/material.dart';
import '../mochi.dart';
import '../theme.dart';

/// Face, name and time, shown once above a run of one agent's posts.
class GroupPostHeader extends StatelessWidget {
  const GroupPostHeader({
    super.key,
    required this.agentId,
    required this.name,
    this.mascot,
  });

  final String agentId;
  final String name;

  /// The mascot's name, read out before the agent: "Buddy, Snippet".
  final String? mascot;

  /// Bubbles below the head are not indented.
  static const double indent = 0;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        container: true,
        label: [
          if (mascot != null) mascot!,
          name,
        ].join(', '),
        excludeSemantics: true,
        child: _phone(),
      );

  // Variant C: an 18pt avatar inline with the sender's name, once
  // per sender group; the bubbles below are not indented.
  Widget _phone() => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          AgentMochi(agentId, size: 18),
          const SizedBox(width: 6),
          Flexible(
            child: Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(13, weight: FontWeight.w500, color: AppColors.fg2)),
          ),
        ]),
      );
}
