import 'package:flutter/material.dart';

import '../message_reactions.dart';
import '../desk_tokens.dart';
import '../models.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

/// Up to five non-empty choice labels attached to an agent message.
List<String> eventChoices(CoordinationEvent event) {
  if (event.actorKind == 'human') return const [];
  final raw = event.payload['choices'];
  if (raw is! List) return const [];
  final out = <String>[];
  for (final item in raw) {
    if (item is String) {
      final s = item.trim();
      if (s.isNotEmpty) out.add(s);
    }
  }
  if (out.length < 2) return const [];
  return out.length > 5 ? out.sublist(0, 5) : out;
}

String? _eventReplyTo(CoordinationEvent event) {
  final direct = event.replyTo;
  if (direct != null && direct.isNotEmpty) return direct;
  final inReplyTo = event.payload['in_reply_to'];
  if (inReplyTo is String && inReplyTo.isNotEmpty) return inReplyTo;
  return null;
}

/// Whether someone has answered [target]: a message of the person's own,
/// after it, that replies to it, as a tapped choice or a swiped reply does;
/// or one typed straight in while the question is still the last thing an
/// agent posted. A reply to something else answers nothing. A message sent here that failed is taken
/// back out of [events], so its question opens again.
bool questionAnswered(
  CoordinationEvent target,
  List<CoordinationEvent> events,
) {
  if (target.eventId.isEmpty) return false;
  final idx = events.indexWhere((e) =>
      identical(e, target) ||
      (e.eventId.isNotEmpty && e.eventId == target.eventId));
  final start = idx >= 0 ? idx + 1 : 0;
  // Whether an agent has posted since the question: then only a reply to
  // it answers it, so another agent's question in a group stays open.
  var agentSince = false;
  for (var i = start; i < events.length; i++) {
    final e = events[i];
    if (isReactionEvent(e)) continue;
    if (e.actorKind != 'human') {
      agentSince = true;
      continue;
    }
    if (e.body.trim().isEmpty) continue;
    final to = _eventReplyTo(e);
    if (to == target.eventId) return true;
    // Typed straight in, with the question the last thing an agent said.
    if (to == null && !agentSince) return true;
  }
  return false;
}

/// The choices still open under [target]: none once it has been answered,
/// as the answer shows as the person's own message under it.
List<String> openChoices(
  CoordinationEvent target,
  List<CoordinationEvent> events,
) {
  final choices = eventChoices(target);
  if (choices.isEmpty || questionAnswered(target, events)) return const [];
  return choices;
}

/// Tappable answers under an agent's question: outlined pills, each with a
/// small reply arrow before its words. They go once it is answered.
class ChatChoices extends StatelessWidget {
  const ChatChoices({
    super.key,
    required this.choices,
    this.onPick,
  });

  final List<String> choices;
  final ValueChanged<String>? onPick;

  @override
  Widget build(BuildContext context) {
    if (choices.isEmpty) return const SizedBox.shrink();
    final minH = kMobile ? 40.0 : 28.0;
    final vPad = kMobile ? 9.0 : 0.0;
    return Wrap(
      spacing: kMobile ? 6 : 8,
      runSpacing: kMobile ? 6 : 8,
      children: [
        for (final choice in choices)
          _ChoicePill(
            label: choice,
            minHeight: minH,
            verticalPadding: vPad,
            onTap: onPick == null ? null : () => onPick!(choice),
          ),
      ],
    );
  }
}

class _ChoicePill extends StatelessWidget {
  const _ChoicePill({
    required this.label,
    required this.minHeight,
    required this.verticalPadding,
    this.onTap,
  });

  final String label;
  final double minHeight;
  final double verticalPadding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final radius =
        BorderRadius.circular(kMobile ? R.pill : Desk.buttonRadius(minHeight));
    return Pressable(
      kind: PressKind.button,
      enabled: onTap != null,
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: AppColors.border2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: EdgeInsets.fromLTRB(kMobile ? S.of(12) : 10,
                  verticalPadding, kMobile ? S.of(14) : 12, verticalPadding),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon('corner-down-right',
                      size: kMobile ? 14 : 12, color: AppColors.fg2),
                  SizedBox(width: kMobile ? S.s6 : 5),
                  Flexible(
                    child: Text(
                      label,
                      style: sans(kMobile ? 13 : 12,
                          weight: W.body, color: AppColors.fg1),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
