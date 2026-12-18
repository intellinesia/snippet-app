import 'package:flutter/material.dart';

import '../models.dart';
import '../mochi.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'brief_disclosure.dart';

enum GroupNoticeKind { turn, approved, sentBack, plain }

/// The icon a system line gets: verdicts and turn passes are marked, the
/// rest stay plain text.
GroupNoticeKind groupNoticeKind(CoordinationEvent e) {
  final isVerdict = e.eventType == 'task.verdict';
  final verdict = e.payload['verdict']?.toString() ?? '';
  final turn = e.eventType == 'task.lease_transferred';
  final toId = e.payload['to_agent_id']?.toString() ?? '';
  if (isVerdict && verdict == 'approved') return GroupNoticeKind.approved;
  if (isVerdict && verdict == 'sent_back') return GroupNoticeKind.sentBack;
  if (turn && toId.isNotEmpty) return GroupNoticeKind.turn;
  return GroupNoticeKind.plain;
}

/// Only an explicit handoff may replace the usual compact system line.
String? groupHandoffBrief(CoordinationEvent event) {
  final kind = event.payload['kind'];
  if (kind != 'handoff' &&
      kind != 'handoff_note' &&
      event.eventType != 'group.handoff' &&
      event.eventType != 'task.lease_transferred') {
    return null;
  }
  final body = event.body;
  return BriefDisclosure.isLong(body) ? body : null;
}

/// A thread event that is not a message: a turn passing, a verdict, a
/// handoff. One quiet line with a small icon and the time on the right.
class GroupNotice extends StatelessWidget {
  const GroupNotice({
    super.key,
    required this.text,
    this.kind = GroupNoticeKind.plain,
    this.time,
    this.handoffBrief,
    this.fromAgent,
    this.toAgent,
  });

  final String text;
  final GroupNoticeKind kind;
  final String? time;
  final String? handoffBrief;

  /// Turn passes show both agents around the swap icon.
  final String? fromAgent;
  final String? toAgent;

  Widget _badge(String icon, Color fg, Color bg) => Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        child: AppIcon(icon, size: 14, color: AppColors.fg2),
      );

  // MSG-22 desktop: a centred 28-high line, icon 14 fg3 and text 12/400 fg2
  // centred as one unit; plain is the text alone.
  Widget _desk() {
    final icon = switch (kind) {
      GroupNoticeKind.approved => 'check',
      GroupNoticeKind.sentBack => 'undo',
      GroupNoticeKind.turn => 'repeat',
      GroupNoticeKind.plain => null,
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 28),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.5, horizontal: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[
              AppIcon(icon, size: 12, color: AppColors.fg3),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  // Quiet like the transcript's other system labels.
                  style: sans(11.5, height: 16 / 11.5, color: AppColors.fg3)),
            ),
            if (time != null) ...[
              const SizedBox(width: 8),
              Text(time!, style: sans(11, color: AppColors.fg3, tabular: true)),
            ],
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final brief = handoffBrief;
    if (brief != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Handoff',
                style: sans(kMobile ? 13 : 12,
                    weight: W.label, color: AppColors.fg2)),
            const SizedBox(height: 4),
            BriefDisclosure(body: brief),
          ],
        ),
      );
    }
    if (!kMobile) return _desk();
    final style = sans(kMobile ? 13 : 12, color: AppColors.fg2);
    final Widget lead = switch (kind) {
      GroupNoticeKind.approved => _badge('check', AppColors.ok, AppColors.okBg),
      GroupNoticeKind.sentBack =>
        _badge('undo', AppColors.run, AppColors.runBg),
      GroupNoticeKind.turn => Row(mainAxisSize: MainAxisSize.min, children: [
          if (fromAgent != null) AgentMochi(fromAgent!, size: 20),
          SizedBox(width: S.s8),
          AppIcon('repeat', size: 13, color: AppColors.fg2),
          if (toAgent != null) ...[
            SizedBox(width: S.s8),
            AgentMochi(toAgent!, size: 20),
          ],
        ]),
      GroupNoticeKind.plain => const SizedBox.shrink(),
    };
    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.s6, horizontal: S.s4),
      child: Row(children: [
        if (kind != GroupNoticeKind.plain) ...[lead, SizedBox(width: S.s8)],
        Expanded(
          child: Text(text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign:
                  kind == GroupNoticeKind.plain ? TextAlign.center : null,
              style: style),
        ),
        if (time != null) ...[
          SizedBox(width: S.s8),
          Text(time!, style: sans(12, color: AppColors.fg3)),
        ],
      ]),
    );
  }
}
