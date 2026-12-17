import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../mochi.dart';
import '../platform.dart';
import '../tap_detector.dart';
import '../models.dart';
import '../screens/tasks/task_common.dart' show openTaskDetail;
import '../settings_form.dart' show Grouped, SettingsSwitch;
import '../theme.dart';
import '../wake_models.dart';
import '../widgets.dart';
import 'mc_panel_sections.dart';

/// One row of the panel's Settings section.
class AgentSettingRow {
  const AgentSettingRow(this.icon, this.label, this.sub, this.onTap);
  final String icon;
  final String label;
  final String sub;
  final VoidCallback onTap;
}

/// The desktop agent panel, in the session panel's language: identity, a
/// presence card, quick links, then accordion sections. Visual constants
/// follow `session_rail.dart`.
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
    this.onDelete,
    this.onHeroLongPress,
    this.sessionId,
    this.onModel,
  });

  /// Lead's session, for its model and cold-resume rows.
  final String? sessionId;
  final VoidCallback? onModel;
  final DaemonClient client;
  final String agentId;
  final String name;
  final String sub;
  final CoordinationAgent? agent;
  final List<AgentSettingRow> settings;

  /// Shown above the presence card (Lead's context meter).
  final Widget? header;
  final VoidCallback? onInbox;
  final VoidCallback? onBoard;
  final VoidCallback? onMemory;
  final VoidCallback? onTasks;
  final VoidCallback? onDesk;
  final VoidCallback? onNickname;
  final VoidCallback? onDelete;
  final VoidCallback? onHeroLongPress;

  @override
  State<AgentPanelBody> createState() => _AgentPanelBodyState();
}

const String _openPref = 'agent_panel_open_';
final Map<String, bool> _open = {};

class _AgentPanelBodyState extends State<AgentPanelBody> {
  List<TaskItem> _tasks = const [];
  List<SessionInfo> _sessions = const [];
  WakeSchedule? _wake;
  String? _loadedFor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AgentPanelBody old) {
    super.didUpdateWidget(old);
    if (old.agentId != widget.agentId) _load();
  }

  Future<void> _load() async {
    final id = widget.agentId;
    _loadedFor = id;
    final c = widget.client;
    final mc = _mc;
    final r = await Future.wait<Object?>([
      c
          .tasks(agentId: mc ? null : id, limit: mc ? 300 : 60)
          .catchError((_) => <TaskItem>[]),
      c.wake(id).catchError((_) => null),
      if (mc) c.sessions().catchError((_) => <SessionInfo>[]),
    ]);
    if (!mounted || _loadedFor != id) return;
    setState(() {
      if (mc) _sessions = r[2] as List<SessionInfo>;
      _tasks = r[0] as List<TaskItem>;
      _wake = r[1] as WakeSchedule?;
    });
  }

  static String _elapsed(DateTime since) {
    final d = DateTime.now().difference(since);
    if (d.inMinutes < 1) return 'now';
    if (d.inHours < 1) return '${d.inMinutes}m';
    if (d.inDays < 1) return '${d.inHours}h';
    return '${d.inDays}d';
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _dayOf(DateTime t) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(t.year, t.month, t.day))
        .inDays;
    if (days == 0) return 'Today';
    if (days < 7) return _days[t.weekday - 1];
    return '${t.day} ${_months[t.month - 1]}';
  }

  static String _nextAt(int unix) {
    final t = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
    final d = t.difference(DateTime.now());
    if (d.isNegative) return 'overdue';
    final hm = '${_two(t.hour)}:${_two(t.minute)}';
    if (d.inHours < 24) return hm;
    return '${_days[t.weekday - 1]} $hm';
  }

  bool get _mc => widget.agentId == 'lead' || (widget.agent?.isLead ?? false);

  // ---- header ---------------------------------------------------------

  Widget _identity() {
    final hasMenu = (widget.onDesk != null && !_mc) ||
        widget.onNickname != null ||
        widget.onDelete != null;
    if (!kMobile) return _statusLine(hasMenu);
    final sub = widget.sub;
    return Semantics(
      label: sub.isEmpty ? widget.name : '${widget.name}, $sub',
      container: true,
      child: GestureDetector(
        onLongPress: widget.onHeroLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 0, 0),
          child: Row(children: [
            AgentMochi(widget.agentId, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            sans(15, weight: W.strong, color: AppColors.fg1)),
                    const SizedBox(height: 2),
                    Text.rich(TextSpan(text: widget.sub),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12, color: AppColors.fg3)),
                  ]),
            ),
            if (hasMenu)
              Builder(
                builder: (bc) => IconBtn('ellipsis',
                    size: 30,
                    iconSize: 16,
                    tooltip: 'More',
                    onTap: () => _menu(bc)),
              ),
          ]),
        ),
      ),
    );
  }

  /// Desktop Overview head: the agent, its name and role, then its state.
  Widget _statusLine(bool hasMenu) {
    final p = widget.agent?.presence;
    final waiting = p != null && const {'waiting', 'blocked'}.contains(p.state);
    final word =
        waiting ? p.state[0].toUpperCase() + p.state.substring(1) : null;
    final since = waiting && p.since != null ? _elapsed(p.since!) : null;
    final color = waiting ? AppColors.run : AppColors.ok;
    return Semantics(
      label: '${widget.name}, ${widget.sub}',
      container: true,
      child: GestureDetector(
        onLongPress: widget.onHeroLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.lg),
          ),
          child: Row(children: [
            Stack(clipBehavior: Clip.none, children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  shape: BoxShape.circle,
                ),
                child: Center(child: AgentMochi(widget.agentId, size: 30)),
              ),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.surface1, width: 2),
                  ),
                ),
              ),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(widget.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(15, weight: W.title, color: AppColors.fg1)),
                    const SizedBox(height: 2),
                    Text.rich(
                      TextSpan(children: [
                        if (word != null)
                          TextSpan(
                              text: since == null ? word : '$word $since',
                              style: sans(12.5,
                                  weight: W.label,
                                  color: AppColors.run,
                                  tabular: true)),
                        if (word != null && widget.sub.isNotEmpty)
                          TextSpan(
                              text: '  ·  ',
                              style: sans(12.5, color: AppColors.fg3)),
                        TextSpan(text: widget.sub),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12.5, color: AppColors.fg3),
                    ),
                  ]),
            ),
            if (hasMenu)
              Builder(
                builder: (bc) => IconBtn('ellipsis',
                    size: 28,
                    iconSize: 15,
                    tooltip: 'More',
                    onTap: () => _menu(bc)),
              ),
          ]),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext anchor) async {
    final pick = await showAppMenu<String>(anchor,
        anchor: anchor,
        minWidth: 180,
        items: [
          if (widget.onNickname != null)
            appMenuItem(value: 'nickname', icon: 'edit', label: 'Nickname'),
          if (widget.onDelete != null)
            appMenuItem(
                value: 'delete',
                icon: 'trash',
                label: 'Delete agent',
                danger: true),
        ]);
    switch (pick) {
      case 'desk':
        widget.onDesk?.call();
      case 'nickname':
        widget.onNickname?.call();
      case 'delete':
        widget.onDelete?.call();
    }
  }

  // ---- presence -------------------------------------------------------

  /// Waiting and blocked presence are actionable; working or typing presence
  /// is never shown as a status card.
  Widget? _presence() {
    final p = widget.agent?.presence;
    if (p == null ||
        !const {'waiting', 'blocked'}.contains(p.state) ||
        p.detail.isEmpty) {
      return null;
    }
    final color = AppColors.run;
    final state = p.state[0].toUpperCase() + p.state.substring(1);
    final since = p.since == null ? null : _elapsed(p.since!);
    final line = p.detail;
    if (!kMobile) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.of(10)),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Now', style: sans(11, color: AppColors.fg3)),
            const SizedBox(height: 4),
            Text(line,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: sans(12.5, height: 1.4, color: AppColors.fg1)),
          ]),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
        decoration: _cardDecoration(),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            _Dot(color),
            const SizedBox(width: 6),
            Text(state, style: sans(12, color: color)),
            if (since != null) ...[
              const SizedBox(width: 6),
              Text('· $since', style: sans(12, color: color, tabular: true)),
            ],
          ]),
          const SizedBox(height: 5),
          Text(line,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: sans(13, color: AppColors.fg1)),
        ]),
      ),
    );
  }

  // ---- quick links ----------------------------------------------------

  Widget _strip() {
    final cells = <(String, String, VoidCallback)>[
      if (widget.onInbox != null) ('inbox', 'Inbox', widget.onInbox!),
      if (widget.onBoard != null) ('kanban', 'Board', widget.onBoard!),
      if (widget.onMemory != null) ('book', 'Memory', widget.onMemory!),
      if (widget.onTasks != null) ('task', 'Tasks', widget.onTasks!),
    ];
    if (cells.isEmpty) return const SizedBox.shrink();
    final row = <Widget>[];
    for (final c in cells) {
      if (row.isNotEmpty) {
        row.add(Container(width: 1, color: Grouped.hairline));
      }
      row.add(Expanded(
        child: InkWell(
          onTap: c.$3,
          hoverColor: Colors.transparent,
          child: SizedBox(
            height: 54,
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              AppIcon(c.$1, size: 15, color: AppColors.fg3),
              const SizedBox(height: 4),
              Text(c.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(11.5, color: AppColors.fg3)),
            ]),
          ),
        ),
      ));
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        decoration: _cardDecoration(),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: IntrinsicHeight(
            child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: row),
          ),
        ),
      ),
    );
  }

  /// Desktop: the quick links as the outlined "Open" pills.
  Widget _openPills() {
    final cells = <(String, String, VoidCallback)>[
      if (widget.onInbox != null) ('inbox', 'Inbox', widget.onInbox!),
      if (widget.onBoard != null) ('kanban', 'Board', widget.onBoard!),
      if (widget.onMemory != null) ('book', 'Memory', widget.onMemory!),
      if (widget.onTasks != null) ('task', 'Tasks', widget.onTasks!),
      if (widget.onDesk != null && !_mc)
        ('layers', 'Desk work', widget.onDesk!),
    ];
    if (cells.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _sectionHead('Open'),
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, c) {
          const gap = 6.0;
          final cols = c.maxWidth >= 300 ? 3 : 2;
          final w = (c.maxWidth - gap * (cols - 1)) / cols;
          return Wrap(spacing: gap, runSpacing: gap, children: [
            for (final cell in cells)
              SizedBox(
                width: w,
                child: _OpenTile(icon: cell.$1, label: cell.$2, onTap: cell.$3),
              ),
          ]);
        }),
      ]),
    );
  }

  // ---- sections -------------------------------------------------------

  Widget? _onNow() {
    final rows = <Widget>[];
    final live = _tasks
        .where((t) => const {
              TaskStatus.inProgress,
              TaskStatus.inReview,
              TaskStatus.blocked,
            }.contains(t.status))
        .take(4);
    for (final t in live) {
      final step = (t.currentStep ?? '').trim();
      final stuck = t.status == TaskStatus.blocked;
      rows.add(_Row(
        icon: 'task',
        title: t.title,
        dot: stuck ? AppColors.run : AppColors.accent,
        sub: step.isEmpty ? t.status.label : '${t.status.label} · $step',
        chevron: true,
        onTap: () => openTaskDetail(context, widget.client, t.id),
      ));
    }
    if (rows.isEmpty) return null;
    return _Section('On now', meta: '${rows.length}', children: rows);
  }

  Widget? _next() {
    final w = _wake;
    final rows = <Widget>[
      if (w != null && w.enabled)
        _Row(
          icon: 'calendar-clock',
          title: w.title.isNotEmpty ? w.title : w.scheduleText,
          value: w.nextRunAt > 0 ? _nextAt(w.nextRunAt) : null,
        ),
    ];
    if (rows.isEmpty) return null;
    return _Section('Next', children: rows);
  }

  Widget? _cameBack() {
    final done = _tasks.where((t) => t.status == TaskStatus.done).toList()
      ..sort((a, b) => (b.completedAt ?? b.updatedAt)
          .compareTo(a.completedAt ?? a.updatedAt));
    if (done.isEmpty) return null;
    return _Section('Completed', meta: '${done.length}', children: [
      for (final t in done.take(3))
        _Row(
          icon: 'check',
          title: t.title,
          sub: () {
            final at = DateTime.tryParse(t.completedAt ?? t.updatedAt);
            return at == null ? 'Task' : 'Task · ${_dayOf(at.toLocal())}';
          }(),
          onTap: () => openTaskDetail(context, widget.client, t.id),
        ),
    ]);
  }

  // ---- Lead ------------------------------------------------------------

  AgentSettingRow? get _wakesSetting {
    for (final s in widget.settings) {
      if (s.label == 'Automated wakes') return s;
    }
    return null;
  }

  Widget _mcNow() {
    final w = _wake;
    final now = DateTime.now();
    final flight =
        _tasks.where((t) => t.status == TaskStatus.inProgress).length;
    final doneToday = _tasks.where((t) {
      final at = DateTime.tryParse(t.completedAt ?? '')?.toLocal();
      return t.status == TaskStatus.done &&
          at != null &&
          at.year == now.year &&
          at.month == now.month &&
          at.day == now.day;
    }).length;
    final next = w != null && w.enabled && w.nextRunAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(w.nextRunAt * 1000)
        : null;
    final wakes = _wakesSetting;
    final on = w?.enabled ?? false;
    return _Section('Now', children: [
      _Row(
        icon: 'check',
        title: 'Activity',
        sub: '$flight in flight · $doneToday done today',
      ),
      _Row(
        icon: 'calendar-clock',
        title: 'Next wake',
        value: next == null
            ? 'Off'
            : '${_nextAt(w!.nextRunAt)} · ${mcUntil(next)}',
        valueMono: true,
      ),
      _Row(
        icon: 'activity',
        title: 'Automated wakes',
        trailing: SettingsSwitch(value: on, onChanged: (_) => wakes?.onTap()),
        onTap: wakes?.onTap,
      ),
    ]);
  }

  Widget _mcGoTo() {
    final open = _tasks.where((t) => !t.status.isTerminal).length;
    final rows = <(String, String, String?, VoidCallback?)>[
      ('inbox', 'Inbox', null, widget.onInbox),
      ('kanban', 'Board', null, widget.onBoard),
      ('book', 'Memory', null, widget.onMemory),
      ('task', 'Tasks', _tasks.isEmpty ? null : '$open open', widget.onTasks),
    ];
    return _Section('Go to', children: [
      for (final r in rows)
        if (r.$4 != null)
          _Row(
              icon: r.$1,
              title: r.$2,
              value: r.$3,
              valueMono: true,
              chevron: true,
              onTap: r.$4),
    ]);
  }

  String? _resumeOverride;

  String? get _resumeMode {
    if (_resumeOverride != null) return _resumeOverride;
    final id = widget.sessionId;
    if (id == null) return null;
    for (final s in _sessions) {
      if (s.id == id) return s.resumeMode;
    }
    return null;
  }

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
      toast(context, "Couldn't change cold resume: $e", danger: true);
    }
  }

  Widget? _mcSession() {
    if (widget.onModel == null && widget.sessionId == null) return null;
    final profile = (widget.agent?.profile ?? '').trim();
    final mode = _resumeMode;
    return _Section('Session', children: [
      if (widget.onModel != null)
        _Row(
            icon: 'cpu',
            title: 'Model',
            value: profile.isEmpty ? 'Default' : profile,
            chevron: true,
            onTap: widget.onModel),
      if (widget.sessionId != null)
        Builder(
          builder: (bc) => _Row(
              icon: 'repeat',
              title: 'Cold resume',
              value: switch (mode) {
                'lean' => 'Lean',
                'full' => 'Full',
                null => null,
                _ => 'Ask',
              },
              chevron: true,
              onTap: () => _pickResume(bc)),
        ),
    ]);
  }

  Widget _buildMc() {
    final needs = mcNeeds(widget.client, _tasks, _sessions);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 0),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _identity(),
            if (_presence() case final p?) p,
          ]),
        ),
        McNeedsYou(needs: needs, carded: true),
        _mcNow(),
        _mcGoTo(),
        if (_mcSession() case final s?) s,
        _Section('Settings', initiallyOpen: false, children: [
          for (final s in widget.settings)
            _Row(
                icon: s.icon,
                title: s.label,
                sub: s.sub,
                chevron: true,
                onTap: s.onTap),
        ]),
        const SizedBox(height: 20),
      ],
    );
  }

  /// Desktop: no dashboard. The agent's face and state, an actionable
  /// waiting card when there is one, and two quiet ways in: open a tab
  /// (Inbox, Board, Memory, Tasks, Desk work) or its settings.
  Widget _deskEmpty(Widget? presence) {
    final p = widget.agent?.presence;
    final waiting = p != null && const {'waiting', 'blocked'}.contains(p.state);
    final word =
        waiting ? p.state[0].toUpperCase() + p.state.substring(1) : null;
    final since = waiting && p.since != null ? _elapsed(p.since!) : null;
    final hasSettings = widget.settings.isNotEmpty ||
        widget.onNickname != null ||
        widget.onDelete != null;
    return Column(
      key: const ValueKey('agent-panel-empty'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.header != null)
          Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 0),
              child: widget.header!),
        if (presence != null)
          Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: presence),
        SizedBox(height: presence == null ? 104 : 48),
        Semantics(
          label: '${widget.name}, ${widget.sub}',
          container: true,
          child: GestureDetector(
            onLongPress: widget.onHeroLongPress,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AgentMochi(widget.agentId, size: 56),
              const SizedBox(height: 14),
              Text(widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(16, weight: W.title, color: AppColors.fg1)),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text.rich(
                  TextSpan(children: [
                    if (word != null)
                      TextSpan(
                          text: since == null ? word : '$word $since',
                          style: sans(12.5,
                              weight: W.label,
                              color: AppColors.run,
                              tabular: true)),
                    if (word != null && widget.sub.isNotEmpty)
                      const TextSpan(text: '  \u00b7  '),
                    TextSpan(text: widget.sub),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: sans(12.5, color: AppColors.fg3),
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 22),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: Text(
                'Inbox, board, memory and tasks open as tabs beside this one.',
                textAlign: TextAlign.center,
                style: sans(13, color: AppColors.fg3, height: 1.45)),
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Builder(
              builder: (bc) => Btn('Open a tab',
                  key: const ValueKey('agent-panel-open-tab'),
                  icon: 'plus',
                  small: true,
                  variant: BtnVariant.surface,
                  onTap: () => _openMenu(bc)),
            ),
            if (hasSettings)
              Builder(
                builder: (bc) => Btn('Settings',
                    key: const ValueKey('agent-panel-settings'),
                    icon: 'settings',
                    small: true,
                    variant: BtnVariant.ghost,
                    onTap: () => _settingsMenu(bc)),
              ),
          ],
        ),
        const SizedBox(height: 32),
      ],
    );
  }

  Future<void> _openMenu(BuildContext anchor) async {
    final items = <(String, String, String, VoidCallback)>[
      if (widget.onInbox != null) ('inbox', 'inbox', 'Inbox', widget.onInbox!),
      if (widget.onBoard != null)
        ('board', 'kanban', 'Board', widget.onBoard!),
      if (widget.onMemory != null)
        ('memory', 'book', 'Memory', widget.onMemory!),
      if (widget.onTasks != null) ('tasks', 'task', 'Tasks', widget.onTasks!),
      if (widget.onDesk != null && !_mc)
        ('desk', 'layers', 'Desk work', widget.onDesk!),
    ];
    final pick = await showAppMenu<String>(anchor,
        anchor: anchor,
        minWidth: 200,
        items: [
          for (final i in items)
            appMenuItem(value: i.$1, icon: i.$2, label: i.$3),
        ]);
    for (final i in items) {
      if (i.$1 == pick) i.$4();
    }
  }

  Future<void> _settingsMenu(BuildContext anchor) async {
    final rows = widget.settings;
    final pick = await showAppMenu<String>(anchor,
        anchor: anchor,
        minWidth: 220,
        items: [
          for (var i = 0; i < rows.length; i++)
            appMenuItem(value: 's$i', icon: rows[i].icon, label: rows[i].label),
          if (widget.onNickname != null)
            appMenuItem(value: 'nickname', icon: 'edit', label: 'Nickname'),
          if (widget.onDelete != null)
            appMenuItem(
                value: 'delete',
                icon: 'trash',
                label: 'Delete agent',
                danger: true),
        ]);
    if (pick == null) return;
    if (pick == 'nickname') return widget.onNickname?.call();
    if (pick == 'delete') return widget.onDelete?.call();
    final i = int.tryParse(pick.substring(1));
    if (i != null && i < rows.length) rows[i].onTap();
  }

  @override
  Widget build(BuildContext context) {
    if (_mc) return _buildMc();
    final presence = _presence();
    if (!kMobile) return _deskEmpty(presence);
    final sections = [_onNow(), _next(), _cameBack()].whereType<Widget>();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 0),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _identity(),
            if (widget.header != null) ...[
              const SizedBox(height: 12),
              widget.header!,
            ],
            if (presence != null) presence,
            if (kMobile) _strip(),
          ]),
        ),
        for (final s in sections) s,
        if (!kMobile) _openPills(),
        _Section('Settings', initiallyOpen: false, children: [
          for (final s in widget.settings)
            _Row(
                icon: s.icon,
                title: s.label,
                sub: s.sub,
                chevron: true,
                onTap: s.onTap),
        ]),
        const SizedBox(height: 20),
      ],
    );
  }
}

Widget _sectionHead(String label, {String? meta, Widget? trailing}) => SizedBox(
      height: 22,
      child: Row(children: [
        Expanded(
          child: Text(label,
              style: sans(12.5, weight: W.label, color: AppColors.fg2)),
        ),
        if (meta != null)
          Text(meta, style: sans(12, color: AppColors.fg3, tabular: true)),
        if (trailing != null) ...[const SizedBox(width: 6), trailing],
      ]),
    );

/// One quick link on the desktop Overview: icon over label in a quiet tile.
class _OpenTile extends StatefulWidget {
  const _OpenTile(
      {required this.icon, required this.label, required this.onTap});
  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_OpenTile> createState() => _OpenTileState();
}

class _OpenTileState extends State<_OpenTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: Motion.quick,
            height: 58,
            decoration: BoxDecoration(
              color: _hover ? AppColors.surface2 : AppColors.surface1,
              borderRadius: BorderRadius.circular(R.of(10)),
            ),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              AppIcon(widget.icon, size: 16, color: AppColors.fg2),
              const SizedBox(height: 6),
              Text(widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12, weight: W.label, color: AppColors.fg2)),
            ]),
          ),
        ),
      );
}

/// The settings card: faint fill, 1px border, 10px corners.
BoxDecoration _cardDecoration() => BoxDecoration(
      color: Grouped.card,
      border: Border.all(color: Grouped.cardBorder),
      borderRadius: BorderRadius.circular(Grouped.radiusEnd),
    );

class _Dot extends StatelessWidget {
  const _Dot(this.color);
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

/// An accordion section, same chrome as the session panel's `_RailGroup`.
class _Section extends StatefulWidget {
  const _Section(this.label,
      {required this.children, this.meta, this.initiallyOpen = true});
  final String label;
  final String? meta;
  final bool initiallyOpen;
  final List<Widget> children;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  bool get _isOpen => _open[widget.label] ?? widget.initiallyOpen;

  @override
  void initState() {
    super.initState();
    if (!_open.containsKey(widget.label)) {
      SharedPreferences.getInstance().then((p) {
        final v = p.getBool('$_openPref${widget.label}');
        if (v == null || !mounted) return;
        setState(() => _open[widget.label] = v);
      });
    }
  }

  Future<void> _toggle() async {
    final v = !_isOpen;
    setState(() => _open[widget.label] = v);
    final p = await SharedPreferences.getInstance();
    await p.setBool('$_openPref${widget.label}', v);
  }

  Widget _desktop() {
    final open = _isOpen;
    final radius = BorderRadius.circular(R.lg);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggle,
          child: _sectionHead(widget.label,
              meta: widget.meta,
              trailing: DisclosureChevron(
                  open: open, size: 11, color: AppColors.fg3)),
        ),
        Reveal(
          show: open && widget.children.isNotEmpty,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.surface1,
                borderRadius: radius,
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < widget.children.length; i++) ...[
                      if (i > 0) Container(height: 1, color: AppColors.line),
                      widget.children[i],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!kMobile) return _desktop();
    final open = _isOpen;
    final head = InkWell(
      onTap: _toggle,
      hoverColor: Colors.transparent,
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      borderRadius: BorderRadius.circular(R.sm),
      child: SizedBox(
        height: 24,
        child: Row(children: [
          const SizedBox(width: 2),
          Text(widget.label,
              style: sans(12.5, weight: FontWeight.w500, color: AppColors.fg2)),
          if (widget.meta != null) ...[
            const SizedBox(width: 6),
            Text(widget.meta!,
                style: sans(12.5, color: AppColors.fg3, tabular: true)),
          ],
          const Spacer(),
          DisclosureChevron(open: open, size: 12, color: AppColors.fg3),
          const SizedBox(width: 2),
        ]),
      ),
    );
    final rows = <Widget>[];
    for (final c in widget.children) {
      if (rows.isNotEmpty) {
        rows.add(Container(height: 1, color: Grouped.hairline));
      }
      rows.add(c);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          head,
          Reveal(
            show: open && rows.isNotEmpty,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                decoration: _cardDecoration(),
                clipBehavior: Clip.antiAlias,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rows),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    this.sub,
    this.value,
    this.valueMono = false,
    this.dot,
    this.trailing,
    this.chevron = false,
    this.onTap,
  });
  final String icon;
  final String title;
  final String? sub;
  final String? value;
  final bool valueMono;
  final Color? dot;
  final Widget? trailing;
  final bool chevron;
  final VoidCallback? onTap;

  /// Desktop: a tile, the title over its detail, then the value.
  Widget _desktop() {
    final hasSub = sub != null && sub!.isNotEmpty;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        hoverColor: AppColors.hoverPlate,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: hasSub ? 52 : 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(R.of(7)),
                ),
                child: Center(
                  child: dot != null
                      ? _Dot(dot!)
                      : AppIcon(icon, size: 14, color: AppColors.fg2),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              sans(13, weight: W.label, color: AppColors.fg1)),
                      if (hasSub)
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Text(sub!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(12, color: AppColors.fg3)),
                        ),
                    ]),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                Text(value!,
                    style: sans(12, color: AppColors.fg3, tabular: true)),
              ],
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
              if (chevron) ...[
                const SizedBox(width: 6),
                AppIcon('chevron-right', size: 13, color: AppColors.fg3),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!kMobile) return _desktop();
    final hasSub = sub != null && sub!.isNotEmpty;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        hoverColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: hasSub ? 52 : 46),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.fg1.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(R.of(7)),
                ),
                child: AppIcon(icon, size: 15, color: AppColors.fg2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(13,
                              weight: FontWeight.w500, color: AppColors.fg1)),
                      if (hasSub)
                        Row(children: [
                          if (dot != null) ...[
                            _Dot(dot!),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(sub!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sans(12, color: AppColors.fg3)),
                          ),
                        ]),
                    ]),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                Text(value!,
                    style: valueMono
                        ? mono(11.5, color: AppColors.fg3)
                        : sans(12, color: AppColors.fg3, tabular: true)),
              ],
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
              if (chevron) ...[
                const SizedBox(width: 6),
                AppIcon('chevron-right', size: 13, color: AppColors.fg3),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
