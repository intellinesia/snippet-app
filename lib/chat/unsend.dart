import '../models.dart';
import '../plain_error.dart';

/// How long after posting the user may unsend a channel message. The daemon
/// enforces the same window; the client only hides the action after it.
const unsendWindow = Duration(minutes: 30);

/// Event types the daemon accepts at `/coordination/messages/{id}/unsend`.
const _unsendableTypes = {'group_message', 'direct_message.sent'};

/// Payload flags that make an event a card or notice rather than a message.
const _cardKeys = ['reaction', 'approval', 'question', 'notice', 'system', 'auto'];

/// True once the daemon has redacted the message; such rows are never drawn.
bool isUnsentEvent(CoordinationEvent e) => e.payload['unsent'] != null;

/// Whether to offer Unsend on [e]. The user may unsend any participant's
/// message, so authorship is not checked.
bool canUnsend(CoordinationEvent e, {DateTime? now}) {
  if (e.eventId.isEmpty || e.eventId.startsWith('local-') || e.sequence <= 0) {
    return false;
  }
  if (!_unsendableTypes.contains(e.eventType) || isUnsentEvent(e)) return false;
  for (final key in _cardKeys) {
    final v = e.payload[key];
    if (v != null && v != false) return false;
  }
  final at = DateTime.tryParse(e.createdAt);
  if (at == null) return false;
  return (now ?? DateTime.now()).difference(at) <= unsendWindow;
}

/// [events] without unsent rows or rows in [unsentIds] (applied live before
/// the next reload brings the redacted copy).
List<CoordinationEvent> withoutUnsent(List<CoordinationEvent> events,
    [Set<String> unsentIds = const {}]) {
  if (!events.any((e) => isUnsentEvent(e) || unsentIds.contains(e.eventId))) {
    return events;
  }
  return [
    for (final e in events)
      if (!isUnsentEvent(e) && !unsentIds.contains(e.eventId)) e
  ];
}

/// A live `message_unsent` frame.
class MessageUnsentFrame {
  const MessageUnsentFrame({
    required this.eventId,
    required this.threadId,
    this.revokedNotifications = const [],
  });

  final String eventId;
  final String threadId;
  final List<String> revokedNotifications;

  static MessageUnsentFrame? parse(Object? frame) {
    if (frame is! Map || frame['kind'] != 'message_unsent') return null;
    final id = '${frame['event_id'] ?? ''}'.trim();
    if (id.isEmpty) return null;
    return MessageUnsentFrame(
      eventId: id,
      threadId: '${frame['thread_id'] ?? ''}'.trim(),
      revokedNotifications: notificationIdList(frame['revoked_notifications']),
    );
  }

  /// Whether this frame concerns [threadId]; group ids may arrive with or
  /// without their `group:` prefix.
  bool concerns(String? threadId) {
    if (threadId == null || threadId.isEmpty || this.threadId.isEmpty) {
      return true;
    }
    return this.threadId == threadId ||
        this.threadId == 'group:$threadId' ||
        threadId == 'group:${this.threadId}';
  }
}

/// Notification ids withdrawn by a `notification_revoked` frame, a
/// `message_unsent` frame or a replay page's `revoked` list.
List<String> revokedNotificationIds(Object? frame) {
  if (frame is! Map) return const [];
  return switch (frame['kind']) {
    'notification_revoked' => notificationIdList(frame['notification_ids']),
    'message_unsent' => notificationIdList(frame['revoked_notifications']),
    _ => notificationIdList(frame['revoked']),
  };
}

List<String> notificationIdList(Object? raw) => raw is List
    ? [
        for (final v in raw)
          if (v is String && v.trim().isNotEmpty) v.trim()
      ]
    : const [];

/// The daemon refused an unsend; [code] is its machine-readable reason.
class UnsendFailure implements Exception, PlainlySaid {
  const UnsendFailure(this.code, {this.status = 0, this.detail = ''});

  final String code;
  final int status;
  final String detail;

  /// One short line for a toast.
  String get message => switch (code) {
        'expired' || 'too_late' => 'Messages can only be unsent for 30 minutes',
        'already_unsent' => 'Already unsent',
        'not_unsendable' => 'This message can\'t be unsent',
        'not_allowed' || 'forbidden' => 'You can\'t unsend this message',
        'not_found' => 'Message not found',
        _ => status == 403
            ? 'You can\'t unsend this message'
            : 'Couldn\'t unsend message',
      };

  /// Codes after which the row should go anyway: the message is already gone.
  bool get settled => code == 'already_unsent';

  @override
  String toString() => message;
}

class UnsendResult {
  const UnsendResult({this.event, this.revokedNotifications = const []});
  final CoordinationEvent? event;
  final List<String> revokedNotifications;
}
