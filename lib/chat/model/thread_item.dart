import '../../envelope.dart' show stripHarnessEnvelopes;
import '../../message_reactions.dart' show ReactionGroup;
import '../../models.dart' show CoordinationEvent;
import '../message_items.dart' show visibleMessageWords;

/// Which payload card an agent event renders as, in precedence order.
enum ThreadCardKind {
  canvasAsk,
  audio,
  artifact,
  questions,
  question,
  deskApproval,
  approval,
  taskResult,
  toolActivity,
  taskThread,
  openThreads,
}

/// A forwarded message's origin and text, from the `forwarded_from` payload.
/// `CoordinationEvent.body` keeps its markdown form for copy and notifications.
class ForwardedQuote {
  const ForwardedQuote(
      {required this.from, required this.place, required this.text});

  /// `you` for a human, else the actor id.
  final String from;

  /// `group`, `task room`, or empty for a direct thread.
  final String place;
  final String text;

  static ForwardedQuote? of(CoordinationEvent e) {
    final f = e.payload['forwarded_from'];
    if (f is! Map) return null;
    final text = stripHarnessEnvelopes(f['text'] as String? ?? '').trim();
    if (text.isEmpty) return null;
    final kind = f['actor_kind'] as String? ?? '';
    final where = f['thread_id'] as String? ?? '';
    return ForwardedQuote(
      from: kind == 'human' ? 'you' : (f['actor_id'] as String? ?? ''),
      place: where.startsWith('group:')
          ? 'group'
          : (where.startsWith('task:') ? 'task room' : ''),
      text: visibleMessageWords(text),
    );
  }
}

enum ThreadItemKind { plain, forwarded, choice, card, system }

/// One visible row of an agent DM or group thread. Hidden events (reactions,
/// acks, protocol echoes) produce no item. [first]/[last] place the row in its
/// sender run; [dayBreak] and [gapBefore] (15 minutes or more) mark stamps.
sealed class ThreadItem {
  const ThreadItem(this.event,
      {required this.first,
      required this.last,
      required this.dayBreak,
      required this.gapBefore});
  final CoordinationEvent event;
  final bool first;
  final bool last;
  final bool dayBreak;
  final bool gapBefore;

  ThreadItemKind get kind;
}

/// A text message. Ordinary blockquotes are not draft cards.
class ThreadMessage extends ThreadItem {
  const ThreadMessage(super.event,
      {required super.first,
      required super.last,
      required super.dayBreak,
      required super.gapBefore,
      required this.text,
      this.forwarded,
      this.choices = const []});

  /// The sender's own words, without the forwarded quote.
  final String text;
  final ForwardedQuote? forwarded;
  final List<String> choices;

  @override
  ThreadItemKind get kind => choices.isNotEmpty
      ? ThreadItemKind.choice
      : forwarded != null
          ? ThreadItemKind.forwarded
          : ThreadItemKind.plain;
}

/// A task's update: a quiet line naming the task over the agent's words.
bool isTaskUpdateKind(ThreadCardKind? k) =>
    k == ThreadCardKind.taskResult || k == ThreadCardKind.taskThread;

class ThreadCard extends ThreadItem {
  const ThreadCard(super.event,
      {required super.first,
      required super.last,
      required super.dayBreak,
      required super.gapBefore,
      required this.card});
  final ThreadCardKind card;

  bool get taskUpdate => isTaskUpdateKind(card);

  /// A task result always carries its task's title, so its line names the
  /// task; a thread card may fall back to a plain bubble.
  bool get namesTask => card == ThreadCardKind.taskResult;

  @override
  ThreadItemKind get kind => ThreadItemKind.card;
}

class ThreadSystemLine extends ThreadItem {
  const ThreadSystemLine(super.event,
      {required super.first,
      required super.last,
      required super.dayBreak,
      required super.gapBefore,
      required this.text});
  final String text;

  @override
  ThreadItemKind get kind => ThreadItemKind.system;
}

class ThreadView {
  const ThreadView(
      {required this.items,
      required this.byId,
      required this.reactions,
      this.stacks = const {}});
  final List<ThreadItem> items;

  /// Artifacts one agent sent one after another, as one stack: the first
  /// one's event holds them all, in order; the rest show nothing of their
  /// own. Only where the chat draws stacks.
  final Map<String, List<CoordinationEvent>> stacks;

  /// Whether [e] is drawn inside an earlier artifact's stack.
  bool inStack(CoordinationEvent e) =>
      stacks.values.any((s) => s.length > 1 && s.skip(1).contains(e));
  final Map<String, CoordinationEvent> byId;
  final Map<String, List<ReactionGroup>> reactions;

  /// Index of [eventId] among the rows, for scroll-to; -1 when hidden.
  int indexOf(String eventId) =>
      items.indexWhere((i) => i.event.eventId == eventId);
}
