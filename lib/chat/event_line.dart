import 'package:flutter/material.dart';

import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../desk_tokens.dart';
import '../theme.dart';
import '../widgets.dart';
import 'open_cards.dart' show InBubble;

/// Text under an event on desktop.
TextStyle get eventBodyStyle =>
    sans(13, height: 20 / 13, color: AppColors.fg2);

TextStyle eventInk(Color color, {FontWeight? weight}) =>
    sans(13, height: 20 / 13, weight: weight, color: color);

/// Something that happened in a desktop chat: an icon and a sentence on the
/// grid of the tool rows, with what it came with always open below.
class EventLine extends StatelessWidget {
  const EventLine({
    super.key,
    required this.lead,
    required this.words,
    this.leadWidth = 16,
    this.time = '',
    this.trailing = const [],
    this.body,
    this.onTap,
    this.onCopy,
  });

  final Widget lead;
  final double leadWidth;
  final List<InlineSpan> words;
  final String time;
  final List<Widget> trailing;
  final Widget? body;

  /// Goes to another screen.
  final VoidCallback? onTap;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    // In a bubble the line starts where the message's text does.
    final side = InBubble.of(context) ? 0.0 : 12.0;
    final lineHeight = MediaQuery.textScalerOf(context).scale(20);
    final tap = onTap;
    Widget row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 26),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: side, vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: leadWidth, height: lineHeight, child: Center(child: lead)),
          const SizedBox(width: 8),
          Expanded(
              child: Text.rich(TextSpan(children: words),
                  style: eventInk(AppColors.fg2))),
          if (time.isNotEmpty) ...[
            const SizedBox(width: 10),
            Text(time,
                style: sans(13,
                    height: 20 / 13, tabular: true, color: Desk.time)),
          ],
          if (tap != null) ...[
            const SizedBox(width: 8),
            SizedBox(
                height: lineHeight,
                child: Center(
                    child: AppIcon('chevron-right',
                        size: 14, color: Desk.time))),
          ],
          for (final t in trailing) ...[const SizedBox(width: 8), t],
        ]),
      ),
    );
    if (tap != null) {
      final line = row;
      row = DeskPress(
        onTap: tap,
        builder: (_, state) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: deskFocusRing(state.focus, 7) ?? const BoxDecoration(),
          child: DecoratedBox(
            decoration: BoxDecoration(
                color: state.hover ? AppColors.tint1 : null,
                borderRadius: BorderRadius.circular(7)),
            child: line,
          ),
        ),
      );
    } else if (onCopy != null) {
      row = GestureDetector(onSecondaryTap: onCopy, child: row);
    }
    final under = body;
    if (under == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        row,
        Padding(
          padding: EdgeInsets.fromLTRB(side + leadWidth + 8, 0, side, 6),
          child: under,
        ),
      ],
    );
  }
}
