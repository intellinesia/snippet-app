import 'package:flutter/widgets.dart';

import '../api.dart';
import '../dialog_widgets.dart';
import '../models.dart';
import '../notification_sync.dart';
import '../toast.dart';

/// Asks, unsends [event] and reports the outcome in one short toast. Calls
/// [onGone] when the message is gone (unsent now or already), so the row can
/// leave before the live frame or reload confirms it.
Future<void> confirmAndUnsend(
  BuildContext context, {
  required DaemonClient client,
  required CoordinationEvent event,
  required void Function(String eventId) onGone,
}) async {
  final ok = await confirmAction(context,
      title: 'Unsend message?',
      body: 'It is removed for everyone in this chat. Anyone who already '
          'read it keeps what they read.',
      confirmLabel: 'Unsend');
  if (!ok) return;
  try {
    final result = await client.unsendMessage(event.eventId,
        threadId: event.threadId.isEmpty ? null : event.threadId);
    onGone(event.eventId);
    await revokeNotifications(client.baseUrl, result.revokedNotifications)
        .catchError((Object _) {});
  } on UnsendFailure catch (failure) {
    if (failure.settled) onGone(event.eventId);
    if (context.mounted) toast(context, failure.message, danger: true);
  }
}
