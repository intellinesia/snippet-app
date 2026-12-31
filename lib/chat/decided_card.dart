import 'package:flutter/material.dart';

import 'fold_card.dart' show kCardRadius;
import '../desk/desk_lines.dart' show DeskAct;
import '../desk_tokens.dart';
import 'event_line.dart';
import '../desk/approval_card.dart' show ApprovalCommand;
import '../platform.dart';
import '../mochi.dart';
import '../theme.dart';
import '../widgets.dart';

/// How a desk request ended.
enum DecidedKind {
  approved,
  denied,
  answered,
  skipped,
  outdated,
  expired,
  superseded,
}

extension DecidedKindLook on DecidedKind {
  String get label => switch (this) {
        DecidedKind.approved => 'Approved',
        DecidedKind.denied => 'Denied',
        DecidedKind.answered => 'Answered',
        DecidedKind.skipped => 'Skipped',
        DecidedKind.outdated => 'Outdated',
        DecidedKind.expired => 'Expired',
        DecidedKind.superseded => 'Superseded',
      };

  Tone get tone => Tone.neutral;

  String get icon => switch (this) {
        DecidedKind.approved || DecidedKind.answered => 'check-circle',
        DecidedKind.denied => 'x',
        DecidedKind.skipped => 'x',
        DecidedKind.outdated || DecidedKind.expired => 'clock',
        DecidedKind.superseded => 'layers',
      };

  Color get iconColor => switch (this) {
        DecidedKind.approved || DecidedKind.answered => AppColors.fg2,
        DecidedKind.denied => AppColors.fg1,
        DecidedKind.skipped ||
        DecidedKind.outdated ||
        DecidedKind.expired ||
        DecidedKind.superseded =>
          AppColors.fg3,
      };
}

/// A settled desk request as one compact card: status icon, the command or
/// question on one line, what it was for under it, and the outcome tag.
class DecidedCard extends StatelessWidget {
  const DecidedCard({
    super.key,
    required this.kind,
    required this.title,
    this.subtitle,
    this.code = false,
    this.command = '',
    this.actionLabel,
    this.onAction,
  });

  final DecidedKind kind;
  final String title;
  final String? subtitle;

  /// The title is a command, shown in the code face.
  final bool code;

  /// The whole command, on desktop.
  final String command;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Desktop: an ask that went through leaves nothing in the chat. The work
  /// it held up shows that it ran; the chat around it hides its row.
  bool get settledAway =>
      !kMobile &&
      (kind == DecidedKind.approved || kind == DecidedKind.superseded);

  @override
  Widget build(BuildContext context) {
    if (settledAway) return const SizedBox.shrink();
    if (!kMobile &&
        (kind == DecidedKind.answered || kind == DecidedKind.skipped)) {
      var said = (subtitle ?? '').trim();
      if (said.startsWith('→')) said = said.substring(1).trim();
      if (kind == DecidedKind.skipped || said.isEmpty) said = 'Skipped';
      return SettledAsk(question: title, answer: said);
    }
    final dim = kind == DecidedKind.outdated ||
        kind == DecidedKind.skipped ||
        kind == DecidedKind.expired;
    final titleColor = dim ? AppColors.fg3 : AppColors.fg1;
    if (!kMobile) {
      final cleanTitle = title.trim();
      final startsWithVerb =
          cleanTitle.toLowerCase().startsWith(kind.label.toLowerCase());
      final verb = kind.label;
      final rest = startsWithVerb
          ? cleanTitle.substring(kind.label.length).trim()
          : cleanTitle;
      final note = subtitle?.trim() ?? '';
      return EventLine(
        lead: AppIcon(kind.icon,
            size: 14,
            color: kind == DecidedKind.denied ? AppColors.danger : Desk.time),
        words: [
          TextSpan(
              text: verb, style: eventInk(AppColors.fg1, weight: FontWeight.w500)),
          if (rest.isNotEmpty)
            TextSpan(
                text: '  $rest',
                style: code
                    ? codeMono(12.5, height: 20 / 12.5, color: AppColors.fg2)
                    : null),
        ],
        trailing: [
          if (actionLabel != null) DeskAct(actionLabel!, onTap: onAction),
        ],
        body: command.isEmpty && note.isEmpty
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (command.isNotEmpty) ApprovalCommand(command),
                  if (note.isNotEmpty) SelectableText(note, style: eventBodyStyle),
                ],
              ),
      );
    }
    return Container(
      width: double.infinity,
      margin: EdgeInsets.symmetric(vertical: S.s2),
      padding: EdgeInsets.symmetric(
          horizontal: S.s12, vertical: kMobile ? S.of(10) : S.s8),
      decoration: BoxDecoration(
        // Phone board: surface2 on the surface1 thread, no outline.
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(kCardRadius),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 16,
          height: 20,
          child: Center(
              child: AppIcon(kind.icon, size: 14, color: kind.iconColor)),
        ),
        SizedBox(width: S.of(10)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: code
                      ? codeMono(12, height: 20 / 12, color: titleColor)
                      : sans(kMobile ? 14 : 13,
                          height: 20 / (kMobile ? 14 : 13), color: titleColor)),
              if (subtitle != null && subtitle!.isNotEmpty)
                Text(subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12, height: 16 / 12, color: AppColors.fg3)),
            ],
          ),
        ),
        SizedBox(width: S.of(10)),
        Tag(kind.label, tone: kind.tone),
      ]),
    );
  }
}

/// The open request's head: the asking agent's mini character and the task.
class DeskRequestHead extends StatelessWidget {
  const DeskRequestHead({super.key, required this.agentId, required this.line});

  final String agentId;
  final String line;

  @override
  Widget build(BuildContext context) => Row(children: [
        if (agentId.isNotEmpty) ...[
          AgentMochi(agentId, size: 22),
          SizedBox(width: S.s6),
        ],
        Expanded(
          child: Text(line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(12, color: AppColors.fg3)),
        ),
      ]);
}


/// Desktop: an answered question reads as the talk it was. The agent's
/// question as its message, your answer under it as yours.
class SettledAsk extends StatelessWidget {
  const SettledAsk({super.key, required this.question, required this.answer});

  final String question;
  final String answer;

  @override
  Widget build(BuildContext context) {
    Widget bubble(String text, {required bool mine}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: mine ? Desk.yourBubble : Desk.agentBubble,
            borderRadius: BorderRadius.circular(18),
          ),
          child: SelectableText(text,
              style: sans(14, height: 21 / 14, color: AppColors.fg1)),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (question.trim().isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: bubble(question.trim(), mine: false),
              ),
            ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: bubble(answer, mine: true),
            ),
          ),
        ],
      ),
    );
  }
}
