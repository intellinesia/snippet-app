import 'package:flutter/material.dart';
import '../mochi.dart';
import '../platform.dart';
import '../theme.dart';
import 'run_head.dart';

/// Face, name and time, shown once above a run of one agent's posts.
class GroupPostHeader extends StatelessWidget {
  const GroupPostHeader({
    super.key,
    required this.agentId,
    required this.name,
    this.mascot,
    this.time,
    this.muted = false,
  });

  final String agentId;
  final String name;

  /// MSG-03 muted sender (desktop): name fg2 plus the Muted pill.
  final bool muted;

  /// The mascot's name, read out before the agent: "Buddy, Snippet, 09:31".
  final String? mascot;
  final String? time;

  /// The face column: posts below it indent by this much.
  static const double face = 24;

  /// Kept as a constant for the existing screen contract. Transcript rows
  /// built with [SoftLane] get the x+36 desktop column intrinsically.
  static const double indent = 0;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        container: true,
        label: [
          if (mascot != null) mascot!,
          name,
          if (time != null) time!,
          if (muted && !kMobile) 'Muted',
        ].join(', '),
        excludeSemantics: true,
        child: kMobile ? _phone() : _desk(),
      );

  // Variant C: an 18pt avatar inline with the sender's name and time, once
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
          if (time != null) ...[
            const SizedBox(width: 6),
            Text(time!, style: sans(13, color: AppColors.fg3, tabular: true)),
          ],
        ]),
      );

  // MSG-03: avatar 24, name 13/500 fg1 at x+36, time 11/400 fg3 after it.
  Widget _desk() => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: face),
          child: Row(children: [
            ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: AgentMochi(agentId, size: face)),
            const SizedBox(width: kSoftIndent - face),
            Flexible(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13,
                      height: 18 / 13,
                      weight: FontWeight.w500,
                      color: muted ? AppColors.fg2 : AppColors.fg1)),
            ),
            if (time != null) ...[
              const SizedBox(width: 6),
              Text(time!, style: sans(11, color: AppColors.fg3, tabular: true)),
            ],
            if (muted) ...[
              const SizedBox(width: 8),
              const MutedPill(),
            ],
          ]),
        ),
      );
}
