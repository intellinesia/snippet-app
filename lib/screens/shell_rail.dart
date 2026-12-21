import 'package:flutter/material.dart';

import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';

/// Width of the sidebar column. The nested navigation strip centres its icons
/// over this column, and the panel below uses it exactly.
const double kSidebarWidth = 264;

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
