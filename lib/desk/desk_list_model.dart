import '../crew_status.dart';
import '../markdown_preview.dart' show plainPreview;
import '../models.dart';
import '../needs_you.dart';
import '../notification_text.dart'
    show ApprovalBrief, approvalBrief, approvalPreview;
import '../screens/agent_card.dart' show lastMessagePreviewText;
import '../screens/lead/lead_state.dart';
import '../screens/session_list_row.dart'
    show projectLabel, sessionDiff, sessionNeedsYou;

enum DeskFilter { all, chats, sessions, needsYou }

/// The menu on the Sessions filter.
enum DeskSessionsOnly { every, running, mine }

/// How a Needs you card is answered. Only [decide] is settled in place.
enum DeskAct { decide, answer, review, open }

class DeskAsk {
  const DeskAsk(this.reason, this.act, {this.detail, this.approval});
  final String reason;
  final DeskAct act;

  /// What is asked, for the tooltip and the spoken label.
  final String? detail;

  /// The command an approval waits on.
  final ApprovalBrief? approval;
}

/// The short tag a row shows on its title line for [a], and whether it is a
/// fault rather than a wait.
(String, bool) deskAskTag(DeskAsk a) => switch (a.reason) {
      'Needs your approval' => ('Needs approval', false),
      'Ready for your review' => ('Review', false),
      'Stopped with an error' => ('Error', true),
      _ => a.act == DeskAct.review ? ('Review', false) : ('Needs input', false),
    };

/// One entry of the desktop list: a session, an agent's chat or a group.
class DeskItem {
  const DeskItem({
    required this.key,
    required this.title,
    this.preview = '',
    this.faces = const [],
    this.at = 0,
    this.ask,
    this.unread = false,
    this.newCount = 0,
    this.pinnedAt,
    this.agents = const {},
    this.session,
    this.agent,
    this.group,
    this.attention = const [],
  });

  /// `session:<id>`, `agent:<id>` or `group:<id>`.
  final String key;
  final String title;
  final String preview;
  final List<String> faces;

  /// Unix seconds of the last activity, 0 when unknown.
  final int at;
  final DeskAsk? ask;
  final bool unread;

  /// How many messages are unread, 0 when only [unread] is known.
  final int newCount;
  final int? pinnedAt;

  /// Agents whose face in the rail shows this entry.
  final Set<String> agents;
  final SessionInfo? session;
  final CoordinationAgent? agent;
  final GroupSummary? group;

  /// The asks behind a chat's card, with the agent that raised each.
  final List<(CoordinationAgent, AgentAttentionItem)> attention;

  bool get isSession => session != null;
  bool get working => ask == null && (session?.isWorking ?? false) && !settled;
  bool get settled => session?.settled ?? false;
  LimitStop? get limit =>
      ask != null || working || settled ? null : activeLimit(session?.limit);

  String get unreadWords => !unread
      ? ''
      : newCount > 0
          ? '$newCount new'
          : 'Unread';
}

class DeskSection {
  const DeskSection(this.label, this.items, {this.needsYou = false});
  final String label;
  final List<DeskItem> items;
  final bool needsYou;
}

int _seconds(DateTime? t) => t == null ? 0 : t.millisecondsSinceEpoch ~/ 1000;

String _untitled(String title, String fallback) =>
    title.trim().isEmpty ? fallback : title.trim();

DeskAsk deskSessionAsk(SessionInfo s) {
  final type = '${s.attention?['type'] ?? ''}'.toLowerCase();
  if (type == 'approval') {
    final brief = approvalBrief(s.attention);
    return DeskAsk('Needs your approval',
        brief?.whole ?? false ? DeskAct.decide : DeskAct.review,
        detail: approvalPreview(s.attention), approval: brief);
  }
  final text = '${s.attention?['text'] ?? ''}'.trim();
  final detail = text.isEmpty ? null : plainPreview(text);
  if (type == 'question') {
    return DeskAsk('Asked you a question', DeskAct.answer, detail: detail);
  }
  if (type == 'review' || type == 'in_review' || s.status == 'in_review') {
    return DeskAsk('Ready for your review', DeskAct.review, detail: detail);
  }
  if (s.attention == null && sessionStoppedStatus(s.status)) {
    return const DeskAsk('Stopped with an error', DeskAct.open);
  }
  // What it waits for is unknown, so it may not be a question.
  return DeskAsk('Waiting for you', DeskAct.open, detail: detail);
}

DeskAsk _agentAsk(AgentAttentionItem? item) => DeskAsk(
    item?.label ?? 'Waiting on you',
    switch (item?.kind) {
      'approval' || 'task_review' => DeskAct.review,
      _ => DeskAct.answer,
    });

/// Whether [s] waits on the user. An agent that lists its asks exactly wins
/// over the session's status, but an approval always counts.
bool _asks(SessionInfo s, CoordinationAgent? owner) {
  if (!sessionNeedsYou(s)) return false;
  final exact = owner?.externalAttention;
  return exact == null ||
      s.attention?['type'] == 'approval' ||
      exact.any((i) => i.sessionId == s.id);
}

/// Every entry the list can show, each once. An ask already carried by a
/// session's card is not repeated on its agent's chat.
List<DeskItem> deskItems({
  required Iterable<SessionInfo> sessions,
  Iterable<CoordinationAgent> agents = const [],
  Iterable<GroupSummary> groups = const [],
  int? Function(Object item)? pinnedAt,
  Map<String, int> unread = const {},
}) {
  final byId = {for (final a in agents) a.id: a};
  final titles = {for (final g in groups) g.id: g.title};
  final out = <DeskItem>[];
  final asking = <String>{};
  final askingOwners = <String>{};

  for (final s in sessions) {
    final lead = isDedicatedLeadSession(s.id);
    final owner = crewOwner(s);
    final asks = _asks(s, byId[owner]);
    if (asks) {
      if (!lead) asking.add(s.id);
      if (!lead && owner != null) askingOwners.add(owner);
    }
    if (lead || isInboxSessionRow(s)) continue;
    out.add(DeskItem(
      key: 'session:${s.id}',
      title: _untitled(s.title, '(untitled)'),
      preview: plainPreview(s.resultSummary ?? '').trim(),
      faces: [s.displayAgentId ?? 'snippet'],
      at: s.lastActive,
      ask: asks ? deskSessionAsk(s) : null,
      // Finished and not looked at yet. The service sends no count for this.
      unread: s.cameBack && !asks,
      pinnedAt: pinnedAt?.call(s),
      agents: deskSessionAgents(s),
      session: s,
    ));
  }

  for (final g in groups) {
    final asks = [
      for (final a in agents)
        for (final i in a.externalAttention ?? const <AgentAttentionItem>[])
          if (i.threadId == g.id && !asking.contains(i.sessionId)) (a, i),
    ];
    final last = g.lastAgent;
    var preview = g.preview ?? '';
    if (last != null && preview.startsWith('$last: ')) {
      preview =
          '${byId[last]?.humanName ?? last}${preview.substring(last.length)}';
    }
    out.add(DeskItem(
      key: 'group:${g.id}',
      title: _untitled(g.title, 'Group'),
      preview: plainPreview(preview),
      faces: g.faceIds,
      at: _seconds(DateTime.tryParse(g.lastEventAt ?? g.createdAt)),
      ask: asks.isEmpty ? null : _agentAsk(asks.first.$2),
      unread: g.unread > 0,
      newCount: g.unread,
      pinnedAt: pinnedAt?.call(g),
      group: g,
      attention: asks,
    ));
  }

  for (final a in agents) {
    final exact = a.externalAttention;
    final own = [
      for (final i in exact ?? const <AgentAttentionItem>[])
        if (!asking.contains(i.sessionId) && !titles.containsKey(i.threadId))
          (a, i),
    ];
    final leadSession = a.isLead
        ? sessions.where((s) => isDedicatedLeadSession(s.id)).firstOrNull
        : null;
    final asks = own.isNotEmpty ||
        (exact == null && a.needsYou > 0 && !askingOwners.contains(a.id)) ||
        (leadSession != null && _asks(leadSession, a));
    // Every agent is listed under Agents, with or without a chat yet.
    final last = a.lastMessage;
    out.add(DeskItem(
      key: 'agent:${a.id}',
      title: a.isLead ? 'Lead' : a.humanName,
      preview: last == null
          ? 'No messages yet'
          : lastMessagePreviewText(last, groupTitles: titles),
      faces: [a.id],
      at: _seconds(last?.at),
      ask: asks ? _agentAsk(own.firstOrNull?.$2) : null,
      unread: switch (unread[a.id]) {
        final n? => n > 0,
        null => last?.unread ?? false,
      },
      newCount: unread[a.id] ?? 0,
      pinnedAt: pinnedAt?.call(a),
      agents: {a.id},
      agent: a,
      attention: own,
    ));
  }
  return out;
}

/// The agents whose face shows [s].
Set<String> deskSessionAgents(SessionInfo s) => {
      for (final id in [s.agentId, s.ownerAgentId, s.workerAgentId])
        if (id != null && id.isNotEmpty) id,
      s.displayAgentId ?? 'snippet',
    };

/// Whether All shows [s]; the count in an agent's header follows it.
bool deskListed(SessionInfo s) =>
    !s.settled && !isDedicatedLeadSession(s.id) && !isInboxSessionRow(s);

/// The entries a filter and a picked face leave. All is sessions only: a chat
/// opens from its face, which carries its unread count and asks. Settled
/// sessions are kept for the Sessions filter, where they can be woken.
List<DeskItem> deskFiltered(
  Iterable<DeskItem> items, {
  DeskFilter filter = DeskFilter.all,
  DeskSessionsOnly only = DeskSessionsOnly.every,
  String? face,
}) {
  final group = face == null
      ? null
      : items.where((i) => i.key == face && i.group != null).firstOrNull?.group;
  bool shown(DeskItem i) => switch (filter) {
        DeskFilter.all => i.session != null && deskListed(i.session!),
        DeskFilter.chats => !i.isSession,
        DeskFilter.sessions => i.isSession &&
            switch (only) {
              DeskSessionsOnly.every => true,
              DeskSessionsOnly.running => i.working,
              DeskSessionsOnly.mine => !i.session!.agentManaged,
            },
        DeskFilter.needsYou => i.ask != null,
      };
  bool faced(DeskItem i) {
    if (face == null || i.key == face) return true;
    // A group's face shows its chat and the sessions its members run.
    if (group != null) {
      return i.isSession && group.agentIds.any(i.agents.contains);
    }
    return face.startsWith('agent:') && i.agents.contains(face.substring(6));
  }

  return [
    for (final i in items)
      if (shown(i) && faced(i)) i
  ];
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The day heading for [at], seen from [now].
String deskDayLabel(int at, DateTime now) {
  if (at <= 0) return 'Older';
  final t = DateTime.fromMillisecondsSinceEpoch(at * 1000);
  // Calendar days in UTC, so a clock change never makes a day 23 hours long.
  final days = DateTime.utc(now.year, now.month, now.day)
      .difference(DateTime.utc(t.year, t.month, t.day))
      .inDays;
  if (days <= 0) return 'Earlier today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return _weekdays[t.weekday - 1];
  return deskDate(t, now);
}

/// "31 October", with the year when it is not this one.
String deskDate(DateTime t, DateTime now) {
  final date = '${t.day} ${_months[t.month - 1]}';
  return t.year == now.year ? date : '$date ${t.year}';
}

/// Needs you, Pinned, Working now, then by day. Each entry lands in the first
/// that fits, newest first.
List<DeskSection> deskSections(Iterable<DeskItem> items, DateTime now) {
  int newest(DeskItem a, DeskItem b) {
    final t = b.at.compareTo(a.at);
    return t != 0 ? t : a.key.compareTo(b.key);
  }

  final needs = <DeskItem>[], pinned = <DeskItem>[], working = <DeskItem>[];
  final rest = <DeskItem>[];
  for (final i in items) {
    (i.ask != null
            ? needs
            : i.pinnedAt != null
                ? pinned
                : i.working
                    ? working
                    : rest)
        .add(i);
  }
  final days = <String, List<DeskItem>>{};
  for (final i in rest..sort(newest)) {
    (days[deskDayLabel(i.at, now)] ??= []).add(i);
  }
  return [
    if (needs.isNotEmpty)
      DeskSection('Needs you', needs..sort(newest), needsYou: true),
    if (pinned.isNotEmpty) DeskSection('Pinned', pinned..sort(newest)),
    if (working.isNotEmpty) DeskSection('Working', working..sort(newest)),
    for (final d in days.entries) DeskSection(d.key, d.value),
  ];
}

/// [fresh] in the order [held] had: known rows stay where they were with what
/// they say now, gone ones leave, and new ones join their own section.
List<DeskSection> deskHeldSections(
    List<DeskSection> held, List<DeskSection> fresh) {
  final now = {
    for (final s in fresh)
      for (final i in s.items) i.key: i,
  };
  final known = {
    for (final s in held)
      for (final i in s.items) i.key,
  };
  final added = {
    for (final s in fresh)
      s.label: [
        for (final i in s.items)
          if (!known.contains(i.key)) i
      ],
  };
  final out = [
    for (final s in held)
      DeskSection(
          s.label,
          [
            ...?added.remove(s.label),
            for (final i in s.items)
              if (now[i.key] case final item?) item,
          ],
          needsYou: s.needsYou),
  ];
  // A section that was not there goes where it would sit now.
  for (final (n, s) in fresh.indexed) {
    final items = added[s.label];
    if (items == null || items.isEmpty) continue;
    out.insert(n.clamp(0, out.length),
        DeskSection(s.label, items, needsYou: s.needsYou));
  }
  return [
    for (final s in out)
      if (s.items.isNotEmpty) s
  ];
}

/// The lines a session added and removed, for its row.
({int added, int removed})? deskDiff(DeskItem i) =>
    i.session == null ? null : sessionDiff(i.session!);

String deskRepo(DeskItem i) => (i.session?.projectFolder.trim() ?? '').isEmpty
    ? ''
    : projectLabel(i.session!);

/// Pinned chats first, the most recently active on top; then agents, Lead
/// first and then by name; then groups by name. A chat never moves under the
/// pointer for its activity, except among the pins.
List<DeskSection> deskAgentSections(Iterable<DeskItem> items) {
  int order(DeskItem a, DeskItem b) {
    final lead = (b.agent?.isLead ?? false ? 1 : 0)
        .compareTo(a.agent?.isLead ?? false ? 1 : 0);
    if (lead != 0) return lead;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  final chats = [
    for (final i in items)
      if (!i.isSession) i
  ];
  final pinned = [
    for (final i in chats)
      if (i.pinnedAt != null) i
  ]..sort((a, b) {
      final t = b.at.compareTo(a.at);
      return t != 0 ? t : a.key.compareTo(b.key);
    });
  final agents = [
    for (final i in chats)
      if (i.pinnedAt == null && i.group == null) i
  ]..sort(order);
  final groups = [
    for (final i in chats)
      if (i.pinnedAt == null && i.group != null) i
  ]..sort(order);
  return [
    if (pinned.isNotEmpty) DeskSection('Pinned', pinned),
    if (agents.isNotEmpty) DeskSection('Agents', agents),
    if (groups.isNotEmpty) DeskSection('Groups', groups),
  ];
}
