import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'chat/unsend.dart' show isUnsentEvent;
import 'models.dart';
import 'notification_sync.dart';
import 'notifications.dart';
import 'platform.dart';
import 'markdown_preview.dart';

/// Agent chats with you, as notifications and unread counts.
///
/// The daemon persists no notification for a message an agent sends you, so
/// these derive from its own read cursor: `/coordination/direct/threads`
/// reports each chat's unread count and last sequence. One notification per
/// chat is replaced as messages arrive and cleared once the chat is read.

/// Agent id to unread messages in your chat with it. For Lead, only those its
/// session shows: they are read there.
final directUnread = ValueNotifier<Map<String, int>>(const {});

/// Thread id of the agent chat on screen, so its messages never notify.
final visibleNotificationThread = ValueNotifier<String?>(null);

String directThreadIdFor(String agentId) {
  final a = 'agent:$agentId', h = 'human:local';
  return a.compareTo(h) < 0 ? 'direct:$a|$h' : 'direct:$h|$a';
}

/// True for a live frame carrying a chat message between you and an agent.
bool isDirectMessageFrame(Object? frame) {
  if (frame is! Map || frame['kind'] != 'coordination_event') return false;
  final e = frame['event'];
  if (e is! Map || e['event_type'] != 'direct_message.sent') return false;
  final thread = '${e['thread_id'] ?? ''}';
  return thread.startsWith('direct:') && thread.contains('human:local');
}

/// True for a live frame unsending a message in a chat with an agent.
bool isDirectUnsentFrame(Object? frame) {
  if (frame is! Map || frame['kind'] != 'message_unsent') return false;
  final thread = '${frame['thread_id'] ?? ''}';
  return thread.startsWith('direct:') && thread.contains('human:local');
}

const _prefPrefix = 'direct_notified:';
const _leadId = 'lead';

int directNotificationId(String url, String threadId) =>
    // Kept clear of session ids, which hash into the positive 31-bit range.
    -(stableNotificationHash('direct|$url|$threadId') & 0x3fffffff) - 1;

final Map<String, Future<void>> _runs = {};

/// Test seams standing in for the platform notification plugin.
@visibleForTesting
Future<void> Function(int id, String title, String body, String payload)?
    debugDirectNotify;
@visibleForTesting
Future<void> Function(int id)? debugDirectCancel;

Future<void> _cancel(int id) =>
    debugDirectCancel?.call(id) ?? cancelNotificationById(id);

/// Refreshes unread counts and posts or clears chat notifications for one
/// machine. Runs one at a time per machine; [background] is the WorkManager
/// isolate, where nothing is on screen.
Future<void> syncDirectMessages(Instance instance,
    {bool background = false, DaemonClient? client}) {
  final key = instance.url;
  final next = (_runs[key] ?? Future<void>.value())
      .catchError((Object _) {})
      .then((_) => _sync(instance,
          client ?? DaemonClient(instance.url, instance.token), background));
  _runs[key] = next;
  return next;
}

Future<void> _sync(
    Instance instance, DaemonClient client, bool background) async {
  final threads = [
    for (final t in await client.directThreads())
      if (t.peerKind == 'agent') t
  ];
  if (!background) {
    final lead = threads.where((t) => t.peerId == _leadId).firstOrNull;
    final leadCount = lead == null ? 0 : await _leadSent(client, lead.unread);
    directUnread.value = {
      for (final t in threads)
        t.peerId: t.peerId == _leadId ? leadCount : t.unread
    };
  }
  if (!kMobile) return;
  // The Lead session sends its own notifications.
  threads.removeWhere((t) => t.peerId == _leadId);
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final enabled = prefs.getBool('notif_enabled') ?? false;
  final prefKey = '$_prefPrefix${instance.url}';
  final raw = prefs.getString(prefKey);
  final seen = _decode(raw);
  if (raw == null) {
    // First run on this machine: what is already unread stays a badge, not
    // a burst of notifications for old messages.
    for (final t in threads) {
      seen[t.threadId] = t.lastSequence;
    }
  }
  final foreground = !background && notificationAppForeground;
  for (final t in threads) {
    final id = directNotificationId(instance.url, t.threadId);
    if (t.unread == 0) {
      if (seen.remove(t.threadId) != null) await _cancel(id);
      continue;
    }
    if ((seen[t.threadId] ?? 0) >= t.lastSequence) continue;
    if (!enabled ||
        (foreground && visibleNotificationThread.value == t.threadId)) {
      seen[t.threadId] = t.lastSequence;
      continue;
    }
    try {
      // The agent's Reach decides whether it may alert you.
      final reach = await client.agentReach(t.peerId);
      if (!reach.channel('push').enabled) {
        seen[t.threadId] = t.lastSequence;
        continue;
      }
    } catch (_) {
      // Unknown permission isn't consent. Retry this sequence on the next sync.
      continue;
    }
    seen[t.threadId] = t.lastSequence;
    final page =
        await client.agentThreadPage(peerId: t.peerId, latest: true, limit: 5);
    final last = page.events.where((e) => !isUnsentEvent(e)).lastOrNull;
    if (last == null || last.actorKind == 'human') continue;
    final text = describeAttachments('${last.payload['body'] ?? ''}',
            field: last.payload['attachments'])
        .trim();
    if (text.isEmpty) continue;
    final name = t.title.trim().isEmpty ? t.peerId : t.title.trim();
    final payload = {
      'url': instance.url,
      'kind': 'direct_message',
      'agent_id': t.peerId,
      'title': name,
      'body': text,
      'thread_id': t.threadId,
      'destination': {'type': 'conversation', 'id': t.threadId},
    };
    if (foreground) {
      foregroundNotifications.add(payload);
      continue;
    }
    final notify = debugDirectNotify;
    if (notify != null) {
      await notify(id, name, text, jsonEncode(payload));
    } else {
      // Messages stack in the notification, so the title stays the agent.
      await notifySessionEvent(
          notificationId: id,
          title: name,
          body: text,
          payload: jsonEncode(payload),
          kind: 'direct_message');
    }
  }
  await prefs.setString(prefKey, jsonEncode(seen));
}

/// A message in [threadId] was unsent: take its chat notification down and
/// forget what was notified, so the next sync reposts the newest message
/// still unread, if any.
Future<void> forgetDirectNotification(String url, String threadId) {
  foregroundNotifications.revokeDirectThread(url, threadId);
  final next = (_runs[url] ?? Future<void>.value())
      .catchError((Object _) {})
      .then((_) async {
    await _cancel(directNotificationId(url, threadId));
    if (!kMobile) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final key = '$_prefPrefix$url';
    final raw = prefs.getString(key);
    if (raw == null) return;
    final seen = _decode(raw);
    if (seen.remove(threadId) != null) {
      await prefs.setString(key, jsonEncode(seen));
    }
  });
  _runs[url] = next;
  return next;
}

/// The chat was read on this device: drop its count and notification now
/// rather than waiting for the next sync.
Future<void> clearDirectUnread(String url, String agentId) async {
  final m = directUnread.value;
  if ((m[agentId] ?? 0) != 0) directUnread.value = {...m, agentId: 0};
  await _cancel(directNotificationId(url, directThreadIdFor(agentId)));
}

int get leadUnread => directUnread.value[_leadId] ?? 0;

/// How many of Lead's newest [unread] messages its own session sent. Notices
/// the service sends as Lead have no row there, so nothing could clear them.
Future<int> _leadSent(DaemonClient client, int unread) async {
  if (unread == 0) return 0;
  try {
    final page =
        await client.agentThreadPage(peerId: _leadId, latest: true, limit: 100);
    return page.events.reversed
        .where((e) => e.actorKind == 'agent')
        .take(unread)
        .where((e) => e.payload['origin_session'] == _leadId)
        .length;
  } catch (_) {
    return leadUnread;
  }
}

Map<String, int> _decode(String? raw) {
  if (raw == null) return {};
  try {
    return (jsonDecode(raw) as Map)
        .map((k, v) => MapEntry('$k', (v as num).toInt()));
  } catch (_) {
    return {};
  }
}
