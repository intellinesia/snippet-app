import 'package:flutter/material.dart';

import 'notification_banner.dart';
import 'platform.dart';
import 'theme.dart';
import 'widgets.dart' show HoverSurface;

bool needsYou(Map<String, dynamic> p) =>
    '${p['kind'] ?? ''}'.split('.').last == 'waiting';

/// Builds one card; the stack wraps it with spacing and arrival motion.
typedef StackCardBuilder = Widget Function(Map<String, dynamic> payload);

/// NT-01: plain stacked cards, newest first, at most three, with a footer
/// when more are waiting. No pill, no ghost cards, no shadow.
class NotificationStack extends StatelessWidget {
  const NotificationStack({
    super.key,
    required this.items,
    required this.onClearAll,
    required this.onShowAll,
    required this.cardBuilder,
    required this.order,
    required this.toasts,
  });

  /// Newest first.
  final List<Map<String, dynamic>> items;
  final VoidCallback onClearAll;
  final VoidCallback onShowAll;
  final StackCardBuilder cardBuilder;
  final int Function(Map<String, dynamic>) order;
  final Iterable<({int order, Widget card})> toasts;

  static const maxVisible = 3;
  static const gap = 8.0;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty && toasts.isEmpty) return const SizedBox.shrink();
    final shown = items.take(maxVisible).toList();
    final hasNeeds = shown.any(needsYou);
    final cards = <({int order, Widget card})>[
      ...toasts,
      for (final p in shown)
        (
          order: order(p),
          card: BannerArrival(key: ObjectKey(p), child: cardBuilder(p))
        ),
    ]..sort((a, b) => b.order.compareTo(a.order));
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        container: true,
        liveRegion: true,
        label: hasNeeds ? 'Notifications, needs you' : 'Notifications',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, entry) in cards.indexed) ...[
              if (i > 0) const SizedBox(height: 6),
              entry.card,
            ],
            if (items.length > maxVisible && !kMobile) ...[
              const SizedBox(height: 4),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                _FooterAction('+${items.length - maxVisible}', onShowAll),
                Text('\u00b7', style: sans(11.5, color: AppColors.fg3)),
                _FooterAction('Clear', onClearAll),
              ]),
            ] else if (items.length > maxVisible) ...[
              const SizedBox(height: gap),
              Row(children: [
                _FooterAction('Show all ${items.length}', onShowAll),
                const Spacer(),
                _FooterAction('Dismiss all', onClearAll),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}

/// The whole stack as one line, for when it would cover a page's button.
class NotificationPill extends StatelessWidget {
  const NotificationPill(
      {super.key,
      required this.count,
      required this.needs,
      required this.onTap});
  final int count;
  final bool needs;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = count == 1 ? '1 notification' : '$count notifications';
    return Semantics(
      container: true,
      liveRegion: true,
      button: true,
      label: needs ? '$label, needs you' : label,
      excludeSemantics: true,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16), boxShadow: toastShadow),
        child: Material(
          color: AppColors.surface2,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                  color: AppColors.fg1.withValues(alpha: 0.09), width: 0.8)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (needs) ...[
                    Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                            color: AppColors.run, shape: BoxShape.circle)),
                    const SizedBox(width: 7),
                  ],
                  Flexible(
                      child: Text(label,
                          style: sans(12.5,
                              weight: W.label, color: AppColors.fg1))),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FooterAction extends StatelessWidget {
  const _FooterAction(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final compact = !kMobile;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: HoverSurface(
        onTap: onTap,
        radius: 6,
        hoverColor: AppColors.surface3,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minHeight: compact ? 24 : 48, minWidth: compact ? 24 : 48),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 0),
            child: Center(
              widthFactor: 1,
              child: Text(label,
                  style: compact
                      ? sans(11.5, color: AppColors.fg3)
                      : sans(13, weight: W.label, color: AppColors.fg2)),
            ),
          ),
        ),
      ),
    );
  }
}
