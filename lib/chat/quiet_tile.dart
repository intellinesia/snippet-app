import 'package:flutter/material.dart';

import '../platform.dart';
import '../theme.dart';
import '../widgets.dart' show AppIcon;

/// One thing a message carries: its icon, name and kind on a soft tint with no
/// outline. A note, a file on a phone, and a canvas or artifact with no
/// preview all look like this.
class QuietTile extends StatelessWidget {
  const QuietTile({
    super.key,
    required this.icon,
    required this.name,
    this.detail = '',
    this.onTap,
    this.trailing,
    this.nameKey,
  });

  final String icon;
  final String name;
  final String detail;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Key? nameKey;

  static const maxWidth = 280.0;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxWidth),
        child: Material(
          // A tint, so it reads as part of a bubble as well as on the page.
          color: AppColors.fg1.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(kMobile ? 16 : 10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(children: [
                  AppIcon(icon, size: 18, color: AppColors.fg2),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(name,
                            key: nameKey,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                sans(kMobile ? 15 : 13, color: AppColors.fg1)),
                        if (detail.isNotEmpty && detail != name)
                          Text(detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(12,
                                  tabular: true, color: AppColors.fg2)),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[const SizedBox(width: 4), trailing!],
                ]),
              ),
            ),
          ),
        ),
      );
}
