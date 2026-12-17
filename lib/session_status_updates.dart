import 'models.dart';
import 'needs_you.dart';

class SessionStatusUpdates {
  int _revision = 0;
  final Map<String, ({int revision, String status})> _updates = {};

  int get revision => _revision;

  void record(String id, String status) {
    _updates[id] = (revision: ++_revision, status: status);
  }

  void clear() => _updates.clear();

  void merge(List<SessionInfo> sessions, {required int since}) {
    for (var i = 0; i < sessions.length; i++) {
      final update = _updates[sessions[i].id];
      if (update != null && update.revision > since) {
        sessions[i] = sessions[i].withStatus(update.status);
      }
    }
  }
}

String sessionDisplayStatus(HarnessState? state, bool running) =>
    running ? 'running' : (state?.status ?? 'idle');

/// A tab's status: [sessionDisplayStatus], plus `failed` once the transcript
/// stopped at a model error, which the daemon still reports as idle.
String sessionTabStatus(HarnessState? state, bool running) {
  final status = sessionDisplayStatus(state, running);
  if (running || state == null || state.pendingQuestion != null) return status;
  if (sessionStoppedStatus(status)) return status;
  return transcriptStoppedAtError(state.events) ? 'failed' : status;
}
