import 'package:flutter/material.dart';

import 'mobile_kit.dart';
import 'notification_banner.dart'
    show
        informationTitle,
        notificationAgo,
        notificationBody,
        notificationKind,
        notificationShortName;
import 'screens/mobile_home/agents_home.dart' show agentFace;
import 'screens/mobile_home/collapsing_root.dart';
import 'theme.dart';

/// The phone's "Show all" notifications, in the same frame as Agents,
/// Artifacts and Follow-ups: the compact header, the rounded sheet and quiet
/// index rows. What it says is the title; who and when sit under it.
class PhoneNotificationList extends StatelessWidget {
  const PhoneNotificationList(
      {super.key, required this.items, required this.onOpen});
  final List<Map<String, dynamic>> items;
  final void Function(Map<String, dynamic>) onOpen;

  Widget _row(Map<String, dynamic> p) {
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
    return MkIndexRow(
      key: ObjectKey(p),
      leading: agentFace('${p['agent_id'] ?? 'snippet'}', 36),
      title: what,
      meta: [who, ago].where((s) => s.isNotEmpty).join(' \u00b7 '),
      trailing: needs ? const MkStateMark(MkState.needsYou, size: 20) : null,
      onTap: () => onOpen(p),
    );
  }

  @override
  Widget build(BuildContext context) {
    final asks = [
      for (final p in items)
        if (notificationKind(p) == 'waiting') p
    ];
    final rest = [
      for (final p in items)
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
          child: MkIndexSheet(
            child: MkScrollList(
              empty: items.isEmpty
                  ? const MkIndexEmpty(
                      title: 'All caught up',
                      body: 'New notifications show here.')
                  : null,
              children: [
                if (asks.isNotEmpty) ...[
                  MkIndexLabel('Needs you', count: asks.length, top: 14),
                  for (final p in asks) _row(p),
                ],
                if (rest.isNotEmpty) ...[
                  MkIndexLabel('Updates', top: asks.isEmpty ? 14 : 18),
                  for (final p in rest) _row(p),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
