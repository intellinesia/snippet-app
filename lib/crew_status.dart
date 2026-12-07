import 'models.dart';
import 'presence.dart';
import 'screens/lead/lead_state.dart' show isDedicatedLeadSession;

enum CrewState { needsYou, working, standingBy }

class CrewEntry {
  const CrewEntry({
    required this.agent,
    required this.state,
    required this.sessions,
    required this.lead,
    this.presence,
  });

  final CoordinationAgent agent;
  final CrewState state;

  /// Every session the agent owns or is working in, most recent first.
  final List<SessionInfo> sessions;

  /// The session that decided [state]: the one asking, else the first active
  /// one. Standing by falls back to the latest; presence-only work has none.
  final SessionInfo? lead;

  final Presence? presence;

  /// Presence word for a working agent: Thinking, Typing, Running, Working,
  /// or Waiting.
  String? get presenceWord {
    final p = presence;
    if (p == null || state != CrewState.working) return null;
    return switch (p.state) {
      'thinking' => 'Thinking',
      'typing' => 'Typing',
      'tool' => 'Running',
      'running' => 'Running',
      'working' => 'Working',
      'waiting' => p.detail == 'user' || p.detail.isEmpty
          ? 'Waiting on you'
          : 'Waiting on ${p.detail}',
      _ => null,
    };
  }

  String? get presenceDetail {
    final p = presence;
    if (p == null || p.state != 'tool' || p.detail.isEmpty) return null;
    return p.detail;
  }

  bool get presenceDots =>
      presence != null &&
      (presence!.state == 'thinking' || presence!.state == 'typing');

  int get extra => sessions.length > 1 ? sessions.length - 1 : 0;

  Map<String, dynamic>? get attention =>
      state == CrewState.needsYou ? lead?.attention : null;

  bool get isApproval => attention?['type'] == 'approval';

  /// One line for the row: the question, else active work or its presence
  /// detail, else the last message or what it last finished.
  String get line => switch (state) {
        CrewState.needsYou => _askText,
        CrewState.working => presenceWord == null
            ? _workText
            : [presenceWord!, if (presenceDetail != null) presenceDetail!]
                .join(' '),
        CrewState.standingBy => _lastText ??
            (lead == null ? 'Standing by' : 'Finished ${_title(lead)}'),
      };

  String? get _lastText {
    final m = agent.lastMessage;
    if (m == null) return null;
    return m.fromUser ? 'You: ${m.text}' : m.text;
  }

  String get _askText {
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
    final p = agent.presence;
    if (p != null && p.live) {
      final detail = p.detail.trim();
      if (detail.isNotEmpty) return detail;
      return switch (p.state) {
        'thinking' => 'Thinking',
        'typing' => 'Typing',
        'tool' || 'running' => 'Running',
        'waiting' => p.detail == 'user' || p.detail.isEmpty
            ? 'Waiting on you'
            : 'Waiting on ${p.detail}',
        _ => 'Working',
      };
    }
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

/// Live work presence, either realtime tagged to the agent or the daemon's
/// rollup. Task counts are deliberately absent here: they count open work,
/// not active execution.
bool _workPresenceState(String state) =>
    state.isNotEmpty &&
    state != 'idle' &&
    state != 'waiting' &&
    state != 'blocked';

bool agentHasLiveWorkPresence(CoordinationAgent agent, {Presence? presence}) {
  final realtime = presence != null && _workPresenceState(presence.state);
  final rollup = agent.presence != null &&
      agent.presence!.live &&
      _workPresenceState(agent.presence!.state);
  return realtime || rollup;
}

bool _presenceWaitsOnUser(String state, String detail) =>
    state == 'waiting' && (detail.isEmpty || detail == 'user');

/// The daemon's agent rollup uses `waiting` only for input awaiting the user;
/// unlike a realtime event, its detail is often the question itself.
bool _agentPresenceWaitsOnUser(AgentPresence? presence) =>
    presence?.state == 'waiting';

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

Presence? _latestPresence(Presence? a, Presence? b) {
  if (a == null) return b;
  if (b == null) return a;
  return b.since >= a.since ? b : a;
}

/// Any waiting -> needs you, else active sessions/lanes or live presence ->
/// working, else standing by. Desktop surfaces that mirror the sidebar can opt
/// into the daemon's agent-level open-ask count.
List<CrewEntry> deriveCrew(
    List<CoordinationAgent> agents, List<SessionInfo> sessions,
    {PresenceStore? presence, bool includeAgentNeedsYou = false}) {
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
    final asking = ss.where((s) => s.needsInput).firstOrNull;
    final workingSession = ss.where((s) => s.isWorking).firstOrNull;
    final p = _latestPresence(presence?.presenceForAgent(a.id, ss),
        presence?.presenceForAgentId(a.id));
    final waitingOnUser =
        (p != null && _presenceWaitsOnUser(p.state, p.detail)) ||
            _agentPresenceWaitsOnUser(a.presence);
    final agentNeedsYou = includeAgentNeedsYou && a.needsYou > 0;
    final working =
        workingSession != null || agentHasLiveWorkPresence(a, presence: p);
    final state = asking != null || waitingOnUser || agentNeedsYou
        ? CrewState.needsYou
        : working
            ? CrewState.working
            : CrewState.standingBy;
    out.add(CrewEntry(
      agent: a,
      state: state,
      sessions: ss,
      lead: asking ??
          workingSession ??
          (state == CrewState.standingBy ? ss.firstOrNull : null),
      presence: p,
    ));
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
