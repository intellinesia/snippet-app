import 'package:flutter/material.dart';

import 'desktop_layout.dart'
    show SettingsHeaderActions, SettingsIntro, SettingsReadingColumn;
import 'theme.dart';

/// Marks the deep-link target row: surface3 plate with a 2 pt fg1 left bar.
class SettingsTargetPlate extends StatelessWidget {
  const SettingsTargetPlate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(children: [
        Container(color: AppColors.surface3, child: child),
        Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 2,
            child: ColoredBox(color: AppColors.fg1)),
      ]);
}

/// Scrolls [key]'s row into view once it has been laid out.
void revealSettingsTarget(GlobalKey key) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final ctx = key.currentContext;
    if (ctx != null && ctx.mounted) {
      Scrollable.ensureVisible(ctx,
          alignment: 0.2, duration: const Duration(milliseconds: 1));
    }
  });
}

/// Page body inside desktop Settings: the host draws the title, and [action]
/// joins it there.
class SettingsChromelessPage extends StatelessWidget {
  const SettingsChromelessPage({
    super.key,
    required this.children,
    this.description = '',
    this.action,
  });
  final List<Widget> children;
  final String description;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SettingsHeaderActions(
        actions: [if (action != null) action!],
        child: SettingsReadingColumn(children: [
          if (description.isNotEmpty) SettingsIntro(description),
          ...children,
        ]),
      );
}
