import 'package:flutter/material.dart';

import 'models.dart';
import 'theme.dart';

/// A line count short enough for a narrow column: whole numbers to 999,
/// then "1.2k" and "14k" (one decimal while it adds anything), then "1.3M".
String compactCount(int n) {
  if (n < 0) n = 0;
  if (n < 1000) return '$n';
  if (n < 100000) return '${_trim((n / 1000).toStringAsFixed(1))}k';
  if (n < 1000000) return '${(n / 1000).round()}k';
  return '${_trim((n / 1000000).toStringAsFixed(1))}M';
}

String _trim(String s) => s.endsWith('.0') ? s.substring(0, s.length - 2) : s;

/// "+1.2k −486": a zero side is left out, and null when both are zero.
String? diffLabel(int added, int removed) {
  if (added <= 0 && removed <= 0) return null;
  return [
    if (added > 0) '+${compactCount(added)}',
    if (removed > 0) '\u2212${compactCount(removed)}',
  ].join(' ');
}

class DiffCounts extends StatelessWidget {
  const DiffCounts(this.session, {super.key, this.size = 12});
  final SessionInfo session;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = session.shownChanges;
    if (c == null || (c.added == 0 && c.removed == 0)) {
      return const SizedBox.shrink();
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (c.added > 0)
        Text('+${compactCount(c.added)}',
            maxLines: 1, style: sans(size, color: AppColors.ok, tabular: true)),
      if (c.added > 0 && c.removed > 0) SizedBox(width: S.of(5)),
      if (c.removed > 0)
        Text('\u2212${compactCount(c.removed)}',
            maxLines: 1,
            style: sans(size, color: AppColors.danger, tabular: true)),
    ]);
  }
}
