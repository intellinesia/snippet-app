import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'components.dart' show Spinner;
import 'platform.dart';
import 'tap_detector.dart';
import 'theme.dart';
import 'widgets.dart' show AppIcon;

/// One slim line for a lost connection, the same on every screen: a quiet
/// mark, what is wrong in a few words, and one action at the right edge.
///
/// While the app is retrying by itself the mark is the working dots and the
/// words end in "Retrying…"; the action lets the person try at once.
class ConnectionStrip extends StatefulWidget {
  const ConnectionStrip({
    super.key,
    required this.message,
    this.retrying = false,
    this.action = 'Reconnect',
    this.onAction,
    this.margin = EdgeInsets.zero,
  });

  final String message;

  /// The app is already trying again on its own.
  final bool retrying;
  final String action;
  final FutureOr<void> Function()? onAction;
  final EdgeInsets margin;

  @override
  State<ConnectionStrip> createState() => _ConnectionStripState();
}

class _ConnectionStripState extends State<ConnectionStrip> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy || widget.onAction == null) return;
    setState(() => _busy = true);
    try {
      await widget.onAction!();
    } catch (_) {
      // The strip stays up; the next automatic try or tap goes again.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = kMobile;
    final text = widget.retrying
        ? '${widget.message}. Retrying\u2026'
        : widget.message;
    final working = widget.retrying || _busy;
    final h = phone ? 44.0 : 32.0;
    return Semantics(
      liveRegion: true,
      container: true,
      label: text,
      child: Padding(
        padding: widget.margin,
        child: Container(
          key: const ValueKey('connection-strip'),
          constraints: BoxConstraints(minHeight: h),
          padding: EdgeInsets.only(left: phone ? 14 : 12, right: phone ? 6 : 4),
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(phone ? 14 : 8),
          ),
          child: Row(children: [
            SizedBox.square(
              dimension: phone ? 16 : 14,
              child: Center(
                child: working
                    ? Spinner(size: phone ? 16 : 14, color: AppColors.fg3)
                    : AppIcon('wifi-off',
                        size: phone ? 16 : 14, color: AppColors.fg3),
              ),
            ),
            SizedBox(width: phone ? 10 : 8),
            Expanded(
              child: ExcludeSemantics(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(phone ? 14 : 12.5, color: AppColors.fg2)),
              ),
            ),
            if (widget.onAction != null)
              Semantics(
                button: true,
                label: widget.action,
                excludeSemantics: true,
                child: TapDetector(
                  key: const ValueKey('connection-strip-action'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _busy ? null : _run,
                  child: ConstrainedBox(
                    constraints:
                        BoxConstraints(minHeight: h, minWidth: phone ? 48 : 0),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Container(
                        height: phone ? 32 : 24,
                        padding:
                            EdgeInsets.symmetric(horizontal: phone ? 14 : 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border.all(color: AppColors.border2),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(widget.action,
                            style:
                                sans(phone ? 14 : 12.5, color: AppColors.fg1)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// The strip for a chat: it watches the live link to the machine and comes
/// up a moment after the link drops, so a blip never flashes it. It goes as
/// soon as the link is back.
class LiveLinkStrip extends StatefulWidget {
  const LiveLinkStrip({super.key, required this.live, required this.onRetry});

  final ValueListenable<bool> live;
  final VoidCallback onRetry;

  @override
  State<LiveLinkStrip> createState() => _LiveLinkStripState();
}

class _LiveLinkStripState extends State<LiveLinkStrip> {
  Timer? _grace;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    widget.live.addListener(_changed);
    _changed();
  }

  @override
  void didUpdateWidget(LiveLinkStrip old) {
    super.didUpdateWidget(old);
    if (old.live != widget.live) {
      old.live.removeListener(_changed);
      widget.live.addListener(_changed);
      _changed();
    }
  }

  void _changed() {
    if (widget.live.value) {
      _grace?.cancel();
      _grace = null;
      if (_shown && mounted) setState(() => _shown = false);
      return;
    }
    _grace ??= Timer(const Duration(seconds: 2), () {
      _grace = null;
      if (mounted && !widget.live.value) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    widget.live.removeListener(_changed);
    _grace?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: reduceMotion(context) ? Duration.zero : Motion.quick,
        child: !_shown
            ? const SizedBox(key: ValueKey('link-up'), width: double.infinity)
            : Padding(
                key: const ValueKey('link-down'),
                padding: const EdgeInsets.only(bottom: 8),
                child: ConnectionStrip(
                  message: "Can't connect",
                  retrying: true,
                  onAction: widget.onRetry,
                ),
              ),
      );
}

/// Under a message that did not go: "Not sent", then Retry and Edit. The
/// message stays where it was, dimmed, so nothing typed is lost.
class NotSentLine extends StatelessWidget {
  const NotSentLine(
      {super.key, required this.onRetry, required this.onEdit, this.busy = false});

  final VoidCallback onRetry;
  final VoidCallback onEdit;

  /// A retry is under way.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final size = kMobile ? 13.0 : 12.0;
    Widget act(String label, VoidCallback onTap, Key key) => Semantics(
          button: true,
          label: label,
          excludeSemantics: true,
          child: TapDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: busy ? null : onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: 4, vertical: kMobile ? 8 : 4),
              child: Text(label, style: sans(size, color: AppColors.fg1)),
            ),
          ),
        );
    final dot = Text(' \u00b7 ', style: sans(size, color: AppColors.fg3));
    return Padding(
      padding: const EdgeInsets.only(top: 2, right: 2),
      child: Row(
        key: const ValueKey('not-sent-line'),
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (busy)
            Spinner(size: size, color: AppColors.fg3)
          else
            AppIcon('alert-circle', size: size, color: AppColors.danger),
          const SizedBox(width: 6),
          Text(busy ? 'Sending\u2026' : 'Not sent',
              style: sans(size,
                  color: busy ? AppColors.fg3 : AppColors.danger)),
          if (!busy) ...[
            dot,
            act('Retry', onRetry, const ValueKey('not-sent-retry')),
            dot,
            act('Edit', onEdit, const ValueKey('not-sent-edit')),
          ],
        ],
      ),
    );
  }
}
