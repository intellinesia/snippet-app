part of 'desktop_shell.dart';

extension _DesktopShellPanesExt on _DesktopShellState {
  SessionInfo? _draftSource(String? folder) {
    if (folder == null || folder.isEmpty) return null;
    return _sessions
        ?.where((s) => s.projectFolder == folder || s.folder == folder)
        .firstOrNull;
  }

  Widget _tabBody(_ShellTab t, {required bool primary, bool? visible}) =>
      kMobile
          ? _originTabBody(t, primary: primary, visible: visible ?? primary)
          : ShellPanelScope(
              key: ValueKey('body-${t.key}'),
              open: _openShellPanel,
              client: t.client,
              sessionId: t.sessionId,
              // Hosted screens are Scaffolds; let the card colour show through.
              child: Theme(
                data: Theme.of(context)
                    .copyWith(scaffoldBackgroundColor: Colors.transparent),
                child: _originTabBody(t,
                    primary: primary, visible: visible ?? primary),
              ),
            );

  Widget _originTabBody(_ShellTab t,
      {required bool primary, required bool visible}) {
    if (t.isReadout) {
      final origin = t.readoutOrigin;
      return Container(
        key: ValueKey('body-${t.key}'),
        color: kMobile ? AppColors.pageBg : Colors.transparent,
        child: _rightTabBody(
          t.readout!,
          origin == null ? null : _macSessionStatuses[origin]?.state,
          origin == null ? null : _macSessionControls[origin],
          deskTrailing: null,
          onDeskInfo: t.readout!.isAgent ? _showAgentInfo : null,
          onAgentAction: null,
        ),
      );
    }
    if (t.isDraft) {
      return NewSessionDraft(
        key: ValueKey('body-${t.key}-${t.draftFolder}'),
        client: t.client,
        machineLabel: _active?.label ?? '',
        folder: t.draftFolder,
        source: _draftSource(t.draftFolder),
        recentSessions: _sessions,
        // The tab is a page, not a dialog: the centred hero, no scrim.
        layout: NewSessionLayout.hero,
        onOpenSession: (id) {
          final s = _sessions?.where((s) => s.id == id).firstOrNull;
          _openSession(id, s?.title ?? '', s?.profile);
        },
        onStart: (folder, mode, profile, text) =>
            _startDraft(t, folder, mode, profile, text),
        onStartWithFiles: (folder, mode, profile, text, files) =>
            _startDraft(t, folder, mode, profile, text, files),
      );
    }
    if (t.isPrs) {
      return PullRequestsScreen(
        key: ValueKey('body-${t.key}'),
        client: t.client,
        session: t.prSession!,
        status: t.github!,
        onClose: () => _closePaneTab(t),
      );
    }
    if (t.isBoard) {
      return kMobile
          ? TaskKanban(key: ValueKey('body-${t.key}'), client: t.client)
          : TaskBoard(key: ValueKey('body-${t.key}'), client: t.client);
    }
    if (t.isTerminal) {
      if (t.termSessionKey == null) {
        final s = _shells.byId(t.termId!);
        if (s == null) return _emptyPaneHint();
        return SessionTermView(
          key: ValueKey('shell-${t.termId}'),
          alive: s.alive,
          terminal: s.terminal,
          onInput: (bytes) => _shells.write(s.id, bytes),
          onResize: (cols, rows) => _shells.resize(s.id, cols, rows),
          onClose: () => _closePaneTab(t),
          attached: _shells.attached(s.id),
          onReconnect: _shells.retry,
          mobileKeys: kMobile,
          showChrome: false,
        );
      }
      final host = _termHosts[t.termSessionKey];
      if (host == null || !host.terms.any((x) => x.id == t.termId)) {
        return _emptyPaneHint();
      }
      return host.buildView(t.termId!, mobileKeys: kMobile);
    }
    if (t.isWorkspace) {
      return WorkspaceTab(
        key: ValueKey('body-${t.key}'),
        client: t.client,
        sessionId: t.workspaceSession!,
        workspacePath: t.workspacePath,
      );
    }
    if (t.isDiff) {
      return GitFileDiffView(
        key: ValueKey('body-${t.key}'),
        client: t.client,
        sessionId: t.sessionId ?? '',
        file: t.diffPath!,
        staged: t.diffStaged,
        untracked: t.diffUntracked,
        embedded: true,
      );
    }
    if (t.isFile) {
      return FileViewer(
        key: ValueKey('body-${t.key}'),
        client: t.client,
        path: t.filePath!,
        name: t.title,
        embedded: true,
        sessionId: t.sessionId,
        relPath: _relToWorkspace(t.filePath!, t.workspacePath),
        onClose: primary ? () => _closeTabByKey(t.key) : null,
      );
    }
    final info = _sessions?.where((x) => x.id == t.sessionId).firstOrNull;
    // The line under the composer: machine, project and branch.
    return DeskComposerMeta(
        machine: _active?.label ?? '',
        project: _composerProject(info, t),
        branch: (info?.branch ?? '').trim(),
        online: _sessionsError == null,
        child: LayoutBuilder(builder: (context, box) {
          _noteChatWidth(t, box.maxWidth);
          return SessionScreen(
            onTogglePanel: null,
            onDeskInfo: t.isLead ? _showAgentInfo : null,
            deskActions: primary
                ? () => Row(
                    mainAxisSize: MainAxisSize.min, children: _headerTools(t))
                : null,
            key: ValueKey('body-${t.key}'),
            client: t.client,
            sessionId: t.sessionId!,
            title: t.title,
            profile: t.profile,
            embedded: true,
            inboundShare: primary ? t.inboundShare : null,
            onShareConsumed: !primary || t.inboundShare == null
                ? null
                : () => _setState(() => t.inboundShare = null),
            acceptDrops: primary,
            live: visible,
            mobileActive: !kMobile ||
                (_appForeground &&
                    !_mobileChatsOpen &&
                    _mobileHome.isSessionsHome),
            onTitle: (title) => _onSessionTitle(t.sessionId!, title),
            onDeleted: primary ? () => _onSessionDeleted(t.sessionId!) : null,
            onBack: kMobile || !primary
                ? null
                : () => _canNavigateBack
                    ? _navigateBack()
                    : _closeTabByKey(t.key),
            onMenu: kMobile ? _showMobileChats : null,
            mobileTopBar: kMobile && t.isLead
                ? (openActions) => _mobileMissionBar(onActions: openActions)
                : null,
            onOpenFileTab: (path, name) =>
                _openFileTab(t.client, t.instanceUrl, path, name),
            onOpenToolBatch: null,
            onOpenSession: _openSession,
            onMacStatus: (state, running) =>
                _setMacSessionStatus(t.key, state, running),
            onMacControls: !kMobile
                ? (stop, performAction) =>
                    _setMacSessionControls(t.key, stop, performAction)
                : null,
            onGithubReady: !kMobile ? (ok) => _setGithubReady(t.key, ok) : null,
            onShowPullRequests: !kMobile ? _openPrsTab : null,
            onTerminalHost: !kMobile
                ? (host, open) => _setTerminalHost(t.key, host, open)
                : null,
            onOpenRightPanel: null,
            onOpenWorkspace: !kMobile ? _openActiveWorkspace : null,
            onOpenDiffTab: !kMobile
                ? (f) => _openDiffTab(t.client, t.instanceUrl, t.sessionId!, f)
                : null,
          );
        }));
  }

  /// Whether the session panel docks or floats depends on the chat's width.
  void _noteChatWidth(_ShellTab t, double width) {
    if (t != _activeTab || _chatWidth == width) return;
    _chatWidth = width;
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncPanelFlag());
  }

  bool get _sessionPanelDocks => _chatWidth >= kSessionRailMinColumn;

  /// The one side panel button in the reader header, whatever is open.
  void _toggleSidePanel() {
    final tab = _activeTab;
    if (tab == null) return;
    if (_dockedInfo) {
      _togglePanel();
    } else if (tab.isSessionChat) {
      if (_sessionPanelDocks) {
        setSessionRailCollapsed(!sessionRailCollapsed.value);
      } else {
        sessionRailFloating.value = !sessionRailFloating.value;
      }
    }
    _syncPanelFlag();
  }

  void _syncPanelFlag() {
    if (!mounted || kMobile) return;
    final tab = _activeTab;
    // A panel in the chat's place must not hide the next chat too.
    if (_railTabKey != tab?.key) {
      if (_railTabKey != null) sessionRailFloating.value = false;
      _railTabKey = tab?.key;
    }
    DeskSeam.instance.sidePanelOpen.value = tab != null &&
        (_dockedInfo
            ? !_panelHidden
            : tab.isSessionChat &&
                (_sessionPanelDocks
                    ? !sessionRailCollapsed.value
                    : sessionRailFloating.value));
  }

  bool _isAuxiliary(_ShellTab t) =>
      t.isTerminal ||
      t.isFile ||
      t.isDiff ||
      (kMobile && t.isBoard) ||
      // Desktop: session views opened from + live in the session's inner strip.
      (!kMobile &&
          (t.isReadout || t.isWorkspace || t.isPrs) &&
          t.groupSessionKey != null &&
          t.readout?.request?.purpose != ShellPanelPurpose.conversation);

  List<_ShellTab> get _mainTabs => [
        for (final t in _tabs)
          if (!_isAuxiliary(t)) t,
      ];

  String? _groupRootFor(_Pane p) {
    final stored = _groupRootKey[p];
    if (stored != null && _tabs.any((t) => t.key == stored && t.pane == p)) {
      return stored;
    }
    final active = _activeTab;
    return active != null && active.pane == p ? active.key : null;
  }

  List<_ShellTab> _tabsIn(_Pane p) {
    final root = _groupRootFor(p);
    return [
      for (final t in _tabs)
        if (t.pane == p &&
            !_hiddenTabs.contains(t.key) &&
            paneTabBelongsInGroup(
              rootKey: root,
              tabKey: t.key,
              groupSessionKey: t.groupSessionKey,
              isAuxiliary: _isAuxiliary(t),
            ))
          t,
    ];
  }

  String? _activeGroupKeyFor(_Pane p) =>
      _groupRootFor(p) ?? (_activeTab?.pane == p ? _activeTab?.key : null);

  _Pane get _focusedPane {
    if (_rightCollapsed) return _Pane.left;
    if (_activePane == _Pane.right) {
      final rightHasContent = _tabsIn(_Pane.right).isNotEmpty ||
          _rightTabs.any((r) => r.pane == _Pane.right);
      if (rightHasContent) return _Pane.right;
    }
    return _activeTab?.pane ?? _Pane.left;
  }

  void _activateIn(_Pane p, _ShellTab tab) {
    final i = _tabs.indexOf(tab);
    if (i < 0) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _setState(() {
      _activePane = p;
      _activeKey[p] = tab.key;
      final root =
          _isAuxiliary(tab) ? tab.groupSessionKey ?? _groupRootFor(p) : tab.key;
      if (root != null) _groupRootKey[p] = root;
      if (!_isAuxiliary(tab)) _activeIndex = i;
    });
    _persistTabs();
    _syncPage();
  }

  void _moveTo(_Pane p, _ShellTab tab) {
    final i = _tabs.indexOf(tab);
    if (i < 0) return;
    if (tab.pane == p) return;
    final targetRoot = _groupRootFor(p);
    _setState(() {
      _activePane = p;
      tab.pane = p;
      if (!_isAuxiliary(tab)) _activeIndex = i;
      if (_isAuxiliary(tab)) {
        if (targetRoot != null) {
          tab.groupSessionKey = targetRoot;
          _groupRootKey[p] = targetRoot;
        } else {
          _groupRootKey[p] = tab.groupSessionKey ?? tab.key;
        }
      } else {
        _groupRootKey[p] = tab.key;
        tab.groupSessionKey = null;
      }
      _dockAux(p, tab.key);
    });
    _persistTabs();
  }

  void _dockAux(_Pane p, String key) {
    _activePane = p;
    _activeKey[p] = key;
    if (p == _Pane.right) {
      _rightCollapsed = false;
    }
  }

  void _closePaneTab(_ShellTab t) {
    final pane = t.pane;
    final tabs = _tabsIn(pane);
    final idx = tabs.indexOf(t);
    String? nextKey;
    if (idx >= 0) {
      if (idx + 1 < tabs.length) {
        nextKey = tabs[idx + 1].key;
      } else if (idx - 1 >= 0) {
        nextKey = tabs[idx - 1].key;
      }
    }
    final i = _tabs.indexOf(t);
    if (i >= 0) {
      _closeTab(i);
      if (nextKey != null && mounted) {
        final key = nextKey;
        _setState(() => _activeKey[pane] = key);
      }
    }
  }

  void _closeTabAt(_ShellTab t, {bool force = false}) {
    final i = _tabs.indexOf(t);
    if (i >= 0) _closeTab(i, force: force);
  }

  String? _relToWorkspace(String path, String workspace) {
    final root = workspace.replaceAll(RegExp(r'/+$'), '');
    if (root.isEmpty || !path.startsWith('$root/')) return null;
    return path.substring(root.length + 1);
  }

  /// The open tab, or Settings over it. The tab stays built, so leaving
  /// Settings returns to it as it was.
  Widget _reader() {
    final settings = _settings;
    final c = _client;
    final open = settings != null && c != null;
    return Stack(fit: StackFit.expand, children: [
      Offstage(
        offstage: open,
        child: TickerMode(
          enabled: !open,
          child: ExcludeFocus(excluding: open, child: _splitView()),
        ),
      ),
      if (settings != null && c != null)
        DeskSettingsPage(
          key: ValueKey((settings, _active?.url)),
          model: settings,
          host: SettingsHost(
            client: c,
            instances: _instances,
            active: _active,
            onRemove: _removeInstance,
            onRename: _renameInstance,
            onSelect: _selectInstance,
            onAdd: _onInstanceAdded,
            page: settings.first,
            targetId: settings.targetId,
            onPage: settings.open,
          ),
        ),
    ]);
  }

  Widget _deskFrame() => Focus(
        focusNode: _settingsKeys,
        onKeyEvent: (node, e) =>
            _settings?.onKey(node, e) ?? KeyEventResult.ignored,
        child: _deskPanes(),
      );

  Widget _deskPanes() => ListenableBuilder(
      listenable: Listenable.merge(
          [DeskSeam.instance.fullWidth, DeskSeam.instance.scopeEmpty]),
      builder: (context, _) => DeskFrame(
            key: const ValueKey('desk-frame'),
            listHidden: _listHidden || _emptyClosed || _toolFillsWindow,
            listOver: _listOver && !_toolFillsWindow,
            toolOpen: _railPlace.isNotEmpty,
            listChoice: _listWidth,
            onCloseList: _closeListOver,
            onListWidth: (w) => _setState(() => _listWidth = w),
            onListWidthEnd: _saveListWidth,
            onListWidthReset: () {
              _setState(() => _listWidth = null);
              _saveListWidth();
            },
            nav: (context, shape) => ShellPanelScope(
              open: _openShellPanel,
              client: _client,
              sessionId: _activeTab?.sessionId,
              child: KeyedSubtree(
                  key: _panelScopeKey, child: _sidebar(desk: _navHost(shape))),
            ),
            reader: _reader(),
          ));

  DeskNavHost _navHost(DeskShape shape) => DeskNavHost(
        shape: shape,
        place: _railPlace,
        onSearch: _openCommandPalette,
        onNew: _showNewMenu,
        onTasks: _openTasksTab,
        onPullRequests: _openPullRequestsTile,
        onArtifacts: _openArtifactsPage,
        onWakes: _openWakesTile,
        onTerminal: _openTerminalTool,
        onSettings: _openShellSettings,
        onShowList: _toolFillsWindow ? null : _toggleSidebar,
        onInbox: _showInbox,
        onPicked: _closeListOver,
        inNewTab: _inNewTab,
        inThisTab: _inThisTab,
        tabChoice: () => _tabChoice,
        list: switch (_settings) {
          final s? => (_) => DeskSettingsList(key: ObjectKey(s), model: s),
          _ => null,
        },
      );

  /// The rail tool whose page is open.
  String get _railPlace {
    if (_settings != null) return 'settings';
    final t = _activeTab;
    return t == null ? '' : _toolOf(t);
  }

  /// The rail tool a tab shows, or ''.
  String _toolOf(_ShellTab t) {
    if (t.isBoard) return 'tasks';
    if (t.isPrs) return 'prs';
    if (t.readout?.request?.id == kTerminalPageId) return 'terminal';
    return switch (t.readout?.request?.purpose) {
      ShellPanelPurpose.artifacts => 'artifacts',
      ShellPanelPurpose.wakes => 'wakes',
      _ => '',
    };
  }

  void _openArtifactsPage() =>
      openArtifactsList(_panelScopeKey.currentContext ?? context);

  /// Rail Terminal: its page, in a tab like any other.
  void _openTerminalTool(BuildContext _) {
    final client = _client;
    final url = _active?.url;
    if (client == null || url == null) return;
    final tab = _ShellTab.readoutTab(
        client: client,
        instanceUrl: url,
        tab: _RightTab.request(ShellPanelRequest(
          purpose: ShellPanelPurpose.generic,
          id: kTerminalPageId,
          client: client,
          title: 'Terminal',
          builder: (_, __) => DeskTerminalsPage(
            client: client,
            shells: _shells,
            sessions: _terminalSessions,
          ),
        )));
    final existing = _tabs.indexWhere((t) => t.key == tab.key);
    _openMainTab(existing >= 0 ? null : tab, existing);
  }

  List<DeskTermSession> _terminalSessions() => [
        for (final t in _tabs)
          if (t.sessionId case final id?)
            if (_termHosts[t.key] case final host?)
              (
                id: id,
                title: t.title,
                host: host,
                mounted: _Pane.values.any((p) => _tabsIn(p).contains(t)),
              ),
      ];

  Widget _splitView() => ShellSplitView(
        key: const ValueKey('shell-split'),
        strip: _readerStrip,
        paneWidth: _paneWidth,
        leftCollapsed: _leftCollapsed,
        rightCollapsed: _rightCollapsed,
        leftTabs: _tabsIn(_Pane.left),
        rightTabs: _tabsIn(_Pane.right),
        // Readouts belong to the screen that opened them; none carry over.
        readouts: [
          for (final r in _rightTabs)
            if (r.originTabKey == _activeTab?.key ||
                (kMobile && r.originTabKey == null))
              r
        ],
        activeKey: _activeKey,
        focusedPane: _focusedPane,
        statusForTab: _statusForTab,
        limitForTab: _limitForTab,
        canCloseTab: (t) => _canCloseTab(t) || t.isTerminal,
        tabBodyBuilder: (t, primary, visible) =>
            _tabBody(t, primary: primary, visible: visible),
        readoutBodyBuilder: (r) {
          final tab = _activeTab;
          final controls = tab == null ? null : _macSessionControls[tab.key];
          final s = tab == null ? null : _macSessionStatuses[tab.key]?.state;
          return _rightTabBody(r, s, controls);
        },
        fallbackBuilder: _paneFallback,
        // The canvas takes the inspector's place while it has content.
        rightPanel: _tabsIn(_Pane.right).isEmpty ? _sessionSidePanel() : null,
        hideRight: _activeTab != null &&
            (_activeTab!.isDraft ||
                (_activeTab!.isReadout && !_dockedInfo) ||
                _activeTab!.isPrs ||
                (_activeTab!.isBoard && _tabsIn(_Pane.right).isEmpty)),
        panelHostsReadouts: _activeTab != null &&
            (_activeTab!.sessionId != null || _activeAgent != null),
        onPaneResize: (delta) => _setState(() {
          final max = MediaQuery.sizeOf(context).width * 0.72;
          _paneWidth = (_paneWidth - delta).clamp(kSessionRailMinOuter, max);
        }),
        onExpandPane: (p) => _setState(() {
          if (p == _Pane.left) {
            _leftCollapsed = false;
          } else {
            _rightCollapsed = false;
          }
        }),
        onMoveTab: _moveTo,
        onMoveReadout: _moveReadout,
        onActivateTab: _activateIn,
        onActivateReadout: (p, r) => _setState(() => _activeKey[p] = r.key),
        onDismissTab: (p, t) {
          if (t.isTerminal) {
            _hideTabView(p, t);
          } else {
            _closePaneTab(t);
          }
        },
        onCloseReadout: (r) => _closeRightTab(r.key),
        onHidePanel: _togglePanel,
        hostFor: kMobile ? null : _innerTabHost,
        hostInset: (host, width) => sessionRailCollapsed.value ||
                _inboxSession(host.sessionId) ||
                width < kSessionRailMinColumn
            ? 0
            : sessionRailOuterWidth(width),
      );

  _ShellTab? _innerTabHost(_ShellTab t) {
    if (!_isAuxiliary(t) || t.groupSessionKey == null) return null;
    final root = _tabs.where((x) => x.key == t.groupSessionKey).firstOrNull;
    return root?.sessionId != null && root!.readout == null ? root : null;
  }

  static bool _inboxSession(String? id) => id?.startsWith('inbox-') ?? false;

  void _moveReadout(_Pane p, _RightTab r) {
    if (r.pane == p) return;
    _setState(() {
      final from = r.pane;
      r.pane = p;
      _rightCollapsed = false;
      if (_activeKey[from] == r.key) _activeKey.remove(from);
      _activeKey[p] = r.key;
    });
  }

  Widget? _sessionSidePanel() {
    final tab = _activeTab;
    final agent = _activeAgent;
    final request = tab?.readout?.request;
    final side = request?.sidePanel;
    if (tab != null && side != null) {
      // Restored or sidebar-opened groups skip _openShellPanel; wire the
      // toggle here so the panel row always carries its hide button.
      request!.toggleSide ??= _togglePanel;
      request.showSide ??= _showAgentInfo;
      return _panelHidden
          ? null
          : KeyedSubtree(
              key: ValueKey('side-${tab.key}'),
              // The panel reads its hide toggle from the request scope.
              child: ShellRequestScope(
                  request: request,
                  child: Builder(
                      builder: (c) => side(c, () => _closePaneTab(tab)))));
    }
    if (tab == null || (tab.sessionId == null && agent == null)) return null;
    if (_panelHidden) return null;
    final tabReadouts = [
      for (final r in _rightTabs)
        if (r.pane == _Pane.right &&
            (r.originTabKey == tab.key || (kMobile && r.originTabKey == null)))
          r
    ];
    if (agent != null) {
      final mc = agent.isLead;
      final mcState = mc ? _macSessionStatuses[tab.key]?.state : null;
      return AgentSidePanel(
        key: ValueKey('agent-panel-${tab.key}'),
        contextUsed: mcState?.lastPromptTokens ?? 0,
        contextWindow: mcState?.contextWindow ?? 0,
        onCompact: mc ? () => _dispatchSessionAction('compact') : null,
        onAutonomy: mc ? () => _agentAction('autonomy') : null,
        sessionId: mc ? tab.sessionId : null,
        onModel: mc ? () => _dispatchSessionAction('model') : null,
        onOpenSession: (s) => _openSession(s.id, s.title, s.profile),
        onAllSessions: SidebarState.showAllSessions,
        client: tab.client,
        agent: agent,
        onHide: _togglePanel,
        agentId: agent.id,
        agentName: agent.humanName,
        onAction: _agentAction,
        readouts: tabReadouts,
        activeReadout: _activeKey[_Pane.right],
        readoutBody: (r) => _rightTabBody(r, null, null),
        onSelectReadout: (r) =>
            _setState(() => _activeKey[_Pane.right] = r.key),
        onCloseReadout: (r) => _closeRightTab(r.key),
        onClearReadout: () => _setState(() => _activeKey.remove(_Pane.right)),
      );
    }
    if (tab.isLead) {
      return MissionBoardPanel(
        key: ValueKey('board-${tab.instanceUrl}'),
        client: tab.client,
        onOpenSession: (id, title) => _openSession(id, title, null),
        readouts: tabReadouts,
        activeReadout: _activeKey[_Pane.right],
        readoutBody: (r) => _rightTabBody(r,
            _macSessionStatuses[tab.key]?.state, _macSessionControls[tab.key]),
        onSelectReadout: (r) =>
            _setState(() => _activeKey[_Pane.right] = r.key),
        onCloseReadout: (r) => _closeRightTab(r.key),
        onClearReadout: () => _setState(() => _activeKey.remove(_Pane.right)),
        onExpandReadout: _openReadoutTab,
      );
    }
    return null;
  }

  Widget _paneFallback(_Pane p) {
    if (p == _Pane.right) return _emptyPaneHint();
    return _client == null ? _welcome() : _recentPlaceholder();
  }

  void _newGlobalShell() {
    final root = _activeTab;
    if (root == null) return;
    if (_settingsHold(_newGlobalShell)) return;
    _leaveSettings();
    final s = _shells.create();
    // Creating it may already have mirrored it into a hidden tab.
    if (_tabs.any((t) => t.termSessionKey == null && t.termId == s.id)) {
      _focusGlobalShell(s.id);
      return;
    }
    _setState(() {
      _tabs.add(_ShellTab.terminal(
        client: root.client,
        instanceUrl: root.instanceUrl,
        termId: s.id,
        termSessionKey: null,
        title: s.title,
        pane: root.pane,
        groupSessionKey: root.key,
      ));
      _groupRootKey[root.pane] = root.key;
      _activeKey[root.pane] = _tabs.last.key;
    });
    _persistTabs();
  }

  void _focusGlobalShell(String id) {
    if (_settingsHold(() => _focusGlobalShell(id))) return;
    _leaveSettings();
    _shells.focus(id);
    for (final t in _tabs) {
      if (t.isTerminal && t.termSessionKey == null && t.termId == id) {
        final root = _tabs.firstWhere(
          (candidate) => candidate.key == t.groupSessionKey,
          orElse: () => t,
        );
        final i = _tabs.indexOf(root);
        _setState(() {
          if (!_isAuxiliary(root) && i >= 0) _activeIndex = i;
          _hiddenTabs.remove(t.key);
          _groupRootKey[t.pane] = root.key;
          _activeKey[t.pane] = t.key;
        });
        _syncPage();
        return;
      }
    }
  }

  void _closeGlobalShell(String id) {
    _shells.close(id);
    _syncGlobalShellTabs();
  }

  void _syncGlobalShellTabs() {
    if (!mounted) return;
    final live = {for (final s in _shells.shells) s.id: s};
    var changed = false;
    _setState(() {
      final seen = <String>{};
      _tabs.removeWhere((t) {
        if (!t.isTerminal || t.termSessionKey != null) return false;
        final id = t.termId!;
        final duplicate = !seen.add(id);
        final stale = !live.containsKey(id);
        if (!duplicate && !stale) return false;
        _activeKey.removeWhere((_, key) => key == t.key);
        _hiddenTabs.remove(t.key);
        changed = true;
        return true;
      });

      final owner = _activeTab;
      if (owner != null) {
        for (final s in live.values) {
          if (seen.contains(s.id)) continue;
          _tabs.add(_ShellTab.terminal(
            client: owner.client,
            instanceUrl: owner.instanceUrl,
            termId: s.id,
            termSessionKey: null,
            title: s.title,
            pane: owner.pane,
            groupSessionKey: owner.key,
          ));
          // A shell found running waits behind the rail's Terminal tool.
          _hiddenTabs.add(_tabs.last.key);
          seen.add(s.id);
          changed = true;
        }
      }
      for (final t in _tabs) {
        if (t.isTerminal && t.termSessionKey == null) {
          final s = live[t.termId];
          if (s != null && s.title != t.title) {
            t.title = s.title;
            changed = true;
          }
        }
      }
      _normalizeActiveIndex();
    });
    if (changed) _persistTabs();
  }

  void _hideTabView(_Pane p, _ShellTab t) {
    _setState(() {
      _hiddenTabs.add(t.key);
      if (_activeKey[p] == t.key) {
        _activeKey.remove(p);
      }
    });
    _persistTabs();
  }

  Widget _emptyPaneHint() => const EmptyPaneHint();

  Widget _rightTabBody(
    _RightTab t,
    HarnessState? s,
    _MacSessionControls? controls, {
    Widget? deskTrailing,
    VoidCallback? onDeskInfo,
    ValueChanged<String>? onAgentAction,
  }) =>
      RightTabBody(
        tab: t,
        state: s,
        controls: controls,
        client: _client,
        activeSessionId: _activeTab?.sessionId,
        onClose: () => _closeRightTab(t.key),
        onOpenFile: _openFileFromRightPane,
        deskTrailing: deskTrailing,
        onDeskInfo: onDeskInfo,
        onAgentAction: onAgentAction,
      );

  /// Every entry (rail, shortcut, palette, menu) lands on the same Settings.
  /// Opening again without naming a page closes it.
  void _openShellSettings(
      [SettingsPage? page, String? backLabel, String? targetId]) {
    if (!kMobile) return _openDeskSettings(page, backLabel, targetId);
    if (_settingsOpen) {
      closeSettingsOverlay();
      return;
    }
    final c = _client;
    if (c == null) return;
    _closeListOver();
    _settingsOpen = true;
    showSettings(
      context,
      client: c,
      instances: _instances,
      active: _active,
      onRemove: _removeInstance,
      onRename: _renameInstance,
      onSelect: _selectInstance,
      onAdd: _onInstanceAdded,
      page: page,
      backLabel: backLabel,
      targetId: targetId,
      onSearchAll: (q) => _openCommandPalette(query: q),
    ).whenComplete(() => _settingsOpen = false);
  }

  void _openDeskSettings(
      SettingsPage? page, String? backLabel, String? targetId) {
    if (_client == null) return;
    if (page == SettingsPage.wakes) return _openWakesTile();
    final open = _settings;
    if (open != null && page == null) return _leaveSettings();
    if (open != null && targetId == null) {
      open.open(page!);
      return;
    }
    if (_settingsHold(() => _openDeskSettings(page, backLabel, targetId))) {
      return;
    }
    _leaveSettings();
    final next = DeskSettings(
      page: page,
      backLabel: backLabel,
      targetId: targetId,
      onClose: _leaveSettings,
      onWakes: _openWakesTile,
      onSearchAll: (q) {
        void go() {
          _leaveSettings();
          _openCommandPalette(query: q);
        }

        if (!_settingsHold(go)) go();
      },
    );
    _setState(() {
      _listOver = false;
      _settings = next;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _settings != next) return;
      movingByKeyboard.value = false;
      next.focusPage();
    });
  }

  Widget _recentPlaceholder() => ShellRecentPlaceholder(
        sessions: _sessions,
        sessionsLoading: _sessionsLoading,
        onOpenSession: _openSession,
        client: _client,
        machineLabel: _active?.label ?? '',
        onStart: _client == null
            ? null
            : (folder, mode, profile, text) =>
                _startSheet(_client!, folder, mode, profile, text, const []),
        onStartWithFiles: _client == null
            ? null
            : (folder, mode, profile, text, files) =>
                _startSheet(_client!, folder, mode, profile, text, files),
      );

  Widget _welcome() => ShellWelcomeView(
        onAddInstance: _addInstanceFlow,
        onConnected: _onInstanceAdded,
      );

  Future<void> _addInstanceFlow() async {
    final inst = kMobile
        ? await showModal<Instance>(context, const AddInstanceScreen(),
            width: 480, height: 520)
        : await showAddMachineDialog(context);
    if (inst != null) await _onInstanceAdded(inst);
  }

  Future<void> _renameInstance(Instance inst, String name) async {
    final items = (await _store.load())
        .map((e) => e.url == inst.url
            ? Instance(name: name, url: e.url, token: e.token)
            : e)
        .toList();
    await _store.save(items);
    if (!mounted) return;
    _setState(() {
      _instances = items;
      if (_active?.url == inst.url) {
        _active = items.firstWhere((e) => e.url == inst.url);
      }
    });
  }

  Future<void> _onInstanceAdded(Instance inst) async {
    final items = await _store.load()
      ..removeWhere((e) => e.url == inst.url || e.token == inst.token)
      ..add(inst);
    await _store.save(items);
    if (!mounted) return;
    _setState(() => _instances = items);
    _selectInstance(inst);
    _refreshHealth();
  }

  Future<void> _removeInstance(Instance inst) async {
    final items = await _store.load()
      ..removeWhere((e) => e.url == inst.url);
    await _store.save(items);
    if (!mounted) return;
    _setState(() {
      _instances = items;
      for (final tab in _tabs.where((t) => t.instanceUrl == inst.url)) {
        _clearTabState(tab.key);
      }
      _tabs.removeWhere((t) => t.instanceUrl == inst.url);
      if (_activeIndex >= _tabs.length) _activeIndex = _tabs.length - 1;
      if (_active?.url == inst.url) {
        _active = items.isNotEmpty ? items.first : null;
        _client =
            _active != null ? DaemonClient(_active!.url, _active!.token) : null;
        _liveStatus.clear();
      }
    });
    _ensurePinnedLead();
    _connectEventsWatch();
    _syncPage();
  }
}

/// The project a session works in, for the line under its composer. A
/// worktree's own folder is a generated id, so the project it came from
/// stands in; a name the branch already carries is left out.
String _composerProject(SessionInfo? info, ShellTab t) {
  final project = lastPathSegment(info?.projectFolder ?? t.workspacePath);
  final branch = (info?.branch ?? '').trim();
  if (project.isEmpty || (branch.isNotEmpty && branch.endsWith(project))) {
    return '';
  }
  return project;
}
