import 'package:flutter/material.dart';

import '../api.dart';
import '../dialog_widgets.dart';
import '../mochi.dart';
import '../mobile_kit.dart';
import '../models.dart';
import '../plain_error.dart';
import '../toast.dart';
import 'open_thread.dart';

/// Tracks one of the user's own messages in Open threads. When the daemon
/// cannot tell which agent owns it, asks the user to pick one and retries.
Future<void> trackMessage(
  BuildContext context, {
  required DaemonClient client,
  required CoordinationEvent event,
  String Function(String id)? nameOf,
}) async {
  final key = newRequestKey();
  Future<void> attempt(String? owner) async {
    try {
      await client.trackOpenThread(event.eventId,
          owner: owner, requestKey: key);
      if (context.mounted) toast(context, 'Tracking in Open threads');
    } on OpenThreadError catch (e) {
      if (!context.mounted) return;
      if (e.ambiguous && owner == null) {
        final picked = await _pickOwner(context, e.owners, nameOf);
        if (picked != null && context.mounted) await attempt(picked);
      } else if (e.message.contains('eligible') || e.status == 400) {
        toast(context, "Can't track this message");
      } else {
        toast(context, e.message, danger: true);
      }
    } catch (e) {
      if (context.mounted) toast(context, thrownText(e), danger: true);
    }
  }

  await attempt(null);
}

Future<String?> _pickOwner(BuildContext context, List<String> owners,
        String Function(String id)? nameOf) =>
    showAppSheet<String>(
      context,
      title: 'Which agent owes the reply?',
      child: Builder(
        builder: (sheet) => MkGroup(flush: true, children: [
          for (final o in owners)
            MkGroupRow(
              leading: AgentMochi(o, size: 28),
              label: nameOf?.call(o) ?? o,
              chevron: false,
              onTap: () => Navigator.pop(sheet, o),
            ),
        ]),
      ),
    );
