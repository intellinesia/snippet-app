import 'package:flutter/material.dart';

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
  });

  final String text;

  /// Secondary words after the main text, such as the wake's own note.
  final String? detail;
  final String icon;

  @override
  Widget build(BuildContext context) {
    final size = kMobile ? 13.0 : 13.5;
    final d = detail?.replaceAll('\n', ' ').trim() ?? '';
    return Semantics(
      container: true,
      label: d.isEmpty ? text : '$text. $d',
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(kMobile ? 14 : 10, 2, 14, 6),
        child: Row(children: [
          AppIcon(icon, size: 14, color: AppColors.fg3),
          const SizedBox(width: 7),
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
        ]),
      ),
    );
  }
}
