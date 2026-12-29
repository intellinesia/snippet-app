import 'package:flutter/material.dart';
import '../snippet_icons.dart';
import '../theme.dart';
import '../widgets.dart';

/// Compact receipt ticks: nothing before the daemon accepts a post, one tick
/// once accepted, and two when every active recipient is delivered.
class ReceiptTicks extends StatelessWidget {
  const ReceiptTicks({
    super.key,
    required this.delivered,
    this.sending = false,
  });

  final bool delivered;
  final bool sending;

  @override
  Widget build(BuildContext context) {
    if (sending) {
      return Semantics(
        label: 'Sending',
        child: SizedBox(
          width: 14,
          height: 14,
          child: Center(child: Spinner(size: 11, color: AppColors.fg3)),
        ),
      );
    }
    return Semantics(
      label: delivered ? 'Delivered to all recipients' : 'Sent',
      excludeSemantics: true,
      child: SizedBox(
        width: 14,
        height: 14,
        child: Center(
          child: Icon(
            delivered ? SnippetIcons.checks : SnippetIcons.check,
            size: 13,
            color: delivered ? AppColors.fg2 : AppColors.fg3,
          ),
        ),
      ),
    );
  }
}

/// MSG-10: "Read by Snippet 11:14", 11/400 fg3, right-aligned under the last
/// message of a burst.
class ReadReceiptLine extends StatelessWidget {
  const ReadReceiptLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child:
              Text(text, style: sans(11, color: AppColors.fg3, tabular: true)),
        ),
      );
}
