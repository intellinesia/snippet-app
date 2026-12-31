import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../theme.dart';
import '../widgets.dart' show AppIcon;
import 'reader/reader_header.dart' show ReaderPressable, ReaderPrimaryEdge;

/// A 32px button named by its text; [menu] adds the arrow of a picker.
class DeskButton extends StatelessWidget {
  const DeskButton(this.label,
      {super.key,
      required this.onTap,
      this.primary = false,
      this.menu = false,
      this.fill,
      this.leading});
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool menu;
  final Widget? leading;

  /// Replaces the grey of a secondary button on a tinted card.
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final ink = onTap == null
        ? AppColors.fg2
        : primary
            ? AppColors.accentFg
            : AppColors.fg1;
    final fill = onTap == null
        ? AppColors.surface3
        : primary
            ? AppColors.accent
            : this.fill ?? Desk.secondaryFill;
    return ReaderPressable(
      label: label,
      onTap: onTap,
      radius: Desk.buttonRadius(32),
      fill: fill,
      outlined: !primary,
      hoverFill: fill.fade(0.86),
      child: Stack(children: [
        if (primary && onTap != null)
          Positioned.fill(child: ReaderPrimaryEdge(radius: Desk.buttonRadius(32))),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (leading != null) ...[leading!, const SizedBox(width: 7)],
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13.5,
                        height: 20 / 13.5, weight: W.label, color: ink)),
              ),
              if (menu) ...[
                const SizedBox(width: 7),
                AppIcon('chevron-down', size: 13, color: ink),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}
