import '../message_items.dart' show hasAttachedItem;
import '../../task_reason.dart' show taskVerdictLine;
import '../../envelope.dart' show stripHarnessEnvelopes;
import '../../message_reactions.dart'
    show isReactionEvent, groupMessageReactions;
import '../../models.dart' show CoordinationEvent;
import '../../screens/agent_questions_card.dart' show isQuestionAnswerEcho;
import '../canvas_ask_card.dart' show CanvasAskCard;
import '../chat_style.dart' show chatRuns;
import '../choices.dart' show eventChoices;
import '../../open_threads/open_thread.dart' show chaseItems;
import '../group_notice.dart' show groupHandoffBrief;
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
/// for both surfaces (D4): acks, system/handoff, lease-transfer and verdict
/// events read as system lines in DMs too, and only events with a body, a
/// card, system text or choices are visible. [ThreadSurface] remains only
/// for sender grouping and reply-quote lookup.
ThreadView classifyThread(List<CoordinationEvent> events, ThreadCtx ctx) {
  final group = ctx.surface == ThreadSurface.group;
  String? system(CoordinationEvent e) => threadSystemText(e, ctx.agentName);

  final cards = Map<CoordinationEvent, ThreadCardKind>.identity();
  for (final e in events) {
    if (isReactionEvent(e) || system(e) != null) continue;
    final card = threadCardKind(e, events: events, desktop: ctx.desktop);
    if (card != null) cards[e] = card;
  }
  final visible = [
    for (final e in events)
      if (_visible(e, card: cards.containsKey(e), system: system)) e
  ];
  // A quiet line after an agent's message (a join, a restart, a turn
  // passed) folds into that message's marks, so it does not end the run.
  final quiet = <CoordinationEvent>{};
  {
    var host = false;
    DateTime? last;
    for (final e in visible) {
      final at = _at(e);
      final newDay = at != null && last != null && !_sameDay(last, at);
      if (at != null) last = at;
      if (system(e) != null) {
        if (host && !newDay && groupHandoffBrief(e) == null) quiet.add(e);
        continue;
      }
      host = e.actorKind != 'human' && !cards.containsKey(e);
    }
  }
  final said = [for (final e in visible) if (!quiet.contains(e)) e];
  final saidRuns = chatRuns<CoordinationEvent>(
    said,
    sender: group
        ? (e) => e.actorKind == 'human' ? 'human' : e.actorId
        : (e) => '${e.actorKind}/${e.actorId}',
    at: _at,
    // A picture, page, voice note or task update is said like a message:
    // it stays in the sender's run, so the name and time show once.
    breaks: (e) =>
        system(e) != null ||
        (cards.containsKey(e) &&
            cards[e] != ThreadCardKind.artifact &&
            cards[e] != ThreadCardKind.audio &&
            !isTaskUpdateKind(cards[e])) ||
        eventChoices(e).isNotEmpty,
    // One speaker's messages are one run until someone else speaks or the
    // day changes, however long between them.
    gap: null,
  );
  final runOf = <CoordinationEvent, ({bool first, bool last})>{
    for (var i = 0; i < said.length; i++) said[i]: saidRuns[i]
  };
  final runs = [
    for (final e in visible) runOf[e] ?? (first: false, last: false)
  ];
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
  // Artifacts sent one after another in one run become one stack on
  // desktop and one row of tiles on the phone.
  final stacks = <String, List<CoordinationEvent>>{};
  {
    String? head;
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final art = it is ThreadCard &&
          it.card == ThreadCardKind.artifact &&
          it.event.eventId.isNotEmpty;
      if (!art) {
        head = null;
        continue;
      }
      if (head != null && !it.first) {
        stacks[head]!.add(it.event);
      } else {
        head = it.event.eventId;
        stacks[head] = [it.event];
      }
    }
  }
  return ThreadView(
    stacks: stacks,
    items: items,
    byId: {
      for (final e in group ? events : visible)
        if (e.eventId.isNotEmpty) e.eventId: e
    },
    reactions: groupMessageReactions(events),
  );
}

/// A task changing hands or passing a check. The task's own line in the chat
/// says where it stands, so these get no row; a written handover keeps its card.
bool isTaskMove(CoordinationEvent e) =>
    e.eventType == 'task.verdict' ||
    (e.eventType == 'task.lease_transferred' && groupHandoffBrief(e) == null);

bool _visible(
  CoordinationEvent e, {
  required bool card,
  required String? Function(CoordinationEvent) system,
}) {
  if (isReactionEvent(e) || isQuestionAnswerEcho(e) || isTaskMove(e)) {
    return false;
  }
  return card ||
      e.body.isNotEmpty ||
      hasAttachedItem(e.payload['meta']) ||
      system(e) != null ||
      eventChoices(e).isNotEmpty;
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
  if (chaseItems(e) != null) return ThreadCardKind.openThreads;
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
  if (taskId != null && isLatestForTask(e, taskId, events)) {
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

/// Only the newest agent message about a task carries its task line.
bool isLatestForTask(
    CoordinationEvent e, String taskId, List<CoordinationEvent> events) {
  if (events.isEmpty) return true;
  CoordinationEvent? latest;
  for (final ev in events) {
    if (ev.actorKind == 'human' || ev.eventType.startsWith('task.')) continue;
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
  if (e.eventType == 'task.verdict') {
    return taskVerdictLine(e, agentName) ?? (body.isEmpty ? null : body);
  }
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
  return null;
}

DateTime? _at(CoordinationEvent e) => DateTime.tryParse(e.createdAt)?.toLocal();

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
