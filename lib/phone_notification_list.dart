import 'package:flutter/material.dart';
import 'motion_column.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'empty_mochi.dart' show EmptyMood;
import 'mobile_kit.dart';
import 'notification_banner.dart'
    show
        informationTitle,
        notificationAgo,
        notificationBody,
        notificationKind,
        notificationShortName;
import 'notification_card.dart' show CardAction, cardActionFor;
import 'screens/mobile_home/agents_home.dart' show agentFace;
import 'screens/mobile_home/collapsing_root.dart';
import 'session_quick_send.dart';
import 'tap_detector.dart';
import 'theme.dart';

/// The phone's notifications, in the same frame as Agents, Artifacts and
/// Follow-ups: All and Needs you filters, then asks and earlier updates as
/// quiet two-line sentences. No buttons in the rows; a tap opens the
/// conversation, where the answer is.
class PhoneNotificationList extends StatefulWidget {
  const PhoneNotificationList({
    super.key,
    required this.items,
    required this.onOpen,
    this.onDismiss,
    this.onClearAll,
    this.send = quickSendForPayload,
  });
  final List<Map<String, dynamic>> items;
  final void Function(Map<String, dynamic>) onOpen;
  final void Function(Map<String, dynamic>)? onDismiss;
  final VoidCallback? onClearAll;
  final Future<bool> Function(Map<String, dynamic>, QuickAction) send;

  @override
  State<PhoneNotificationList> createState() => _PhoneNotificationListState();
}

class _PhoneNotificationListState extends State<PhoneNotificationList> {
  late final List<Map<String, dynamic>> _items = [...widget.items];
  bool _asksOnly = false;

  void _drop(Map<String, dynamic> p) {
    setState(() => _items.removeWhere((x) => identical(x, p)));
    widget.onDismiss?.call(p);
  }

  void _clear() {
    HapticFeedback.mediumImpact();
    setState(_items.clear);
    widget.onClearAll?.call();
  }

  /// One notification as a line in the shell's index: the face in the 36
  /// slot, then who and what in one sentence, its time at the right. Asks
  /// say "asks"; every answer is one tap away in the conversation.
  Widget _entry(Map<String, dynamic> p) {
    final needs = notificationKind(p) == 'waiting';
    final raw = '${p['title'] ?? ''}'.trim();
    final who = notificationShortName(
        raw.isEmpty ? (needs ? 'Snippet' : informationTitle(p)) : raw);
    final body = notificationBody(p).replaceAll(RegExp(r'\s+'), ' ').trim();
    final what = body.isNotEmpty
        ? body
        : needs
            ? 'Needs you'
            : informationTitle(p);
    final ago = notificationAgo(p['created_at']);
    final approval = needs && cardActionFor(p) == CardAction.approval;
    final style = sans(15, height: 1.4, color: AppColors.fg2);

    final row = TapDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onOpen(p),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 36,
                height: 36,
                child: Center(
                    child: agentFace('${p['agent_id'] ?? 'snippet'}', 36))),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: who, style: TextStyle(color: AppColors.fg1)),
                    TextSpan(
                        text:
                            needs ? (approval ? ' asks to ' : ' asks: ') : ': ',
                        style: TextStyle(color: AppColors.fg3)),
                    TextSpan(
                        text: approval && what.isNotEmpty
                            ? what[0].toLowerCase() + what.substring(1)
                            : what),
                  ]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ),
            if (ago.isNotEmpty) ...[
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(ago,
                    style: sans(13, color: AppColors.fg3, tabular: true)),
              ),
            ],
          ]),
        ),
      ),
    );
    // A swiped row runs its own exit, so the list drops it at once.
    return MotionInstantExit(
        key: ObjectKey(p),
        child: Semantics(
          container: true,
          button: true,
          label: [who, if (needs) 'needs you', what, ago].join(', '),
          excludeSemantics: true,
          customSemanticsActions: {
            const CustomSemanticsAction(label: 'Dismiss'): () => _drop(p),
          },
          child: Dismissible(
            key: ObjectKey(p),
            direction: DismissDirection.horizontal,
            onDismissed: (_) => _drop(p),
            child: row,
          ),
        ));
  }

  @override
  Widget build(BuildContext context) {
    final asks = [
      for (final p in _items)
        if (notificationKind(p) == 'waiting') p
    ];
    final rest = [
      for (final p in _items)
        if (notificationKind(p) != 'waiting') p
    ];
    final a = kAndroidLook;
    final chips = MkFilterGroup<bool>(
      padding: MK.filterPad,
      options: [
        MkFilter(false, 'All', count: _items.isEmpty ? null : _items.length),
        MkFilter(true, 'Needs you', count: asks.isEmpty ? null : asks.length),
      ],
      selected: _asksOnly,
      onSelect: (v) => setState(() => _asksOnly = v),
    );
    final shownRest = _asksOnly ? const <Map<String, dynamic>>[] : rest;
    final Widget? empty = _items.isEmpty
        ? const MkIndexEmpty(
            title: 'All caught up', body: 'New notifications show here.')
        : (_asksOnly && asks.isEmpty)
            ? MkIndexEmpty(
                mood: EmptyMood.done,
                title: 'Nothing needs you',
                body: 'Questions and approvals show here.',
                actionLabel: 'Show all',
                actionKey: const ValueKey('empty-show-all'),
                quiet: true,
                onAction: () => setState(() => _asksOnly = false))
            : null;
    // Same frame as Artifacts and Follow-ups: the header clears the status
    // bar, filters lead the sheet, labels carry the sections.
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        bottom: false,
        child: CollapsingRoot(
          title: 'Notifications',
          leading: MkIconButton(
              icon: a ? 'arrow-left' : 'chevron-left',
              label: 'Back',
              onTap: () => Navigator.maybePop(context)),
          actions: [
            if (_items.isNotEmpty && widget.onClearAll != null)
              MkIconButton(
                  key: const ValueKey('notifications-clear-all'),
                  icon: 'check-check',
                  label: 'Clear all',
                  bare: !a,
                  onTap: _clear),
          ],
          child: MkIndexSheet(
            child: MkScrollList(
              empty: empty,
              children: [
                chips,
                if (asks.isNotEmpty) ...[
                  const MkIndexLabel('Needs you',
                      key: ValueKey('label-needs')),
                  for (final p in asks) _entry(p),
                ],
                if (shownRest.isNotEmpty) ...[
                  const MkIndexLabel('Earlier',
                      key: ValueKey('label-earlier')),
                  for (final p in shownRest) _entry(p),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
