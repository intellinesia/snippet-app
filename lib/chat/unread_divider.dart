import 'package:flutter/material.dart';

import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../platform.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart';

/// The one quiet marker above the first unread message: a faint accent
/// hairline with "New" in the accent. The way back down is the floating
/// [JumpToLatest] button, never a control inside the feed.
class UnreadDivider extends StatelessWidget {
  const UnreadDivider({super.key, required this.count});

  /// How many were unread; read out to screen readers only.
  final int count;

  @override
  Widget build(BuildContext context) {
    final ink = AppColors.accent;
    final line = Expanded(
        child: Container(height: 1, color: ink.withValues(alpha: 0.35)));
    return Semantics(
      label: count == 1 ? '1 new message' : '$count new messages',
      excludeSemantics: true,
      child: SizedBox(
        height: 24,
        child: Row(children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text('New',
                maxLines: 1,
                style: sans(12, height: 16 / 12, color: ink)),
          ),
          line,
        ]),
      ),
    );
  }
}

/// A round "jump to latest" button that floats over the transcript, just
/// above the composer, only while the reader is scrolled up. A small accent
/// dot says unread messages are waiting below.
class JumpToLatest extends StatelessWidget {
  const JumpToLatest({
    super.key,
    required this.visible,
    required this.onTap,
    this.unread = false,
    this.count = 0,
  });

  final bool visible;
  final bool unread;

  /// How many messages wait below; desktop says so on the button.
  final int count;
  final VoidCallback onTap;

  Widget _desk() => DeskPress(
        key: const ValueKey('jump-to-latest'),
        label: count == 0 ? 'Jump to latest' : 'Jump to latest, $count new',
        onTap: onTap,
        builder: (_, state) => Container(
          constraints: const BoxConstraints(minHeight: 30, minWidth: 34),
          padding: EdgeInsets.symmetric(horizontal: count == 0 ? 0 : 12),
          decoration: BoxDecoration(
            color: state.hover ? AppColors.surface3 : AppColors.surface2,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
                color: AppColors.border, width: AppColors.hairline),
          ),
          foregroundDecoration: deskFocusRing(state.focus, 15),
          child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppIcon('chevron-down', size: 14, color: AppColors.fg2),
                if (count > 0) ...[
                  const SizedBox(width: 6),
                  Text('$count new',
                      style: sans(13, height: 20 / 13, color: AppColors.fg1)),
                ],
              ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!kMobile) return visible ? _desk() : const SizedBox.shrink();
    final d = 40.0;
    final reduced = reduceMotion(context);
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: reduced ? Duration.zero : Motion.fast,
        curve: Motion.enter,
        child: AnimatedScale(
          scale: visible || reduced ? 1 : 0.85,
          duration: reduced ? Duration.zero : Motion.fast,
          curve: Motion.enter,
          child: Semantics(
            button: true,
            label: unread ? 'Jump to latest, new messages' : 'Jump to latest',
            excludeSemantics: true,
            child: TapDetector(
              key: const ValueKey('jump-to-latest'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                tapHaptic();
                onTap();
              },
              child: Padding(
                // A 48 target around the smaller circle on the phone.
                padding: const EdgeInsets.all(4),
                child: Stack(clipBehavior: Clip.none, children: [
                  Container(
                    width: d,
                    height: d,
                    decoration: BoxDecoration(
                      color: AppColors.surface3,
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: AppColors.border, width: AppColors.hairline),
                    ),
                    child: Center(
                      child: AppIcon('arrow-down',
                          size: 18, color: AppColors.fg1),
                    ),
                  ),
                  if (unread)
                    Positioned(
                      top: 1,
                      right: 1,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: AppColors.accent,
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: AppColors.surface3, width: 1.5),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
