import 'package:flutter/material.dart';

import '../api.dart';
import '../desk/desk_lines.dart';
import '../desk/desk_list.dart' show DeskRetry;
import '../desk/desk_note.dart';
import '../desk/desk_seam.dart';
import '../desk/panels/panel_parts.dart' show panelInk;
import '../desk/wakes/wake_words.dart' show wakeWhenLabel;
import '../desk/wakes/wakes_model.dart' show wakeKey;
import '../desk_tokens.dart';
import '../mochi.dart';
import '../models.dart';
import '../plain_error.dart';
import '../screens/pane_add_menu.dart' show PaneAddEntry;
import '../screens/shell_nav.dart' show sessionBusy;
import '../screens/tasks/task_common.dart' show openTaskDetail;
import '../text_size.dart';
import '../theme.dart';
import '../wake_models.dart';
import '../widgets.dart';
import 'mc_panel_sections.dart';

/// In place of the panel of an agent the service no longer has.
class AgentUnavailable extends StatelessWidget {
  const AgentUnavailable({super.key, this.name = '', required this.onBack});
  final String name;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => DeskNote(
      'Agent unavailable',
      '${name.isEmpty ? 'It' : name} was removed, or this machine no longer has it.',
      action: DeskRetry(label: 'Back', onTap: onBack));
}

/// One row of the panel's Set up section.
class AgentSettingRow {
  const AgentSettingRow(this.icon, this.label, this.onTap, {this.value});
  final String icon;
  final String label;
  final String? value;
  final VoidCallback onTap;
}

/// Lets the panel's header offer what the About page can do.
class AgentPanelMenu {
  List<PaneAddEntry> Function()? entries;
}

/// The desktop agent panel's About page: who it is, what waits on the user,
/// what it is working on, when it wakes next, what opens beside the chat, and
/// how it is set up.
class AgentPanelBody extends StatefulWidget {
  const AgentPanelBody({
    super.key,
    required this.client,
    required this.agentId,
    required this.name,
    required this.sub,
    required this.settings,
    this.agent,
    this.header,
    this.onInbox,
    this.onBoard,
    this.onMemory,
    this.onTasks,
    this.onDesk,
    this.onNickname,
    this.onPicture,
    this.paused = false,
    this.onPause,
    this.onDelete,
    this.onCopyId,
    this.onOpenSession,
    this.sessionId,
    this.onModel,
    this.menu,
    this.onThreads,
    this.onRetryAgent,
  });

  /// Set when the panel's header shows More.
  final AgentPanelMenu? menu;
  final VoidCallback? onThreads;

  /// Set when the agent's own record did not load.
  final VoidCallback? onRetryAgent;

  /// Lead's session, for its model and cold-resume rows.
  final String? sessionId;
  final VoidCallback? onModel;
  final DaemonClient client;
  final String agentId;
  final String name;
  final String sub;
  final CoordinationAgent? agent;
  final List<AgentSettingRow> settings;

  /// Shown under the name (Lead's context meter).
  final Widget? header;
  final VoidCallback? onInbox;
  final VoidCallback? onBoard;
  final VoidCallback? onMemory;
  final VoidCallback? onTasks;
  final VoidCallback? onDesk;
  final VoidCallback? onNickname;

  /// Opens the avatar and colour picker.
  final VoidCallback? onPicture;
  final bool paused;
  final VoidCallback? onPause;
  final VoidCallback? onDelete;
  final VoidCallback? onCopyId;
  final void Function(SessionInfo s)? onOpenSession;

  @override
  State<AgentPanelBody> createState() => _AgentPanelBodyState();
}

/// The sessions [agentId] is working in now, longest running first.
List<SessionInfo> agentWorkingOn(List<SessionInfo> sessions, String agentId) {
  int since(SessionInfo s) => s.runningSince ?? s.lastActive;
  return [
    for (final s in sessions)
      if (!s.settled && sessionBusy(s) && s.displayAgentId == agentId) s
  ]..sort((a, b) => since(a).compareTo(since(b)));
}

class _AgentPanelBodyState extends State<AgentPanelBody> {
  List<TaskItem> _tasks = const [];
  List<SessionInfo> _sessions = const [];
  WakeEntry? _wake;
  String? _loadedFor;
  bool _loaded = false;
  bool _allSessions = false;

  /// What the last load could not get.
  Set<String> _failed = const {};

  /// What has been loaded at least once, so an empty answer means none.
  final _known = <String>{};

  bool get _lead => widget.agentId == 'lead' || (widget.agent?.isLead ?? false);

  @override
  void initState() {
    super.initState();
    widget.menu?.entries = _menu;
    _load();
    modelsRevision.addListener(_load);
  }

  @override
  void dispose() {
    modelsRevision.removeListener(_load);
    if (widget.menu?.entries == _menu) widget.menu?.entries = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(AgentPanelBody old) {
    super.didUpdateWidget(old);
    widget.menu?.entries = _menu;
    if (old.agentId != widget.agentId) {
      _loaded = _allSessions = false;
      _tasks = const [];
      _sessions = const [];
      _wake = null;
      _failed = const {};
      _known.clear();
    }
    if (old.agentId != widget.agentId ||
        old.agent?.presence?.state != widget.agent?.presence?.state ||
        old.agent?.needsYouCount != widget.agent?.needsYouCount) {
      _load();
    }
  }

  Future<void> _load() async {
    final id = widget.agentId;
    _loadedFor = id;
    final c = widget.client;
    final failed = <String>{};
    // Null when it failed, which is not the same as having none.
    Future<T?> part<T>(String what, Future<T> load) =>
        load.then<T?>((v) => v, onError: (_) {
          failed.add(what);
          return null;
        });
    final (tasks, sessions, book) = await (
      part('tasks',
          c.tasks(agentId: _lead ? null : id, limit: _lead ? 300 : 60)),
      part('sessions', c.sessions()),
      part('wake', c.wakeBook(owner: id)),
    ).wait;
    if (!mounted || _loadedFor != id) return;
    setState(() {
      _loaded = true;
      _failed = failed;
      _known.addAll({'tasks', 'sessions', 'wake'}.difference(failed));
      // A failed part keeps what was last loaded.
      if (tasks != null) _tasks = tasks;
      if (sessions != null) _sessions = sessions;
      if (book != null) _wake = _next(book, id);
    });
  }

  /// The next time it wakes. A watch checks often without waking it.
  static WakeEntry? _next(WakeBook book, String id) => WakeEntry.list(book,
          now: wakeClock().millisecondsSinceEpoch ~/ 1000)
      .where((e) =>
          e.owner == id &&
          e.type != WakeType.watch &&
          e.status.live &&
          e.nextAt != null)
      .firstOrNull;

  List<PaneAddEntry> _menu() => [
        if (widget.onPause != null)
          PaneAddEntry(
              icon: widget.paused ? 'play' : 'pause',
              label: widget.paused ? 'Resume' : 'Pause',
              onTap: widget.onPause!),
        if (widget.onNickname != null)
          PaneAddEntry(
              icon: 'edit', label: 'Rename', onTap: widget.onNickname!),
        if (widget.onPicture != null)
          PaneAddEntry(
              icon: 'image', label: 'Change picture', onTap: widget.onPicture!),
        if (widget.onDelete != null)
          PaneAddEntry(
              icon: 'trash', label: 'Delete agent', onTap: widget.onDelete!),
      ];

  List<Widget> _section(String label, List<Widget> rows) =>
      rows.isEmpty ? const [] : [DeskLineGroup(label, top: 12), ...rows];

  bool get _unknown =>
      _failed.contains('tasks') || _failed.contains('sessions');

  List<Widget> _notLoaded() => [
        if (widget.onRetryAgent != null)
          DeskLineNote("Couldn't load this agent's details",
              action: DeskAct('Retry', onTap: widget.onRetryAgent!)),
        if (!_loaded)
          const DeskLate(child: DeskLineLoading('Loading activity'))
        else if (_unknown)
          DeskLineNote("Couldn't load activity",
              action: DeskAct('Retry', onTap: _load))
        else if (_failed.contains('wake'))
          DeskLineNote("Couldn't load the next wake",
              action: DeskAct('Retry', onTap: _load)),
      ];

  /// In one word, and only once it is known: a failed load is not idle.
  String get _state {
    if (widget.paused) return 'Paused';
    final presence = widget.agent?.presence?.state;
    if (!_loaded) return '';
    if (agentWorkingOn(_sessions, widget.agentId).isNotEmpty) {
      return _failed.contains('sessions') ? '' : 'Working';
    }
    if (_unknown) return '';
    return switch (presence) {
      'waiting' => 'Waiting',
      'blocked' => 'Blocked',
      'working' => 'Working',
      _ => 'Idle',
    };
  }

  /// What a waiting or blocked agent is held up by. Any other presence is
  /// already said by the session it is working on.
  List<Widget> _held() {
    final p = widget.agent?.presence;
    if (p == null ||
        !const {'waiting', 'blocked'}.contains(p.state) ||
        p.detail.isEmpty) {
      return const [];
    }
    return _section(p.state == 'waiting' ? 'Waiting on' : 'Blocked by', [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Text(p.detail, style: deskLineText()),
      ),
    ]);
  }

  List<Widget> _workingOn() {
    final all = agentWorkingOn(_sessions, widget.agentId);
    final more = all.length - 3;
    return _section(
        _failed.contains('sessions') ? 'Last seen working on' : 'Working on', [
      for (final s in _allSessions ? all : all.take(3))
        DeskLinkLine(
          key: ValueKey('working-${s.id}'),
          icon: 'sessions',
          title: s.title.isEmpty ? 'Untitled session' : s.title,
          detail: switch (s.runningSince ?? s.lastActive) {
            <= 0 => '',
            final at =>
              mcAge(DateTime.fromMillisecondsSinceEpoch(at * 1000)),
          },
          chevron: widget.onOpenSession != null,
          onTap: widget.onOpenSession == null
              ? null
              : () => widget.onOpenSession!(s),
        ),
      if (more > 0)
        DeskLinkLine(
          key: const ValueKey('working-more'),
          icon: _allSessions ? 'chevron-up' : 'chevron-down',
          title: _allSessions ? 'Show fewer' : '$more more',
          chevron: false,
          onTap: () => setState(() => _allSessions = !_allSessions),
        ),
    ]);
  }

  List<({String title, VoidCallback? open})> _waiting() {
    final c = widget.client;
    final items = widget.agent?.externalAttention;
    if (_lead || items == null) {
      final own = _lead
          ? _sessions
          : [
              for (final s in _sessions)
                if (s.displayAgentId == widget.agentId) s
            ];
      return [
        for (final n in mcNeeds(c, _tasks, own))
          (title: n.title, open: () => n.open(context))
      ];
    }
    return [
      for (final item in items)
        if (item.sessionId case final id?)
          (
            title: switch (_sessions.where((s) => s.id == id).firstOrNull) {
              final s? when s.title.isNotEmpty => s.title,
              _ => item.label,
            },
            open: () => mcOpenSession(context, c, id, '')
          )
        else if (item.taskId case final id?)
          (
            title: switch (_tasks.where((t) => t.id == id).firstOrNull) {
              final t? when t.title.isNotEmpty => t.title,
              _ => item.label,
            },
            open: () => openTaskDetail(context, c, id)
          )
        else
          (
            title: item.label,
            open: item.kind == 'loose_end' ? widget.onThreads : null
          ),
    ];
  }

  List<Widget> _needs() => _section('Needs you', [
        for (final n in _waiting())
          DeskLinkLine(
            icon: 'hand',
            title: n.title,
            maxLines: 2,
            color: Desk.needsLabel,
            chevron: n.open != null,
            onTap: n.open,
          ),
      ]);

  List<Widget> _nextWake() {
    final w = _wake;
    if (w == null) return const [];
    final open = DeskSeam.instance.openWakes;
    return _section('Next wake', [
      DeskLinkLine(
        key: const ValueKey('agent-next-wake'),
        icon: 'wakes',
        title: wakeTitle(w, widget.name),
        detail: wakeWhenLabel(w.nextAt!, wakeClock()),
        chevron: open != null,
        onTap: open == null
            ? null
            : () {
                DeskSeam.instance.wakePick.value = wakeKey(w);
                open();
              },
      ),
    ]);
  }

  List<Widget> _today() {
    if (!_lead || !_known.contains('tasks')) return const [];
    final now = DateTime.now();
    final flight =
        _tasks.where((t) => t.status == TaskStatus.inProgress).length;
    final done = _tasks.where((t) {
      final at = DateTime.tryParse(t.completedAt ?? '')?.toLocal();
      return t.status == TaskStatus.done &&
          at != null &&
          at.year == now.year &&
          at.month == now.month &&
          at.day == now.day;
    }).length;
    return _section('Now', [
      DeskLinkLine(
          icon: 'check',
          title: 'Tasks today',
          detail: '$flight running, $done done',
          chevron: false),
    ]);
  }

  String? _resumeOverride;

  SessionInfo? get _leadSession =>
      _sessions.where((s) => s.id == widget.sessionId).firstOrNull;

  String get _resumeMode =>
      _resumeOverride ?? _leadSession?.resumeMode ?? '';

  Future<void> _pickResume(BuildContext anchor) async {
    final id = widget.sessionId;
    if (id == null) return;
    final pick = await showAppMenu<String>(anchor,
        anchor: anchor,
        minWidth: 180,
        items: [
          appMenuItem(value: 'ask', icon: 'help-circle', label: 'Ask'),
          appMenuItem(value: 'lean', icon: 'zap', label: 'Lean'),
          appMenuItem(value: 'full', icon: 'book', label: 'Full'),
        ]);
    if (pick == null || !mounted) return;
    final before = _resumeOverride;
    setState(() => _resumeOverride = pick);
    try {
      await widget.client.setResumeMode(id, pick);
    } catch (e) {
      if (!mounted) return;
      setState(() => _resumeOverride = before);
      toast(context, "Couldn't change cold resume: ${thrownText(e)}", danger: true);
    }
  }

  List<Widget> _setUp() {
    // The row changes the session's model, so it shows the session's, not the
    // agent's saved one.
    final session = _leadSession;
    final profile = (session?.profile ?? '').trim();
    return _section('Set up', [
      if (_lead && widget.onModel != null)
        DeskLinkLine(
            icon: 'cpu',
            title: 'Model',
            detail: session == null
                ? ''
                : profile.isEmpty
                    ? 'Default'
                    : profile,
            onTap: widget.onModel),
      if (_lead && widget.sessionId != null)
        Builder(
          builder: (anchor) => DeskLinkLine(
              icon: 'repeat',
              title: 'Cold resume',
              detail: switch (_resumeMode) {
                'lean' => 'Lean',
                'full' => 'Full',
                '' => '',
                _ => 'Ask',
              },
              onTap: () => _pickResume(anchor)),
        ),
      for (final r in widget.settings)
        DeskLinkLine(
            icon: r.icon, title: r.label, detail: r.value ?? '', onTap: r.onTap),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final state = _state;
    final large = largeDesktopText(context);
    DeskLinkLine page(String icon, String label, VoidCallback tap) =>
        DeskLinkLine(icon: icon, title: label, onTap: tap);
    final stateText =
        Text(state, key: const ValueKey('agent-state'), style: deskLineText());
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onLongPress: w.onCopyId,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(children: [
                AgentMochi(w.agentId, size: 48, tile: false),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(w.name,
                          style: panelInk(17, 23, weight: W.label)),
                      Text(w.sub, style: deskLineText(color: AppColors.fg3)),
                      if (large && state.isNotEmpty) stateText,
                    ],
                  ),
                ),
                if (!large && state.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  stateText,
                ],
              ]),
            ),
          ),
          if (w.header != null)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: w.header!),
          ..._notLoaded(),
          ..._needs(),
          ..._held(),
          ..._workingOn(),
          ..._nextWake(),
          ..._today(),
          ..._section('Open', [
            if (w.onInbox != null) page('inbox', 'Inbox', w.onInbox!),
            if (w.onBoard != null) page('board', 'Board', w.onBoard!),
            if (w.onMemory != null) page('memory', 'Memory', w.onMemory!),
            if (w.onTasks != null) page('tasks', 'Tasks', w.onTasks!),
            if (w.onDesk != null && !_lead)
              page('layers', 'Desk work', w.onDesk!),
          ]),
          ..._setUp(),
        ],
      ),
    );
  }
}
