import 'sidebar.dart' show SidebarBrand, SidebarState;
import 'dart:async';

import '../desk_attention.dart';
import '../needs_you_popover.dart';
import 'agent_attention_navigation.dart';
import '../chat/link_preview.dart' show linkPreviewClient;
import '../chat/chat_header_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../agent_directory.dart';
import '../api.dart';
import 'artifacts_screen.dart' show openArtifactsList;
import 'artifacts_home.dart' show openLeadInTab;
import '../github_models.dart';
import '../swr.dart';
import '../session_status_updates.dart';
import '../session_seen.dart';
import '../command_palette.dart';
import 'session_header.dart' show sessionBarTools, SessionStatusPill;
import '../presence.dart' show PresenceStore;
import 'agent_view_mode.dart';
import '../device_events.dart';
import '../mochi.dart' show sessionAgents;
import '../models.dart';
import '../macos_notch.dart';
import '../notifications.dart';
import '../notification_sync.dart';
import '../notification_inbox.dart';
import '../notification_conversation.dart';
import '../direct_notifications.dart';
import 'tasks/task_common.dart';
import 'tasks/task_detail_screen.dart';
import '../panel.dart';
import '../shell_panel.dart';
import '../platform.dart';
import '../share_inbound.dart';
import '../shells.dart';
import '../text_size.dart';
import '../store.dart';
import '../term.dart' show SessionTermView;
import '../theme.dart';
import '../media_views.dart';
import '../widgets.dart';
import '../crew_widgets.dart' show runCrewAgentAction;
import 'add_instance.dart';
import 'agent_panel.dart';
import 'editor.dart';
import 'files.dart';
import 'git.dart';
import 'inbound_share_picker.dart';
import 'lead.dart';
import 'tasks/task_kanban.dart';
import 'tasks/task_board.dart';
import 'mobile_chrome.dart';
import 'mobile_shell.dart';
import '../motion_routes.dart';
import 'new_session_draft.dart';
import 'new_menu.dart';
import 'agents_sidebar_panel.dart'
    show showCreateAgentDialog, markDirectPreviewsStale;
import 'group_messaging.dart' show createAndOpenGroup;
import '../desktop_pick.dart' show PickedLocalFile;
import 'session.dart';
import 'mission_board_panel.dart';
import 'pull_requests.dart';
import 'session_list_row.dart' show sessionNeedsYou, shellNeedsYouCount;
import 'sessions_inbox.dart' show SessionsFilter;
import '../crew_status.dart' show crewOwner;
import 'artifact_viewer.dart' show SessionDeliverables;
import 'open_threads_screen.dart';
import 'wakes_screen.dart';
import 'workspace_tab.dart';
import 'settings_overlay.dart';
import 'mac_menu_bar.dart';
import 'file_changes.dart' show sessionChangeSteps;
import '../tool_activity.dart' show fileChanges;
import 'pane_add_menu.dart';
import '../composer/desktop_composer.dart' show DeskComposerMeta;
import 'session_rail.dart'
    show
        kSessionRailMinColumn,
        sessionRailFraction,
        sessionRailOuterWidth,
        sessionRailCollapsed,
        sessionRailFloating,
        sessionRailPageRequest,
        setSessionRailCollapsed;
import 'shell_card_tab_strip.dart';
import 'shell_frame.dart';
import 'shell_main_pane.dart';
import 'shell_models.dart';
import 'shell_nav.dart';
import 'shell_pane_view.dart';
import 'shell_rail.dart';
import 'shell_rail_tools.dart';
import 'shell_shortcuts.dart';
import 'sidebar_mode.dart';
import 'shell_sidebar_host.dart';
import 'shell_split_view.dart';
import 'shell_status_bar.dart';
import 'shell_welcome.dart';
import 'shell_window_bar.dart';
import 'usage.dart' show usageProviderTitle;
import '../motion.dart';
import '../app_activity.dart';

export 'inbound_share_picker.dart';
export 'mobile_shell.dart';
export 'settings_panel.dart';
export 'shell_card_tab_strip.dart';
export 'shell_components.dart';
export 'shell_main_pane.dart';
export 'shell_models.dart';
export 'shell_pane_view.dart';
export 'shell_rail_tools.dart';
export 'shell_shortcuts.dart';
export 'shell_sidebar_host.dart';
export 'shell_split_view.dart';
export 'shell_welcome.dart';
export 'shell_window_bar.dart';
export 'sidebar.dart';

part 'desktop_shell_mobile.dart';
part 'desktop_shell_panes.dart';
part 'desktop_shell_tabs.dart';

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key});
  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

typedef _Pane = ShellPane;
typedef _MobileHome = MobileHome;
typedef _ShellTab = ShellTab;
typedef _MacSessionStatus = MacSessionStatus;
typedef _MacSessionControls = MacSessionControls;
typedef _RightTab = RightTab;

class _DesktopShellState extends State<DesktopShell>
    with WidgetsBindingObserver {
  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final InstanceStore _store = InstanceStore();
  List<Instance> _instances = const [];
  Instance? _active;
  DaemonClient? _client;
  final List<_ShellTab> _tabs = [];
  int _activeIndex = -1;
  final PageController _pageController = PageController();
  final ScrollController _stripController = ScrollController();
  final Map<String, GlobalKey> _chipKeys = {};
  final List<String> _tabHistory = [];
  int _tabHistoryPos = -1;
  bool _navigatingHistory = false;

  /// Daemon-wide interactive shells.
  ///
  /// Owns its own socket (`/shells`), so a shell survives switching or closing a
  /// session — which is the whole point of it being global. Its tab list is
  /// mirrored into `_tabs` by `_syncGlobalShellTabs` so shells are ordinary pane
  /// tabs, draggable and closeable like anything else.
  final ShellsController _shells = ShellsController();

  /// The selected MAIN workspace tab — what the window bar highlights and what
  /// the left pane shows when no auxiliary tab is covering it.
  ///
  /// Deliberately main-only: an auxiliary tab (terminal, preview, diff) is a
  /// per-pane choice and must not move the window bar's selection.
  _ShellTab? get _activeTab {
    final i = _activeIndex;
    if (i >= 0 && i < _tabs.length && !_isAuxiliary(_tabs[i])) return _tabs[i];
    final mains = _mainTabs;
    return mains.isEmpty ? null : mains.first;
  }

  String? get _sessionId => _activeTab?.sessionId;

  /// A tab's session run state, for tinting its icon.
  ///
  /// Prefers the live status the session publishes (`_macSessionStatuses`, kept
  /// current by `_setMacSessionStatus`) and falls back to the list's cached
  /// status, so a tab reads correctly even before its session first reports.
  String? _statusForTab(_ShellTab t) {
    final live = _macSessionStatuses[t.key];
    if (live != null) {
      return sessionTabStatus(live.state, live.running);
    }
    for (final s in _sessions ?? const <SessionInfo>[]) {
      if (s.id == t.sessionId) return s.status;
    }
    return null;
  }

  bool _loading = true;
  // Session list lives here (not in the sidebar) so it survives drawer open/close
  // and is shared with the "recent sessions" placeholder.
  List<SessionInfo>? _sessions;
  bool _sessionsLoading = false;
  int _sessionsLoadSerial = 0;
  // Non-null when the last session fetch failed — rendered as an offline/retry
  // state so an unreachable daemon doesn't masquerade as "No chats yet".
  String? _sessionsError;
  bool _drawerOpen = false;

  /// Phone navigation is intentionally not a collapsed desktop drawer. Chats is
  /// a full-screen home, and one active session is its own full-screen reading
  /// surface with a clear return affordance.
  bool _mobileChatsOpen = true;

  /// Which place the phone home is showing.
  ///
  /// Owned by the SHELL, not the sidebar: `_mobileShell`'s back handler must see
  /// it, or pressing back from Settings would exit the app instead of returning
  /// to Chats. Desktop navigates with the sidebar rail, so this is phone-only.
  _MobileHome _mobileHome = homeFirstTab();

  /// Phone drill-down: which agent's detail page is open.
  ///
  /// Lives HERE rather than inside the agent screen because two things
  /// outside it must read it: the back handler (to unwind one level at a
  /// time) and the bar's visibility (to hide itself while drilled down).
  CoordinationAgent? _mobileAgent;

  final List<_MobileRoute> _mobileRouteHistory = [
    _MobileRoute(home: homeFirstTab()),
  ];

  // url → reachable, from a short /health ping (drives the machine status dots).
  final Map<String, bool> _health = {};
  final Map<String, _MacSessionStatus> _macSessionStatuses = {};
  final Map<String, bool> _githubReady = {};
  String _gitTab = 'changes';

  final Map<String, _MacSessionControls> _macSessionControls = {};

  /// Terminals, bridged from each mounted `SessionScreen`.
  ///
  /// The session owns the pty and the ids; the SHELL owns the pane. A terminal
  /// therefore outlives switching sessions — which it must, because you start a
  /// shell and then keep reading the chat.
  final Map<String, TerminalHost> _termHosts = {};

  /// Whether each tab's session currently wants its terminal pane open.
  /// `_termOpen` in the session; the shell honours it but can also minimize
  /// independently without killing the pty.
  final Map<String, bool> _termPaneOpen = {};

  GitStatus? _macGit;
  String _macGitKey = '';

  Revalidator? _sessionsRevalidator;
  Timer? _sessionsTicker;
  bool _appForeground = true;
  bool _sessionsReloadQueued = false;
  StreamSubscription? _eventsSub;
  StreamSubscription<String>? _seenSub;
  final _liveStatus = SessionStatusUpdates();

  /// Which agents are working in each session, as display initials.
  ///
  /// Keyed by session id. Shown inline on the session rows — the phone card and
  /// the desktop sidebar row both render it — so "who is working where" is
  /// answerable without opening anything. Kept separate from [_sessions] so a
  /// coordination failure can never take the session list down with it.
  bool _sidebarGit = false;
  bool _sidebarHidden = false;
  bool _settingsOpen = false;
  bool _paletteOpen = false;

  /// The active chat column's width, so the window strip's panel toggle can
  /// tell docked from floating while the chat draws no pane row.
  final ValueNotifier<double> _chatWidth = ValueNotifier(0);

  /// The user's dragged width; null follows [sidebarWidthFor] the window.
  double? _sidebarWidthPref;
  double get _sidebarWidth =>
      _sidebarWidthPref ??
      sidebarWidthFor(MediaQuery.sizeOf(context).width,
          textScale: desktopTextScale(context));
  List<ShellUsageItem> _usageItems = const [];

  /// Secondary-pane width, dragged by its handle. Width-driven rather than a
  /// flex ratio because a flex ratio cannot be dragged and has no natural size.
  double _paneWidth = kPaneDefaultWidth;

  /// Which contextual sidebar the rail is showing. Purely a shell concern: the
  /// conversation you're reading stays put while this changes.
  ShellSection _section = ShellSection.sessions;

  /// Detail shown in the right pane. Null = pane hidden, so the transcript gets
  /// the full width until something asks for detail — a pane that is always
  /// present would cost space even when nothing needs inspecting.
  /// Tabs open in the secondary pane: session readouts and agent details.
  ///
  /// A LIST, not one exclusive selection. Lanes, Checkpoints, Usage and a named
  /// agent are independent things; keeping one meant closing one to open
  /// another, which is why the rail buttons behaved like radio buttons.
  ///
  /// These share ONE strip and ONE selection with docked `_ShellTab`s — see
  /// `_activeKey`. Rendering them as a separate, mutually-exclusive view is what
  /// made a dropped tab hide the readout that was already there.
  final List<_RightTab> _rightTabs = [];

  /// The user collapsed a pane. Hiding a pane is always a view action and never
  /// destroys anything — a terminal tab lives on in the sidebar, and its pty
  /// stays alive, so re-opening is instant.
  bool _rightCollapsed = false;
  bool _leftCollapsed = false;

  /// The full task list shown over the left pane instead of in a tab. It is
  /// tied to the tab that was active when it opened, so switching tabs closes it.

  /// Terminal tabs the user dismissed from a pane's strip.
  ///
  /// Dismissing a terminal closes only its VIEW. The pty keeps running in the
  /// daemon and the shell stays listed in the Terminals panel, so re-opening is
  /// instant. Without this the chip's close hid the whole PANE the terminal
  /// lived in — conversation included — instead of just the terminal's view.
  final Set<String> _hiddenTabs = {};

  /// Which tab each pane is showing, keyed by pane. Separate from `_activeIndex`
  /// so the two containers keep independent selections.
  final Map<_Pane, String> _activeKey = {};

  /// The pane that was last activated or interacted with.
  _Pane _activePane = _Pane.left;

  /// Root session selected for each inner tab group. A root is always present as
  /// that group's first, locked tab; its files, diffs and terminals reference it
  /// through `_ShellTab.groupSessionKey`.
  final Map<_Pane, String> _groupRootKey = {};

  /// When each session tab was last in view here; outlives list reloads so a
  /// just-viewed tab does not show the unread dot.
  final Map<String, int> _seenLocal = {};

  /// A file opened from a side-pane readout goes to the main pane, next to the
  /// session, not over the readout it was opened from.
  void _openFileFromRightPane(String path, String name) {
    final t = _activeTab;
    if (t == null) return;
    _activePane = _Pane.left;
    _openFileTab(t.client, t.instanceUrl, path, name);
  }

  /// Open an agent's detail as a pane tab, focusing it if already open.
  void _openRightAgent(CoordinationAgent a) {
    if (!kMobile) {
      _openReadoutTab(_RightTab.agent(a));
      return;
    }
    final key = _RightTab.agent(a).key;
    setState(() {
      _rightCollapsed = false;
      final existing = _rightTabs.where((t) => t.key == key).firstOrNull;
      if (existing == null) {
        _rightTabs.add(_RightTab.agent(a));
      } else {
        existing.pane = _Pane.right;
      }
      _activePane = _Pane.right;
      _activeKey[_Pane.right] = key;
    });
  }

  /// Close ONE readout tab. Does not collapse the pane — other tabs may remain,
  /// and even an empty pane stays open so the next rail tap lands somewhere.
  Future<Object?> _openShellPanel(ShellPanelRequest request) {
    _closeDrawer();
    // Desktop has no right pane beside the chat and its panel: panels open as tabs.
    if (!kMobile) {
      if (request.purpose == ShellPanelPurpose.conversation) {
        request.showSide = _showAgentInfo;
        request.toggleSide = _togglePanel;
      }
      final root = _activeTab;
      if (request.purpose == ShellPanelPurpose.agent &&
          root != null &&
          _activeAgent != null) {
        // Agent pages are tabs in that agent's own panel, scoped to its tab.
        final existing =
            _rightTabs.where((t) => t.key == request.key).firstOrNull;
        final tab = existing ??
            _RightTab.request(request, originTabKey: root.key);
        tab
          ..originTabKey = root.key
          ..pane = _Pane.right;
        setState(() {
          if (existing == null) _rightTabs.add(tab);
          _rightCollapsed = false;
          _agentPanelHidden = false;
          _activeKey[_Pane.right] = tab.key;
        });
        return tab.request!.dismissed.future;
      }
      _openReadoutTab(
          _RightTab.request(request, originTabKey: _activeTab?.key));
      return request.dismissed.future;
    }
    final existing = _rightTabs.where((t) => t.key == request.key).firstOrNull;
    final tab =
        existing ?? _RightTab.request(request, originTabKey: _activeTab?.key);
    tab.originTabKey = _activeTab?.key;
    if (existing == null && request.purpose == ShellPanelPurpose.pullRequests) {
      tab.pane = _Pane.left;
    }
    setState(() {
      if (existing == null) _rightTabs.add(tab);
      if (tab.pane == _Pane.right) {
        _rightCollapsed = false;
        _agentPanelHidden = false;
      }
      _activePane = tab.pane;
      _activeKey[tab.pane] = tab.key;
    });
    return tab.request!.dismissed.future;
  }

  void _closeRightTab(String key) {
    if (!mounted) return;
    final shellIndex = _tabs.indexWhere((t) => t.readout?.key == key);
    if (shellIndex >= 0) {
      _closeTab(shellIndex);
      return;
    }
    setState(() {
      for (final tab in _rightTabs.where((t) => t.key == key)) {
        tab.request?.complete();
      }
      _rightTabs.removeWhere((t) => t.key == key);
      for (final pane in _Pane.values) {
        if (_activeKey[pane] != key) continue;
        // Fall back to another readout in the SAME pane, else hand the slot
        // back to that pane's docked tabs (or leave it empty).
        final rest = [
          for (final r in _rightTabs)
            if (r.pane == pane) r,
        ];
        if (rest.isNotEmpty) {
          _activeKey[pane] = rest.last.key;
        } else {
          _activeKey.remove(pane);
        }
      }
    });
  }

  /// The button list at the far right of the navigation band.
  ///
  /// Same shape as the icon strip over the sidebar, per the steer. Carries the
  /// session-scoped actions the removed bottom strip held — but ONLY what the
  /// LHS panels do NOT provide: Git, Files and Terminals have panels of their
  /// own, so repeating them here would be two doors to one room.
  ///
  /// The cluster is inline for EVERY session, including Lead: a "⋯"
  /// that hides four one-tap actions behind a menu is friction, and it made MC
  /// the only session whose controls were not visible.
  ///
  /// What differs is the CONTENT, because MC is not a workspace session. It
  /// orchestrates, so it gets the board and the agents it assigns; the
  /// authoring trio (goal, lanes, checkpoints) belongs to a session that owns a
  /// working tree, and MC's own menus never offered them.
  /// Sections the sidebar strip hides for the ACTIVE session.
  ///
  /// Lead has no working tree — it orchestrates other sessions — so
  /// its Terminal and Git Diff are two buttons that open empty panels. Hiding
  /// them is honest about what MC can do.
  Set<ShellSection> get _hiddenSections =>
      (_activeTab?.isLead ?? false)
          ? const {ShellSection.terminal, ShellSection.git, ShellSection.files}
          : const {ShellSection.terminal, ShellSection.files};

  /// The section actually rendered.
  ///
  /// `_section` is sticky, so switching to Lead while Terminal is
  /// selected would leave a hidden section live — the strip would show no lit
  /// button while the panel below still rendered a terminal MC cannot have. The
  /// clamp falls back to Sessions, which is never hidden.
  ShellSection get _effectiveSection =>
      _hiddenSections.contains(_section) ? ShellSection.sessions : _section;

  /// The info panel opens from the chat header (XO-03); closed by default.
  bool _agentPanelHidden = true;

  CoordinationAgent? _mcAgent;
  List<CoordinationAgent> _coordinationAgents = const [];

  CoordinationAgent? get _activeAgent =>
      _activeTab?.readout?.agent ??
      (!kMobile && _activeTab?.isLead == true ? _mcAgent : null);

  /// The active tab docks an info panel (agent, Lead or group chat).
  bool get _dockedInfo =>
      _activeAgent != null || _activeTab?.readout?.request?.sidePanel != null;

  bool get _panelHidden => _agentPanelHidden;

  void _togglePanel() => setState(() => _agentPanelHidden = !_agentPanelHidden);

  void _showAgentInfo() => setState(() {
        _agentPanelHidden = false;
        _activeKey.remove(_Pane.right);
      });

  void _agentAction(String action) {
    final tab = _activeTab;
    final a = _activeAgent;
    if (tab == null || a == null) return;
    final name = a.humanName;
    if (action == 'delete' && a.id == 'lead') return;
    if (action == 'desk') {
      setAgentWorkView(a.id, true);
    } else if (action == 'delete') {
      runCrewAgentAction(context, 'delete',
          client: tab.client, agent: a, onDeleted: () => _closePaneTab(tab));
    } else if (agentPanelPages.contains(action)) {
      _openShellPanel(agentPanelRequest(action,
          client: tab.client, agentId: a.id, agentName: name));
    }
  }

  Map<String, String> _tabProviders = const {};
  String? _tabProvidersFor;

  Future<void> _loadTabProviders(DaemonClient c) async {
    if (_tabProvidersFor == c.baseUrl) return;
    _tabProvidersFor = c.baseUrl;
    try {
      final cfg = await c.getConfig();
      if (!mounted) return;
      setState(() {
        _tabProviders = {for (final p in cfg.profiles) p.name: p.provider};
      });
    } catch (_) {
      _tabProvidersFor = null;
    }
  }

  List<Widget> _headerTools(_ShellTab t) => buildShellRailTools(
        activeTab: t,
        macSessionStatus: _macSessionStatuses[t.key],
        onSessionAction: _dispatchSessionAction,
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadInstances();
    // Tapping a session notification opens it in-place (consistent with the app),
    // not a separate full-screen route.
    onNotifTap = _onNotif;
    if (!kMobile) {
      openTaskInTab = _openTaskTabById;
      openTasksInTab = _openTasksTab;
      openLeadInTab = _openLeadTab;
      openSessionInTab = (_, id, title) => _openSession(id, title, null);
    }
    _startSessionsTicker();
    if (!kMobile) HardwareKeyboard.instance.addHandler(_handleGlobalShortcuts);
    if (!kMobile) {
      loadSidebarAgentsFirst();
    }
    if (kMobile) ShareInbound.listen(_onInboundShare);
    // Global shells mirror into tabs whenever the daemon reports a change: a
    // reconnect adopts whatever ptys already exist, so live shells never vanish
    // from the strip just because the socket dropped.
    _shells.addListener(_syncGlobalShellTabs);
    _seenSub = sessionSeenPings.listen(_onSessionSeenPing);
  }

  /// A session screen marked this session seen: drop it from Came back now
  /// rather than on the next sessions fetch.
  void _onSessionSeenPing(String id) {
    final sessions = _sessions;
    if (sessions == null || !sessions.any((s) => s.id == id && s.cameBack)) {
      return;
    }
    setState(() {
      _sessions = [
        for (final s in sessions) s.id == id ? s.markSeen() : s,
      ];
    });
  }

  @override
  void dispose() {
    _chatWidth.dispose();
    for (final tab in _rightTabs) {
      tab.request?.complete();
    }
    for (final tab in _tabs) {
      tab.readout?.request?.complete();
    }
    reportVisibleNotificationSession(null, null);
    WidgetsBinding.instance.removeObserver(this);
    if (!kMobile) {
      HardwareKeyboard.instance.removeHandler(_handleGlobalShortcuts);
    }
    _sessionsTicker?.cancel();
    _directDebounce?.cancel();
    _seenSub?.cancel();
    _stopEventsWatch();
    _persistTabsDebounce?.cancel();
    _pageController.dispose();
    _stripController.dispose();
    _shells.removeListener(_syncGlobalShellTabs);
    // Closes the socket only. Never the ptys: a shell outlives this window, which
    // is the entire point of it being daemon-wide.
    _shells.dispose();
    if (onNotifTap == _onNotif) onNotifTap = null;
    openTaskInTab = null;
    openTasksInTab = null;
    openLeadInTab = null;
    openSessionInTab = null;
    if (kMobile) ShareInbound.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    _appForeground = fg;
    reportForeground(fg);
    if (mounted) setState(() {});
    if (fg) {
      _startSessionsTicker();
      _connectEventsWatch();
      if (mounted && !_sessionsLoading) _loadSessions();
    } else {
      _sessionsTicker?.cancel();
      _sessionsTicker = null;
    }
  }

  Timer? _directDebounce;

  void _syncDirect(DaemonClient c) {
    final active = _active;
    if (!mounted || active == null || !identical(c, _client)) return;
    unawaited(syncDirectMessages(active, client: c).catchError((Object _) {}));
  }

  void _startSessionsTicker() {
    _sessionsTicker?.cancel();
    _sessionsTicker = ActivityPoll(const Duration(seconds: 60), (_) {
      if (mounted && _appForeground) _refreshHealth();
    });
  }

  late final _shortcutsHandler = ShellShortcutsHandler(
    onCloseActiveTab: _closeActiveTab,
    onNewSession: _newSessionFlow,
    onActivateRelativeTab: _activateRelativeMainTab,
    onActivateTab: _activateMainTab,
    onOpenActiveFiles: _openActiveFiles,
    onOpenMacGit: _openMacGit,
    onToggleSidebar: _toggleSidebar,
    onOpenCommandPalette: _openCommandPalette,
    onFocusComposer: () =>
        _macSessionControls[_activeTab?.key]?.performAction('focus_composer'),
    onOpenSettings: _openShellSettings,
    onStopRunningTask: () => _macSessionControls[_activeTab?.key]?.stop(),
    onShowShortcuts: _showDesktopShortcuts,
  );

  bool _handleGlobalShortcuts(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _drawerOpen &&
        !settingsOverlayOpen) {
      _scaffoldKey.currentState?.closeDrawer();
      return true;
    }
    // The app behind the Settings modal stays inert; only its toggle passes.
    if (settingsOverlayOpen &&
        event.logicalKey != LogicalKeyboardKey.comma) {
      return false;
    }
    return _shortcutsHandler.handleKeyEvent(event);
  }

  /// Drop every per-tab bookkeeping entry for a tab that is going away.
  ///
  /// Kept in one place so a newly added map cannot be forgotten at the six
  /// teardown sites.
  void _clearTabState(String key) {
    _macSessionStatuses.remove(key);
    _macSessionControls.remove(key);
    _termHosts.remove(key);
    _termPaneOpen.remove(key);
  }

  void _setMacSessionStatus(String key, HarnessState? state, bool running) {
    _macSessionStatuses[key] = _MacSessionStatus(state, running);
    final status = sessionDisplayStatus(state, running);
    String? sessionId;
    for (final t in _tabs) {
      if (t.key == key) {
        sessionId = t.sessionId;
        break;
      }
    }
    if (sessionId != null) _patchSessionStatus(sessionId, status);
    if (mounted) setState(() {});
  }

  /// Record a tab's terminal host so the shell's pane can render it.
  ///
  /// Skips `setState` when nothing actually changed: `SessionScreen` publishes
  /// this on every `alive`/`live` transition, and rebuilding the whole shell to
  /// discover an identical list would be wasted frames.
  void _setTerminalHost(String key, TerminalHost host, bool open) {
    final prev = _termHosts[key];
    final prevTerms = prev?.terms ?? const <TerminalInfo>[];
    final hostTerms = host.terms;
    final changed = prev == null ||
        prevTerms.length != hostTerms.length ||
        host.focus != prev.focus ||
        [_termPaneOpen[key] != open].any((x) => x) ||
        [
          for (var i = 0; i < hostTerms.length; i++)
            prevTerms[i].id != hostTerms[i].id ||
                prevTerms[i].title != hostTerms[i].title ||
                prevTerms[i].alive != hostTerms[i].alive ||
                prevTerms[i].live != hostTerms[i].live,
        ].any((x) => x);

    _termHosts[key] = host;
    _termPaneOpen[key] = open;

    // A terminal is a TAB like anything else: reconcile the strip against the
    // session's live list so a new pty gets a tab and an exited one loses it.
    final tabsChanged = _reconcileTermTabs(key, host);

    if ((changed || tabsChanged) && mounted) setState(() {});
  }

  /// Session terminals live in the session's own dock; drop any tab for one.
  ///
  /// Returns true when the tab list changed, so the caller can repaint.
  bool _reconcileTermTabs(String sessionKey, TerminalHost host) {
    var changed = false;

    final stale = [
      for (final t in _tabs)
        if (t.isTerminal && t.termSessionKey == sessionKey) t,
    ];
    for (final t in stale) {
      final i = _tabs.indexOf(t);
      if (i < 0) continue;
      _tabs.removeAt(i);
      if (_tabs.isEmpty) {
        _activeIndex = -1;
      } else if (_activeIndex >= _tabs.length) {
        _activeIndex = _tabs.length - 1;
      } else if (i < _activeIndex) {
        _activeIndex--;
      }
      changed = true;
    }
    return changed;
  }

  bool _patchSessionStatus(String sessionId, String status) {
    if (sessionId.isEmpty || status.isEmpty) return false;
    _liveStatus.record(sessionId, status);
    final sessions = _sessions;
    if (sessions == null) return false;
    final i = sessions.indexWhere((s) => s.id == sessionId);
    if (i < 0 || sessions[i].status == status) return false;
    _sessions = [
      for (var n = 0; n < sessions.length; n++)
        n == i ? sessions[n].withStatus(status) : sessions[n],
    ];
    return true;
  }

  void _stopEventsWatch() {
    _sessionsRevalidator?.dispose();
    _sessionsRevalidator = null;
    _eventsSub?.cancel();
    _eventsSub = null;
  }

  void _connectEventsWatch() {
    final c = _client;
    MacosNotch.bindClient(c);
    _stopEventsWatch();
    if (c == null) return;
    _sessionsRevalidator = Revalidator(
      client: c,
      on: Swr.sessionStatus,
      debounce: const Duration(seconds: 1),
      onRevalidate: ({required bool force}) {
        if (!mounted || !_appForeground) return;
        if (_sessionsLoading) {
          _sessionsReloadQueued = true;
          return;
        }
        _loadSessions();
      },
    );
    if (_active != null) {
      unawaited(syncNotificationInstance(_active!).catchError((Object _) {}));
      _syncDirect(c);
    }
    _eventsSub = c.deviceEvents.stream.listen((frame) {
      if (!mounted || !identical(c, _client)) return;
      final event = DeviceEvent.decode(frame);
      if (event == null) return;
      final kind = event.kind;
      if (kind == DeviceEventHub.reconnected && _active != null) {
        unawaited(syncNotificationInstance(_active!).catchError((Object _) {}));
        _syncDirect(c);
        return;
      }
      if (isDirectMessageFrame(frame) && _active != null) {
        // A burst of messages settles into one read of the unread counts.
        _directDebounce?.cancel();
        _directDebounce =
            Timer(const Duration(milliseconds: 400), () => _syncDirect(c));
      }
      if (kind == 'ambient_live') {
        return;
      }
      if (kind == 'notification' && _active != null) {
        unawaited(
            receiveLiveNotification(_active!, frame).catchError((Object _) {}));
      }
      if ((kind == 'notification_revoked' || kind == 'message_unsent') &&
          _active != null) {
        unawaited(receiveRevokedNotifications(_active!, frame)
            .catchError((Object _) {}));
      }
      if (isDirectUnsentFrame(frame) && _active != null) {
        final url = _active!.url;
        markDirectPreviewsStale(c.baseUrl, '${frame['thread_id']}');
        unawaited(forgetDirectNotification(url, '${frame['thread_id']}')
            .catchError((Object _) {}));
        _directDebounce?.cancel();
        _directDebounce =
            Timer(const Duration(milliseconds: 400), () => _syncDirect(c));
      }
      if (kind == 'models' || kind == 'config') {
        c.invalidateConfig();
        modelsRevision.value++;
      }
      final session = event.session;
      final status = event.status;
      if (session.isEmpty || status.isEmpty) return;
      if (_patchSessionStatus(session, status) && mounted) setState(() {});
    });
  }

  void _setGithubReady(String key, bool ok) {
    if ((_githubReady[key] ?? false) == ok) return;
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _githubReady[key] = ok);
    });
  }

  void _setMacSessionControls(String key, VoidCallback stop,
      void Function(String action, [String? extra]) performAction) {
    _macSessionControls[key] = _MacSessionControls(stop, performAction);
    if (mounted && _activeTab?.key == key) setState(() {});
  }

  /// Narrow window: the overlay sidebar closes once the shown page changes,
  /// whichever drawer control or row caused it.
  String? _drawerPageKey;
  void _closeDrawerIfPageChanged() {
    final key =
        '${_activePane.name}|${_activeKey[_activePane]}|${_activeTab?.key}';
    final changed = key != _drawerPageKey;
    _drawerPageKey = key;
    if (changed) _closeDrawer();
  }

  void _closeDrawer() {
    if (_drawerOpen) _scaffoldKey.currentState?.closeDrawer();
  }

  void _syncPage() {
    _closeDrawerIfPageChanged();
    _recordTabHistory();
    final currentKey = _activeTab?.key;
    final stale = _rightTabs
        .where((r) =>
            r.originTabKey != null &&
            r.originTabKey != currentKey &&
            // Desktop keeps each screen's panel tabs until that screen closes.
            (kMobile || !_tabs.any((t) => t.key == r.originTabKey)))
        .toList();
    if (stale.isNotEmpty) {
      for (final r in stale) {
        r.request?.complete();
        _rightTabs.remove(r);
        for (final pane in _Pane.values) {
          if (_activeKey[pane] == r.key) _activeKey.remove(pane);
        }
      }
      if (mounted) setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pageController.hasClients && _activeIndex >= 0) {
        _pageController.jumpToPage(_activeIndex);
      }
      _scrollStripToActive();
    });
    _refreshMacGit();
  }

  Future<void> _refreshMacGit() async {
    if (!kMacOS) return;
    final tab = _activeTab;
    final sessionId = tab?.sessionId;
    final key = tab?.key ?? '';
    _macGitKey = key;
    if (sessionId == null || tab == null) {
      if (mounted && _macGit != null) {
        setState(() => _macGit = null);
      }
      return;
    }
    try {
      final status = await tab.client.gitStatus(sessionId);
      if (!mounted || _activeTab?.key != key || _macGitKey != key) return;
      setState(() => _macGit = status.ok ? status : null);
    } catch (_) {
      if (mounted && _activeTab?.key == key && _macGitKey == key) {
        setState(() => _macGit = null);
      }
    }
  }

  String _macRepositoryLabel() {
    final tab = _activeTab;
    if (tab == null) return _active?.label ?? 'Workspace';
    if (tab.isFile) {
      final path = tab.filePath ?? '';
      final slash = path.lastIndexOf('/');
      final parent = slash > 0 ? path.substring(0, slash) : '';
      return lastPathSegment(parent, ifEmpty: 'Workspace');
    }
    final id = tab.sessionId;
    SessionInfo? session;
    if (id != null) {
      for (final candidate in _sessions ?? const <SessionInfo>[]) {
        if (candidate.id == id) {
          session = candidate;
          break;
        }
      }
    }
    final project = lastPathSegment(session?.projectFolder ?? '',
        ifEmpty: _active?.label ?? 'Workspace');
    final branch = session?.branch;
    return session?.inWorktree == true && branch != null
        ? '$project · $branch'
        : project;
  }

  /// The active tab's workspace folder, or null when it cannot be resolved
  /// (no session open, file tab, or the folder is not in the list yet). The
  /// files panel falls back to the daemon home when this is null.
  String? _activeWorkspaceFolder() {
    final id = _activeTab?.sessionId;
    if (id == null) return null;
    for (final candidate in _sessions ?? const <SessionInfo>[]) {
      if (candidate.id == id) {
        final folder = candidate.folder.trim();
        return folder.isEmpty ? null : folder;
      }
    }
    return null;
  }

  Timer? _persistTabsDebounce;

  void _toggleSidebar() {
    setState(() => _sidebarHidden = !_sidebarHidden);
  }

  Future<void> _loadSidebarWidth() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.get(kSidebarWidthPref);
    final width = raw is num ? raw.toDouble() : null;
    if (!mounted || width == null) return;
    _sidebarWidthPref = width.clamp(kSidebarMinWidth, kSidebarMaxWidth);
  }

  void _saveSidebarWidth() {
    final width = _sidebarWidthPref;
    SharedPreferences.getInstance().then((p) => width == null
        ? p.remove(kSidebarWidthPref)
        : p.setDouble(kSidebarWidthPref, width));
  }

  void _resizeSidebar(double delta) {
    setState(() {
      _sidebarWidthPref =
          (_sidebarWidth + delta).clamp(kSidebarMinWidth, kSidebarMaxWidth);
    });
  }

  void _resetSidebarWidth() {
    setState(() => _sidebarWidthPref = null);
    _saveSidebarWidth();
  }

  void _openActiveWorkspace() {
    final tab = _activeTab;
    final id = tab?.sessionId;
    if (tab == null || id == null || tab.isLead) return;
    final ws = _macSessionStatuses[tab.key]?.state?.workspace.trim() ?? '';
    final path = ws.isNotEmpty ? ws : (_activeWorkspaceFolder() ?? '');
    _openWorkspaceTab(tab.client, tab.instanceUrl, id,
        path.isEmpty ? '' : lastPathSegment(path, ifEmpty: path), path);
  }

  void _openActiveFiles() => _dispatchSessionAction('files');

  void _openMacGit() => _dispatchSessionAction('file_changes');

  /// The tab a palette jump into Settings came from, for its back line.
  String? _settingsOrigin(_ShellTab? tab) {
    final t = tab?.title.trim() ?? '';
    return t.isEmpty ? null : t;
  }

  void _openCommandPalette({String query = ''}) {
    if (_paletteOpen) return;
    _closeDrawer();
    final tab = _activeTab;
    final client = _client;
    final url = _active?.url ?? '';
    final sessionId = tab?.sessionId;
    final inSession = tab != null && sessionId != null;
    final mc = tab?.isLead ?? false;
    final state = tab == null ? null : _macSessionStatuses[tab.key]?.state;
    final workspace = state?.workspace ?? '';
    final running =
        tab == null ? false : (_macSessionStatuses[tab.key]?.running ?? false);

    PaletteItem cmd(String id, String icon, String title, VoidCallback run,
            {String shortcut = '',
            List<String> keywords = const [],
            PaletteKind kind = PaletteKind.command,
            String subtitle = ''}) =>
        PaletteItem(
            id: '${kind.name}:$id',
            kind: kind,
            icon: icon,
            title: title,
            subtitle: subtitle,
            shortcut: shortcut,
            keywords: keywords,
            run: run);

    PaletteItem act(String id, String icon, String title,
            {String? extra,
            String shortcut = '',
            List<String> keywords = const []}) =>
        cmd(id, icon, title, () => _dispatchSessionAction(id, extra),
            kind: PaletteKind.session, shortcut: shortcut, keywords: keywords);

    final manual = state?.approvalMode == 'manual';
    final github = tab != null && (_githubReady[tab.key] ?? false);
    final openSessionIds = {
      for (final t in _mainTabs)
        if (t.sessionId != null) t.sessionId!,
    };

    final items = <PaletteItem>[
      if (inSession && running)
        cmd('stop', 'stop', 'Stop the run',
            () => _macSessionControls[tab.key]?.stop(),
            kind: PaletteKind.session, shortcut: '⌘ .'),
      if (inSession && !mc) ...[
        act('compact', 'wrap', 'Compact history',
            keywords: const ['summarise', 'context']),
        if (github)
          act('pull_requests', 'git-branch', 'Pull requests',
              keywords: const ['pr', 'github', 'review', 'merge']),
        act('artifacts', 'clipboard', 'Artifacts & files',
            keywords: const ['deliverables', 'shared']),
        manual
            ? act('approval', 'check-circle', 'Approval: Yolo',
                extra: 'auto', keywords: const ['yolo', 'auto', 'mode'])
            : act('approval', 'shield', 'Approval: ask before changes',
                extra: 'ask', keywords: const ['manual', 'mode']),
        act('file_changes', 'file-diff', 'File changes',
            shortcut: '⌘ ⇧ G',
            keywords: const ['diff', 'git', 'modified', 'commit', 'stage']),
        act('memory', 'brain', 'Chat memory', keywords: const ['remember']),
        act('files', 'folder', 'Browse files',
            shortcut: '⌘ ⇧ E', keywords: const ['explorer', 'file', 'tree']),
        act('shell_new', 'terminal', 'New session shell',
            keywords: const ['terminal']),
      ],
      if (inSession && mc) ...[
        act('autonomy', 'activity', 'Automated wakes', keywords: const [
          'lead',
          'settings',
          'quiet hours',
          'autonomous',
          'wake'
        ]),
        act('compact', 'wrap', 'Compact history'),
        act('memory', 'brain', 'Lead memory'),
      ],
      // This chat: the agent's own pages, as Capy's "This thread" does.
      if (!kMobile && _activeAgent != null && !(tab?.isLead ?? false)) ...[
        for (final (id, icon, label) in const [
          ('inbox', 'inbox', 'Inbox'),
          ('board', 'kanban', 'Board'),
          ('memory', 'book', 'Memory'),
          ('tasks', 'task', 'Tasks'),
        ])
          if (agentPanelPages.contains(id))
            cmd('agent-$id', icon, '${_activeAgent!.humanName}: $label',
                () => _agentAction(id),
                kind: PaletteKind.session,
                keywords: const ['this chat', 'agent']),
      ],
      if (!kMobile && tab != null && _canCloseTab(tab))
        cmd('close-tab', 'x', 'Close this tab', () => _closeTabAt(tab),
            kind: PaletteKind.session,
            shortcut: kMacOS ? '⌘ W' : 'Ctrl+W',
            keywords: const ['close', 'tab', 'this chat']),
      if (inSession && !mc)
        cmd('open-workspace', 'folder', 'Open workspace', _openActiveWorkspace,
            kind: PaletteKind.session,
            keywords: const ['files', 'git', 'diff', 'commit', 'changes']),
      cmd('new-session', 'plus', 'New chat', _newSessionFlow,
          shortcut: kMacOS ? '⌘ N' : 'Ctrl+N',
          keywords: const ['session', 'create', 'new']),
      cmd('open-threads', 'list-checks', 'Open threads', _openThreadsTab,
          keywords: const ['loose ends', 'follow up', 'tracked', 'asked']),
      cmd('lead', 'layers', 'Lead',
          _openLeadTab,
          subtitle: _mcAttentionCount > 0 ? '$_mcAttentionCount need you' : '',
          keywords: const ['lead', 'orchestrator', 'tasks']),
      cmd(
        'toggle-sidebar',
        'sidebar',
        _sidebarHidden ? 'Show left sidebar' : 'Hide left sidebar',
        _toggleSidebar,
        shortcut: kMacOS ? '⌘ B' : 'Ctrl+B',
        keywords: const ['sidebar', 'collapse', 'expand', 'panel', 'left'],
      ),
      for (final (_, rows) in kSettingsGroups)
        for (final r in rows)
          cmd(r.page.name, settingsPageIcon(r.page), 'Settings: ${r.label}',
              () => _openShellSettings(r.page, _settingsOrigin(tab)),
              kind: PaletteKind.setting,
              keywords: settingsPageKeywords(r.page)),
      for (final t in _mainTabs)
        if (t != tab)
          PaletteItem(
            id: 'tab:${t.key}',
            kind: PaletteKind.tab,
            icon: t.isLead ? 'activity' : 'message-text',
            title: t.title.isEmpty ? 'Untitled' : t.title,
            run: () => _activateTabAt(t),
          ),
      for (final s in _sessions ?? const <SessionInfo>[])
        if (!openSessionIds.contains(s.id))
          PaletteItem(
            id: 'chat:${s.id}',
            kind: PaletteKind.chat,
            icon: 'message-text',
            title: s.title.isEmpty ? 'Untitled' : s.title,
            subtitle: s.inWorktree
                ? '${lastPathSegment(s.projectFolder, ifEmpty: s.projectFolder)} · ${s.branch ?? 'worktree'}'
                : lastPathSegment(s.projectFolder, ifEmpty: s.projectFolder),
            run: () => _openSession(s.id, s.title, s.profile),
          ),
      for (final sh in _shells.shells)
        PaletteItem(
          id: 'terminal:${sh.id}',
          kind: PaletteKind.terminal,
          icon: 'terminal',
          title: sh.title,
          keywords: const ['terminal', 'shell'],
          run: () => _focusGlobalShell(sh.id),
        ),
    ];

    final sources = <PaletteSource>[
      if (client != null && inSession && !mc && workspace.isNotEmpty)
        PaletteSource(PaletteKind.file, () async {
          final files = await client.fsFiles(workspace);
          return [
            for (final rel in files)
              PaletteItem(
                id: 'file:$workspace/$rel',
                kind: PaletteKind.file,
                icon: 'file',
                title: lastPathSegment(rel, ifEmpty: rel),
                subtitle: rel.contains('/')
                    ? rel.substring(0, rel.lastIndexOf('/'))
                    : '',
                keywords: [rel],
                run: () => _openFileTab(client, url, '$workspace/$rel',
                    lastPathSegment(rel, ifEmpty: rel)),
              ),
          ];
        }),
      if (client != null && inSession && !mc && github)
        PaletteSource(PaletteKind.pr, () async {
          final status = await client.githubStatus(sessionId);
          if (status == null) return const <PaletteItem>[];
          final prs = await client.githubPrs(sessionId, 'open');
          return [
            for (final pr in prs)
              PaletteItem(
                id: 'pr:$sessionId:${pr.number}',
                kind: PaletteKind.pr,
                icon: 'git-branch',
                title: pr.title,
                subtitle: '#${pr.number} · ${pr.author}',
                keywords: ['${pr.number}', pr.head],
                run: () =>
                    _dispatchSessionAction('pull_requests', '${pr.number}'),
              ),
          ];
        }),
      if (client != null && inSession && !mc)
        PaletteSource(PaletteKind.artifact, () async {
          final list = await client.artifacts(sessionId);
          return [
            for (final a in list)
              PaletteItem(
                id: 'artifact:$sessionId:${a.id}',
                kind: PaletteKind.artifact,
                icon: 'clipboard',
                title: a.title.isEmpty ? a.id : a.title,
                subtitle: a.caption,
                keywords: [a.kind],
                run: () => _dispatchSessionAction('artifact', a.id),
              ),
          ];
        }),
      if (client != null)
        PaletteSource(PaletteKind.task, () async {
          final tasks = await client.tasks();
          return [
            for (final t in tasks)
              PaletteItem(
                id: 'task:${t.id}',
                kind: PaletteKind.task,
                icon: 'task',
                title: t.title,
                subtitle: t.status.label,
                run: () {
                  if (!inSession) _openLeadTab();
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _dispatchSessionAction('task', t.id);
                  });
                },
              ),
          ];
        }),
      if (client != null)
        PaletteSource(PaletteKind.agent, () async {
          final agents = await client.coordinationAgents();
          return [
            for (final a in agents)
              PaletteItem(
                id: 'agent:${a.id}',
                kind: PaletteKind.agent,
                icon: 'agent',
                title: a.humanName,
                subtitle: a.handle.isNotEmpty ? '@${a.handle}' : '',
                keywords: [a.handle],
                run: () => _openRightAgent(a),
              ),
          ];
        }),
    ];

    _paletteOpen = true;
    showCommandPalette(context,
            items: items, sources: sources, initialQuery: query)
        .whenComplete(() => _paletteOpen = false);
  }

  void _showDesktopShortcuts() => showDesktopShortcutsDialog(context);

  void _onNotif(Map<String, dynamic> m) async {
    if (!mounted) return;
    final url = '${m['url']}';
    final sid = '${m['session'] ?? ''}';
    if (url.isEmpty) return;
    // Cold-start taps can race _loadInstances — make sure the list is in before
    // resolving, then resolve the instance (and its token) from the STORE, not
    // the payload. An unknown/removed instance is ignored gracefully instead of
    // crashing the shell on a null _active.
    if (_loading) {
      final items = await _store.load();
      if (!mounted) return;
      if (_instances.isEmpty) _instances = items;
    }
    final name = '${m['name'] ?? ''}';
    String norm(String u) =>
        u.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');
    final resolved =
        _instances.where((i) => norm(i.url) == norm(url)).firstOrNull ??
            _instances
                .where((i) => name.isNotEmpty && i.label == name)
                .firstOrNull ??
            (_instances.length == 1 ? _instances.first : _active);
    if (resolved == null) {
      toast(context, 'That machine is no longer saved.', danger: true);
      return;
    }
    if (_client == null ||
        norm(_client!.baseUrl) != norm(resolved.url) ||
        _client!.token != resolved.token) {
      setState(() {
        _active = resolved;
        _client = DaemonClient(resolved.url, resolved.token);
        _sessions = null;
        _coordinationAgents = const [];
        _mcAgent = null;
        _liveStatus.clear();
      });
      // AFTER setState: setClient notifies, which re-enters via
      // `_syncGlobalShellTabs` -> setState, and calling setState during setState
      // throws. Global shells are per-machine, so they reconnect here.
      _shells.setClient(_client);
      linkPreviewClient = _client;
      _connectEventsWatch();
    }
    final notificationId = m['notification_id'] as String?;
    if (notificationId != null) {
      await (await NotificationInbox.open()).markRead(notificationId);
    }
    if (!mounted) return;
    final destination = m['destination'];
    if (destination is Map && destination['type'] == 'task') {
      await openTaskDetail(context, _client!, '${destination['id']}');
    } else if (destination is Map && destination['type'] == 'conversation') {
      try {
        final opened = await openNotificationConversation(
            context, _client!, '${destination['id']}');
        if (!opened && mounted) {
          toast(
              context, 'This conversation is not available in the human inbox.',
              danger: true);
        }
      } catch (_) {
        if (mounted) {
          toast(context, 'Could not resolve this conversation.', danger: true);
        }
      }
    } else if (sid.isNotEmpty) {
      _openSession(sid, '${m['title'] ?? 'session'}', null,
          fromNotification: true);
    }
    _loadSessions();
  }

  Future<void> _loadInstances() async {
    final items = await _store.load();
    if (!kMobile) await _loadSidebarWidth();
    if (!mounted) return;
    setState(() {
      _instances = items;
      _active ??= items.isNotEmpty ? items.first : null;
      if (_client?.baseUrl != _active?.url) {
        _client =
            _active != null ? DaemonClient(_active!.url, _active!.token) : null;
      }
      _loading = false;
    });
    final client = _client;
    if (client != null) _seedCachedHomeSessions(client);
    // Wire the daemon-wide shell socket on COLD START too. `_selectInstance` and
    // `_onNotif` already do this; skipping it here left the Terminal tab with no
    // `/shells` connection, so a shell created from the sidebar was an optimistic
    // local row with no pty behind it — a black pane with only a caret.
    _shells.setClient(_client);
    linkPreviewClient = _client;
    await _restoreTabs(items);
    _ensurePinnedLead();
    _startOnChats();
    _connectEventsWatch();
    _loadSessions();
    _refreshHealth();
  }

  Future<void> _refreshHealth() async {
    unawaited(_refreshUsage());
    await Future.wait(_instances.map((i) async {
      final ok = await DaemonClient(i.url, i.token).health();
      if (mounted && _health[i.url] != ok) setState(() => _health[i.url] = ok);
    }));
  }

  List<SessionInfo> _shellSessionRows(List<SessionInfo> rows) {
    rows.removeWhere((row) =>
        (isLeadListRow(row) && !isDedicatedLeadSession(row.id)) ||
        isInboxSessionRow(row));
    rows.sort((a, b) {
      final am = isDedicatedLeadSession(a.id);
      final bm = isDedicatedLeadSession(b.id);
      if (am != bm) return am ? -1 : 1;
      return b.lastActive.compareTo(a.lastActive);
    });
    return rows;
  }

  void _noteSessionAgents(List<SessionInfo> rows) {
    for (final x in rows) {
      final a = x.workerAgentId ?? x.agentId;
      if (a != null && a.isNotEmpty) sessionAgents[x.id] = a;
    }
  }

  void _seedCachedHomeSessions(DaemonClient client) {
    final cached = client.cachedHomeSessions();
    if (cached == null) return;
    _shellSessionRows(cached);
    _noteSessionAgents(cached);
    setState(() => _sessions = cached);
  }

  Future<void> _loadSessions() async {
    final serial = ++_sessionsLoadSerial;
    final c = _client;
    if (c == null) {
      setState(() {
        _sessions = <SessionInfo>[];
        _coordinationAgents = const [];
        _mcAgent = null;
      });
      return;
    }
    _loadTabProviders(c);
    final statusRevision = _liveStatus.revision;
    unawaited(c.coordinationAgents().then((all) {
      if (!mounted || !identical(c, _client) || serial != _sessionsLoadSerial) {
        return;
      }
      final mc = all.where((a) => a.id == 'lead').firstOrNull;
      c.swr
          .entry<List<CoordinationAgent>>(coordinationAgentsSwrKey)
          .mutate(all);
      setState(() {
        _coordinationAgents = all;
        _mcAgent = mc;
      });
    }, onError: (_) {}));
    setState(() => _sessionsLoading = true);
    try {
      final s = await c.sessions(limit: 60);
      // A slow response for a PREVIOUS instance must not render under (or route
      // taps to) the one selected since.
      if (!identical(c, _client) || serial != _sessionsLoadSerial) return;
      // Lead stays pinned at the top of the list; leftover titled
      // chats that alias it are still collapsed so it isn't listed twice.
      // Agent inboxes are mailboxes, never human chat sessions.
      _shellSessionRows(s);
      _liveStatus.merge(s, since: statusRevision);
      if (mounted) {
        final profiles = {for (final x in s) x.id: x.profile};
        _noteSessionAgents(s);
        setState(() {
          _sessions = s;
          _sessionsLoading = false;
          _sessionsError = null;
          // Restored tabs can carry a stale or empty profile; the list is current.
          for (final t in _tabs) {
            final p = profiles[t.sessionId];
            if (p != null && p.isNotEmpty) t.profile = p;
          }
        });
      }
      // Decoration only, fired after the list is already on screen. Kept out of
      // the request above so a coordination outage can never blank the list.
    } catch (_) {
      // Unreachable daemon must not masquerade as "No chats yet" — surface it.
      if (identical(c, _client) && serial == _sessionsLoadSerial && mounted) {
        setState(() {
          _sessionsLoading = false;
          _sessionsError =
              'Can\'t reach this machine — check the daemon/tunnel.';
        });
      }
    }
    _runQueuedSessionsReload();
  }

  void _runQueuedSessionsReload() {
    if (!_sessionsReloadQueued) return;
    _sessionsReloadQueued = false;
    scheduleMicrotask(() {
      if (mounted && _appForeground && !_sessionsLoading) _loadSessions();
    });
  }

  // Desktop opens the new-session draft as an in-tab hero (W1/W3/W4); the
  // phone uses the picker flow in `_newSessionFlow`.
  void _openDraftTab([String? folder]) {
    final client = _client;
    final active = _active;
    if (client == null || active == null) return;
    final existing =
        _tabs.indexWhere((t) => t.isDraft && t.instanceUrl == active.url);
    setState(() {
      if (existing >= 0) {
        if (folder != null) _tabs[existing].draftFolder = folder;
        _activeIndex = existing;
      } else {
        _tabs.add(_ShellTab.draft(
            client: client, instanceUrl: active.url, folder: folder));
        _activeIndex = _tabs.length - 1;
      }
      final t = _tabs[_activeIndex];
      _activePane = _Pane.left;
      _groupRootKey[_Pane.left] = t.key;
      _activeKey[_Pane.left] = t.key;
    });
    _persistTabs();
    _syncPage();
  }

  Future<void> _startSheet(DaemonClient c, String folder, WorkspaceMode mode,
      String? profile, String text, List<PickedLocalFile> files) async {
    final id = await c.openSession(folder,
        workspace: mode, profile: profile, newConversation: true);
    _openSession(id, 'New session', profile,
        share: SharedInbound(
          type: files.isEmpty ? 'text' : 'file',
          text: text,
          paths: [for (final f in files) f.path],
          names: [for (final f in files) f.name],
          recordedPaths: {for (final f in files) if (f.voiceNote) f.path},
          send: true,
        ));
    _loadSessions();
  }

  void _showNewMenu(BuildContext anchor) {
    final c = _client;
    if (c == null) return;
    final seen = <String>{};
    final recents = <String>[
      for (final s in _sessions ?? const <SessionInfo>[])
        if (s.projectFolder.isNotEmpty && seen.add(s.projectFolder))
          s.projectFolder,
    ];
    showNewMenu(
      anchor,
      onNewSession: _newSessionFlow,
      onNewAgent: () => showCreateAgentDialog(context, c),
      onNewGroup: () => createAndOpenGroup(context, c),
      onNewShell: _newGlobalShell,
      onNewTask: () => showCreateTask(context, c),
      recentProjects: recents,
      onNewSessionIn: _openDraftTab,
    );
  }

  Future<void> _startDraft(_ShellTab draft, String folder, WorkspaceMode mode,
      String? profile, String text,
      [List<PickedLocalFile> files = const []]) async {
    final c = draft.client;
    final id = await c.openSession(folder,
        workspace: mode, profile: profile, newConversation: true);
    if (!mounted) return;
    setState(() {
      final tab = _ShellTab.session(
          client: c,
          instanceUrl: draft.instanceUrl,
          sessionId: id,
          title: 'New session',
          profile: profile,
          inboundShare: SharedInbound(
            type: files.isEmpty ? 'text' : 'file',
            text: text,
            paths: [for (final f in files) f.path],
            names: [for (final f in files) f.name],
            recordedPaths: {for (final f in files) if (f.voiceNote) f.path},
            send: true,
          ));
      final i = _tabs.indexOf(draft);
      if (i >= 0) {
        _tabs[i] = tab;
        _activeIndex = i;
      } else {
        _tabs.add(tab);
        _activeIndex = _tabs.length - 1;
      }
      _clearTabState(draft.key);
      _activeKey.removeWhere((_, k) => k == draft.key);
      _groupRootKey.removeWhere((_, k) => k == draft.key);
      _groupRootKey[tab.pane] = tab.key;
      _activeKey[tab.pane] = tab.key;
    });
    _persistTabs();
    _syncPage();
    _loadSessions();
  }

  Future<void> _newSessionFlow() async {
    final c = _client;
    final active = _active;
    if (c == null) return;
    if (!kMobile) {
      _openDraftTab();
      return;
    }
    // SE-05: the phone draft page (bar B, one card), not the folder dialog.
    await Navigator.of(context).push<void>(AppPageRoute<void>(
      builder: (page) => NewSessionDraft(
        client: c,
        machineLabel: active?.label ?? '',
        layout: NewSessionLayout.phone,
        onCancel: () => Navigator.of(page).pop(),
        onStart: (folder, workspace, profile, text) async {
          try {
            final id = await c.openSession(folder,
                workspace: workspace, profile: profile, newConversation: true);
            if (page.mounted) Navigator.of(page).pop();
            _openSession(id, 'New session', profile,
                share: SharedInbound(type: 'text', text: text, send: true));
            _loadSessions();
          } catch (e) {
            if (mounted) toast(context, '$e', danger: true);
            rethrow;
          }
        },
        onStartWithFiles: (folder, workspace, profile, text, files) async {
          try {
            final id = await c.openSession(folder,
                workspace: workspace, profile: profile, newConversation: true);
            if (page.mounted) Navigator.of(page).pop();
            _openSession(id, 'New session', profile,
                share: SharedInbound(
                  type: files.isEmpty ? 'text' : 'file',
                  text: text,
                  paths: [for (final f in files) f.path],
                  names: [for (final f in files) f.name],
                  recordedPaths: {for (final f in files) if (f.voiceNote) f.path},
                  send: true,
                ));
            _loadSessions();
          } catch (e) {
            if (mounted) toast(context, '$e', danger: true);
            rethrow;
          }
        },
      ),
    ));
  }

  void _selectInstance(Instance inst) {
    setState(() {
      _active = inst;
      _client = DaemonClient(inst.url, inst.token);
      _sessions = null;
      _coordinationAgents = const [];
      _mcAgent = null;
      _liveStatus.clear();
      _usageItems = const [];
    });
    final client = _client;
    if (client != null) _seedCachedHomeSessions(client);
    // See `_onInboundShare`: must follow the setState block.
    _shells.setClient(_client);
    linkPreviewClient = _client;
    _ensurePinnedLead();
    _startOnChats();
    _connectEventsWatch();
    _loadSessions();
    unawaited(_refreshUsage());
  }

  void _openSession(String id, String title, String? profile,
      {SharedInbound? share, bool fromNotification = false}) {
    if (isLeadTab(sessionId: id, title: title)) {
      _openLeadTab();
      _attachShareToActive(share);
      return;
    }
    // A desk is the agent's Work view, not a tab of its own.
    if (!kMobile && share == null && id.startsWith('inbox-')) {
      _openDesk(id.substring('inbox-'.length),
          orElse: () => _openSessionTab(id, title, profile));
      return;
    }
    _openSessionTab(id, title, profile,
        share: share, fromNotification: fromNotification);
  }

  void _openDesk(String agentId, {required VoidCallback orElse}) {
    final c = _client;
    if (c == null) return orElse();
    c.coordinationAgents().then((all) {
      if (!mounted) return;
      final a = all.where((x) => x.id == agentId).firstOrNull;
      if (a == null) return orElse();
      setAgentWorkView(agentId, true);
      _openRightAgent(a);
    }, onError: (_) {
      if (mounted) orElse();
    });
  }

  void _openSessionTab(String id, String title, String? profile,
      {SharedInbound? share, bool fromNotification = false}) {
    final client = _client;
    final url = _active?.url;
    if (client == null || url == null) return;
    final existing =
        _tabs.indexWhere((t) => t.instanceUrl == url && t.sessionId == id);
    setState(() {
      if (existing >= 0) {
        _tabs[existing].title = title;
        _tabs[existing].profile = profile;
        if (share != null) _tabs[existing].inboundShare = share;
        _activeIndex = existing;
      } else {
        _activeIndex = _placeTab(_ShellTab.session(
            client: client,
            instanceUrl: url,
            sessionId: id,
            title: title,
            profile: profile,
            inboundShare: share));
      }
      final root = _tabs[_activeIndex];
      _groupRootKey[root.pane] = root.key;
      _activeKey[root.pane] = root.key;
      if (kMobile) {
        if (fromNotification) {
          _mobileHome = homeFirstTab();
          _mobileAgent = null;
          _mobileRouteHistory
            ..clear()
            ..add(_MobileRoute(home: _mobileHome));
        }
        _mobileChatsOpen = false;
        _pushMobileRoute(_MobileRoute(
          home: _mobileHome,
          agent: _mobileAgent,
          inSession: true,
          sessionTabIndex: _activeIndex,
        ));
      }
    });
    _persistTabs();
    _syncPage();
  }

  void _onSessionTitle(String sessionId, String title) {
    if (title.trim().isEmpty) return;
    var changed = false;
    for (final t in _tabs) {
      if (t.sessionId == sessionId && t.title != title) {
        t.title = title;
        changed = true;
      }
    }
    final sessions = _sessions;
    if (sessions != null) {
      for (var i = 0; i < sessions.length; i++) {
        if (sessions[i].id == sessionId && sessions[i].title != title) {
          sessions[i] = sessions[i].withTitle(title);
          changed = true;
        }
      }
    }
    if (!changed) return;
    if (mounted) setState(() {});
    _persistTabs();
  }

  void _attachShareToActive(SharedInbound? share) {
    if (share == null) return;
    final i = _activeIndex;
    if (i < 0 || i >= _tabs.length) return;
    setState(() => _tabs[i].inboundShare = share);
  }

  List<_ShellTab> _shareTargets() {
    final url = _active?.url;
    if (url == null) return const [];
    final seen = <String>{};
    final out = <_ShellTab>[];
    for (final t in _tabs) {
      if (t.isFile || t.instanceUrl != url || t.sessionId == null) continue;
      if (!seen.add(t.key)) continue;
      out.add(t);
    }
    return out;
  }

  Future<void> _onInboundShare(SharedInbound share) async {
    if (!mounted || share.isEmpty) return;
    final client = _client;
    if (client == null) {
      if (mounted) toast(context, 'Add a machine first.', danger: true);
      return;
    }
    if (_sessions == null || _sessions!.isEmpty) {
      await _loadSessions();
      if (!mounted) return;
    }
    final cached = List<SessionInfo>.from(_sessions ?? const []);
    final open = _shareTargets();
    final openIds = {
      for (final t in open)
        if (!t.isLead) t.sessionId,
    };
    final rest = cached.where((s) => !openIds.contains(s.id)).toList();
    final picked = await showInboundSharePicker(
      context: context,
      openTabs: open,
      restSessions: rest,
      machineLabel: _active?.label ?? 'this machine',
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    if (picked == 'lead') {
      _openSession('lead', 'Lead', null, share: share);
      return;
    }
    SessionInfo? match;
    for (final s in cached) {
      if (s.id == picked) {
        match = s;
        break;
      }
    }
    _openSession(picked, match?.title ?? 'session', match?.profile,
        share: share);
  }

  Widget _sidebar({VoidCallback? onAfterPick, bool topInset = true}) =>
      ShellSidebarHost(
        desktopFooter: kMobile ? null : _sidebarFooter(),
        effectiveSection: _effectiveSection,
        shells: _shells.shells,
        focusShellId: _shells.focusId,
        activeWorkspaceFolder: _activeWorkspaceFolder(),
        client: _client,
        activeInstance: _active,
        activeTab: _activeTab,
        sidebarGit: _sidebarGit,
        onCloseGit: () => setState(() => _sidebarGit = false),
        onNewTerminal: _newGlobalShell,
        onOpenTerminal: (idx) {
          final s = _shells.shells;
          if (idx >= 0 && idx < s.length) _focusGlobalShell(s[idx].id);
        },
        onCloseTerminal: _closeGlobalShell,
        onOpenRightAgent: _openRightAgent,
        onOpenSession: (id, title, profile) => _openSession(id, title, profile),
        onOpenDiff: (f) {
          final c = _client;
          if (c != null) {
            _openDiffTab(c, _active?.url ?? '', _activeTab?.sessionId ?? '', f);
          }
        },
        onOpenFile: (path, name) {
          final c = _client;
          if (c != null) {
            _openFileTab(c, _active?.url ?? '', path, name);
          }
        },
        gitTab: _gitTab,
        onGitTab: (t) => setState(() => _gitTab = t),
        onOpenPullRequest: (n) => _dispatchSessionAction('pull_requests', '$n'),
        onSection: (s) => _setState(() => _section = s),
        topInset: topInset,
        onAfterPick: onAfterPick,
        instances: _instances,
        selectedSessionId: _sessionId,
        sessions: _sessions,
        sessionsLoading: _sessionsLoading,
        sessionsError: _sessionsError,
        onRefreshSessions: _loadSessions,
        onSessionAction: _dispatchSessionAction,
        onNewSession: _newSessionFlow,
        onNewSessionIn: kMobile ? null : _openDraftTab,
        onSelectInstance: _selectInstance,
        onOpenLead: _openLeadTab,
        onOpenPalette: kMobile ? null : _openCommandPalette,
        onOpenTasks: kMobile ? null : _openTasksTab,
        onOpenPullRequests: kMobile ? null : _openPullRequestsTile,
        onOpenArtifacts: kMobile ? null : _openArtifactsTile,
        onOpenWakes: kMobile ? null : _openWakesTile,
        onAddInstance: _addInstanceFlow,
        onRenameInstance: _renameInstance,
        onRemoveInstance: _removeInstance,
        onSessionDeleted: _onSessionDeleted,
        health: _health,
        onRefreshHealth: _refreshHealth,
        mobileHome: _mobileHome,
        onMobileMenu: kMobile ? _openMobileMenu : null,
        onOpenSettings: _openShellSettings,
        onMobileHome: (h) => setState(() {
          _mobileHome = h;
          _mobileAgent = null;
          _pushMobileRoute(_MobileRoute(home: h));
        }),
        mobileAgent: _mobileAgent,
        onMobileAgent: (a) {
          if (a == null) {
            _handleMobileBack();
          } else {
            _openMobileAgent(a);
          }
        },
      );

  void _onSessionDeleted(String id) {
    if (isDedicatedLeadSession(id)) return;
    final i = _tabs.indexWhere((t) => t.sessionId == id);
    if (i >= 0) _closeTab(i);
    _loadSessions();
  }

  Future<void> _deleteActiveSession() async {
    final t = _activeTab;
    final c = _client;
    final id = t?.sessionId;
    if (t == null || c == null || id == null) return;
    final name = t.title.isEmpty ? '(untitled session)' : t.title;
    final ok = await confirmAction(
      context,
      title: 'Delete session?',
      body:
          '$name\n\nPermanently removes the conversation. The folder and its files are untouched.',
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    try {
      await c.deleteSession(id);
      if (mounted) _onSessionDeleted(id);
    } catch (e) {
      if (mounted) toast(context, "Couldn't delete: $e", danger: true);
    }
  }

  void _dispatchSessionAction(String action, [String? extra]) {
    if (action == 'delete') {
      _deleteActiveSession();
      return;
    }
    if ((action == 'file_changes' || action == 'files') && !kMobile) {
      _openActiveWorkspace();
      return;
    }
    final key = _activeTab?.key;
    if (key == null) return;
    _macSessionControls[key]?.performAction(action, extra);
    if (_drawerOpen) _scaffoldKey.currentState?.closeDrawer();
  }


  @override
  Widget build(BuildContext context) {
    if (kMobile) return _buildShell(context);
    return MacMenuBar(
      onSettings: () {
        if (!_settingsOpen) _openShellSettings();
      },
      onNewChat: _newSessionFlow,
      onNewTab: _newSessionFlow,
      onCloseTab: _closeActiveTab,
      onToggleSidebar: _toggleSidebar,
      sidebarHidden: _sidebarHidden,
      onShortcuts: _showDesktopShortcuts,
      child: _buildShell(context),
    );
  }

  Widget _buildShell(BuildContext context) {
    final openAgent = _activeTab?.readout?.agent?.id;
    if (openAgentTab.value != openAgent) {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => openAgentTab.value = _activeTab?.readout?.agent?.id);
    }
    final seenId = _activeTab?.sessionId;
    if (seenId != null && !(_activeTab?.isLead ?? false)) {
      _seenLocal[seenId] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    }
    final reqId = _activeTab?.readout?.request?.id ?? '';
    final openGroup = reqId.startsWith('group:') ? reqId.substring(6) : null;
    final place = reqId == 'all-agents'
            ? 'agents'
            : reqId == 'all-sessions'
                ? 'sessions'
                : _activeTab?.isBoard == true
                    ? 'tasks'
                    : _activeTab?.readout?.request?.purpose ==
                            ShellPanelPurpose.artifacts
                        ? 'artifacts'
                        : '';
    if (activeShellPlace.value != place) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => activeShellPlace.value = place);
    }
    if (openGroupTab.value != openGroup) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => openGroupTab.value = openGroup);
    }
    Theme.of(context); // Rebuild on theme change
    DaemonScope.current = _client;
    if (_loading) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(child: DelayedSpinner(size: 22)),
      );
    }
    if (_instances.isEmpty) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(top: kMacOS ? kMacTitlebar : 0),
            child: _welcome(),
          ),
        ),
      );
    }
    if (kMobile) return _mobileShell();
    return DeskAttentionScope(
            client: _client,
            asks: DeskAttentionScope.asksFrom(_sessions),
            onOpen: (s) => _openSession(s.id, s.title, s.profile),
            child: ShellPanelScope(
                open: _openShellPanel,
                client: _client,
                sessionId: _activeTab?.sessionId,
                child: LayoutBuilder(builder: (context, c) {
                  _ShellTab? visibleTab;
                  if (c.maxWidth < kShellCompact) {
                    if (_activeIndex >= 0 && _activeIndex < _tabs.length) {
                      visibleTab = _tabs[_activeIndex];
                    }
                  } else {
                    final pane = _focusedPane;
                    final tabs = _tabsIn(pane);
                    final key = _activeKey[pane];
                    final selected =
                        tabs.where((t) => t.key == key).firstOrNull;
                    final readoutSelected =
                        _rightTabs.any((r) => r.pane == pane && r.key == key);
                    visibleTab = selected ??
                        (!readoutSelected && tabs.isNotEmpty
                            ? tabs.first
                            : null);
                  }
                  final visible = _appForeground &&
                      visibleTab != null &&
                      !_isAuxiliary(visibleTab) &&
                      !visibleTab.isLead;
                  reportVisibleNotificationSession(
                      visible ? visibleTab.instanceUrl : null,
                      visible ? visibleTab.sessionId : null);
                  // Narrow window → keep the native shell but collapse the sidebar to a drawer.
                  if (c.maxWidth < kShellCompact) {
                    // Full-width drawer on phones; a capped one on a shrunk desktop window.
                    final drawerW = kMobile
                        ? c.maxWidth
                        : (c.maxWidth * 0.86).clamp(280.0, 360.0);
                    // Back from an open session: reveal the sessions drawer FIRST, then a
                    // second back exits. (Only intercept when a session is open and the drawer
                    // is closed; from the open drawer or the home placeholder, back exits.)
                    return PopScope(
                      canPop: _drawerOpen || _sessionId == null,
                      onPopInvokedWithResult: (didPop, _) {
                        if (didPop) return;
                        _scaffoldKey.currentState?.openDrawer();
                      },
                      child: Scaffold(
                        key: _scaffoldKey,
                        backgroundColor: Colors.transparent,
                        onDrawerChanged: (open) =>
                            setState(() => _drawerOpen = open),
                        // Keep drawer gestures confined to the physical edge. A wide edge
                        // target competes with fast, slightly angled transcript scrolling.
                        drawerEdgeDragWidth: kMobile ? 20 : 24,
                        drawer: Drawer(
                          width: drawerW,
                          backgroundColor: AppColors.windowBg,
                          shape: const RoundedRectangleBorder(),
                          child: SafeArea(
                              child: _sidebar(
                                  topInset: !kMacOS,
                                  onAfterPick: () => _scaffoldKey.currentState
                                      ?.closeDrawer())),
                        ),
                        // Narrow: the toolbar's sidebar-toggle is at the far left under the
                        // traffic lights, so inset the whole pane below them.
                        body: ColoredBox(
                          color: AppColors.windowChrome,
                          child: SafeArea(
                            child: Padding(
                              padding: EdgeInsets.only(
                                  top: kMacOS ? kMacTitlebar : 0),
                              child: _mainPane(
                                  onMenu: () =>
                                      _scaffoldKey.currentState?.openDrawer()),
                            ),
                          ),
                        ),
                      ),
                    );
                  }
                  // Wide macOS uses a persistent sidebar column beside the content column.
                  // The tab strip belongs only to the content pane, so the sidebar can use
                  // the full height below the native title bar without an empty header gap.
                  if (kMacOS) {
                    return Scaffold(
                      // The window paints the chrome surface; the reading pane inside it is
                      // the darker canvas.
                      backgroundColor: Colors.transparent,
                      body: SafeArea(
                        child: Column(children: [
                          _bodyRow(topInset: false),
                        ]),
                      ),
                    );
                  }

                  return Scaffold(
                    backgroundColor: Colors.transparent,
                    body: SafeArea(
                      child: Column(children: [
                        _bodyRow(topInset: false),
                      ]),
                    ),
                  );
                })));
  }
}

