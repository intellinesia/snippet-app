import '../plain_error.dart';
import 'agent_messaging.dart' show openAgentThread;
import 'group_messaging.dart' show openGroupThread;
import 'phone_agent_page.dart';
import 'agent_profile_panel.dart' show showAgentProfileSettings;
import 'dart:async';

import '../direct_notifications.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../agent_directory.dart';
import '../api.dart';
import '../crew_status.dart';
import '../desk/desk_frame.dart' show DeskNavLayout;
import '../desk/desk_list.dart';
import '../desk/desk_list_model.dart';
import '../desk/desk_nav.dart';
import '../desk/desk_rail.dart';
import '../desk/desk_seam.dart';
import '../drafts.dart';
import '../models.dart';
import '../pins.dart';
import '../mobile_kit/swipe.dart' show SwipeAction;
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'agents_sidebar_panel.dart';
import 'lead.dart';
import 'settings_overlay.dart' show showSettings;
import 'shell_models.dart';
import 'shell_nav.dart';
import '../page_stack.dart';
import 'agent_view_mode.dart' show activeShellPlace, openAgentTab, openGroupTab;
import '../swr.dart';
import '../quiet.dart' show QuietOfflineBanner;
import 'mobile_home/quiet_home.dart';
import 'agent_attention_navigation.dart';
import 'open_threads_screen.dart';
import '../motion_routes.dart' show AppPageRoute;
import 'mobile_home/quiet_lists.dart';
import 'tasks/tasks_panel.dart' show TasksPanel;
import '../session_quick_send.dart';
import 'artifacts_screen.dart' show ArtifactsScreen, openArtifactsList;
import 'mobile_home/everyone_switcher.dart' show showEveryoneSwitcher;
import '../clock.dart';
export 'sidebar_mobile.dart';
export 'sidebar_tiles.dart' show SidebarBrand;

class Sidebar extends StatefulWidget {
  final List<Instance> instances;
  final Instance? active;
  final DaemonClient? client;
  final String? selectedSessionId;
  final List<SessionInfo>? sessions;
  final bool sessionsLoading;
  final String? sessionsError;
  final VoidCallback onRefreshSessions;
  final VoidCallback onNewSession;
  final ValueChanged<String>? onNewSessionIn;
  final void Function(Instance) onSelectInstance;
  final VoidCallback onOpenLead;
  final ValueChanged<CoordinationAgent>? onOpenAgent;

  /// Desktop: the rail and list's place in the window and their tools.
  final DeskNavHost? desk;

  /// Runs after any destination-level sidebar navigation in the narrow drawer.
  final VoidCallback? onAfterPick;
  final void Function(String id, String title, String? profile) onOpenSession;
  final VoidCallback onAddInstance;
  final void Function(Instance, String) onRenameInstance;
  final void Function(Instance) onRemoveInstance;
  final void Function(String id) onSessionDeleted;
  final Map<String, bool> health;
  final VoidCallback onRefreshHealth;
  final void Function(String action)? onSessionAction;

  /// Phone home destination + its setter. Owned by the shell so that back can
  /// return to Chats; passed down because the phone home IS this widget.
  final MobileHome mobileHome;
  final Widget? mobileTopBar;
  final VoidCallback? onMobileMenu;

  /// The shell's Settings entry; preferred so every opener shares one path.
  final VoidCallback? onOpenSettings;
  final ValueChanged<MobileHome> onMobileHome;

  /// Phone drill-down state + setter. Also shell-owned, for the same reason:
  /// The back handler and the bar's visibility both live up there.
  final CoordinationAgent? agent;
  final ValueChanged<CoordinationAgent?> onAgent;
  final bool listening;
  final int? mcAttention;

  const Sidebar({
    super.key,
    required this.instances,
    required this.active,
    required this.client,
    required this.selectedSessionId,
    required this.sessions,
    required this.sessionsLoading,
    this.sessionsError,
    required this.onRefreshSessions,
    required this.onNewSession,
    this.onNewSessionIn,
    required this.onSelectInstance,
    required this.onOpenLead,
    this.onOpenAgent,
    this.desk,
    this.onAfterPick,
    required this.onOpenSession,
    required this.onAddInstance,
    required this.onRenameInstance,
    required this.onRemoveInstance,
    required this.onSessionDeleted,
    required this.health,
    required this.onRefreshHealth,
    this.onSessionAction,
    required this.mobileHome,
    this.mobileTopBar,
    this.onMobileMenu,
    this.onOpenSettings,
    required this.onMobileHome,
    required this.agent,
    required this.onAgent,
    this.listening = false,
    this.mcAttention,
  });
  @override
  State<Sidebar> createState() => SidebarState();
}

class SidebarState extends State<Sidebar> with SingleTickerProviderStateMixin {
  // The session list now lives in the shell (passed via widget.sessions); the
  // sidebar is presentational, so opening the drawer doesn't refetch.

  final GlobalKey<AgentsSidebarPanelState> _agentsPanelKey =
      GlobalKey<AgentsSidebarPanelState>();

  bool _selecting = false;

  /// The mounted desktop sidebar, for openers elsewhere in the window.
  static SidebarState? _desktop;

  /// Opens `session:`, `agent:` or `group:` items in the current tab.
  static void openItem(String key) {
    final st = _desktop;
    if (st != null && st.mounted) st._openItem(key);
  }

  /// Brings the list up on [filter].
  static void showFilter(DeskFilter filter) {
    final st = _desktop;
    if (st == null || !st.mounted) return;
    st._setDeskFilter(filter);
    st.widget.desk?.onInbox();
  }

  static void showAllSessions() => showFilter(DeskFilter.sessions);

  final Set<String> _selected = {};

  double get _scrollBottomPad => _selecting ? 24.0 : 0.0;

  late MobileHome _currentHome = widget.mobileHome;
  MobileHome? _prevHome;
  // +1 when the new tab sits to the right of the old one.
  int _homeDir = 1;

  static int _tabOrder(MobileHome h) => switch (h) {
        MobileHome.home || MobileHome.agents => 0,
        MobileHome.chats => 1,
        MobileHome.artifacts => 2,
        MobileHome.tasks => 3,
      };
  final Set<MobileHome> _mountedHomes = <MobileHome>{};
  AnimationController? _homeAnimC;
  AnimationController get _homeAnim => _homeAnimC ??= AnimationController(
        vsync: this,
        duration: Motion.fast,
        value: 1.0,
      )..addStatusListener((status) {
          if (status == AnimationStatus.completed &&
              mounted &&
              _prevHome != null) {
            setState(() {
              if (_prevHome == MobileHome.tasks) {
                _mountedHomes.remove(_prevHome);
              }
              _prevHome = null;
            });
          }
        });

  Map<String, String> _profileProviders = const {};
  String? _providersFor;

  Future<void> _loadProviders() async {
    final client = widget.client;
    if (client == null) return;
    final key = '${client.baseUrl}|${widget.sessions?.length}';
    if (_providersFor == key) return;
    _providersFor = key;
    try {
      final cfg = await client.getConfig();
      if (!mounted) return;
      setState(() => _profileProviders = {
            for (final p in cfg.profiles) p.name: p.provider,
          });
    } catch (_) {}
  }

  Swr<List<GroupSummary>>? _heroGroupFeed;
  DaemonClient? _heroGroupClient;
  Swr<List<CoordinationAgent>>? _heroAgentFeed;
  DaemonClient? _heroAgentClient;

  List<CoordinationAgent> get _heroAgents =>
      _heroAgentFeed?.data ?? const <CoordinationAgent>[];
  List<GroupSummary> get _heroGroups =>
      _heroGroupFeed?.data ?? const <GroupSummary>[];

  void _syncHeroAgentFeed() {
    final client = kMobile ? widget.client : null;
    if (!identical(client, _heroAgentClient)) {
      _heroAgentFeed?.dispose();
      _heroAgentClient = client;
      _heroAgentFeed = client == null
          ? null
          : watchCoordinationAgents(client, onChange: () {
              if (mounted) setState(() {});
            });
    }
    if (!identical(client, _heroGroupClient)) {
      _heroGroupFeed?.dispose();
      _heroGroupClient = client;
      _heroGroupFeed = client == null
          ? null
          : Swr<List<GroupSummary>>(
              client: client,
              key: 'groups',
              fetch: client.groups,
              revalidateOn: Swr.coordination,
              onChange: () {
                if (mounted) setState(() {});
              },
            );
    }
  }

  void _loadHeroAgents() {
    // Called from initState/didUpdateWidget: a synchronous revalidate notifies
    // every listener of the shared groups entry mid-build.
    scheduleMicrotask(() {
      if (mounted) unawaited(_heroGroupFeed?.revalidate());
    });
  }

  Future<bool> _decideHero(SessionInfo s, bool approve) async {
    final client = widget.client;
    if (client == null) return false;
    final ok = await quickSend(
      client: client,
      session: s.id,
      action: approve ? const QuickApprove() : const QuickDeny(),
      requestId: approvalRequestId(s.attention),
    );
    if (!mounted) return false;
    if (!ok) {
      toast(context, "Couldn't send the decision", danger: true);
      return false;
    }
    widget.onRefreshSessions();
    return true;
  }

  @override
  void initState() {
    super.initState();
    if (!kMobile) _desktop = this;
    Drafts.instance.addListener(_onDrafts);
    Pins.instance.addListener(_onDrafts);
    _loadProviders();
    _mountedHomes.add(_slot(_currentHome));
    _syncHeroAgentFeed();
    if (kMobile) _loadHeroAgents();
  }

  @override
  void didUpdateWidget(covariant Sidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sessionsError == null && widget.sessions != null) {
      final n = DateTime.now();
      _lastSeen = wallClock(n);
    }
    _syncHeroAgentFeed();
    if (kMobile) _loadHeroAgents();
    if (oldWidget.client != widget.client ||
        (widget.sessions ?? const <SessionInfo>[]).any((s) =>
            (s.profile ?? '').isNotEmpty &&
            !_profileProviders.containsKey(s.profile))) {
      _loadProviders();
    }
    if (oldWidget.mobileHome != widget.mobileHome) {
      if (kMobile) {
        _loadHeroAgents();
        final feed = _heroAgentFeed;
        if (feed != null) unawaited(feed.revalidate().then((_) {}));
      }
      if (_slot(widget.mobileHome) == _slot(_currentHome)) {
        _currentHome = widget.mobileHome;
      } else if (widget.mobileHome != _currentHome) {
        _prevHome = _currentHome;
        _currentHome = widget.mobileHome;
        _mountedHomes.add(_slot(_currentHome));
        // Tabs: a shared-axis slide toward the tab that was picked.
        _homeDir = _tabOrder(_currentHome) >= _tabOrder(_prevHome!) ? 1 : -1;
        _homeAnim.duration = reduceMotion(context) ? Motion.quick : Motion.slow;
        _homeAnim.forward(from: 0.0);
      }
    }
  }

  String? _renamingId;
  final TextEditingController _renameCtl = TextEditingController();
  final FocusNode _renameFocus = FocusNode();

  void _onDrafts() {
    if (mounted) setState(() {});
  }

  String? get _pinHost => widget.client?.baseUrl ?? widget.active?.url;

  bool _isPinnedSession(SessionInfo s) =>
      Pins.instance.isPinned(Pins.session, s.id, host: _pinHost);

  int? _sessionPinnedAt(SessionInfo s) =>
      Pins.instance.pinnedAt(Pins.session, s.id, host: _pinHost);

  /// Whether a chat you are not looking at has unsent text waiting.
  bool _hasDraft(SessionInfo s) {
    final c = widget.client;
    return c != null &&
        s.id != widget.selectedSessionId &&
        Drafts.instance.has(Drafts.keyFor(c.baseUrl, s.id));
  }

  @override
  void dispose() {
    if (identical(_desktop, this)) _desktop = null;
    Drafts.instance.removeListener(_onDrafts);
    Pins.instance.removeListener(_onDrafts);
    _heroAgentFeed?.dispose();
    _heroGroupFeed?.dispose();
    _homeAnimC?.dispose();
    _renameCtl.dispose();
    _renameFocus.dispose();
    super.dispose();
  }

  final Set<String> _deleting = {};
  String? _lastSeen;

  /// The shell keeps the newest 60 sessions. Older ones load once, the
  /// first time the phone list nears its end, and sit under the newest.
  List<SessionInfo>? _older;
  bool _loadingOlder = false;
  bool _olderFailed = false;

  bool get _mayHaveOlder =>
      _older == null && (widget.sessions?.length ?? 0) >= 60;

  Future<void> _loadOlder() async {
    final c = widget.client;
    if (c == null || _loadingOlder || !_mayHaveOlder) return;
    setState(() => _loadingOlder = true);
    try {
      final all = await c.sessions();
      if (mounted && identical(c, widget.client)) setState(() => _older = all);
    } catch (_) {
      _olderFailed = true;
      // A failed page leaves the list as it was; the next scroll tries again.
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  /// The shell only refreshes the newest, so a change to an older session
  /// fetches them again.
  Future<void> _refreshOlder() async {
    final c = widget.client;
    if (kMobile || c == null || _older == null) return;
    try {
      final all = await c.sessions();
      if (mounted && identical(c, widget.client)) setState(() => _older = all);
    } catch (_) {}
  }

  /// The shell's newest rows win; older rows fill in what it doesn't hold.
  List<SessionInfo> _withOlder(List<SessionInfo> newest) {
    final older = _older;
    if (older == null) return newest;
    final have = {for (final s in newest) s.id};
    final oldest = newest.isEmpty
        ? null
        : newest.map((s) => s.lastActive).reduce((a, b) => a < b ? a : b);
    return [
      ...newest,
      for (final s in older)
        if (!have.contains(s.id) &&
            !_deleting.contains(s.id) &&
            (oldest == null || s.lastActive <= oldest))
          s,
    ];
  }

  List<SessionInfo>? get _sessions => _deleting.isEmpty
      ? widget.sessions
      : widget.sessions?.where((s) => !_deleting.contains(s.id)).toList();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final hasClient = widget.client != null;
    final desk = widget.desk;
    if (!kMobile && desk != null) return _deskNav(desk);
    return Container(
      color: !kMobile ? Colors.transparent : AppColors.bg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (kMobile) ...[
          // The bar is a SIBLING of the content, not an overlay: the content
          // gets the remaining height, so nothing hides behind the bar and no
          // scroll-padding hack is needed. It still reads as floating (inset,
          // rounded, raised).
          Expanded(
            child: Stack(clipBehavior: Clip.none, children: [
              _buildMobileHomeStack(hasClient),
            ]),
          ),
        ],
      ]),
    );
  }

  /// Tells the shell when the chosen face has nothing to list. A list that is
  /// still loading, failed or unpaged is not known to be empty.
  void _reportScope(DeskNavHost desk, [AgentsSidebarPanelState? panel]) {
    final face = _deskFace;
    final lead = panel?.leadAgent;
    // Lead has no list of its own: its sessions are hidden and its chat is
    // the page beside, so the list steps aside for it, paged or not.
    final leadFace = lead != null && face == 'agent:${lead.id}';
    final empty = face != null &&
        desk.list == null &&
        desk.place.isEmpty &&
        (leadFace ||
            _deskFilter == DeskFilter.all &&
                widget.sessions != null &&
                widget.sessionsError == null &&
                !_mayHaveOlder &&
                deskFiltered(_deskItems(panel),
                        filter: _deskFilter, only: _deskOnly, face: face)
                    .isEmpty);
    final seam = DeskSeam.instance;
    if (seam.scopeEmpty.value == empty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) seam.scopeEmpty.value = empty;
    });
  }

  Widget _deskNav(DeskNavHost desk) {
    final client = widget.client;
    if (client == null) {
      return DeskNavLayout(
        shape: desk.shape,
        rail: DeskRail(faces: const [], tools: desk.tools),
        list: _toolList(desk) ?? _deskList(desk),
      );
    }
    return AgentsSidebarPanel(
      key: _agentsPanelKey,
      client: client,
      sessions: widget.sessions,
      deskBuilder: (context, panel) => ListenableBuilder(
        listenable: Listenable.merge([
          client.presence,
          directUnread,
          openAgentTab,
          openGroupTab,
          activeShellPlace,
          DeskSeam.instance.toolList,
        ]),
        builder: (context, _) {
          _reportScope(desk, panel);
          return DeskNavLayout(
            shape: desk.shape,
            rail: DeskRail(
              faces: _railFaces(client, panel),
              tools: desk.tools,
              onShowList: desk.shape.listShown > 0 ? null : desk.onShowList,
            ),
            list: _toolList(desk) ?? _deskList(desk, panel),
          );
        },
      ),
    );
  }

  Widget? _toolList(DeskNavHost desk) {
    if (desk.list case final list?) return Builder(builder: list);
    final tool = DeskSeam.instance.toolList.value;
    return tool == null || tool.place != desk.place
        ? null
        : Builder(builder: tool.list);
  }

  DeskFilter _deskFilter = DeskFilter.all;
  DeskSessionsOnly _deskOnly = DeskSessionsOnly.every;

  /// The rail face the list is narrowed to.
  String? _deskFace;

  /// A tab filters within the picked face; only Show all, or the face
  /// itself, lets go of it.
  void _setDeskFilter(DeskFilter filter,
          [DeskSessionsOnly only = DeskSessionsOnly.every]) =>
      setState(() {
        _deskFilter = filter;
        _deskOnly = only;
      });

  /// Everything, with no tab and no face.
  void _showAllDesk() => setState(() {
        _deskFilter = DeskFilter.all;
        _deskOnly = DeskSessionsOnly.every;
        _deskFace = null;
      });

  String? get _openKey {
    if (openGroupTab.value case final id?) return 'group:$id';
    if (openAgentTab.value case final id?) return 'agent:$id';
    final id = widget.selectedSessionId;
    return id == null ? null : 'session:$id';
  }

  /// No face is lit while a tool's page is open.
  String? get _litFace =>
      (widget.desk?.place ?? '').isNotEmpty ? null : _deskFace ?? _openKey;

  List<DeskItem> _deskItems(AgentsSidebarPanelState? panel) {
    final lead = panel?.leadAgent;
    return deskItems(
      sessions: _withOlder(_sessions ?? const <SessionInfo>[]),
      agents: [
        if (lead != null) lead.withLastMessage(panel!.leadLast),
        ...?panel?.agents,
      ],
      groups: panel?.groups ?? const <GroupSummary>[],
      pinnedAt: (item) =>
          item is SessionInfo ? _sessionPinnedAt(item) : panel?.pinnedAt(item),
      unread: directUnread.value,
    );
  }

  Widget _deskList(DeskNavHost desk, [AgentsSidebarPanelState? panel]) {
    final sessions = widget.sessions;
    final renaming = sessions == null || _renamingId == null
        ? null
        : _withOlder(sessions).where((s) => s.id == _renamingId).firstOrNull;
    // The Sessions count is of all of them, so the rest load without a scroll.
    if (_mayHaveOlder && !_olderFailed) scheduleMicrotask(_loadOlder);
    return DeskList(
      items: _deskItems(panel),
      selectedKey: _openKey,
      filter: _deskFilter,
      only: _deskOnly,
      face: _deskFace,
      onFilter: _setDeskFilter,
      onSearch: desk.onSearch,
      onNew: desk.onNew,
      onNewSession: widget.onNewSession,
      onOpen: _openDeskItem,
      onOpenNew: (i) => desk.inNewTab(() => _openDeskItem(i)),
      onMenu: _deskItemMenu,
      onRename: (i) => _beginRename(i.session!),
      onShowAll: _showAllDesk,
      onDecide: _decideAsk,
      onRetry: () {
        widget.onRefreshSessions();
        panel?.refresh();
      },
      offline: widget.sessionsError != null && sessions != null,
      loading: widget.client != null && sessions == null,
      error: sessions == null ? widget.sessionsError : null,
      picking: _selecting
          ? DeskPicking(
              ids: _selected,
              onToggle: _toggleSelected,
              onDone: _exitSelect,
              bar: _selectionBar(mobile: false))
          : null,
      renamingId: renaming?.id,
      renameField:
          renaming == null ? null : _inlineRenameField(renaming, compact: true),
      draftIds: {
        for (final s in sessions ?? const <SessionInfo>[])
          if (_hasDraft(s)) s.id
      },
      onNearEnd: () {
        if (_mayHaveOlder) _loadOlder();
      },
    );
  }

  /// Opens a list entry. A chat's card goes to the very message that asks.
  void _openDeskItem(DeskItem item) {
    final client = widget.client;
    final (agent, ask) = item.attention.firstOrNull ?? (null, null);
    if (client == null || agent == null || ask == null) {
      _openItem(item.key);
      return;
    }
    final choice = widget.desk?.tabChoice() ?? (VoidCallback open) => open();
    void open(SessionInfo s) =>
        choice(() => widget.onOpenSession(s.id, s.title, s.profile));
    void fallback() => choice(() => _openItem(item.key));
    final sessions = widget.sessions ?? const <SessionInfo>[];
    unawaited(item.group == null && item.attention.length > 1
        ? openAgentAttentionList(context, client, agent,
            sessions: sessions, onSession: open, onFallback: fallback)
        : openAgentAttention(context, client, agent, ask,
            sessions: sessions, onSession: open, onFallback: fallback));
  }

  void _toggleDeskPin(DeskItem item) {
    final (kind, id) = switch (item) {
      DeskItem(:final session?) => (Pins.session, session.id),
      DeskItem(:final group?) => (Pins.group, group.id),
      DeskItem(:final agent?) => (Pins.agent, agent.id),
      _ => (null, null),
    };
    if (kind == null || id == null) return;
    unawaited(Pins.instance.toggle(kind, id, host: _pinHost));
  }

  void _deskItemMenu(DeskItem item, Offset point) {
    final panel = _agentsPanelKey.currentState;
    void reply() {
      _openItem(item.key);
      DeskSeam.instance.requestComposerFocus(item.key);
    }

    if (item.session case final s?) {
      _sessionActions(s, position: point, onReply: reply);
    } else if (item.group case final g?) {
      panel?.groupMenu(g, point, onReply: reply);
    } else if (item.agent case final a? when !a.isLead) {
      panel?.agentMenu(a, point, onReply: reply);
    } else if (item.agent != null) {
      unawaited(_leadMenu(item, point, reply));
    }
  }

  /// Lead can be pinned like any chat, but not edited or deleted.
  Future<void> _leadMenu(
      DeskItem item, Offset point, VoidCallback onReply) async {
    final pinned = item.pinnedAt != null;
    final picked = await showAppMenu<String>(context, point: point, items: [
      appMenuItem(value: 'reply', icon: 'desk-reply', label: 'Reply'),
      appMenuItem(
          value: 'pin',
          icon: pinned ? 'pin-off' : 'pin',
          label: pinned ? 'Unpin' : 'Pin'),
    ]);
    if (!mounted) return;
    if (picked == 'reply') onReply();
    if (picked == 'pin') _toggleDeskPin(item);
  }

  Future<bool> _decideAsk(DeskItem item, bool approve) async {
    final client = widget.client;
    final s = item.session;
    if (client == null || s == null) return false;
    final ok = await quickSend(
      client: client,
      session: s.id,
      action: approve ? const QuickApprove() : const QuickDeny(),
      requestId: approvalRequestId(s.attention),
    );
    if (ok && mounted) widget.onRefreshSessions();
    return ok;
  }

  /// Groups first, then Lead, then agents: pinned on top, then by name, so a
  /// face never moves under the pointer.
  List<DeskRailFace> _railFaces(
      DaemonClient client, AgentsSidebarPanelState panel) {
    final lead = panel.leadAgent;
    final agents = [...panel.agents]..sort((a, b) => deskFaceOrder(
        panel.pinnedAt(a), a.humanName, panel.pinnedAt(b), b.humanName));
    final groups = panel.groups
      ..sort((a, b) => deskFaceOrder(
          panel.pinnedAt(a), a.title, panel.pinnedAt(b), b.title));
    final crew = {
      for (final e in deriveCrew([
        if (lead != null) lead,
        ...agents
      ], [
        for (final s in widget.sessions ?? const <SessionInfo>[])
          if (!s.settled) s
      ], presence: client.presence, includeAgentNeedsYou: true))
        e.agent.id: e,
    };
    final everyone = [if (lead != null) lead, ...agents];
    return [
      for (final g in groups)
        DeskRailFace(
          id: 'group:${g.id}',
          name: g.title.trim().isEmpty ? 'Group' : g.title.trim(),
          faces: g.faceIds,
          group: true,
          badge: deskGroupBadge(g, everyone),
          unread: g.unread,
          selected: _litFace == 'group:${g.id}',
          onTap: () => _pickFace('group:${g.id}', () => panel.openGroup(g)),
          onMiddle: () => widget.desk?.inNewTab(() => panel.openGroup(g)),
          onMenu: (p) => panel.groupMenu(g, p),
        ),
      for (final a in everyone)
        DeskRailFace(
          id: 'agent:${a.id}',
          name: a.isLead ? 'Lead' : a.humanName,
          faces: [a.id],
          badge: deskCrewBadge(crew[a.id]),
          unread: directUnread.value[a.id] ?? 0,
          selected: _litFace == 'agent:${a.id}',
          onTap: () => _pickFace('agent:${a.id}', () => _openFace(a)),
          onMiddle: () => widget.desk?.inNewTab(() => _openFace(a)),
          onMenu: a.isLead ? null : (p) => panel.agentMenu(a, p),
        ),
    ];
  }

  void _openItem(String key) {
    final cut = key.indexOf(':');
    if (cut < 0) return;
    final id = key.substring(cut + 1);
    final panel = _agentsPanelKey.currentState;
    switch (key.substring(0, cut)) {
      case 'session':
        final s = _withOlder(widget.sessions ?? const <SessionInfo>[])
            .where((s) => s.id == id)
            .firstOrNull;
        widget.onOpenSession(id, s?.title ?? '', s?.profile);
      case 'agent' when id == 'lead':
        widget.onOpenLead();
      case 'agent':
        final a = panel?.agents.where((a) => a.id == id).firstOrNull;
        if (a != null) widget.onOpenAgent?.call(a);
      case 'group':
        final g = panel?.groups.where((g) => g.id == id).firstOrNull;
        if (g != null) panel!.openGroup(g);
    }
  }

  void _openFace(CoordinationAgent a) =>
      a.isLead ? widget.onOpenLead() : widget.onOpenAgent?.call(a);

  /// A face opens its chat and narrows the list to it. Again, it lets go.
  void _pickFace(String id, VoidCallback open) {
    if (_deskFace == id && _litFace == id && _openKey == id) {
      _showAllDesk();
      return;
    }
    _showAllDesk();
    setState(() => _deskFace = id);
    open();
  }

  /// Full-surface placeholder for a phone destination with no machine.
  ///
  /// Local to the sidebar rather than reusing the shell's `_sidebarUnavailable`:
  /// that one is a `_DesktopShellState` method and is not in scope here.
  Widget _mobileUnavailable(String message) => EmptyState(
        icon: 'server',
        title: 'No machine yet',
        body: message,
        action: Btn('Add machine',
            icon: 'plus', small: true, onTap: widget.onAddInstance),
      );

  /// Sessions and Agents share one pager layer; everything else is its own.
  static MobileHome _slot(MobileHome h) =>
      h == MobileHome.agents ? MobileHome.chats : h;

  Widget _buildMobileHomeStack(bool hasClient) {
    final prev = _prevHome == null ? null : _slot(_prevHome!);
    final curr = _slot(_currentHome);
    final ordered = <MobileHome>[
      for (final h in MobileHome.values)
        if (_mountedHomes.contains(h) && h != prev && h != curr) h,
      if (prev != null && _mountedHomes.contains(prev)) prev,
      if (_mountedHomes.contains(curr)) curr,
    ];
    final bodies = <MobileHome, Widget>{
      for (final h in ordered)
        h: KeyedSubtree(
          key: ValueKey('mobile-${h.name}'),
          child: h == MobileHome.chats
              ? _mobilePair(hasClient)
              : _mobileHomeBody(hasClient, h),
        ),
    };
    final reduced = reduceMotion(context);
    final homes = AnimatedBuilder(
      animation: _homeAnim,
      builder: (context, _) {
        final curved = _homeAnim.value;
        return Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            for (final h in ordered)
              _homeLayer(h,
                  body: bodies[h]!,
                  prev: prev,
                  curr: curr,
                  curved: curved,
                  reduced: reduced),
          ],
        );
      },
    );
    return homes;
  }

  // Fade through with a short drift: the old page is fully gone before the
  // new one starts, so two titles or two composers never show at once, and
  // the new page arrives from the side of the picked tab and settles.
  static const _axisOut = Interval(0.0, 0.3, curve: Easing.standardAccelerate);
  static const _axisIn = Interval(0.3, 1.0, curve: Easing.emphasizedDecelerate);
  static const _axisShift = 20.0;

  Widget _homeLayer(
    MobileHome h, {
    required Widget body,
    required MobileHome? prev,
    required MobileHome curr,
    required double curved,
    required bool reduced,
  }) {
    final active = h == curr || (prev != null && h == prev);
    var dx = 0.0;
    var opacity = 1.0;
    if (active && prev != null) {
      if (reduced) {
        opacity = h == curr ? curved : 1.0 - curved;
      } else if (h == curr) {
        final t = _axisIn.transform(curved);
        opacity = t;
        dx = _homeDir * _axisShift * (1 - t);
      } else {
        final t = _axisOut.transform(curved);
        opacity = 1.0 - t;
        dx = -_homeDir * _axisShift * t;
      }
    }
    return KeyedSubtree(
      key: ValueKey('mobile-layer-${h.name}'),
      child: Offstage(
        offstage: !active,
        child: IgnorePointer(
          ignoring: h != curr,
          child: Transform.translate(
            offset: Offset(dx, 0),
            child: Opacity(
              opacity: opacity.clamp(0.0, 1.0),
              child: RepaintBoundary(child: body),
            ),
          ),
        ),
      ),
    );
  }

  /// The gear on the phone home: Settings opens as an overlay, not a home
  /// (spec S0).
  void _openSettings() {
    final open = widget.onOpenSettings;
    if (open != null) return open();
    final client = widget.client;
    if (client == null) return;
    showSettings(
      context,
      client: client,
      instances: widget.instances,
      active: widget.active,
      onRemove: widget.onRemoveInstance,
      onRename: widget.onRenameInstance,
      onSelect: widget.onSelectInstance,
    );
  }

  /// One scrolling home: Needs you, Agents and Sessions. An open agent
  /// detail covers it.
  Widget _mobilePair(bool hasClient) {
    final client = widget.client;
    final agent = widget.agent;
    final inDetail = widget.mobileHome == MobileHome.agents && agent != null;
    return PhonePageStack(
      // WHY: the shell's route history owns system back for the agent page.
      holdsSystemBack: false,
      onBack: () => widget.onAgent(null),
      base: _selecting
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _mobileHome(client!, MobileHome.chats)),
                _mobileSelectionActions(),
              ],
            )
          : !hasClient
              ? _mobileUnavailable('Add a machine to begin.')
              : _mobileHome(
                  client!,
                  widget.mobileHome == MobileHome.agents
                      ? MobileHome.agents
                      : MobileHome.chats),
      page: inDetail && client != null
          ? KeyedSubtree(
              key: ValueKey('agent-page-${agent.id}'),
              child: Padding(
                padding: EdgeInsets.only(bottom: _scrollBottomPad),
                child: PhoneAgentPage(
                  agent: agent,
                  client: client,
                  onClose: () => widget.onAgent(null),
                ),
              ),
            )
          : null,
    );
  }

  Widget _quietHome(DaemonClient client, List<SessionInfo> list,
          Map<String, int> unread) =>
      QuietHomeScreen(
        key: const ValueKey('quiet-home'),
        unread: unread,
        sessions: list,
        agents: _heroAgents,
        groups: _heroGroups,
        presence: client.presence,
        onOpenGroup: (g) => openGroupThread(context, client: client, group: g),
        onOpenSession: (s) => widget.onOpenSession(s.id, s.title, s.profile),
        onOpenAttention: (agent, _) => unawaited(openAgentAttentionList(
            context, client, agent,
            sessions: list,
            onSession: (s) => widget.onOpenSession(s.id, s.title, s.profile),
            onFallback: () => widget.onAgent(agent))),
        onOpenSessions: () => widget.onMobileHome(MobileHome.chats),
        onSettings: _openSettings,
        onSearch: () => showEveryoneSwitcher(
          context,
          agents: _heroAgents,
          groups: _heroGroups,
          sessions: list,
          onOpenAgent: (a) => widget.onAgent(a),
          onOpenGroup: (g) =>
              openGroupThread(context, client: client, group: g),
          onOpenSession: (s) => widget.onOpenSession(s.id, s.title, s.profile),
        ),
        onNew: widget.onNewSession,
        onNewAgent: () => showCreateAgentDialog(context, client),
        pinHost: client.baseUrl,
        onOpenAgent: widget.onAgent,
        onOpenChat: (a) => openAgentThread(context,
            client: client,
            agentId: a.id,
            agentName: a.displayName,
            initialUnread: unread[a.id]),
        onOpenLead: widget.onOpenLead,
        onAllAgents: () => widget.onMobileHome(MobileHome.agents),
        onOpenThreads: () => Navigator.of(context).push<void>(
            AppPageRoute<void>(
                builder: (ctx) => OpenThreadsScreen(
                    client: client, onBack: () => Navigator.pop(ctx)))),
        openThreadsCount: () => openThreadsActiveCount(client),
        onArtifacts:
            widget.client == null ? null : () => openArtifactsList(context),
        onProfile: (a) => showAgentProfileSettings(context,
            client: client, agent: a, name: a.displayName),
        onDecide: _decideHero,
        agentsLoading: (_heroAgentFeed?.loading ?? false) ||
            (_heroGroupFeed?.loading ?? false),
        agentsError: _heroAgentFeed?.error?.toString(),
        onRetryAgents: () {
          unawaited(refreshCoordinationAgents(client));
          unawaited(_heroGroupFeed?.revalidate(force: true));
        },
        offline: widget.sessionsError == null
            ? null
            : QuietOfflineBanner(
                machine: widget.active?.name ?? 'this machine',
                since: _lastSeen,
                onRetry: widget.onRefreshSessions),
      );

  Widget _mobileHome(DaemonClient client, [MobileHome? place]) {
    final list = [
      for (final s in _sessions ?? const <SessionInfo>[])
        if (!isDedicatedLeadSession(s.id) && !isInboxSessionRow(s)) s,
    ];
    switch (place ?? widget.mobileHome) {
      case MobileHome.home:
        return ValueListenableBuilder<Map<String, int>>(
          valueListenable: directUnread,
          builder: (context, unread, _) => _quietHome(client, list, unread),
        );
      case MobileHome.chats:
        return QuietSessionsScreen(
          key: const ValueKey('quiet-sessions'),
          sessions: [
            for (final s in _withOlder(list))
              if (!isDedicatedLeadSession(s.id) && !isInboxSessionRow(s)) s,
          ],
          hasMore: _mayHaveOlder,
          loadingMore: _loadingOlder,
          onLoadMore: _loadOlder,
          agents: _heroAgents,
          onOpenSession: (s) => widget.onOpenSession(s.id, s.title, s.profile),
          onSessionActions: _sessionActions,
          swipeActions: _sessionSwipeActions,
          onNew: widget.onNewSession,
          selecting: _selecting,
          selected: _selected,
          onToggle: (s) => _toggleSelected(s.id),
          onExitSelect: _exitSelect,
          onSelectAll: (shown) => setState(() {
            _selected.addAll([
              for (final s in shown)
                if (!isDedicatedLeadSession(s.id)) s.id
            ]);
          }),
        );
      default:
        return _agentsHome(client);
    }
  }

  Widget _agentsHome(DaemonClient client) => QuietAgentsScreen(
        key: const ValueKey('quiet-agents'),
        client: client,
        agents: _heroAgents,
        sessions: [
          for (final s in _sessions ?? const <SessionInfo>[])
            if (!isDedicatedLeadSession(s.id) && !isInboxSessionRow(s)) s,
        ],
        onOpenAgent: widget.onAgent,
        onOpenLead: widget.onOpenLead,
        onBack: () => widget.onMobileHome(MobileHome.home),
        onOpenSession: (s) => widget.onOpenSession(s.id, s.title, s.profile),
      );

  /// The phone home body for the destination the bar currently selects.
  ///
  /// Each destination gets the whole surface below the bar. Chats keeps a head
  /// for its title and context controls; Agents and Settings own their own
  /// headers, so they render directly.
  Widget _mobileHomeBody(bool hasClient, [MobileHome? home]) {
    final destination = home ?? widget.mobileHome;
    switch (destination) {
      case MobileHome.home:
      case MobileHome.chats:
        return !hasClient
            ? _mobileUnavailable('Add a machine to begin.')
            : _mobileHome(widget.client!, destination);

      case MobileHome.tasks:
        final client = widget.client;
        if (client == null) {
          return _mobileUnavailable('Add a machine to see its tasks.');
        }
        return TasksPanel(
            key: const ValueKey('phone-tasks'), client: client, tabRoot: true);

      case MobileHome.artifacts:
        final client = widget.client;
        if (client == null) {
          return _mobileUnavailable('Add a machine to see its artifacts.');
        }
        // A tab root on the board: the bar stays, no back.
        return ArtifactsScreen(
            key: const ValueKey('phone-artifacts'),
            client: client,
            tabRoot: true);

      case MobileHome.agents:
        final client = widget.client;
        if (client == null) {
          return _mobileUnavailable('Add a machine to see its agents.');
        }
        // The agent list lives on the home list; this is one agent's detail.
        final agent = widget.agent;
        // The list stays mounted under the detail so coming back is instant.
        return Stack(fit: StackFit.expand, children: [
          Offstage(
            offstage: agent != null,
            child: TickerMode(
              enabled: agent == null,
              child: hasClient
                  ? _mobileHome(client, MobileHome.agents)
                  : _mobileUnavailable('Add a machine to begin.'),
            ),
          ),
          if (agent != null)
            Padding(
              padding: EdgeInsets.only(bottom: _scrollBottomPad),
              child: PhoneAgentPage(
                agent: agent,
                client: client,
                onClose: () => widget.onAgent(null),
              ),
            ),
        ]);
    }
  }

  Future<void> _setSettled(SessionInfo s, bool settle) async {
    final c = widget.client;
    if (c == null) return;
    try {
      if (settle) {
        await c.settleSession(s.id);
      } else {
        await c.unsettleSession(s.id);
      }
      if (!mounted) return;
      toast(context, settle ? 'Settled' : 'Awake');
      widget.onRefreshSessions();
      unawaited(_refreshOlder());
    } catch (e) {
      if (mounted) {
        toast(context, "Couldn't ${settle ? 'settle' : 'wake'}: ${thrownText(e)}",
            danger: true);
      }
    }
  }

  /// A swiped phone row: pin, rename, and delete, which still asks first.
  List<SwipeAction> _sessionSwipeActions(SessionInfo s) {
    if (isDedicatedLeadSession(s.id)) return const [];
    final pinned = _isPinnedSession(s);
    return [
      SwipeAction(pinned ? 'pin-off' : 'pin', pinned ? 'Unpin' : 'Pin',
          () => Pins.instance.toggle(Pins.session, s.id, host: _pinHost),
          key: const ValueKey('swipe-pin')),
      SwipeAction('edit', 'Rename', () => _beginRename(s),
          key: const ValueKey('swipe-rename')),
      SwipeAction('trash', 'Delete', () => _confirmDeleteSessions([s]),
          danger: true, key: const ValueKey('swipe-delete')),
    ];
  }

  // Long-press / right-click a session → pin, rename, settle or delete.
  Future<void> _sessionActions(SessionInfo s,
      {Offset? position, VoidCallback? onReply}) async {
    if (isDedicatedLeadSession(s.id)) return;
    final pinned = _isPinnedSession(s);
    if (!kMobile) {
      final overlay =
          Overlay.of(context).context.findRenderObject() as RenderBox;
      final point = position ?? overlay.size.center(Offset.zero);
      final selected = await showAppMenu<String>(
        context,
        point: point,
        items: [
          if (onReply != null)
            appMenuItem(value: 'reply', icon: 'desk-reply', label: 'Reply'),
          appMenuItem(value: 'tab', icon: 'layers', label: 'Open in new tab'),
          appMenuItem(
              value: 'here', icon: 'layers', label: 'Open in this tab'),
          appMenuItem(value: 'copy', icon: 'copy', label: 'Copy title'),
          const PopupMenuDivider(height: 9),
          appMenuItem(
              value: 'pin',
              icon: pinned ? 'pin-off' : 'pin',
              label: pinned ? 'Unpin' : 'Pin'),
          appMenuItem(value: 'rename', icon: 'edit', label: 'Rename'),
          appMenuItem(value: 'select', icon: 'check', label: 'Select'),
          if (s.settled)
            appMenuItem(value: 'wake', icon: 'play', label: 'Wake')
          else if (!sessionIsActive(s.status))
            appMenuItem(value: 'settle', icon: 'archive', label: 'Settle now'),
          const PopupMenuDivider(height: 9),
          appMenuItem(
              value: 'delete', icon: 'trash', label: 'Delete', danger: true),
        ],
      );
      if (!mounted) return;
      if (selected == 'reply') {
        onReply?.call();
      } else if (selected == 'tab') {
        widget.desk
            ?.inNewTab(() => widget.onOpenSession(s.id, s.title, s.profile));
      } else if (selected == 'here') {
        widget.desk
            ?.inThisTab(() => widget.onOpenSession(s.id, s.title, s.profile));
      } else if (selected == 'copy') {
        await Clipboard.setData(ClipboardData(text: s.title.trim()));
        if (mounted) toast(context, 'Title copied');
      } else if (selected == 'pin') {
        await Pins.instance.toggle(Pins.session, s.id, host: _pinHost);
      } else if (selected == 'select') {
        _enterSelect(seed: s.id);
      } else if (selected == 'settle' || selected == 'wake') {
        await _setSettled(s, selected == 'settle');
      } else if (selected == 'rename') {
        _beginRename(s);
      } else if (selected == 'delete') {
        await _confirmDeleteSessions([s]);
      }
      return;
    }
    final project = lastPathSegment(s.folder);
    showAppSheet(context,
        title: s.title.isEmpty ? '(untitled)' : s.title,
        subtitle: project.isEmpty ? 'Chat' : project,
        child: SheetActions([
          SheetAction(pinned ? 'pin-off' : 'pin', pinned ? 'Unpin' : 'Pin', () {
            Navigator.pop(context);
            Pins.instance.toggle(Pins.session, s.id, host: _pinHost);
          },
              detail: pinned
                  ? 'Remove from the Pinned section'
                  : 'Keep at the top of the list'),
          SheetAction('edit', 'Rename', () {
            Navigator.pop(context);
            _beginRename(s);
          }, detail: 'Change the title'),
          SheetAction('check', 'Select', () {
            Navigator.pop(context);
            _enterSelect(seed: s.id);
          }, detail: 'Pick several to settle or delete'),
          if (s.settled)
            SheetAction('play', 'Wake', () {
              Navigator.pop(context);
              _setSettled(s, false);
            }, detail: 'Bring it back to the list')
          else if (!sessionIsActive(s.status))
            SheetAction('archive', 'Settle', () {
              Navigator.pop(context);
              _setSettled(s, true);
            }, detail: 'Save its memory and park it'),
          SheetAction('trash', 'Delete', () {
            Navigator.pop(context);
            _confirmDeleteSessions([s]);
          }, danger: true, detail: 'Remove this chat and its history'),
        ]));
  }

  void _enterSelect({String? seed}) {
    if (seed != null && isDedicatedLeadSession(seed)) return;
    setState(() {
      _selecting = true;
      _renamingId = null;
      if (seed != null) _selected.add(seed);
    });
  }

  void _exitSelect() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelected(String id) {
    if (isDedicatedLeadSession(id)) return;
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
    });
  }

  /// Rows on screen, the exact set "Select all" acts on: a bulk delete must
  /// never remove a session the user cannot see.
  List<SessionInfo> get _visibleSessions => kMobile
      ? [
          for (final s in _sessions ?? const <SessionInfo>[])
            if (!isDedicatedLeadSession(s.id) && !isInboxSessionRow(s)) s,
        ]
      : [
          for (final i in deskFiltered(_deskItems(_agentsPanelKey.currentState),
              filter: DeskFilter.sessions, only: _deskOnly, face: _deskFace))
            i.session!,
        ];

  bool get _allVisibleSelected {
    final ids = _visibleSessions.map((s) => s.id).toList();
    return ids.isNotEmpty && ids.every(_selected.contains);
  }

  void _toggleSelectAllVisible() {
    final ids = _visibleSessions.map((s) => s.id).toList();
    if (ids.isEmpty) return;
    setState(() {
      if (ids.every(_selected.contains)) {
        for (final id in ids) {
          _selected.remove(id);
        }
      } else {
        _selected.addAll(ids);
      }
      // An emptied selection must not leave the bar up reading "0 selected".
      if (_selected.isEmpty) _selecting = false;
    });
  }

  /// "Select all" / "Unselect all" as a text toggle, not an icon: nothing in the
  /// icon set means "all" unambiguously, and the label also states which way the
  /// next tap goes.
  Widget _selectAllToggle() {
    final all = _allVisibleSelected;
    return TextAction(all ? 'Clear' : 'Select all',
        onTap: _toggleSelectAllVisible);
  }

  /// Desktop: count and Select all on one line, Cancel and Delete below at
  /// equal width, so the destructive action has room and never crowds the count.
  Widget _selectionBar({required bool mobile}) {
    final n = _selected.length;
    if (mobile) {
      return Row(children: [
        IconBtn('x',
            size: M.minTarget,
            iconSize: 18,
            tooltip: 'Cancel',
            onTap: _exitSelect),
        SizedBox(width: S.s4),
        Text(n == 0 ? 'Select chats' : '$n selected', style: TS.sectionTitle()),
        const Spacer(),
        _selectAllToggle(),
        SizedBox(width: S.s4),
        Btn(n == 0 ? 'Delete' : 'Delete $n',
            small: true,
            icon: 'trash',
            variant: BtnVariant.danger,
            disabled: n == 0,
            onTap: _confirmDeleteSelected),
      ]);
    }
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: EdgeInsets.symmetric(horizontal: S.s4),
        child: Row(children: [
          Expanded(
            child: Text(n == 0 ? 'Select chats' : '$n selected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TS.label(AppColors.fg1)),
          ),
          _selectAllToggle(),
        ]),
      ),
      SizedBox(height: S.s8),
      Row(children: [
        Expanded(
          child: Btn('Cancel',
              small: true,
              full: true,
              variant: BtnVariant.secondary,
              onTap: _exitSelect),
        ),
        SizedBox(width: S.s8),
        Expanded(
          child: Btn(n == 0 ? 'Delete' : 'Delete $n',
              small: true,
              full: true,
              icon: 'trash',
              variant: BtnVariant.danger,
              disabled: n == 0,
              onTap: _confirmDeleteSelected),
        ),
      ]),
    ]);
  }

  /// Phone selection's action bar, pinned under the list where the thumb is.
  Widget _mobileSelectionActions() {
    final n = _selected.length;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface1,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: EdgeInsets.fromLTRB(M.gutter, S.s12, M.gutter, S.s12),
      child: Btn(n == 0 ? 'Delete' : 'Delete $n',
          full: true,
          icon: 'trash',
          variant: BtnVariant.danger,
          disabled: n == 0,
          onTap: _confirmDeleteSelected),
    );
  }

  void _beginRename(SessionInfo s) {
    if (isDedicatedLeadSession(s.id)) return;
    _renameCtl.text = s.title;
    _renameCtl.selection =
        TextSelection(baseOffset: 0, extentOffset: _renameCtl.text.length);
    setState(() {
      _selecting = false;
      _selected.clear();
      _renamingId = s.id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _renameFocus.requestFocus();
    });
  }

  Widget _inlineRenameField(SessionInfo s, {required bool compact}) {
    return InlineEditField(
      controller: _renameCtl,
      focusNode: _renameFocus,
      dense: compact,
      hint: 'Chat title',
      onSubmit: () => _commitRename(s),
      onCancel: () => setState(() => _renamingId = null),
    );
  }

  Future<void> _commitRename(SessionInfo s) async {
    if (_renamingId != s.id) return;
    final c = widget.client;
    final title = _renameCtl.text.trim();
    setState(() => _renamingId = null);
    if (c == null || title.isEmpty || title == s.title) return;
    try {
      await c.renameSession(s.id, title);
      widget.onRefreshSessions();
      unawaited(_refreshOlder());
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  Future<void> _confirmDeleteSelected() async {
    final ids = _selected.toList();
    final sessions = _withOlder(widget.sessions ?? const <SessionInfo>[])
        .where((s) => ids.contains(s.id))
        .toList();
    if (sessions.isEmpty) return;
    await _confirmDeleteSessions(sessions);
  }

  Future<void> _confirmDeleteSessions(List<SessionInfo> sessions) async {
    final c = widget.client;
    if (c == null || sessions.isEmpty) return;
    final n = sessions.length;
    final first = sessions.first.title.isEmpty
        ? '(untitled session)'
        : sessions.first.title;
    final body = n == 1
        ? '$first\n\nPermanently removes the conversation. The folder and its files are untouched.'
        : 'Delete $n conversations? Folders and files are untouched.';
    final ok = await confirmAction(
      context,
      title: n == 1 ? 'Delete session?' : 'Delete $n sessions?',
      body: body,
      confirmLabel: n == 1 ? 'Delete' : 'Delete $n',
    );
    if (!ok || !mounted) return;
    final ids = [for (final s in sessions) s.id];
    setState(() => _deleting.addAll(ids));
    _exitSelect();
    final failed = <String>[];
    Object? lastError;
    await Future.wait(ids.map((id) => c.deleteSession(id).then(
          (_) => widget.onSessionDeleted(id),
          onError: (Object e) {
            failed.add(id);
            lastError = e;
          },
        )));
    if (!mounted) return;
    setState(() => _deleting.removeAll(failed));
    if (failed.isNotEmpty) {
      toast(context,
          "Couldn't delete ${failed.length == 1 ? 'a session' : '${failed.length} sessions'}: ${thrownText(lastError!)}",
          danger: true);
    }
    widget.onRefreshSessions();
    unawaited(_refreshOlder());
  }
}
