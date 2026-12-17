import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../agent_directory.dart' show coordinationAgentsSwrKey;
import '../api.dart';
import '../glass.dart' show StatusInset;
import '../chat/agent_cluster.dart' show GroupGlyph;
import '../chat/signal_row.dart' show prettyModel;
import '../mobile_kit.dart';
import '../mochi.dart';
import '../models.dart';
import '../wake_models.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart';
import '../motion_routes.dart' show AppPageRoute, pushApp;
import '../page_stack.dart' show PhonePageStack;
import 'agent_profile_panel.dart';
import 'agent_records.dart' show openAgentDesk;
import 'mobile_home/agent_board_phone.dart';
import 'mobile_home/agent_context_phone.dart';
import 'mobile_home/wake_reach_phone.dart';
import 'mobile_home/agents_home.dart';
import 'group_messaging.dart' show openGroupThread, groupMemberName;
import 'lead/coordination_agent_detail.dart';
import 'session_list_row.dart' show projectLabel, sessionNeedsYou;
import 'shell_nav.dart' show sessionBusy;

/// Phone agent page: what the agent is doing, one-tap actions on it, then
/// its sessions, details and groups. Back from the conversation returns here.
class PhoneAgentPage extends StatefulWidget {
  const PhoneAgentPage({
    super.key,
    required this.agent,
    required this.client,
    required this.sessions,
    required this.onClose,
    required this.onOpenSession,
    required this.onAllSessions,
    this.onDecide,
    this.initialChat = false,
    this.chatFocusEventId,
  });

  final CoordinationAgent agent;
  final DaemonClient client;
  final List<SessionInfo> sessions;
  final VoidCallback onClose;
  final void Function(SessionInfo s) onOpenSession;
  final VoidCallback onAllSessions;
  final Future<bool> Function(SessionInfo s, bool approve)? onDecide;

  /// Opens directly in the conversation layer while keeping the profile as
  /// the next back level underneath it.
  final bool initialChat;
  final String? chatFocusEventId;

  @override
  State<PhoneAgentPage> createState() => _PhoneAgentPageState();
}

/// The one-word state a session row and the status line carry.
String sessionStateWord(SessionInfo s) {
  if (sessionNeedsYou(s)) return 'Needs you';
  if (!s.settled && sessionBusy(s)) return 'Working';
  if (s.settled) return 'Completed';
  return 'Idle';
}

/// Kit state mark for a session row: amber dot, morph, or a tick.
Widget sessionStateMark(SessionInfo s, {double size = 22}) =>
    switch (sessionStateWord(s)) {
      'Needs you' => MkStateMark(MkState.needsYou, size: size),
      'Working' => MkStateMark(MkState.working, size: size),
      _ => MkStateMark(MkState.done, size: size),
    };

class _PhoneAgentPageState extends State<PhoneAgentPage> {
  bool _chat = false;
  bool _busy = false;
  bool _scrolled = false;
  int _wakeCount = 0;
  bool? _paused;
  Map<String, InferenceProfile> _profiles = const {};
  List<GroupSummary> _groups = const [];
  Map<String, CoordinationAgent> _agents = const {};
  int _memory = 0;
  bool _memoryReady = false;
  String? _reach;

  @override
  void initState() {
    super.initState();
    _chat = widget.initialChat;
    widget.client.getConfig().then((cfg) {
      if (mounted) {
        setState(() => _profiles = {for (final p in cfg.profiles) p.name: p});
      }
    }).catchError((_) {});
    widget.client.groups().then((g) {
      if (mounted) {
        setState(() => _groups = [
              for (final x in g)
                if (x.agentIds.contains(a.id)) x
            ]);
      }
    }).catchError((_) {});
    widget.client.memoryScopes().then((scopes) {
      // The agent's own scope is the exact 'agent:<id>' key; a substring
      // match pulls in unrelated project scopes.
      final m = scopes
          .where((x) =>
              x.kind == 'agent' && (x.key == 'agent:${a.id}' || x.key == a.id))
          .firstOrNull;
      if (mounted) {
        setState(() {
          _memory = m?.entries ?? 0;
          _memoryReady = true;
        });
      }
    }).catchError((_) {
      if (mounted) setState(() => _memoryReady = true);
    });
    widget.client.wakeBook(owner: a.id).then((book) {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final count = WakeEntry.list(book, now: now)
          .where((e) => e.owner == a.id && e.status.live)
          .length;
      if (!mounted || count == 0) return;
      setState(() => _wakeCount = count);
    }).catchError((_) {});
    widget.client.agentReach(a.id).then((r) {
      final on = [
        for (final c in AgentReach.channelOrder)
          if (r.channel(c).enabled) reachChannelLabel(c)
      ];
      if (mounted && on.isNotEmpty) setState(() => _reach = on.join(', '));
    }).catchError((_) {});
    widget.client.coordinationAgents().then((all) {
      if (mounted) setState(() => _agents = {for (final x in all) x.id: x});
    }).catchError((_) {});
  }

  CoordinationAgent get a => widget.agent;
  String get _name => a.humanShortName;
  bool get _isPaused => _paused ?? a.status == 'paused';

  List<SessionInfo> get _mine => [
        for (final s in widget.sessions)
          if (s.displayAgentId == a.id) s
      ]..sort((x, y) => y.lastActive.compareTo(x.lastActive));

  void _openContext(int tab) =>
      unawaited(Navigator.of(context).push(AppPageRoute(
          builder: (_) => AgentContextPage(
              client: widget.client,
              agent: a,
              sessions: widget.sessions,
              initialTab: tab,
              onOpenSession: _openOver))));

  void _openBoard() => unawaited(pushApp<void>(
      context,
      (_) => PhoneAgentBoardPage(
          client: widget.client,
          agentId: a.id,
          agentName: _name,
          onOpenSession: (id) => _openSessionId(id, _name))));

  /// The shell opens sessions beneath this page, so pages pushed over it
  /// (board, context) must close first or the session opens out of sight.
  void _openOver(SessionInfo s) {
    final own = ModalRoute.of(context);
    if (own != null) Navigator.of(context).popUntil((r) => r == own);
    widget.onOpenSession(s);
  }

  /// Through the app's own session page when the list knows the session.
  void _openSessionId(String id, String title) {
    final known = widget.sessions.where((s) => s.id == id).firstOrNull;
    if (known != null) {
      _openOver(known);
    } else {
      openAgentDesk(
          context, widget.client, id.replaceFirst('inbox-', ''), _name,
          sessionId: id, title: title);
    }
  }

  void _openWake() => unawaited(Navigator.of(context).push(AppPageRoute(
      builder: (_) =>
          PhoneWakePage(client: widget.client, owner: a.id, name: _name))));

  void _openReach() => unawaited(Navigator.of(context).push(AppPageRoute(
      builder: (_) =>
          PhoneReachPage(client: widget.client, agentId: a.id, name: _name))));

  /// The anchored overflow menu (spec section 8): grouped rows dropping
  /// from the More button, Delete agent divided at the bottom in danger
  /// ink — no jump to a settings page.
  Future<void> _more(BuildContext anchor) async {
    AnchoredMenuItem<String> action(String v, String icon, String label) =>
        AnchoredMenuItem(value: v, icon: icon, label: label);
    final pick = await showAnchoredMenu<String>(
      context,
      anchor: anchor,
      title: _name,
      sections: [
        AnchoredMenuSection(items: [
          action('model', 'sliders', 'Model'),
          action('pause', _isPaused ? 'play' : 'pause',
              _isPaused ? 'Resume' : 'Pause'),
          action('rename', 'edit', 'Rename'),
        ]),
        AnchoredMenuSection(danger: true, items: [
          AnchoredMenuItem(
              value: 'delete', icon: 'trash', label: 'Delete agent'),
        ]),
      ],
    );
    if (!mounted) return;
    switch (pick) {
      case 'model':
        unawaited(showAgentProfileSettings(context,
            client: widget.client, agent: a, name: _name));
      case 'pause':
        unawaited(_togglePause());
      case 'rename':
        unawaited(_rename());
      case 'delete':
        unawaited(_deleteAgent());
    }
  }

  Future<void> _rename() async {
    final full = a.fullName.trim().isEmpty ? a.id : a.fullName.trim();
    final next = await promptText(context,
        title: 'Nickname for $full',
        initial: a.nickname ?? '',
        hint: 'Leave empty to use the name');
    if (next == null || next == (a.nickname ?? '') || !mounted) return;
    try {
      await widget.client.setAgentNickname(a.id, next.isEmpty ? null : next);
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    }
  }

  Future<void> _deleteAgent() async {
    final name = a.humanName;
    final ok = await confirmAction(context,
        title: 'Delete $name?',
        body: 'Its sessions stay; the agent, its desk and memory go.',
        confirmLabel: 'Delete agent',
        typedName: name.isEmpty ? null : name);
    if (!ok || !mounted) return;
    try {
      await widget.client.deleteAgent(a.id);
      widget.onClose();
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    }
  }

  Future<void> _togglePause() async {
    final next = !_isPaused;
    setState(() => _paused = next);
    try {
      await widget.client.setAgentStatus(a.id, next ? 'paused' : 'active');
    } catch (_) {
      if (!mounted) return;
      setState(() => _paused = !next);
      toast(context, next ? 'Could not pause' : 'Could not resume',
          danger: true);
    }
  }

  // Chat pushes over the profile the way the platform pushes.
  @override
  Widget build(BuildContext context) => PhonePageStack(
        base: _profile(context),
        page: _chat
            ? StatusInset.reclaim(
                context,
                CoordinationAgentDetail(
                  key: const ValueKey('agent-detail'),
                  agent: a,
                  client: widget.client,
                  embedded: false,
                  focusEventId: widget.chatFocusEventId,
                  onClose: () => setState(() => _chat = false),
                ))
            : null,
        onBack: () => setState(() => _chat = false),
      );

  Widget _profile(BuildContext context) {
    final an = kAndroidLook;
    final mq = MediaQuery.of(context);
    final mine = _mine;
    final ask = mine.where(sessionNeedsYou).firstOrNull;
    final active = [
      for (final s in mine)
        if (const {'Working', 'Needs you'}.contains(sessionStateWord(s))) s
    ];
    final recent = [
      for (final s in mine)
        if (!active.contains(s)) s
    ];
    final shown = [
      ...active,
      ...recent.take((3 - active.length).clamp(0, 3)),
    ];
    final profile = a.deskProfile ?? a.profile;
    final model = (_profiles[profile ?? '']?.model ?? '').trim();
    final live = _isPaused ? null : active.firstOrNull;
    final statusWord = _isPaused
        ? 'Paused'
        : live == null
            ? 'Idle'
            : sessionStateWord(live);
    final since = live != null
        ? relativeTime(live.runningSince ?? live.lastActive)
        : _isPaused || mine.isEmpty
            ? ''
            : relativeTime(mine.first.lastActive);
    final status =
        [statusWord.toLowerCase(), if (since.isNotEmpty) since].join(' ');
    final role = a.role.trim().isNotEmpty ? a.role.trim() : a.nameRole;
    final needs = statusWord == 'Needs you';
    final modelValue = model.isNotEmpty
        ? prettyModel(model)
        // Board: a profile reads as its own name ("swe-2.1").
        : (profile ?? '').isNotEmpty
            ? profile!
            : 'Default';
    final notes = _memory;
    final notesText =
        _memoryReady ? '$notes ${notes == 1 ? 'note' : 'notes'}' : '…';
    final wakes = _wakeCount;
    final barH = an ? 64.0 : 56.0;
    // Board: the Message button sits 22 above the Android inset, the ask bar
    // 26 off the iPhone edge. Measured from the screen, so add back what the
    // host's SafeArea consumed; the header lifts like the chat header.
    final eaten = StatusInset.bottomOf(context);
    final rawBottom = mq.padding.bottom + eaten;
    final bottom = (an ? rawBottom + 22 : max(26.0, rawBottom - 8)) - eaten;
    const lift = mkChatHeaderLift;

    final hero = an
        ? Padding(
            padding: const EdgeInsets.fromLTRB(MK.edge, 8, MK.edge, 0),
            child: Row(children: [
              AgentMochi(a.id, size: 72),
              const SizedBox(width: 16),
              Expanded(child: _heroText(role, status, needs, false)),
            ]),
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Column(children: [
              AgentMochi(a.id, size: 96),
              const SizedBox(height: 8),
              _heroText(role, status, needs, true),
            ]),
          );

    // Android: the pad plus the hit margin puts the filter face 16 below
    // the hero, however tall the target grows.
    final hitV = MK.filterHitV;
    final viewsTop = (an ? 16.0 : 20.0) - hitV;
    final views = MkFilterGroup<String>(
      padding: an
          ? EdgeInsets.fromLTRB(MK.edge, viewsTop, MK.edge, 0)
          : EdgeInsets.fromLTRB(20, viewsTop, 20, 0),
      options: [
        const MkFilter('chat', 'Chat'),
        const MkFilter('board', 'Board'),
        const MkFilter('desk', 'Desk'),
      ],
      selected: 'chat',
      onSelect: (v) => switch (v) {
        'chat' => setState(() => _chat = true),
        'board' => _openBoard(),
        _ => _openSessionId('inbox-${a.id}', '$_name desk'),
      },
    );

    final about = an
        ? MkList(children: [
            _aboutRow('brain', 'Memory', notesText, () => _openContext(3)),
            _aboutRow(
                'repeat', 'Wakes', wakes == 0 ? 'None' : '$wakes', _openWake),
            if (_reach != null && _reach!.isNotEmpty)
              _aboutRow('bell', 'Reach', _reach!, _openReach),
          ])
        : MkGroup(children: [
            MkGroupRow(
                icon: 'brain',
                label: 'Memory',
                value: notesText,
                onTap: () => _openContext(3)),
            MkGroupRow(
                icon: 'repeat',
                label: 'Wakes',
                value: wakes == 0 ? 'None' : '$wakes',
                onTap: _openWake),
            MkGroupRow(
                icon: 'cpu',
                label: 'Model',
                value: modelValue,
                onTap: () => showAgentProfileSettings(context,
                    client: widget.client, agent: a, name: _name)),
            if (_reach != null && _reach!.isNotEmpty)
              MkGroupRow(
                  icon: 'bell',
                  label: 'Reach',
                  value: _reach!,
                  onTap: _openReach),
          ]);

    final list = NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
          final s = n.metrics.pixels > 8;
          if (s != _scrolled) setState(() => _scrolled = s);
        }
        return false;
      },
      child: ListView(
        padding: EdgeInsets.only(
            top: mq.padding.top + barH - lift, bottom: bottom + 56 + 24),
        children: [
          hero,
          // The group's bottom hit margin should not push the next
          // section down.
          SizedBox(
            height: viewsTop + hitV + MK.chipH,
            child: OverflowBox(
                alignment: Alignment.topCenter,
                maxHeight: viewsTop + MK.chipH + hitV * 2,
                child: views),
          ),
          if (ask != null)
            Padding(
              padding: an
                  ? const EdgeInsets.fromLTRB(MK.edge, 16, MK.edge, 0)
                  : const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: _askCard(ask),
            ),
          if (shown.isNotEmpty) ...[
            MkSection('Sessions',
                trailing: mine.length > shown.length ? 'See all' : null,
                onTrailing: widget.onAllSessions),
            MkList(children: [
              for (var i = 0; i < shown.length; i++)
                _sessionRow(shown[i], last: i == shown.length - 1),
            ]),
          ],
          if (an)
            const MkSection('About')
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: Semantics(
                  header: true,
                  child: Text('About', style: sans(13, color: AppColors.fg3))),
            ),
          about,
          if (_groups.isNotEmpty) ...[
            const MkSection('Groups'),
            MkList(children: [
              for (var i = 0; i < _groups.length; i++)
                MkRow(
                  title: _groups[i].title.isEmpty ? 'Group' : _groups[i].title,
                  subtitle: _memberLine(_groups[i]),
                  leading: GroupGlyph(
                      size: 32,
                      ids: _groups[i].faceIds,
                      count: _groups[i].members.length),
                  divider: i < _groups.length - 1,
                  onTap: () => openGroupThread(context,
                      client: widget.client, group: _groups[i]),
                ),
            ]),
          ],
        ],
      ),
    );

    final eatenTop = mq.padding.top > 0 ? 0.0 : StatusInset.of(context);
    final bar = Positioned(
      left: 0,
      right: 0,
      // Reach up behind a status bar the host SafeArea consumed so the
      // tonal fill covers it too.
      top: -lift - eatenTop,
      height: mq.padding.top + eatenTop + barH,
      child: AnimatedContainer(
        duration: Motion.fast,
        color: an && _scrolled ? AppColors.surface2 : Colors.transparent,
        padding: EdgeInsets.fromLTRB(
            an ? 4 : 14, mq.padding.top + eatenTop, an ? 4 : 14, 0),
        child: Row(children: [
          MkIconButton(
              icon: an ? 'arrow-left' : 'chevron-left',
              label: 'Back',
              size: an ? null : 44,
              onTap: widget.onClose),
          const Spacer(),
          Builder(
              builder: (more) => MkIconButton(
                  icon: an ? 'more-vertical' : 'more-horizontal',
                  label: 'More',
                  size: an ? null : 44,
                  onTap: () => _more(more))),
        ]),
      ),
    );

    final cta = an
        ? Positioned(right: 16, bottom: bottom, child: _messageFab())
        : Positioned(left: 12, right: 12, bottom: bottom, child: _askBar());

    return Material(
      color: AppColors.bg,
      // The bar lifts and the ask bar dips past the page box, by design.
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: list),
        bar,
        cta,
      ]),
    );
  }

  Widget _heroText(String role, String status, bool needs, bool centre) {
    final nameW = Text(_name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: centre ? TextAlign.center : TextAlign.start,
        style: sans(24, weight: FontWeight.w600, color: AppColors.fg1));
    final sub = Text.rich(
      TextSpan(children: [
        if (role.isNotEmpty) TextSpan(text: '$role · '),
        TextSpan(
            text: status,
            style: needs ? sans(13.5, weight: W.label, color: MK.amber) : null),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: centre ? TextAlign.center : TextAlign.start,
      style: sans(13.5, color: AppColors.fg3),
    );
    return Column(
      crossAxisAlignment:
          centre ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [nameW, const SizedBox(height: 2), sub],
    );
  }

  Widget _sessionRow(SessionInfo s, {required bool last}) {
    final word = sessionStateWord(s);
    final branch = (s.branch ?? '').trim();
    final base = branch.isNotEmpty ? branch : projectLabel(s);
    final Widget sub = switch (word) {
      'Needs you' => Text('Needs you',
          style: sans(13.5, weight: W.label, color: AppColors.fg2)),
      'Working' => Text(
          'working · ${relativeTime(s.runningSince ?? s.lastActive)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: mkRowSub()),
      'Completed' => Text('Completed', style: mkRowSub()),
      _ => Text.rich(
          TextSpan(children: [
            TextSpan(text: base, style: mkMonoSub()),
            const TextSpan(text: ' · idle'),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: mkRowSub()),
    };
    return MkRow(
      title: s.title.isEmpty ? 'Untitled session' : s.title,
      subtitleWidget: sub,
      time: relativeTime(s.lastActive),
      leading: sessionStateMark(s),
      divider: !last,
      onTap: () => widget.onOpenSession(s),
    );
  }

  Widget _aboutRow(
          String icon, String label, String value, VoidCallback onTap) =>
      MkRow(
        title: label,
        // Room for the value to wrap to two lines (Reach lists every channel).
        subtitleWidget: Text(value,
            maxLines: 2, overflow: TextOverflow.ellipsis, style: mkRowSub()),
        leading: AppIcon(icon, size: 22, color: AppColors.fg2),
        onTap: onTap,
      );

  Widget _messageFab() => Semantics(
        button: true,
        label: 'Message',
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _chat = true),
          child: Container(
            height: 48,
            padding: const EdgeInsets.fromLTRB(14, 0, 18, 0),
            decoration: BoxDecoration(
              color: AppColors.fg1,
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x52000000),
                    blurRadius: 12,
                    offset: Offset(0, 4)),
              ],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon('sessions', size: 18, color: MK.onPrimary),
              const SizedBox(width: 8),
              Text('Message',
                  style: sans(14.5, weight: W.label, color: MK.onPrimary)),
            ]),
          ),
        ),
      );

  // A stand-in for the composer: tapping it opens the chat with this agent.
  Widget _askBar() {
    Widget circ(String icon, {bool send = false}) => SizedBox.square(
          dimension: 44,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                  color: AppColors.surface3, shape: BoxShape.circle),
              child: Center(
                  child: AppIcon(icon,
                      size: 18, color: send ? AppColors.fg3 : AppColors.fg1)),
            ),
          ),
        );
    return Semantics(
      button: true,
      label: 'Ask $_name',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _chat = true),
        child: MkGlass(
          radius: 28,
          child: SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(children: [
                circ('plus'),
                const SizedBox(width: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text('Ask $_name…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(15.5, color: AppColors.fg3)),
                  ),
                ),
                const SizedBox(width: 4),
                circ('mic'),
                const SizedBox(width: 4),
                circ('arrow-up', send: true),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  String _memberLine(GroupSummary g) {
    final names = [
      for (final m in g.members)
        if (!m.isHuman) shortAgentName(groupMemberName(m, _agents))
    ];
    final human = g.members.any((m) => m.isHuman);
    if (names.isEmpty) return '${g.members.length} members';
    if (!human) return names.join(', ');
    return '${names.join(', ')} and you';
  }

  Widget _askCard(SessionInfo s) {
    final text = '${s.attention?['text'] ?? ''}'.trim();
    final approval =
        s.attention?['type'] == 'approval' && widget.onDecide != null;
    return MkAskCard(
      avatar: AgentMochi(a.id, size: 28),
      who: _name,
      question: text.isEmpty ? s.title : text,
      time: relativeTime(s.lastActive),
      primary: approval ? 'Approve' : 'Open',
      secondary: approval ? 'Reply' : null,
      onPrimary: !approval
          ? () => widget.onOpenSession(s)
          : _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  await widget.onDecide!(s, true);
                  if (mounted) setState(() => _busy = false);
                },
      onSecondary: () => widget.onOpenSession(s),
      onOpen: () => widget.onOpenSession(s),
    );
  }
}

String shortPath(String p) =>
    p.replaceFirst(RegExp(r'^/(home|Users)/[^/]+'), '~');

/// A 44 tall detail line: label fg2 left, value fg1 right.
class DetailRow extends StatelessWidget {
  const DetailRow(this.label, this.value, {super.key, this.mono = false});

  final String label, value;
  final bool mono;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              Text(label, style: sans(14, color: AppColors.fg2)),
              const SizedBox(width: 16),
              Expanded(
                child: Text(value,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mono
                        ? codeMono(13, color: AppColors.fg1)
                        : sans(14, color: AppColors.fg1)),
              ),
            ]),
          ),
        ),
      );
}

/// Profile tile (HM-05): 56 high, radius 12, icon 24 over a 12/400 label.
class ProfileTile extends StatelessWidget {
  const ProfileTile(this.icon, this.label, {super.key, required this.onTap});
  final String icon, label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
                color: AppColors.surface1,
                borderRadius: BorderRadius.circular(12)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(icon, size: 24, color: AppColors.fg2),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12, color: AppColors.fg2)),
            ]),
          ),
        ),
      );
}

/// Detail row (HM-05): 80 wide label at x16, value at x100, chevron at the
/// end. At 1.35x and above the label sits above the value.
class ProfileRow extends StatelessWidget {
  const ProfileRow(this.label, this.value, {super.key, this.onTap});
  final String label, value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final stacked = bigText(context);
    final labelW = Text(label, style: sans(12, color: AppColors.fg3));
    final valueW = Text(value,
        maxLines: stacked ? 4 : 1,
        overflow: TextOverflow.ellipsis,
        style: sans(14, color: AppColors.fg1));
    return Semantics(
      button: onTap != null,
      label: '$label, $value',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
              border: Border(
                  bottom: BorderSide(color: AppColors.border, width: 1))),
          child: Row(children: [
            Expanded(
              child: stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [labelW, valueW])
                  : Row(children: [
                      SizedBox(width: 84, child: labelW),
                      Expanded(child: valueW),
                    ]),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 8),
              AppIcon('chevron-right', size: 16, color: AppColors.fg3),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Opens an agent's phone profile page over the current screen: the face
/// tap on rows whose body opens the conversation.
Future<void> openPhoneAgentProfile(
    BuildContext context, DaemonClient client, String agentId,
    {bool openChat = false, String? focusEventId}) async {
  CoordinationAgent? find(List<CoordinationAgent>? xs) =>
      xs?.where((x) => x.id == agentId).firstOrNull;
  var agent = find(
      client.swr.entry<List<CoordinationAgent>>(coordinationAgentsSwrKey).data);
  List<SessionInfo> sessions = const [];
  try {
    agent ??= find(await client.coordinationAgents());
    sessions = await client.sessions(limit: 200);
  } catch (_) {}
  if (agent == null || !context.mounted) return;
  final a = agent;
  await Navigator.of(context).push<void>(AppPageRoute<void>(
    builder: (page) => PhoneAgentPage(
      agent: a,
      client: client,
      sessions: sessions,
      initialChat: openChat,
      chatFocusEventId: focusEventId,
      onClose: () => Navigator.of(page).pop(),
      onOpenSession: (s) => openAgentDesk(page, client, a.id, a.displayName,
          sessionId: s.id, title: s.title),
      onAllSessions: () => Navigator.of(page).pop(),
    ),
  ));
}
