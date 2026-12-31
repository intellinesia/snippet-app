import 'package:flutter/material.dart';

import 'notification_banner.dart';
import 'theme.dart';
import 'desk/reader/reader_header.dart' show ReaderPressable;
import 'desk_tokens.dart';

bool needsYou(Map<String, dynamic> p) =>
    '${p['kind'] ?? ''}'.split('.').last == 'waiting';

/// Builds one card; the stack wraps it with spacing and arrival motion.
typedef StackCardBuilder = Widget Function(Map<String, dynamic> payload);

/// The desktop toasts: what needs the user first, then newest, at most three,
/// with a footer when more are waiting.
class NotificationStack extends StatelessWidget {
  const NotificationStack({
    super.key,
    required this.items,
    required this.onClearAll,
    required this.onShowAll,
    required this.cardBuilder,
    required this.order,
    required this.toasts,
    this.keyOf = ObjectKey.new,
  });

  /// Newest first.
  final List<Map<String, dynamic>> items;
  final VoidCallback onClearAll;
  final VoidCallback onShowAll;
  final StackCardBuilder cardBuilder;
  final int Function(Map<String, dynamic>) order;
  final Iterable<({int order, Widget card})> toasts;
  final Key Function(Map<String, dynamic>) keyOf;

  static const maxVisible = 3;
  static const gap = 6.0;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty && toasts.isEmpty) return const SizedBox.shrink();
    final all = <({int order, bool needs, bool own, Widget Function() card})>[
      for (final t in toasts)
        (order: t.order, needs: false, own: true, card: () => t.card),
      for (final p in items)
        (
          order: order(p),
          needs: needsYou(p),
          own: false,
          card: () => BannerArrival(key: keyOf(p), child: cardBuilder(p))
        ),
    ]..sort((a, b) => a.needs != b.needs
        ? (a.needs ? -1 : 1)
        : b.order.compareTo(a.order));
    final shown = all.take(maxVisible).toList();
    final hidden = items.length - shown.where((c) => !c.own).length;
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        container: true,
        liveRegion: true,
        label: shown.any((c) => c.needs)
            ? 'Notifications, needs you'
            : 'Notifications',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, entry) in shown.indexed) ...[
              if (i > 0) const SizedBox(height: gap),
              entry.card(),
            ],
            if (hidden > 0)
              Row(children: [
                _FooterAction('Show all ${items.length}', onShowAll),
                const Spacer(),
                _FooterAction('Clear', onClearAll),
              ]),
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
            borderRadius: BorderRadius.circular(16), boxShadow: Desk.toastShadow),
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
  Widget build(BuildContext context) => ReaderPressable(
        label: label,
        onTap: onTap,
        radius: 6,
        hoverFill: AppColors.surface3,
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Text(label,
              style: sans(13,
                  height: 18 / 13, weight: W.label, color: AppColors.fg2)),
        ),
      );
}
