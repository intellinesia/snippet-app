import 'package:flutter/material.dart';

import '../api.dart';
import '../clock.dart';
import '../dialog_widgets.dart';
import '../models.dart';
import '../theme.dart';
import 'item_reader.dart';

/// True when this recipient counts as delivered: either the explicit state or
/// any later timestamp proves delivery. `skipped` never counts.
bool groupReceiptIsDelivered(GroupAgentReceipt r) {
  if (r.bestState == 'skipped') return false;
  return r.deliveredAt != null ||
      r.seenAt != null ||
      r.repliedAt != null ||
      r.bestState == 'delivered' ||
      r.bestState == 'seen' ||
      r.bestState == 'replied';
}

/// The compact double-tick rule for an outgoing group post: every active,
/// non-skipped member recipient is delivered. Missing receipt rows are treated
/// as not delivered rather than optimistically ticking them off.
bool groupPostFullyDelivered(CoordinationEvent event, GroupSummary group) {
  final receipts = event.receipts?.agents;
  if (receipts == null) return false;
  final byId = <String, GroupAgentReceipt>{
    for (final r in receipts)
      if (r.agentId.trim().isNotEmpty) r.agentId: r,
  };
  var recipientIds = [
    for (final id in group.agentIds)
      if (id.trim().isNotEmpty) id,
  ];
  if (recipientIds.isEmpty) {
    recipientIds = byId.keys.toList();
  }
  final active = [
    for (final id in recipientIds)
      if (byId[id]?.bestState != 'skipped') id,
  ];
  return active.isNotEmpty &&
      active.every((id) {
        final r = byId[id];
        return r != null && groupReceiptIsDelivered(r);
      });
}

String _receiptStateLabel(String state) => switch (state) {
      'replied' => 'Replied',
      'seen' => 'Seen',
      'delivered' => 'Delivered',
      'skipped' => 'Skipped',
      _ => 'Queued',
    };

class MessageInfoRow {
  const MessageInfoRow({
    required this.name,
    required this.state,
    this.times = const [],
  });

  final String name;
  final String state;
  final List<(String, DateTime)> times;
}

List<(String, DateTime)> _agentTimes(GroupAgentReceipt r) => [
      if (r.queuedAt != null) ('Queued', r.queuedAt!),
      if (r.deliveredAt != null) ('Delivered', r.deliveredAt!),
      if (r.seenAt != null) ('Seen', r.seenAt!),
      if (r.repliedAt != null) ('Replied', r.repliedAt!),
    ];

/// Rows shown by group message info. The receipt list is authoritative and is
/// intentionally not filtered to current membership: skipped and since-departed
/// recipients still matter when explaining this post.
List<MessageInfoRow> groupMessageInfoRows(
  CoordinationEvent event, {
  required String Function(String agentId) agentName,
}) {
  final receipts = event.receipts;
  if (receipts == null) return const [];
  return [
    for (final r in receipts.agents)
      if (r.agentId.trim().isNotEmpty)
        MessageInfoRow(
          name: agentName(r.agentId),
          state: _receiptStateLabel(r.bestState),
          times: _agentTimes(r),
        ),
    if (receipts.human != null)
      MessageInfoRow(
        name: 'You',
        state: receipts.human!.readAt != null
            ? 'Seen'
            : receipts.human!.deliveredAt != null
                ? 'Delivered'
                : 'Queued',
        times: [
          if (receipts.human!.deliveredAt != null)
            ('Delivered', receipts.human!.deliveredAt!),
          if (receipts.human!.readAt != null) ('Seen', receipts.human!.readAt!),
        ],
      ),
  ];
}

MessageInfoRow directMessageInfoRow({
  required String recipientName,
  required MessageDelivery? delivery,
  DateTime? acceptedAt,
}) {
  final readAt = delivery?.readAt;
  final deliveredAt = delivery?.deliveredAt;
  return MessageInfoRow(
    name: recipientName,
    state: readAt != null
        ? 'Seen'
        : deliveredAt != null
            ? 'Delivered'
            : 'Sent',
    times: [
      if (acceptedAt != null) ('Sent', acceptedAt),
      if (deliveredAt != null) ('Delivered', deliveredAt),
      if (readAt != null) ('Seen', readAt),
    ],
  );
}

String _timeLabel(DateTime at) {
  final local = at.toLocal();
  final now = DateTime.now();
  final sameDay = local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  if (sameDay) return wallClock(local);
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec'
  ];
  final date = '${local.day} ${months[local.month - 1]}';
  return '$date, ${wallClock(local)}';
}

String receiptTimeLabel(DateTime at) => _timeLabel(at);

class MessageInfoRows extends StatelessWidget {
  const MessageInfoRows({
    super.key,
    required this.rows,
    this.emptyText = 'The daemon has not reported delivery details yet.',
  });

  final List<MessageInfoRow> rows;
  final String emptyText;

  Color _stateColor(String state) => switch (state) {
        'Replied' => AppColors.accent,
        'Seen' || 'Delivered' => AppColors.fg2,
        _ => AppColors.fg3,
      };

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.s12),
        child: Text(
          emptyText,
          textAlign: TextAlign.center,
          style: sans(13, height: 1.35, color: AppColors.fg2),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in rows)
          Container(
            key: ValueKey('message-info-row-${row.name}'),
            margin: EdgeInsets.only(bottom: S.s8),
            padding:
                EdgeInsets.symmetric(horizontal: S.s12, vertical: S.of(10)),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(R.of(12)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      row.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(14,
                          weight: FontWeight.w500, color: AppColors.fg1),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    row.state,
                    style: sans(12,
                        weight: FontWeight.w500, color: _stateColor(row.state)),
                  ),
                ]),
                if (row.times.isNotEmpty) ...[
                  SizedBox(height: S.s6),
                  Wrap(
                    spacing: 10,
                    runSpacing: 3,
                    children: [
                      for (final (label, at) in row.times)
                        Text(
                          '$label ${_timeLabel(at)}',
                          style: sans(12, color: AppColors.fg3, tabular: true),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

Widget _messageInfo(DaemonClient client, CoordinationEvent event,
    {Widget? receipts}) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (receipts != null) receipts,
      MessageItemList(
        items: MessageItems(
            client: client,
            meta: event.payload['meta'],
            ownerId: event.eventId),
        body: event.body,
      ),
    ],
  );
}

/// Every item of a message sent into a session, hidden ones too.
Future<void> showSessionMessageItems(
  BuildContext context, {
  required MessageItems items,
  required String text,
}) =>
    showAppSheet<void>(
      context,
      title: 'Message info',
      maxHeight: 560,
      child: MessageItemList(items: items, body: text),
    );

Future<void> showGroupMessageInfo(
  BuildContext context, {
  required DaemonClient client,
  required CoordinationEvent event,
  required String Function(String agentId) agentName,
}) {
  return showAppSheet<void>(
    context,
    title: 'Message info',
    subtitle: 'Group message',
    maxHeight: 560,
    child: _messageInfo(
      client,
      event,
      receipts: MessageInfoRows(
        rows: groupMessageInfoRows(event, agentName: agentName),
        emptyText:
            'The daemon has not reported recipient details for this message.',
      ),
    ),
  );
}

Future<void> showDirectMessageInfo(
  BuildContext context, {
  required DaemonClient client,
  required CoordinationEvent event,
  required String recipientName,
  required MessageDelivery? delivery,
  DateTime? acceptedAt,
}) {
  return showAppSheet<void>(
    context,
    title: 'Message info',
    subtitle: recipientName,
    maxHeight: 420,
    child: _messageInfo(
      client,
      event,
      receipts: event.actorKind == 'human'
          ? MessageInfoRows(rows: [
              directMessageInfoRow(
                recipientName: recipientName,
                delivery: delivery,
                acceptedAt: acceptedAt,
              ),
            ])
          : null,
    ),
  );
}
