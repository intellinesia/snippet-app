import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../desk/desk_tip.dart';
import '../models.dart';
import '../plain_error.dart';
import '../shell_panel.dart';
import '../theme.dart';
import '../widgets.dart';
import '../chat/agent_panel_body.dart' show AgentUnavailable;
import '../desk/desk_list.dart' show DeskRetry;
import '../desk/desk_note.dart';
import '../desk/panels/panel_parts.dart';
import '../desk/reader/reader_header.dart' show ReaderIconButton;
import '../desk_tokens.dart';
import '../chat/agent_panel_body.dart' show AgentPanelMenu;
import '../chat/chat_info.dart' show AgentInfoPanel, AgentPageButton;
import '../platform.dart';
import 'agent_appearance.dart';
import 'agent_profile_panel.dart';
import 'agent_reach_panel.dart';
import 'agent_records.dart';
import 'agent_wake_panel.dart';
import 'lead/widgets/autonomy_panel.dart';
import 'memory_screen.dart';
import 'open_threads_screen.dart';
import 'pane_add_menu.dart' show PaneAddEntry, showPaneAddMenu;
import 'shell_models.dart' show RightTab;
import 'tasks/task_common.dart' show openTaskDetail;
import 'tasks/tasks_panel.dart';
import '../tap_detector.dart';

/// The agent actions that open as right-panel tabs. `desk` opens a session tab
/// and `delete` a confirm.
const agentPanelPages = [
  'inbox',
  'board',
  'memory',
  'wakes',
  'threads',
  'autonomy',
  'reach',
  'tasks',
  'model',
  'nickname',
  'appearance',
];

String _pageTitle(String action) => switch (action) {
      'inbox' => 'Inbox',
      'board' => 'Board',
      'memory' => 'Memory',
      'wakes' => 'Wakes',
      'threads' => 'Open threads',
      'autonomy' => 'Automated wakes',
      'reach' => 'Reach',
      'tasks' => 'Tasks',
      'model' => 'Models and context',
      'nickname' => 'Rename',
      _ => 'Change picture',
    };

Widget _agentTabPage(String title, Widget child, {bool headed = false}) =>
    Builder(
      builder: (context) {
        if (headed || kMobile || !ShellPanelRoot.isRoot(context)) return child;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DeskTabHeader(title: title),
            Expanded(child: child),
          ],
        );
      },
    );

/// One agent action as a right-panel page. Each page loads the agent record
/// itself, so it is never stale when reopened.
ShellPanelRequest agentPanelRequest(
  String action, {
  required DaemonClient client,
  required String agentId,
  required String agentName,
}) =>
    ShellPanelRequest(
      purpose: ShellPanelPurpose.agent,
      id: '$agentId:$action',
      client: client,
      title: _pageTitle(action),
      builder: (ctx, close) {
        final tabRoot = !kMobile && ShellPanelRoot.isRoot(ctx);
        return _agentTabPage(
          _pageTitle(action),
          headed: action == 'memory' || action == 'tasks',
          switch (action) {
            'inbox' =>
              agentRecordsBody(client, agentId, agentName, board: false),
            'board' =>
              agentRecordsBody(client, agentId, agentName, board: true),
            'memory' => MemoryScreen(
                client: client,
                embedded: true,
                onBack: close,
                hideBack: true,
                initialKey: 'agent:$agentId'),
            'wakes' => _WithAgent(
                onBack: close,
                client: client,
                agentId: agentId,
                builder: (a) => SingleChildScrollView(
                    padding: tabRoot
                        ? const EdgeInsets.fromLTRB(24, 8, 24, 24)
                        : EdgeInsets.all(S.s12),
                    child: AgentWakePanel(
                        client: client, owner: agentId, name: agentName)),
              ),
            'threads' =>
              OpenThreadsScreen(client: client, owner: agentId, tab: true),
            'autonomy' => SingleChildScrollView(
                padding: tabRoot
                    ? const EdgeInsets.fromLTRB(16, 8, 16, 24)
                    : const EdgeInsets.fromLTRB(16, 14, 16, 24),
                child: AutonomyPanel(client: client, embedded: true),
              ),
            'reach' => SingleChildScrollView(
                padding: tabRoot
                    ? const EdgeInsets.fromLTRB(24, 8, 24, 24)
                    : const EdgeInsets.fromLTRB(16, 14, 16, 24),
                child: AgentReachPanel(client: client, agentId: agentId)),
            'tasks' => TasksPanel(
                client: client,
                agentIds: {agentId},
                phoneHeader: false,
                onOpenTask: (t) => openTaskDetail(ctx, client, t.id),
              ),
            'model' => _WithAgent(
                onBack: close,
                client: client,
                agentId: agentId,
                builder: (a) => SingleChildScrollView(
                    padding: tabRoot
                        ? const EdgeInsets.fromLTRB(24, 8, 24, 24)
                        : EdgeInsets.all(S.s12),
                    child: AgentProfilePanel(
                        client: client, agent: a, name: agentName)),
              ),
            'nickname' => _WithAgent(
                onBack: close,
                client: client,
                agentId: agentId,
                builder: (a) =>
                    _NicknamePage(client: client, agent: a, onDone: close),
              ),
            _ => SingleChildScrollView(
                padding: tabRoot
                    ? const EdgeInsets.fromLTRB(24, 8, 24, 24)
                    : EdgeInsets.all(S.s8),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: AgentAppearancePicker(
                      client: client, agentId: agentId, onDone: close),
                ),
              ),
          },
        );
      },
    );

class _WithAgent extends StatefulWidget {
  const _WithAgent(
      {required this.client,
      required this.agentId,
      required this.builder,
      required this.onBack});
  final DaemonClient client;
  final String agentId;
  final Widget Function(CoordinationAgent agent) builder;
  final VoidCallback onBack;

  @override
  State<_WithAgent> createState() => _WithAgentState();
}

class _WithAgentState extends State<_WithAgent> {
  CoordinationAgent? _agent;
  bool _failed = false;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    widget.client.coordinationAgents().then((all) {
      if (!mounted) return;
      final a = all.where((x) => x.id == widget.agentId).firstOrNull;
      setState(() {
        _agent = a;
        _failed = _gone = a == null;
      });
    }).catchError((_) {
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = _agent;
    if (a != null) return widget.builder(a);
    if (_gone && !kMobile) return AgentUnavailable(onBack: widget.onBack);
    if (_failed) {
      if (!kMobile) {
        return DeskNote("Couldn't load this agent", null,
            action: DeskRetry(onTap: () {
          setState(() => _failed = false);
          _load();
        }));
      }
      return Center(
          child: Text("Couldn't load this agent", style: TS.ui(AppColors.fg3)));
    }
    return Center(child: DelayedSpinner(size: 16));
  }
}

class _NicknamePage extends StatefulWidget {
  const _NicknamePage(
      {required this.client, required this.agent, required this.onDone});
  final DaemonClient client;
  final CoordinationAgent agent;
  final VoidCallback onDone;

  @override
  State<_NicknamePage> createState() => _NicknamePageState();
}

class _NicknamePageState extends State<_NicknamePage> {
  late final _text = TextEditingController(text: widget.agent.nickname ?? '');
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final next = _text.text.trim();
    if (next == (widget.agent.nickname ?? '')) return widget.onDone();
    setState(() => _saving = true);
    try {
      await widget.client
          .setAgentNickname(widget.agent.id, next.isEmpty ? null : next);
      if (mounted) widget.onDone();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      toast(context, thrownText(e), danger: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final full = widget.agent.fullName.trim().isEmpty
        ? widget.agent.id
        : widget.agent.fullName.trim();
    final phone = kMobile;
    final fs = phone ? 15.0 : 13.0;
    final radius = BorderRadius.circular(R.of(phone ? 12 : 7));
    OutlineInputBorder edge(Color c) => OutlineInputBorder(
        borderRadius: radius, borderSide: BorderSide(color: c));
    final gutter = !phone && ShellPanelRoot.isRoot(context) ? 24.0 : S.s12;
    return Padding(
      padding: phone
          ? EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, S.s16)
          : EdgeInsets.fromLTRB(gutter, S.of(10), gutter, S.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s6),
            child: Text('Nickname', style: sans(12, color: AppColors.fg3)),
          ),
          TextField(
            controller: _text,
            autofocus: true,
            style: sans(fs, color: AppColors.fg1),
            cursorColor: AppColors.accent,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              hintText: full,
              hintStyle: sans(fs, color: AppColors.fg3),
              isDense: true,
              filled: true,
              fillColor: AppColors.surface1,
              contentPadding: EdgeInsets.symmetric(
                  horizontal: phone ? S.of(14) : S.of(10),
                  vertical: phone ? S.of(13) : S.s8),
              border: edge(AppColors.lineStrong),
              enabledBorder: edge(AppColors.lineStrong),
              focusedBorder: edge(AppColors.accent),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(S.s4, S.s6, S.s4, 0),
            child: Text('What it is called here. Leave empty to use $full.',
                style: sans(12, color: AppColors.fg3)),
          ),
          SizedBox(height: S.s16),
          Align(
            alignment: Alignment.centerRight,
            child: AgentPageButton('Save',
                primary: true, expand: phone, onTap: _saving ? null : _save),
          ),
        ],
      ),
    );
  }
}

/// The desktop right panel of an agent tab: the About page, or one page opened
/// from it ([readouts], scoped to this tab).
class AgentSidePanel extends StatefulWidget {
  const AgentSidePanel({
    super.key,
    required this.client,
    this.agent,
    this.onHide,
    required this.agentId,
    required this.agentName,
    required this.onAction,
    this.readouts = const [],
    this.activeReadout,
    this.readoutBody,
    this.onSelectReadout,
    this.onCloseReadout,
    this.onClearReadout,
    this.contextUsed = 0,
    this.contextWindow = 0,
    this.onCompact,
    this.onAutonomy,
    this.sessionId,
    this.onModel,
    this.onOpenSession,
    this.onAllSessions,
  });

  final void Function(SessionInfo s)? onOpenSession;
  final VoidCallback? onAllSessions;

  /// Lead's session, for its model and cold-resume rows.
  final String? sessionId;
  final VoidCallback? onModel;
  final int contextUsed;
  final int contextWindow;
  final VoidCallback? onCompact;
  final VoidCallback? onAutonomy;
  final DaemonClient client;
  final CoordinationAgent? agent;
  final VoidCallback? onHide;
  final String agentId;
  final String agentName;
  final ValueChanged<String> onAction;
  final List<RightTab> readouts;
  final String? activeReadout;
  final Widget Function(RightTab readout)? readoutBody;
  final ValueChanged<RightTab>? onSelectReadout;
  final ValueChanged<RightTab>? onCloseReadout;
  final VoidCallback? onClearReadout;

  @override
  State<AgentSidePanel> createState() => _AgentSidePanelState();
}

class _AgentSidePanelState extends State<AgentSidePanel> {
  final _menu = AgentPanelMenu();
  final _keys = FocusNode(debugLabel: 'agent panel');
  final _stack = PanelStack();

  @override
  void dispose() {
    _keys.dispose();
    _stack.dispose();
    super.dispose();
  }

  RightTab? get _reading =>
      widget.readouts.where((r) => r.key == widget.activeReadout).firstOrNull;

  Widget _seg(String text, bool on, VoidCallback onTap,
      {VoidCallback? onClose}) {
    return Padding(
      padding: EdgeInsets.only(right: S.s2),
      child: Material(
        color: on ? AppColors.tint2 : Colors.transparent,
        borderRadius: BorderRadius.circular(R.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.sm),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                S.of(10), 0, onClose != null ? S.s6 : S.of(10), 0),
            child: SizedBox(
              height: 28,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(text, style: TS.ui(on ? AppColors.fg1 : AppColors.fg3)),
                if (onClose != null) ...[
                  SizedBox(width: S.of(5)),
                  IconName(
                    'Close tab',
                    child: TapDetector(
                      onTap: onClose,
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: EdgeInsets.all(S.s2),
                        child: AppIcon('x', size: 11, color: AppColors.fg3),
                      ),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// What the panel shows, with Back while it is a page under About.
  Widget _head(RightTab? reading) => ListenableBuilder(
        listenable: _stack,
        builder: (context, _) => PanelTitleBar(
          key: const ValueKey('agent-panel-head'),
          title: reading?.label ?? _stack.title ?? 'About',
          actions: reading == null ? _stack.actions : const [],
          onBack: reading == null && _stack.isEmpty ? null : _back,
          onMore: _more,
          onClose: widget.onHide,
        ),
      );

  void _back() {
    final open = _reading;
    if (open == null) {
      _stack.pop?.call();
    } else {
      widget.onCloseReadout?.call(open);
      widget.onClearReadout?.call();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _keys.requestFocus();
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (_reading == null && _stack.isEmpty) return KeyEventResult.ignored;
    _back();
    return KeyEventResult.handled;
  }

  /// What can be done with the agent, then the pages About has no row for.
  void _more(BuildContext ctx) {
    final lead = widget.agentId == 'lead';
    final own = _menu.entries?.call() ?? const <PaneAddEntry>[];
    PaneAddEntry e(String action, String icon, String label) => PaneAddEntry(
        icon: icon,
        label: label,
        checked: _reading?.label == label,
        onTap: () => widget.onAction(action));
    final pages = [
      if (_reading != null) ...[
        if (!lead) e('inbox', 'inbox', 'Inbox'),
        if (!lead) e('board', 'board', 'Board'),
        e('memory', 'memory', 'Memory'),
        e('tasks', 'tasks', 'Tasks'),
      ],
      if (lead)
        e('autonomy', 'activity', 'Automated wakes')
      else
        e('wakes', 'wakes', 'Wakes'),
      if (!lead) e('threads', 'list', 'Open threads'),
      e('reach', 'bell', 'Reach'),
      if (widget.onAllSessions != null)
        PaneAddEntry(
            icon: 'sessions', label: 'Sessions', onTap: widget.onAllSessions!),
    ];
    showPaneAddMenu(ctx,
        title: widget.agentName,
        views: own.isEmpty ? pages : own,
        pages: own.isEmpty ? const [] : pages);
  }

  @override
  Widget build(BuildContext context) {
    final reading = _reading;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!kMobile) _head(reading),
        if (kMobile && widget.readouts.isNotEmpty)
          Container(
            height: 46,
            padding: EdgeInsets.fromLTRB(S.of(10), 0, S.s8, 0),
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                _seg('Info', reading == null, () => widget.onClearReadout?.call()),
                for (final r in widget.readouts)
                  _seg(r.label, r.key == reading?.key,
                      () => widget.onSelectReadout?.call(r),
                      onClose: () => widget.onCloseReadout?.call(r)),
              ]),
            ),
          ),
        Expanded(
          child: reading != null && widget.readoutBody != null
              ? widget.readoutBody!(reading)
              : AgentInfoPanel(
                  key: ValueKey('agent-info-${widget.agentId}'),
                  client: widget.client,
                  agentId: widget.agentId,
                  name: widget.agentName,
                  agent: widget.agent,
                  docked: true,
                  // Lead has no inbox or board of its own.
                  onOpenInbox:
                      widget.agentId == 'lead' ? null : () => widget.onAction('inbox'),
                  onOpenBoard:
                      widget.agentId == 'lead' ? null : () => widget.onAction('board'),
                  onOpenDesk: () => widget.onAction('desk'),
                  onOpenMemory: () => widget.onAction('memory'),
                  onOpenReach: () => widget.onAction('reach'),
                  onOpenTasks: () => widget.onAction('tasks'),
                  onClose: widget.onHide,
                  contextUsed: widget.contextUsed,
                  contextWindow: widget.contextWindow,
                  onCompact: widget.onCompact,
                  onAutonomy: widget.onAutonomy,
                  sessionId: widget.sessionId,
                  onModel: widget.onModel,
                  onOpenSession: widget.onOpenSession,
                  onPage: kMobile ? null : widget.onAction,
                  menu: _menu,
                  stack: kMobile ? null : _stack,
                ),
        ),
      ],
    );
    if (kMobile) return body;
    return Focus(
      focusNode: _keys,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Container(
        decoration: BoxDecoration(
            color: AppColors.surface1,
            border: Border(left: BorderSide(color: AppColors.border2))),
        child: body,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Desktop docked-panel primitives
// ---------------------------------------------------------------------------

/// The page a docked panel lives in. Docked it is flat on the inset panel;
/// in a dialog it keeps the surface1 card.
class PanelCard extends StatelessWidget {
  const PanelCard({super.key, required this.child, this.flat = false});
  final Widget child;
  final bool flat;

  @override
  Widget build(BuildContext context) {
    if (flat) {
      return Align(
        alignment: Alignment.topCenter,
        child: Material(type: MaterialType.transparency, child: child),
      );
    }
    return Padding(
      padding: EdgeInsets.only(top: S.s12, right: S.s8, bottom: S.s12),
      child: Align(
        alignment: Alignment.topCenter,
        child: Material(
          color: AppColors.surface1,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: AppColors.line),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// The bar over a page opened inside a panel: back, its title, its actions.
class PanelBar extends StatelessWidget {
  const PanelBar({
    super.key,
    required this.title,
    this.onBack,
    this.actions = const [],
  });
  final String title;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Row(children: [
            if (onBack != null) ...[
              PanelBarButton('chevron-left', 'Back', onBack),
              const SizedBox(width: 6),
            ] else
              const SizedBox(width: kPanelSide - 12),
            Expanded(
              child: Text(title, style: panelText(weight: FontWeight.w600)),
            ),
            ...actions,
          ]),
        ),
      );
}

class PanelBarButton extends StatelessWidget {
  const PanelBarButton(this.icon, this.tooltip, this.onTap, {super.key});
  final String icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ReaderIconButton(icon,
      size: 30, iconSize: 16, tooltip: tooltip, onTap: onTap);
}

/// Rows of a panel page, lined up on the panel's one left edge. No box.
class PanelGroup extends StatelessWidget {
  const PanelGroup({super.key, required this.children, this.top = 0});
  final List<Widget> children;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(kPanelRowSide, top, kPanelRowSide, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
}

class PanelRadio extends StatelessWidget {
  const PanelRadio({super.key, required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) => Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
              color: on ? AppColors.accent : Desk.switchOutline,
              width: on ? 5.5 : 1.5),
        ),
      );
}

class PanelFootnote extends StatelessWidget {
  const PanelFootnote(this.text, {super.key, this.top = 0});
  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(kPanelSide, top, kPanelSide, 12),
        child: Text(text, style: panelNote()),
      );
}
