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
  });
  final List<TranscriptItem> items;

  /// Desktop side panel: the live run and the finished ones (D1: these also
  /// stay in the stream).
  final ToolRunItem? liveRun;
  final List<ToolRunItem> finishedRuns;

  /// Phone: the live run, shown in the dock instead of the stream.
  final ToolRunItem? dock;
}
