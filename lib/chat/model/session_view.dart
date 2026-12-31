import '../../models.dart' show LaneInfo;
import '../../screens/lead/lead_state.dart' show isDedicatedLeadSession;
import 'transcript_item.dart';

/// What the session transcript classifier needs beyond the events.
class SessionCtx {
  const SessionCtx({
    required this.sessionId,
    required this.phone,
    this.transcriptStart = 0,
    this.sessionRunning = false,
    this.questionOpen = false,
    this.approval,
    this.lanes = const [],
    this.agentEvents = const [],
  });
  final String sessionId;
  final bool phone;

  /// Absolute index of `events[0]`, so row keys survive paging.
  final int transcriptStart;
  final bool sessionRunning;

  /// The newest unanswered question is in the answer bar, not the stream.
  final bool questionOpen;

  /// The approval request still waiting for the user, one of the events.
  final Map<String, dynamic>? approval;
  final List<LaneInfo> lanes;
  final List<Map<String, dynamic>> agentEvents;

  bool get leadSession => isDedicatedLeadSession(sessionId);
}

/// A classified transcript: the stream rows plus where tool runs also show.
class SessionView {
  const SessionView({
    required this.items,
    this.liveRun,
    this.finishedRuns = const [],
    this.dock,
    this.above = const [],
    this.pendingWake,
    this.limitWait,
  });
  final List<TranscriptItem> items;

  /// A stop that is the newest thing in the chat (a limit, an error, a
  /// restart): shown above the composer, not in [items], until someone
  /// moves on, and then not at all.
  final List<TranscriptItem> above;

  /// A wake the agent set itself that has not fired yet. Shown above the
  /// composer while it waits, never as a row.
  final PendingWake? pendingWake;

  /// The session is parked until a profile's limit resets. Shown above the
  /// composer while it lasts, never as a row.
  final LimitWait? limitWait;

  /// Desktop side panel: the live run and the finished ones (D1: these also
  /// stay in the stream).
  final ToolRunItem? liveRun;
  final List<ToolRunItem> finishedRuns;

  /// Phone: the live run, shown in the dock instead of the stream.
  final ToolRunItem? dock;
}

/// A wake set with `schedule_wake` that has not fired yet.
class PendingWake {
  const PendingWake(this.note, {this.dueAt = 0});
  final String note;

  /// Epoch seconds, 0 when unknown.
  final int dueAt;
}

/// The session waits for [profile] to reset at [resetsAt] (epoch seconds,
/// 0 when unknown).
class LimitWait {
  const LimitWait(this.profile, this.resetsAt);
  final String profile;
  final int resetsAt;
}
