import '../../canvas/canvas_link.dart' show CanvasRef;
import '../../models.dart' show LaneInfo;
import '../../screens/lead/lead_state.dart' show QuietWakeRun, AmbientTurn;
import '../../screens/session_coordination_cards.dart' show LaneNote;
import 'envelopes.dart';
import 'step.dart';

/// One row of a session transcript. [key] is the row's stable identity (the
/// absolute event index), [index] the event it came from, or -1.
sealed class TranscriptItem {
  const TranscriptItem(this.key, this.index);
  final String key;
  final int index;
}

class QuietWakesItem extends TranscriptItem {
  const QuietWakesItem(super.key, super.index, this.run);
  final QuietWakeRun run;
}

class SpeakItem extends TranscriptItem {
  const SpeakItem(super.key, super.index,
      {required this.text, required this.expecting});
  final String text;
  final String expecting;
}

class SharedArtifactItem extends TranscriptItem {
  const SharedArtifactItem(super.key, super.index,
      {required this.session,
      required this.id,
      required this.version,
      required this.title,
      required this.kind,
      required this.url,
      required this.to,
      this.eventId = ''});

  /// The message that delivered it.
  final String eventId;

  /// Empty when the artifact belongs to this session.
  final String session;
  final String id;
  final int version;
  final String title;
  final String kind;
  final String url;
  final String to;
}

class SharedCanvasItem extends TranscriptItem {
  const SharedCanvasItem(super.key, super.index,
      {required this.title, required this.ref, this.eventId = ''});

  final String title;
  final CanvasRef ref;

  /// The message that delivered it.
  final String eventId;
}

/// A step or watch line inside a tool run.
sealed class RunEntry {
  const RunEntry(this.key);
  final String key;
}

class StepEntry extends RunEntry {
  const StepEntry(super.key, this.step);
  final ToolStep step;
}

class WatchEntry extends RunEntry {
  const WatchEntry(super.key,
      {required this.step, required this.reasoning, this.at});
  final String step;
  final String reasoning;
  final Object? at;
}

/// A run of consecutive tool steps. Open/closed is UI state keyed by [key].
class ToolRunItem extends TranscriptItem {
  const ToolRunItem(super.key, super.index,
      {required this.entries,
      required this.live,
      required this.docked,
      this.took,
      this.startMs,
      this.stopped = false});
  final List<RunEntry> entries;

  /// The user stopped the agent during this run.
  final bool stopped;

  /// The newest run while the session works; it stays live between calls.
  final bool live;

  /// Phone: shown in the activity dock instead of the stream.
  final bool docked;
  final Duration? took;

  /// Stamp of the event before the run, the live dock's start time.
  final int? startMs;

  List<ToolStep> get steps => [
        for (final e in entries)
          if (e is StepEntry) e.step
      ];

  StepStatus statusOf(ToolStep s) => stepStatus(s, live: live);
}

/// A harness envelope rendered as its card ([parsed] is the parser's result).
class EnvelopeItem extends TranscriptItem {
  const EnvelopeItem(super.key, super.index,
      {required this.kind, required this.parsed});
  final EnvelopeKind kind;
  final Object parsed;
}

class AmbientTurnItem extends TranscriptItem {
  const AmbientTurnItem(super.key, super.index, this.turn);
  final AmbientTurn turn;
}

/// The user's own words; [direct] when it arrived as a plain direct message.
class UserTurnItem extends TranscriptItem {
  const UserTurnItem(super.key, super.index, this.text,
      {this.direct = false, this.attachments, this.meta, this.messageId});
  final String text;
  final bool direct;

  /// The message's items, and the id they open with.
  final Object? meta;
  final String? messageId;

  /// The event's `attachments` field, when the daemon sent one.
  final Object? attachments;
}

/// The day a conversation is on, above its first message that day.
class DayItem extends TranscriptItem {
  const DayItem(super.key, super.index, this.when);
  final DateTime when;
}

class AgentReplyItem extends TranscriptItem {
  const AgentReplyItem(super.key, super.index, this.text, {this.quiet = false});
  final String text;
  final bool quiet;
}

/// A lane's notes folded together, with the parent's reply when it followed.
class LaneThreadItem extends TranscriptItem {
  const LaneThreadItem(super.key, super.index,
      {required this.laneId,
      required this.title,
      required this.notes,
      required this.waiting,
      this.reply,
      this.replyAt,
      this.lane});
  final String laneId;
  final String title;
  final List<LaneNote> notes;
  final bool waiting;
  final String? reply;
  final Object? replyAt;
  final LaneInfo? lane;
}

class AgentMessageItem extends TranscriptItem {
  const AgentMessageItem(super.key, super.index,
      {required this.agentId,
      required this.body,
      required this.outbound,
      this.at});
  final String agentId;
  final String body;
  final bool outbound;
  final Object? at;
}

/// Repeats of one model error; only the [latest] still needs the user.
class ErrorRunItem extends TranscriptItem {
  const ErrorRunItem(super.key, super.index,
      {required this.message, required this.count, required this.latest});
  final String message;
  final int count;
  final bool latest;
}

enum SignalKind { profileSwitched, limitWait, taskDispatched, handoff }

class SignalItem extends TranscriptItem {
  const SignalItem(super.key, super.index, this.kind, this.event);
  final SignalKind kind;
  final Map<String, dynamic> event;
}

class LimitItem extends TranscriptItem {
  const LimitItem(super.key, super.index,
      {required this.profile,
      required this.resetsAt,
      required this.options,
      required this.settled});
  final String profile;
  final int resetsAt;
  final List<String> options;
  final bool settled;
}

enum NoticeKind {
  stalledMission,
  ambientResume,
  routing,
  ambientAlert,
  ambientCheckIn,
  voiceClassifier,
  invalidCall,
  restart,
  denied,

  /// The provider's own "you've hit your limit" line, when no limit card or
  /// switch line already says it.
  limit,
}

/// A quiet one-line note.
class NoticeItem extends TranscriptItem {
  const NoticeItem(super.key, super.index, this.kind, this.text,
      {this.icon, this.label, this.error = false});
  final NoticeKind kind;
  final String text;
  final String? icon;
  final String? label;
  final bool error;
}

/// A daemon decision line outside a tool run.
class SystemLineItem extends TranscriptItem {
  const SystemLineItem(super.key, super.index,
      {required this.step, required this.reasoning, this.at});
  final String step;
  final String reasoning;
  final Object? at;
}

class TurnChangesItem extends TranscriptItem {
  const TurnChangesItem(super.key, super.index, this.event);
  final Map<String, dynamic> event;
}

/// Consecutive presented files share one card.
class PresentedFilesItem extends TranscriptItem {
  const PresentedFilesItem(super.key, super.index, this.files);
  final List<({String path, String caption})> files;
}

class ArtifactItem extends TranscriptItem {
  const ArtifactItem(super.key, super.index,
      {required this.id,
      required this.version,
      required this.title,
      required this.kind,
      required this.caption,
      required this.newest,
      this.display});
  final String id;
  final int version;
  final String title;
  final String kind;
  final String caption;

  /// Only the newest version of an artifact may render inline.
  final bool newest;
  final String? display;
}

class QuestionRecordItem extends TranscriptItem {
  const QuestionRecordItem(super.key, super.index, this.event, {this.answer});
  final Map<String, dynamic> event;
  final String? answer;
}

/// A device-frame coordination notice, appended after the transcript.
class AgentEventItem extends TranscriptItem {
  const AgentEventItem(String key, this.order, this.event) : super(key, -1);
  final int order;
  final Map<String, dynamic> event;
  bool get dispatch => event['event']?.toString() == 'dispatch';
}
