import 'package:flutter/material.dart';

import '../api.dart';
import '../clock.dart';
import '../desk/desk_faces.dart' show DeskWorkingDot;
import '../desk/desk_list.dart' show DeskRetry;
import '../desk/desk_note.dart';
import '../desk/panels/panel_parts.dart';
import '../desk_tokens.dart';
import '../mochi.dart';
import '../models.dart';
import '../plain_error.dart';
import '../screens/shell_nav.dart' show sessionBusy;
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

/// The desktop agent panel's About page: who it is, what it is working on,
/// what opens beside the chat, and how it is set up. Lead adds what waits on
/// the user and its wakes.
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
    this.onRetryAgent,
  });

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

/// The sessions [agentId] is working in now, the latest one first.
List<SessionInfo> agentWorkingOn(List<SessionInfo> sessions, String agentId) =>
    [
      for (final s in sessions)
        if (!s.settled && sessionBusy(s) && s.displayAgentId == agentId) s
    ]..sort((a, b) => b.lastActive.compareTo(a.lastActive));

class _AgentPanelBodyState extends State<AgentPanelBody> {
  List<TaskItem> _tasks = const [];
  List<SessionInfo> _sessions = const [];
  WakeSchedule? _wake;
  String? _loadedFor;

  /// What the last load could not get.
  Set<String> _failed = const {};

  /// What has been loaded at least once, so an empty answer means none.
  final _known = <String>{};
  bool _allWork = false;

  bool get _lead => widget.agentId == 'lead' || (widget.agent?.isLead ?? false);

  @override
  void initState() {
    super.initState();
    _load();
    modelsRevision.addListener(_load);
  }

  @override
  void dispose() {
    modelsRevision.removeListener(_load);
    super.dispose();
  }

  @override
  void didUpdateWidget(AgentPanelBody old) {
    super.didUpdateWidget(old);
    if (old.agentId != widget.agentId) {
      _tasks = const [];
      _sessions = const [];
      _wake = null;
      _failed = const {};
      _known.clear();
      _allWork = false;
    }
    if (old.agentId != widget.agentId ||
        old.agent?.presence?.state != widget.agent?.presence?.state) {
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
    final (tasks, sessions, wake) = await (
      part('tasks',
          c.tasks(agentId: _lead ? null : id, limit: _lead ? 300 : 60)),
      part('sessions', c.sessions()),
      part('the next wake', _lead ? c.wake(id) : Future.value(null)),
    ).wait;
    if (!mounted || _loadedFor != id) return;
    setState(() {
      _failed = failed;
      _known.addAll({'tasks', 'sessions', 'the next wake'}.difference(failed));
      // A failed part keeps what was last loaded.
      if (tasks != null) _tasks = tasks;
      if (sessions != null) _sessions = sessions;
      if (!failed.contains('the next wake')) _wake = wake;
    });
  }

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  static String _nextAt(int unix) {
    final t = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
    final d = t.difference(DateTime.now());
    if (d.isNegative) return 'Overdue';
    final hm = wallClock(t);
    return d.inHours < 24 ? hm : '${_days[t.weekday - 1]} $hm';
  }

  Future<void> _menu(BuildContext anchor) async {
    final pick = await showAppMenu<VoidCallback>(anchor,
        anchor: anchor,
        minWidth: 180,
        items: [
          if (widget.onNickname != null)
            appMenuItem(
                value: widget.onNickname!, icon: 'edit', label: 'Rename'),
          if (widget.onPicture != null)
            appMenuItem(
                value: widget.onPicture!,
                icon: 'sparkles',
                label: 'Change picture'),
          if (widget.onPause != null)
            appMenuItem(
                value: widget.onPause!,
                icon: widget.paused ? 'play' : 'pause',
                label: widget.paused ? 'Resume' : 'Pause'),
          if (widget.onDelete != null)
            appMenuItem(
                value: widget.onDelete!,
                icon: 'trash',
                label: 'Delete agent',
                danger: true),
        ]);
    pick?.call();
  }

  List<Widget> _section(String label, List<Widget> rows) =>
      rows.isEmpty ? const [] : [DeskPanelLabel(label), ...rows];

  List<Widget> _notLoaded() => [
        if (widget.onRetryAgent != null)
          DeskPanelRow(
              label: "Couldn't load this agent's details",
              maxLines: null,
              trailing: DeskRetry(onTap: widget.onRetryAgent!)),
        for (final what in const ['tasks', 'sessions', 'the next wake'])
          if (_failed.contains(what))
            DeskPanelRow(
                label: "Couldn't load $what",
                maxLines: null,
                trailing: DeskRetry(onTap: _load)),
      ];

  /// What a waiting or blocked agent is held up by. Any other presence is
  /// already said by the session it is working on.
  List<Widget> _held() {
    final p = widget.agent?.presence;
    if (p == null ||
        !const {'waiting', 'blocked'}.contains(p.state) ||
        p.detail.isEmpty) {
      return const [];
    }
    return _section(p.state == 'waiting' ? 'Waiting' : 'Blocked', [
      DeskPanelRow(
          label: p.detail,
          maxLines: null,
          value: p.since == null ? null : mcAge(p.since!)),
    ]);
  }

  List<Widget> _workingOn() {
    final all = agentWorkingOn(_sessions, widget.agentId);
    final open = widget.onOpenSession;
    final more = all.length - 3;
    return _section(
        _failed.contains('sessions') ? 'Last seen working on' : 'Working on', [
      for (final s in _allWork ? all : all.take(3))
        DeskPanelRow(
          key: ValueKey('working-${s.id}'),
          leading: SizedBox(
              width: 18,
              child: Center(child: DeskWorkingDot(color: Desk.working))),
          label: s.title.isEmpty ? 'Untitled session' : s.title,
          maxLines: null,
          value: switch (s.runningSince ?? s.lastActive) {
            <= 0 => null,
            final at => mcAge(DateTime.fromMillisecondsSinceEpoch(at * 1000)),
          },
          onTap: open == null ? null : () => open(s),
        ),
      if (more > 0)
        DeskPanelRow(
          key: const ValueKey('working-more'),
          icon: _allWork ? 'chevron-up' : 'chevron-down',
          label: _allWork ? 'Show fewer' : '$more more',
          onTap: () => setState(() => _allWork = !_allWork),
        ),
    ]);
  }

  List<Widget> _needs() => _section('Needs you', [
        for (final n in mcNeeds(widget.client, _tasks, _sessions))
          DeskPanelRow(
            leading: AppIcon('hand', size: 18, color: AppColors.run),
            label: n.title,
            maxLines: null,
            sub: n.sub.replaceAll(' \u00b7 ', ', '),
            chevron: true,
            onTap: () => n.open(context),
          ),
      ]);

  List<Widget> _activity() {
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
    final w = _wake;
    final next = w != null && w.enabled && w.nextRunAt > 0 ? w : null;
    return _section('Now', [
      if (_known.contains('tasks'))
        DeskPanelRow(
            icon: 'check',
            label: 'Tasks today',
            value: '$flight running, $done done'),
      if (_known.contains('the next wake'))
        DeskPanelRow(
            icon: 'wakes',
            label: 'Next wake',
            value: next == null ? 'Off' : _nextAt(next.nextRunAt)),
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
        DeskPanelRow(
            icon: 'machine',
            label: 'Model',
            value: session == null
                ? null
                : profile.isEmpty
                    ? 'Default'
                    : profile,
            chevron: true,
            onTap: widget.onModel),
      if (_lead && widget.sessionId != null)
        Builder(
          builder: (anchor) => DeskPanelRow(
              icon: 'repeat',
              label: 'Cold resume',
              value: switch (_resumeMode) {
                'lean' => 'Lean',
                'full' => 'Full',
                '' => null,
                _ => 'Ask',
              },
              chevron: true,
              onTap: () => _pickResume(anchor)),
        ),
      for (final r in widget.settings)
        DeskPanelRow(
            icon: r.icon,
            label: r.label,
            value: r.value,
            chevron: true,
            onTap: r.onTap),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final open = _tasks.where((t) => !t.status.isTerminal).length;
    final w = widget;
    final more = w.onNickname != null ||
        w.onPicture != null ||
        w.onPause != null ||
        w.onDelete != null;
    DeskPanelRow page(String icon, String label, VoidCallback tap,
            {String? value}) =>
        DeskPanelRow(
            icon: icon, label: label, value: value, chevron: true, onTap: tap);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPanelRowSide, 0, kPanelRowSide, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DeskPanelHero(
            face: AgentMochi(w.agentId, size: 48, tile: false),
            name: w.name,
            sub: Text(w.paused ? '${w.sub}, paused' : w.sub,
                style: panelNote(size: 13.5)),
            onMore: more ? _menu : null,
            onCopy: w.onCopyId,
          ),
          if (w.header != null) w.header!,
          ..._notLoaded(),
          if (_lead) ..._needs(),
          ..._held(),
          ..._workingOn(),
          if (_lead) ..._activity(),
          ..._section('Open', [
            if (w.onInbox != null) page('inbox', 'Inbox', w.onInbox!),
            if (w.onBoard != null) page('sessions', 'Board', w.onBoard!),
            if (w.onMemory != null) page('memory', 'Memory', w.onMemory!),
            if (w.onTasks != null)
              page('tasks', 'Tasks', w.onTasks!,
                  value: open == 0 ? null : '$open open'),
            if (w.onDesk != null && !_lead)
              page('agents', 'Desk work', w.onDesk!),
          ]),
          ..._setUp(),
        ],
      ),
    );
  }
}
