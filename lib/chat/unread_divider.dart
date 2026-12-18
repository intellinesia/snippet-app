import 'package:flutter/material.dart';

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
  });

  final bool visible;
  final bool unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = kMobile ? 40.0 : 34.0;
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
                padding: EdgeInsets.all(kMobile ? 4 : 0),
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
                          size: kMobile ? 18 : 15, color: AppColors.fg1),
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
