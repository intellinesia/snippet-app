import 'package:flutter/material.dart';

import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';

/// Width of the sidebar column. The nested navigation strip centres its icons
/// over this column, and the panel below uses it exactly.
const double kSidebarWidth = 264;
const double kSidebarNarrowWidth = 232;
const double kSidebarMinWidth = 220;
const double kSidebarMaxWidth = 320;
const String kSidebarWidthPref = 'sidebar_width';

/// Default sidebar width for a window: 264 at 1x text, or 232 under 1100
/// wide. It follows the desktop text scale so names do not collapse into
/// ellipses at large text, with 320 as the practical upper bound. A width the
/// user dragged to (persisted under [kSidebarWidthPref]) wins over this.
double sidebarWidthFor(double windowWidth, {double textScale = 1.0}) {
  final base = windowWidth < 1100 ? kSidebarNarrowWidth : kSidebarWidth;
  return (base * textScale)
      .clamp(kSidebarMinWidth, kSidebarMaxWidth)
      .toDouble();
}

/// The sidebar work areas. The strip selects which panel the sidebar
/// shows; it never changes the conversation in the main pane.
enum ShellSection {
  sessions('Chat', 'message-text'),
  agents('Agents', 'agent'),
  tasks('Tasks', 'task'),
  terminal('Terminal', 'terminal'),
  git('Git Diff', 'git-branch'),
  files('File Tree', 'file');

  const ShellSection(this.label, this.icon);
  final String label;
  final String icon;
}

/// The canonical 24px rail glyph: 24px target around a 16px icon, weight and
/// colour marking selection.
///
/// ONE widget for BOTH clusters — the strip above the sidebar and the tool
/// buttons at the right of the band. They were two separate implementations at
/// 16px and 15px with different padding, which is exactly why they read as two
/// different design languages on the same row.
class RailIcon extends StatelessWidget {
  const RailIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.active = false,
    this.badge,
  });

  final String icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool active;

  /// Small count pill on the top-right of the glyph (e.g. running lanes).
  final String? badge;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final enabled = onTap != null;
    final button = Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(R.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(R.md),
          child: SizedBox(
            width: scaledChrome(context, 24),
            height: scaledChrome(context, 24),
            child: Center(
              child: AppIcon(
                icon,
                size: 16,
                color: !enabled
                    ? AppColors.fgDisabled
                    : (active ? AppColors.fg1 : AppColors.fg3),
              ),
            ),
          ),
        ),
      ),
    );
    if (badge == null) return button;
    return Stack(clipBehavior: Clip.none, children: [
      button,
      Positioned(
        right: 0,
        top: 0,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: S.s4, vertical: S.of(1)),
          decoration: BoxDecoration(
            color: AppColors.surface3,
            borderRadius: BorderRadius.circular(R.pill),
          ),
          child: Text(badge!, style: TS.caption(AppColors.fg2)),
        ),
      ),
    ]);
  }
}

class ShellSectionTabs extends StatelessWidget {
  const ShellSectionTabs({
    super.key,
    required this.section,
    required this.onSelect,
    this.hidden = const {},
  });

  final ShellSection section;
  final ValueChanged<ShellSection> onSelect;
  final Set<ShellSection> hidden;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final shown =
        ShellSection.values.where((s) => !hidden.contains(s)).toList();
    final items = shown.isEmpty ? ShellSection.values : shown;
    return Padding(
      padding: EdgeInsets.fromLTRB(S.of(10), S.s8, S.of(10), 0),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (final item in items) ...[
          if (item != items.first) SizedBox(width: S.s2),
          Tooltip(
            message: item.label,
            waitDuration: const Duration(milliseconds: 400),
            child: Material(
              color: item == section ? AppColors.surface2 : Colors.transparent,
              borderRadius: BorderRadius.circular(R.of(9)),
              child: InkWell(
                onTap: () => onSelect(item),
                borderRadius: BorderRadius.circular(R.of(9)),
                child: SizedBox.square(
                  dimension: 30,
                  child: Center(
                    child: AppIcon(item.icon,
                        size: 17,
                        color: item == section ? AppColors.fg1 : AppColors.fg3),
                  ),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

