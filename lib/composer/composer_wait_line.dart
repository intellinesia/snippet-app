import '../desk/reader/density.dart' show GridPad, TranscriptGrid, kInlineIconGap;
import 'package:flutter/material.dart';

import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

/// One quiet line above the composer for a wait that only matters while it
/// lasts: a wake-up the agent set itself, or a profile's limit resetting.
/// These used to be transcript rows; once past they meant nothing.
class ComposerWaitLine extends StatelessWidget {
  const ComposerWaitLine({
    super.key,
    required this.text,
    this.detail,
    this.icon = 'clock',
    this.onTap,
  });

  final String text;

  /// Secondary words after the main text, such as the wake's own note.
  final String? detail;
  final String icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final size = kMobile ? 13.0 : 13.5;
    final tap = onTap;
    final d = detail?.replaceAll('\n', ' ').trim() ?? '';
    final spoken = d.isEmpty ? text : '$text. $d';
    // Desktop: on the chat's grid, its icon on the icon line and its words
    // where the messages' start, as the status line above the box.
    final left = kMobile ? 14.0 : TranscriptGrid.of(context).iconStart;
    final line = GridPad(
        padding: tap == null
            ? EdgeInsets.fromLTRB(left, 2, 14, 6)
            : EdgeInsets.fromLTRB(left, 4, kMobile ? 14 : 10, 4),
        child: Row(children: [
          SizedBox(
              width: kMobile ? 14 : 16,
              child: Center(child: AppIcon(icon, size: 14, color: AppColors.fg3))),
          SizedBox(width: kMobile ? 7 : kInlineIconGap),
          Flexible(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: text,
                    style: sans(size, height: 18 / 13, color: AppColors.fg2)),
                if (d.isNotEmpty)
                  TextSpan(
                      text: '  ·  $d',
                      style: sans(size, height: 18 / 13, color: AppColors.fg3)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (tap != null) ...[
            const SizedBox(width: 4),
            AppIcon('chevron-right', size: 12, color: AppColors.fg3),
          ],
        ]),
      );
    if (tap == null) {
      return Semantics(
          container: true, label: spoken, excludeSemantics: true, child: line);
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: DeskPress(
          label: spoken,
          onTap: tap,
          builder: (context, state) => Container(
            constraints: BoxConstraints(minHeight: kMobile ? 48 : 28),
            decoration: BoxDecoration(
                color: state.hover && !kMobile ? AppColors.surface3 : null,
                borderRadius: BorderRadius.circular(8)),
            foregroundDecoration: deskFocusRing(state.focus, 8),
            child: line,
          ),
        ),
      ),
    );
  }
}
