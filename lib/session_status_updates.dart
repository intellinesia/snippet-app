import 'models.dart';
import 'needs_you.dart';

class SessionStatusUpdates {
  int _revision = 0;
  final Map<String, ({int revision, String status})> _updates = {};
  final Map<String, LimitStop> _limits = {};
  final Set<String> _transcriptStops = {};
  // A row-only limit must not survive a fresh row with no reason.
  final Map<String, LimitStop> _rowLimits = {};

  int get revision => _revision;
  LimitStop? limitFor(String? id) => activeLimit(_limits[id] ?? _rowLimits[id]);

  int? get nextReset {
    int? next;
    for (final stop in _limits.values.followedBy(_rowLimits.values)) {
      final at = activeLimit(stop)?.resetsAt;
      if (at != null && (next == null || at < next)) next = at;
    }
    return next;
  }

  /// An idle update without a [limit] keeps an earlier one: leaving idle clears
  /// it, so both describe the same stop.
  void record(String id, String status, {LimitStop? limit}) {
    _updates[id] = (revision: ++_revision, status: status);
    if (status != 'idle' || (limit != null && activeLimit(limit) == null)) {
      setLimit(id, null);
    } else if (limit != null) {
      _limits[id] = limit;
    }
  }

  /// What an open session's own transcript says, which settles it either way.
  void setLimit(String id, LimitStop? limit) {
    _rowLimits.remove(id);
    if (limit == null) {
      _transcriptStops.remove(id);
      _limits.remove(id);
    } else {
      _transcriptStops.add(id);
      _limits[id] = limit;
    }
  }

  /// A run may have started while updates were not arriving.
  void forgetLimits() {
    _transcriptStops.clear();
    _limits.clear();
    _rowLimits.clear();
  }

  SessionInfo apply(SessionInfo s, String status) =>
      (s.status == status ? s : s.withStatus(status)).withLimit(limitFor(s.id));

  void clear() {
    _updates.clear();
    forgetLimits();
  }

  void merge(List<SessionInfo> sessions, {required int since}) {
    for (var i = 0; i < sessions.length; i++) {
      final s = sessions[i];
      final update = _updates[s.id];
      if (update != null && update.revision > since) {
        sessions[i] = s.withStatus(update.status).withLimit(limitFor(s.id));
        continue;
      }
      _rowLimits.remove(s.id);
      // Some providers call a transcript-confirmed limit a normal turn end.
      final fallback = s.stopKind == null ||
          (s.stopKind == 'turn_end' && _transcriptStops.contains(s.id));
      if (s.status != 'idle' || s.running || !fallback) {
        setLimit(s.id, null);
        if (s.limit case final limit?) _rowLimits[s.id] = limit;
      } else if (_limits[s.id] case final limit?) {
        sessions[i] = s.withLimit(limit);
      }
    }
  }
}

String sessionDisplayStatus(HarnessState? state, bool running) =>
    running ? 'running' : (state?.status ?? 'idle');

const _pastLimit = {
  'user_input',
  'steer',
  'assistant_text',
  'tool_call',
  'profile_switched',
};

/// The usage limit [state] is stopped at. The transcript decides when it can:
/// some providers' limit stops are reported as an ordinary end of turn.
LimitStop? sessionLimitStop(HarnessState state) {
  if (state.status != 'idle') return null;
  for (final e in state.events.reversed) {
    final kind = e['kind'];
    if (kind == 'limit_reached' || kind == 'limit_wait') {
      return limitStop(e['resets_at']);
    }
    if (_pastLimit.contains(kind)) {
      return kind == 'profile_switched' ? null : activeLimit(state.limit);
    }
  }
  return activeLimit(state.limit);
}

/// A tab's status: [sessionDisplayStatus], plus `failed` once the transcript
/// stopped at a model error, which the daemon still reports as idle.
String sessionTabStatus(HarnessState? state, bool running) {
  final status = sessionDisplayStatus(state, running);
  if (running || state == null || state.pendingQuestion != null) return status;
  if (sessionStoppedStatus(status)) return status;
  return transcriptStoppedAtError(state.events) ? 'failed' : status;
}
