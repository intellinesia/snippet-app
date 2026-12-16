import 'models.dart';

/// The evidence any surface can have for user attention, normalised so Home,
/// Desk and Tasks all ask the same question instead of keeping separate rules.
class UserAttention {
  const UserAttention({
    this.sessionStatus,
    this.sessionSettled = false,
    this.sessionHasAttention = false,
    this.taskStatus,
    this.presenceState,
    this.agentOpenCount = 0,
    this.stoppedAtError = false,
  });

  /// A session row. The daemon reports presence as idle after a model error,
  /// so the stop has to come from the session itself: its `failed` status,
  /// or its transcript [events] when the caller holds them.
  factory UserAttention.session(
    SessionInfo s, {
    List<Map<String, dynamic>>? events,
  }) =>
      UserAttention(
        sessionStatus: s.status,
        sessionSettled: s.settled,
        sessionHasAttention: s.attention != null,
        stoppedAtError: sessionStoppedStatus(s.status) ||
            (events != null && transcriptStoppedAtError(events)),
      );

  /// An open session read from its own transcript, with no presence or
  /// session row to lean on.
  factory UserAttention.transcript({
    required String status,
    required List<Map<String, dynamic>> events,
    bool asking = false,
  }) =>
      UserAttention(
        sessionStatus: asking ? 'waiting_for_input' : status,
        stoppedAtError:
            sessionStoppedStatus(status) || transcriptStoppedAtError(events),
      );

  factory UserAttention.task(TaskStatus status) =>
      UserAttention(taskStatus: status);

  factory UserAttention.agent({String? presenceState, int openCount = 0}) =>
      UserAttention(presenceState: presenceState, agentOpenCount: openCount);

  factory UserAttention.modelError({required bool latest}) =>
      UserAttention(stoppedAtError: latest);

  final String? sessionStatus;
  final bool sessionSettled;
  final bool sessionHasAttention;
  final TaskStatus? taskStatus;
  final String? presenceState;
  final int agentOpenCount;
  final bool stoppedAtError;
}

/// A turn that died. `failed` is the daemon's spelling; `error` is the
/// notification kind some older paths copy into status.
bool sessionStoppedStatus(String status) =>
    status == 'failed' || status == 'error';

const _pastError = {'user_input', 'steer', 'tool_call', 'assistant_text'};

/// Whether the model error at [at] is still the transcript's last word: the
/// user has not answered and the model has not moved on since. A reply that
/// only echoes the error text does not count as moving on.
bool modelErrorIsLatest(List<Map<String, dynamic>> events, int at) {
  final msg = '${events[at]['message'] ?? ''}'.trim();
  for (var i = at + 1; i < events.length; i++) {
    final e = events[i];
    final kind = e['kind'];
    if (!_pastError.contains(kind)) continue;
    if (kind == 'assistant_text' && '${e['text'] ?? ''}'.trim() == msg) {
      continue;
    }
    return false;
  }
  return true;
}

/// Transcript-only evidence that a session stopped at a model error and is
/// waiting on the user to retry, for when no presence or status says so.
bool transcriptStoppedAtError(List<Map<String, dynamic>> events) {
  for (var i = events.length - 1; i >= 0; i--) {
    if (events[i]['kind'] == 'model_error') {
      return modelErrorIsLatest(events, i);
    }
  }
  return false;
}

/// ONE Needs-you predicate. A row counts when the user must answer, review,
/// unblock or retry it; finished evidence never counts.
bool needsUserAttention(UserAttention signal) {
  if (signal.sessionSettled) return false;
  if (signal.stoppedAtError) return true;
  if (signal.agentOpenCount > 0) return true;
  if (signal.presenceState == 'waiting' || signal.presenceState == 'blocked') {
    return true;
  }
  if (signal.taskStatus != null) {
    return signal.taskStatus == TaskStatus.inReview ||
        signal.taskStatus == TaskStatus.blocked ||
        signal.taskStatus == TaskStatus.failed;
  }
  if (signal.sessionHasAttention) return true;
  return signal.sessionStatus == 'waiting_for_input' ||
      signal.sessionStatus == 'in_review';
}
