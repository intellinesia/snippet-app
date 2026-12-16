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

  factory UserAttention.session(SessionInfo s) => UserAttention(
    sessionStatus: s.status,
    sessionSettled: s.settled,
    sessionHasAttention: s.attention != null,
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
