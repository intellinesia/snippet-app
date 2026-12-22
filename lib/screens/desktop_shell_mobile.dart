part of 'desktop_shell.dart';

extension _DesktopShellMobileExt on _DesktopShellState {
  bool get _mobileDrilledDown => _mobileAgent != null;

  void _pushMobileRoute(_MobileRoute route) {
    if (!kMobile) return;
    if (_mobileRouteHistory.isNotEmpty && _mobileRouteHistory.last == route) {
      return;
    }
    final isTopLevel = !route.inSession && route.agent == null;
    if (isTopLevel) {
      final existingIndex = _mobileRouteHistory.lastIndexOf(route);
      if (existingIndex >= 0) {
        _mobileRouteHistory.removeRange(
            existingIndex + 1, _mobileRouteHistory.length);
        return;
      }
    }
    _mobileRouteHistory.add(route);
  }

  bool _handleMobileBack() {
    if (!kMobile) return false;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_mobileRouteHistory.length <= 1) {
      return false;
    }
    _setState(() {
      _mobileRouteHistory.removeLast();
      final prev = _mobileRouteHistory.last;
      _mobileHome = prev.home;
      _mobileAgent = prev.agent;
      _mobileChatsOpen = !prev.inSession;
      if (prev.inSession &&
          prev.sessionTabIndex != null &&
          prev.sessionTabIndex! < _tabs.length) {
        _activeIndex = prev.sessionTabIndex!;
      }
    });
    return true;
  }

  void _showMobileChats() {
    if (!kMobile) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (!_handleMobileBack()) {
      _setState(() {
        _mobileChatsOpen = true;
      });
    }
  }

  void _startOnChats() {
    if (!kMobile || _active == null) return;
    _setState(() {
      _mobileHome = homeFirstTab();
      _mobileAgent = null;
      _mobileChatsOpen = true;
      _mobileRouteHistory
        ..clear()
        ..add(_MobileRoute(home: _mobileHome));
    });
  }

  /// The one phone opener for an agent: Lead opens its dedicated session,
  /// anyone else opens their agent panel.
  void _openMobileAgent(CoordinationAgent a) {
    if (agentOpensLeadSession(a)) {
      _openLeadTab();
      return;
    }
    _setState(() {
      _mobileHome = MobileHome.agents;
      _mobileAgent = a;
      _pushMobileRoute(_MobileRoute(home: MobileHome.agents, agent: a));
    });
  }

  void _goMobileHome(MobileHome home, {CoordinationAgent? agent}) {
    FocusManager.instance.primaryFocus?.unfocus();
    _setState(() {
      _mobileHome = home;
      _mobileAgent = null;
      _mobileChatsOpen = true;
      _pushMobileRoute(_MobileRoute(home: home));
      if (agent != null) {
        _mobileAgent = agent;
        _pushMobileRoute(_MobileRoute(home: home, agent: agent));
      }
    });
  }

  void _openMobileMenu() {
    showMobileMenu(
      context,
      client: _client,
      newSessionSubtitle: _active?.label ?? '',
      onPick: (pick) {
        switch (pick) {
          case MobileMenuPick.newSession:
            _newSessionFlow();
          case MobileMenuPick.tasks:
            _goMobileHome(MobileHome.tasks);
          case MobileMenuPick.artifacts:
            openArtifactsList(context);
          case MobileMenuPick.usage:
            _openShellSettings(SettingsPage.usage);
          case MobileMenuPick.machines:
            _openShellSettings(SettingsPage.general);
        }
      },
    );
  }

  Widget _mobileMissionBar({VoidCallback? onActions}) => MobileMissionBar(
      onActions: onActions, onBack: _showMobileChats, client: _client);

  /// The one create button: Session, Agent, Group or Task.
  void _openNewSheetFor(Set<NewKind> only) => _openNewSheet(only: only);

  void _openNewSheet({Set<NewKind>? only}) {
    final c = _client;
    if (c == null) {
      if (only == null || only.contains(NewKind.session)) _newSessionFlow();
      return;
    }
    showNewSheet(
      context,
      onNewSession: _newSessionFlow,
      onNewAgent: () => showCreateAgentDialog(context, c),
      onNewGroup: () => createAndOpenGroup(context, c),
      onNewTask: () => showCreateTask(context, c),
      only: only,
    );
  }

  Widget _mobileShell() {
    final tab = _activeTab;
    final visible = _appForeground &&
        !_mobileChatsOpen &&
        _mobileHome.isSessionsHome &&
        tab != null &&
        !tab.isBoard &&
        !tab.isTask &&
        !tab.isFile &&
        !tab.isDiff &&
        !tab.isTerminal;
    reportVisibleNotificationSession(
        visible ? tab.instanceUrl : null, visible ? tab.sessionId : null);
    return MobileShell(
      activeTabBody: tab != null ? _tabBody(tab, primary: true) : null,
      sidebar: _sidebar(
        onAfterPick: () {
          if (_tabs.isNotEmpty) {
            _setState(() {
              _mobileChatsOpen = false;
              _pushMobileRoute(_MobileRoute(
                home: _mobileHome,
                agent: _mobileAgent,
                inSession: true,
                sessionTabIndex: _activeIndex,
              ));
            });
          }
        },
      ),
      hasActiveTab: tab != null,
      chatsOpen: _mobileChatsOpen,
      drilledDown: _mobileDrilledDown,
      mobileHome: _mobileHome,
      missionPair: tab != null &&
          tab.isLead &&
          _mobileHome.isSessionsHome &&
          !_mobileDrilledDown,
      onSwipeToSessions: () => _goMobileHome(homeFirstTab()),
      onNew: _openNewSheet,
      onNewFor: _openNewSheetFor,
      onNewLong: _newSessionFlow,
      onArtifacts: () => openArtifactsList(context),
      canPopRoute: _mobileRouteHistory.length > 1,
      onPopRoute: () {
        _handleMobileBack();
      },
      onClearDrillDown: () {
        _handleMobileBack();
      },
      onMobileHome: (home) {
        _setState(() {
          _mobileHome = home;
          _mobileAgent = null;
          _pushMobileRoute(_MobileRoute(home: home));
        });
      },
      onCloseChats: () {
        if (_tabs.isNotEmpty) {
          _setState(() {
            _mobileChatsOpen = false;
            _pushMobileRoute(_MobileRoute(
              home: _mobileHome,
              agent: _mobileAgent,
              inSession: true,
              sessionTabIndex: _activeIndex,
            ));
          });
        }
      },
      onOpenChats: () {
        _handleMobileBack();
      },
    );
  }
}

class _MobileRoute {
  final MobileHome home;
  final CoordinationAgent? agent;
  final bool inSession;
  final int? sessionTabIndex;

  const _MobileRoute({
    required this.home,
    this.agent,
    this.inSession = false,
    this.sessionTabIndex,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _MobileRoute &&
          runtimeType == other.runtimeType &&
          home == other.home &&
          agent?.id == other.agent?.id &&
          inSession == other.inSession &&
          sessionTabIndex == other.sessionTabIndex;

  @override
  int get hashCode => Object.hash(home, agent?.id, inSession, sessionTabIndex);
}
