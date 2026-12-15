import '../../envelope.dart' show stripHarnessEnvelopes;
import '../../message_reactions.dart'
    show isReactionEvent, groupMessageReactions;
import '../../models.dart' show CoordinationEvent;
import '../../screens/agent_questions_card.dart' show isQuestionAnswerEcho;
import '../canvas_ask_card.dart' show CanvasAskCard;
import '../chat_style.dart' show chatRuns;
import '../choices.dart' show eventChoices;
import 'thread_item.dart';

export 'thread_item.dart';

enum ThreadSurface { dm, group }

class ThreadCtx {
  const ThreadCtx({
    required this.surface,
    required this.desktop,
    this.agentName = _id,
  });
  final ThreadSurface surface;

  /// Canvas asks render as cards on desktop only.
  final bool desktop;
  final String Function(String id) agentName;

  static String _id(String id) => id;
}

/// Classifies an agent DM or group thread into visible rows. One classifier
/// for both surfaces; their differences are the [ThreadSurface] branches here.
/// Replaces the filters and card picks in `agent_messaging.dart` and
/// `group_messaging.dart` in migration step 8, which also applies D4 (group
/// system lines in DMs).
ThreadView classifyThread(List<CoordinationEvent> events, ThreadCtx ctx) {
  final group = ctx.surface == ThreadSurface.group;
  String? system(CoordinationEvent e) =>
      group ? threadSystemText(e, ctx.agentName) : null;

  final cards = Map<CoordinationEvent, ThreadCardKind>.identity();
  for (final e in events) {
    if (isReactionEvent(e) || system(e) != null) continue;
    final card = threadCardKind(e, events: events, desktop: ctx.desktop);
    if (card != null) cards[e] = card;
  }
  final visible = [
    for (final e in events)
      if (_visible(e, group: group, card: cards.containsKey(e), system: system))
        e
  ];
  final runs = chatRuns<CoordinationEvent>(
    visible,
    sender: group
        ? (e) => e.actorKind == 'human' ? 'human' : e.actorId
        : (e) => '${e.actorKind}/${e.actorId}',
    at: _at,
    breaks: (e) =>
        system(e) != null || cards.containsKey(e) || eventChoices(e).isNotEmpty,
  );
  final items = <ThreadItem>[];
  DateTime? prevAt;
  for (var i = 0; i < visible.length; i++) {
    final e = visible[i];
    final at = _at(e);
    final dayBreak =
        at != null && (i == 0 || prevAt == null || !_sameDay(prevAt, at));
    final gapBefore = at != null &&
        prevAt != null &&
        at.difference(prevAt).abs() >= const Duration(minutes: 15);
    if (at != null) prevAt = at;
    final (:first, :last) = runs[i];
    final text = system(e);
    final card = cards[e];
    items.add(text != null
        ? ThreadSystemLine(e,
            first: first,
            last: last,
            dayBreak: dayBreak,
            gapBefore: gapBefore,
            text: text)
        : card != null
            ? ThreadCard(e,
                first: first,
                last: last,
                dayBreak: dayBreak,
                gapBefore: gapBefore,
                card: card)
            : ThreadMessage(e,
                first: first,
                last: last,
                dayBreak: dayBreak,
                gapBefore: gapBefore,
                text: stripHarnessEnvelopes(e.payload['body'] is String
                    ? e.payload['body'] as String
                    : ''),
                forwarded: ForwardedQuote.of(e),
                choices: eventChoices(e)));
  }
  return ThreadView(
    items: items,
    byId: {
      for (final e in group ? events : visible)
        if (e.eventId.isNotEmpty) e.eventId: e
    },
    reactions: groupMessageReactions(events),
  );
}

bool _visible(
  CoordinationEvent e, {
  required bool group,
  required bool card,
  required String? Function(CoordinationEvent) system,
}) {
  if (isReactionEvent(e) || isQuestionAnswerEcho(e)) return false;
  if (group) {
    return card ||
        e.body.isNotEmpty ||
        system(e) != null ||
        eventChoices(e).isNotEmpty;
  }
  return !isAutoAck(e) && !isProtocolOnly(e);
}

bool isAutoAck(CoordinationEvent e) => e.payload['auto'] == 'ack';

/// A body made only of harness envelopes: nothing for the user to read.
bool isProtocolOnly(CoordinationEvent e) {
  final raw = e.payload['body'];
  return raw is String && raw.trim().isNotEmpty && e.body.trim().isEmpty;
}

/// The payload card an agent event renders as; null for a text message.
/// Human events never get cards.
ThreadCardKind? threadCardKind(
  CoordinationEvent e, {
  List<CoordinationEvent> events = const [],
  required bool desktop,
}) {
  if (e.actorKind == 'human') return null;
  final payload = e.payload;
  if (desktop && CanvasAskCard.payloadOf(payload) != null) {
    return ThreadCardKind.canvasAsk;
  }
  final attachment = payload['attachment'];
  if (attachment is Map && attachment['kind'] == 'audio') {
    return ThreadCardKind.audio;
  }
  if (payload['artifact'] is Map) return ThreadCardKind.artifact;
  final question = payload['question'];
  if (question is Map) {
    return question['questions'] is List
        ? ThreadCardKind.questions
        : ThreadCardKind.question;
  }
  final approval = payload['approval'];
  if (approval is Map) {
    return '${approval['session'] ?? ''}'.isNotEmpty &&
            '${approval['approval_id'] ?? ''}'.isNotEmpty
        ? ThreadCardKind.deskApproval
        : ThreadCardKind.approval;
  }
  if (payload['task_result'] is Map) return ThreadCardKind.taskResult;
  final tools = payload['tool_activity'];
  if (tools is List && tools.whereType<Map>().isNotEmpty) {
    return ThreadCardKind.toolActivity;
  }
  final taskId = eventTaskId(e);
  if (taskId != null && _isLatestForTask(e, taskId, events)) {
    return ThreadCardKind.taskThread;
  }
  return null;
}

String? eventTaskId(CoordinationEvent e) {
  final about = '${e.payload['about_task'] ?? ''}'.trim();
  if (about.isNotEmpty) return about;
  final tid = '${e.payload['task_id'] ?? ''}'.trim();
  return tid.isNotEmpty ? tid : null;
}

// Only the newest agent event about a task carries its task card.
bool _isLatestForTask(
    CoordinationEvent e, String taskId, List<CoordinationEvent> events) {
  if (events.isEmpty) return true;
  CoordinationEvent? latest;
  for (final ev in events) {
    if (ev.actorKind == 'human') continue;
    if (eventTaskId(ev) == taskId) latest = ev;
  }
  if (latest == null) return true;
  if (e.eventId.isNotEmpty && latest.eventId.isNotEmpty) {
    return e.eventId == latest.eventId;
  }
  return identical(e, latest) || e.sequence == latest.sequence;
}

/// The one-line notice a system, handoff, ack, turn-pass or verdict event
/// reads as; null for ordinary messages.
String? threadSystemText(
    CoordinationEvent e, String Function(String id) agentName) {
  final body = e.body.trim();
  if (e.payload['auto'] == 'ack') return body.isEmpty ? null : body;
  final kind = e.payload['kind'];
  if (e.actorKind == 'system' ||
      kind == 'system' ||
      kind == 'handoff' ||
      kind == 'handoff_note' ||
      e.eventType == 'group.system' ||
      e.eventType == 'group.handoff' ||
      e.eventType.startsWith('system.')) {
    return body.isEmpty ? null : body;
  }
  if (e.eventType == 'task.lease_transferred') {
    if (body.isNotEmpty) return body;
    final from = agentName(e.payload['from_agent_id']?.toString() ?? e.actorId);
    final toId = e.payload['to_agent_id']?.toString() ?? '';
    return toId.isEmpty
        ? '$from passed the turn'
        : '$from passed the turn to ${agentName(toId)}';
  }
  if (e.eventType == 'task.verdict') {
    final verdict = e.payload['verdict']?.toString() ?? '';
    final by = e.payload['by']?.toString() ?? e.actorId;
    final taskId = e.payload['task_id']?.toString() ?? '';
    final who =
        by == 'human' || by == 'user' || by == 'local' ? 'You' : agentName(by);
    return switch (verdict) {
      'approved' => '$who approved $taskId',
      'sent_back' => '$who sent back $taskId',
      _ => body.isEmpty ? null : body,
    };
  }
  return null;
}

DateTime? _at(CoordinationEvent e) => DateTime.tryParse(e.createdAt)?.toLocal();

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
