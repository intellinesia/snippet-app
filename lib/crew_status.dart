import 'models.dart';
import 'needs_you.dart';
import 'presence.dart';
import 'screens/lead/lead_state.dart' show isDedicatedLeadSession;

enum CrewState { needsYou, working, standingBy }

class CrewEntry {
  const CrewEntry({
    required this.agent,
    required this.state,
    required this.sessions,
    required this.lead,
  });

  final CoordinationAgent agent;
  final CrewState state;

  /// Every session the agent owns or is working in, most recent first.
  final List<SessionInfo> sessions;

  /// The session that decided [state]: the one asking, else the first active
  /// one. Standing by falls back to the latest.
  final SessionInfo? lead;

  int get extra => sessions.length > 1 ? sessions.length - 1 : 0;

  Map<String, dynamic>? get attention =>
      state == CrewState.needsYou ? lead?.attention : null;

  bool get isApproval => attention?['type'] == 'approval';

  /// One line for the row: the question, else active work, else the last
  /// message or what it last finished.
  String get line => switch (state) {
    CrewState.needsYou => _askText,
    CrewState.working => _workText,
    CrewState.standingBy =>
      _lastText ?? (lead == null ? 'Standing by' : 'Finished ${_title(lead)}'),
  };

  String? get _lastText {
    final m = agent.lastMessage;
    if (m == null) return null;
    return m.fromUser ? 'You: ${m.text}' : m.text;
  }

  String get _askText {
    final item = agent.nextAttention;
    if (item != null) return item.label;
    final t = '${attention?['text'] ?? ''}'.trim();
    if (t.isNotEmpty) return t;
    final p = agent.presence;
    final detail = p?.detail.trim() ?? '';
    if (p?.state == 'waiting' && detail.isNotEmpty && detail != 'user') {
      return detail;
    }
    final s = lead;
    return s == null ? (_lastText ?? 'Waiting on you') : _title(s);
  }

  String get _workText {
    final s = lead;
    if (s != null && s.isWorking) return _title(s);
    return 'Working';
  }

  static String _title(SessionInfo? s) {
    final t = s?.title.trim() ?? '';
    return t.isEmpty ? 'Untitled session' : t;
  }
}

String? crewOwner(SessionInfo s) {
  if (isDedicatedLeadSession(s.id)) return 'lead';
  final id = s.displayAgentId;
  if (id == null || id.isEmpty) return null;
  // 'snippet' is the fallback owner of every plain session; only live ones
  // count as crew, or idle chats would all read as Snippet's work.
  if (id == 'snippet' && !s.isWorking && !s.needsInput) return null;
  return id;
}

/// The crew owners a session can make active: its responsible owner, plus the
/// agents of its running lane summaries. `/sessions` sends only running lanes
/// in `items` (capped there), while `running` is the full count.
Set<String> crewWorkOwners(SessionInfo s) {
  final out = <String>{};
  final owner = crewOwner(s);
  if (owner != null) out.add(owner);
  final lanes = s.lanes;
  if ((lanes?.running ?? 0) > 0) {
    for (final lane in lanes!.items) {
      final agent = lane.agent?.trim() ?? '';
      if (agent.isNotEmpty) out.add(agent);
    }
  }
  return out;
}

bool _snapshotWait(CoordinationAgent agent, PresenceStore? live) {
  final snapshot = agent.presence;
  if (snapshot == null ||
      !needsUserAttention(UserAttention.agent(presenceState: snapshot.state))) {
    return false;
  }
  final observation = live?.observedForSession(snapshot.session);
  final since = snapshot.since?.millisecondsSinceEpoch;
  if (observation != null &&
      (observation.since <= 0 ||
          since == null ||
          observation.since >= since ~/ 1000)) {
    return false; // The same session's current state is checked separately.
  }
  return true;
}

/// Any waiting -> needs you, else active sessions/lanes -> working, else
/// standing by. Desktop surfaces that mirror the sidebar can opt
/// into the daemon's agent-level open-ask count.
List<CrewEntry> deriveCrew(
  List<CoordinationAgent> agents,
  List<SessionInfo> sessions, {
  PresenceStore? presence,
  bool includeAgentNeedsYou = false,
}) {
  final by = <String, List<SessionInfo>>{};
  for (final s in sessions) {
    for (final id in crewWorkOwners(s)) {
      (by[id] ??= []).add(s);
    }
  }
  final out = <CrewEntry>[];
  for (final a in agents) {
    final ss = (by[a.id] ?? const <SessionInfo>[]).toList()
      ..sort((x, y) => y.lastActive.compareTo(x.lastActive));
    final asking = ss
        .where((s) => a.externalAttention == null
            ? needsUserAttention(UserAttention.session(s))
            : a.externalAttention!.any((item) => item.sessionId == s.id))
        .firstOrNull;
    final workingSession = ss.where((s) => s.isWorking).firstOrNull;
    final waitingOnUser = a.externalAttention == null &&
        ((presence?.hasUserWait(a.id, ss) ?? false) ||
            _snapshotWait(a, presence));
    final agentNeedsYou = a.externalAttention?.isNotEmpty ??
        (includeAgentNeedsYou &&
            needsUserAttention(UserAttention.agent(openCount: a.needsYou)));
    final working = workingSession != null;
    final state = asking != null || waitingOnUser || agentNeedsYou
        ? CrewState.needsYou
        : working
        ? CrewState.working
        : CrewState.standingBy;
    out.add(
      CrewEntry(
        agent: a,
        state: state,
        sessions: ss,
        lead:
            asking ??
            workingSession ??
            (state == CrewState.standingBy ? ss.firstOrNull : null),
      ),
    );
  }
  return out;
}

int crewCount(List<CrewEntry> c, CrewState s) =>
    c.where((e) => e.state == s).length;

String crewSummary(List<CrewEntry> c) {
  final n = crewCount(c, CrewState.needsYou);
  final w = crewCount(c, CrewState.working);
  return [
    if (n > 0) '$n waiting on you',
    '$w active task${w == 1 ? '' : 's'}',
  ].join(' · ');
}
