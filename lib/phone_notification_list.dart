import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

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
import 'theme.dart';
import 'toast.dart';

/// The phone's notifications, in the same frame as Agents, Artifacts and
/// Follow-ups. Asks come first and read in full, with their answer right
/// under them; updates follow as quiet two-line notes. No cards, no
/// hairlines: whitespace and two small labels carry it, as in the transcript.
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
  final Map<Map<String, dynamic>, String> _busy = {};

  void _drop(Map<String, dynamic> p) {
    setState(() => _items.removeWhere((x) => identical(x, p)));
    widget.onDismiss?.call(p);
  }

  void _clear() {
    HapticFeedback.mediumImpact();
    setState(_items.clear);
    widget.onClearAll?.call();
  }

  Future<void> _decide(Map<String, dynamic> p, bool approve) async {
    if (_busy.containsKey(p)) return;
    setState(() => _busy[p] = approve ? 'Approving' : 'Declining');
    final ok = await widget.send(
        p,
        approve
            ? const QuickApprove(via: 'notification')
            : const QuickDeny(via: 'notification'));
    if (!mounted) return;
    setState(() => _busy.remove(p));
    if (ok) {
      HapticFeedback.lightImpact();
      toast(context, approve ? 'Approved' : 'Declined');
      _drop(p);
    } else {
      toast(context, 'Could not send. Open it to answer.', danger: true);
    }
  }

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
    final busy = _busy[p];

    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(children: [
            TextSpan(
                text: who,
                style: TextStyle(color: AppColors.fg1, fontWeight: W.label)),
            if (ago.isNotEmpty)
              TextSpan(
                  text: '  $ago',
                  style: TextStyle(color: AppColors.fg3, fontSize: 12.5)),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: sans(14),
        ),
        const SizedBox(height: 3),
        Text(what,
            maxLines: needs ? 4 : 2,
            overflow: TextOverflow.ellipsis,
            style: sans(needs ? 15 : 14,
                height: 1.35, color: needs ? AppColors.fg1 : AppColors.fg2)),
        if (approval) ...[
          const SizedBox(height: 10),
          Row(children: [
            MkPill(busy == 'Declining' ? 'Declining' : 'Not yet',
                onTap: busy == null ? () => _decide(p, false) : null),
            const SizedBox(width: 8),
            MkPill(busy == 'Approving' ? 'Approving' : 'Go ahead',
                tone: MkPillTone.primary,
                onTap: busy == null ? () => _decide(p, true) : null),
          ]),
        ] else if (needs) ...[
          const SizedBox(height: 10),
          Row(children: [MkPill('Answer', onTap: () => widget.onOpen(p))]),
        ],
      ],
    );

    final row = InkWell(
      onTap: () => widget.onOpen(p),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: agentFace('${p['agent_id'] ?? 'snippet'}', 32),
          ),
          const SizedBox(width: 12),
          Expanded(child: words),
        ]),
      ),
    );
    return Semantics(
      container: true,
      label: [who, if (needs) 'needs you', what, ago].join(', '),
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Dismiss'): () => _drop(p),
      },
      child: Dismissible(
        key: ObjectKey(p),
        direction: DismissDirection.horizontal,
        onDismissed: (_) => _drop(p),
        child: row,
      ),
    );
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
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        bottom: false,
        child: CollapsingRoot(
          title: 'Notifications',
          leading: MkIconButton(
              icon: kAndroidLook ? 'arrow-left' : 'chevron-left',
              label: 'Back',
              onTap: () => Navigator.maybePop(context)),
          actions: [
            if (_items.isNotEmpty && widget.onClearAll != null)
              MkIconButton(
                  key: const ValueKey('notifications-clear-all'),
                  icon: 'check-check',
                  label: 'Clear all',
                  bare: !kAndroidLook,
                  onTap: _clear),
          ],
          child: MkIndexSheet(
            child: MkScrollList(
              empty: _items.isEmpty
                  ? const MkIndexEmpty(
                      title: 'All caught up',
                      body: 'New notifications show here.')
                  : null,
              children: [
                if (asks.isNotEmpty) ...[
                  MkIndexLabel('Needs you', dot: MK.amber, top: 14),
                  for (final p in asks) _entry(p),
                ],
                if (rest.isNotEmpty) ...[
                  MkIndexLabel('Earlier', top: asks.isEmpty ? 14 : 18),
                  for (final p in rest) _entry(p),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
