part of 'desktop_shell.dart';

final _panelScopeKeys = Expando<GlobalKey>();
final _chatRestorePending = Expando<bool>();

extension _DesktopShellTabsExt on _DesktopShellState {
  /// Marks a context under the shell's panel scope, for reopening chat tabs.
  GlobalKey get _panelScopeKey => _panelScopeKeys[this] ??= GlobalKey();

  /// What a chat tab saves to come back after a restart; null for other tabs.
  String? _chatOf(_ShellTab t) {
    final r = t.readout;
    if (kMobile || !t.isReadout || r == null) return null;
    if (r.isAgent) return 'agent:${r.agent!.id}';
    final req = r.request;
    if (req != null && req.purpose == ShellPanelPurpose.conversation) {
      return 'conv:${req.id}';
    }
    return null;
  }

  void _scrollStripToActive() {
    final t = _activeTab;
    if (t == null) return;
    final ctx = _chipKeys[t.key]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx,
          alignment: 0.5, duration: Motion.base, curve: Motion.enter);
    }
  }

  void _persistTabs() {
    _persistTabsDebounce?.cancel();
    _persistTabsDebounce = Timer(const Duration(milliseconds: 300), () {
      // Until the saved chat tabs are back, saving would drop them.
      if (!mounted || _chatRestorePending[this] == true) return;
      final keep = _tabs
          .where((t) =>
              _chatOf(t) != null ||
              (!t.isPrs &&
                  !t.isDraft &&
                  !t.isReadout &&
                  !t.isTask &&
                  !t.isWorkspace))
          .toList();
      final active = _activeTab == null ? -1 : keep.indexOf(_activeTab!);
      _store.saveOpenTabs(
        keep
            .map((t) => OpenTabDescriptor(
                  instanceUrl: t.instanceUrl,
                  sessionId: t.sessionId,
                  filePath: t.filePath,
                  title: t.title,
                  profile: t.profile,
                  diffPath: t.diffPath,
                  diffStaged: t.diffStaged,
                  diffUntracked: t.diffUntracked,
                  pane: t.pane.name,
                  groupSessionKey: t.groupSessionKey,
                  termSessionKey: t.termSessionKey,
                  termId: t.termId,
                  board: t.isBoard,
                  chat: _chatOf(t),
                ))
            .toList(),
        active < 0 ? 0 : active,
      );
    });
  }

  Future<void> _restoreTabs(List<Instance> instances) async {
    final saved = await _store.loadOpenTabs();
    if (!mounted || saved.tabs.isEmpty) return;
    final byUrl = {for (final inst in instances) inst.url: inst};
    final restored = <_ShellTab>[];
    final chats = <OpenTabDescriptor>[];
    final activeD = saved.activeIndex >= 0 && saved.activeIndex < saved.tabs.length
        ? saved.tabs[saved.activeIndex]
        : null;
    _ShellTab? activeTab;
    // Saved order: a restored tab, or the chat key of a tab reopened later.
    final order = <Object>[];
    for (final descriptor in saved.tabs) {
      final inst = byUrl[descriptor.instanceUrl];
      if (inst == null) continue;
      if (descriptor.chat != null) {
        if (!kMobile) {
          chats.add(descriptor);
          order.add(descriptor.chat!);
        }
        continue;
      }
      final before = restored.length;
      final client = DaemonClient(inst.url, inst.token);
      final pane =
          descriptor.pane == _Pane.right.name ? _Pane.right : _Pane.left;
      if (!shouldRestoreShellTab(descriptor, mobile: kMobile)) {
        continue;
      } else if (descriptor.board) {
        restored.add(_ShellTab.board(
          client: client,
          instanceUrl: inst.url,
          pane: pane,
          groupSessionKey: descriptor.groupSessionKey,
        ));
      } else if (descriptor.isDiff) {
        restored.add(_ShellTab.diff(
          client: client,
          instanceUrl: inst.url,
          sessionId: descriptor.sessionId,
          diffPath: descriptor.diffPath!,
          title: descriptor.title,
          diffStaged: descriptor.diffStaged,
          diffUntracked: descriptor.diffUntracked,
          pane: pane,
          groupSessionKey: descriptor.groupSessionKey,
        ));
      } else if (descriptor.isFile) {
        restored.add(_ShellTab.file(
          client: client,
          instanceUrl: inst.url,
          filePath: descriptor.filePath!,
          title: descriptor.title,
          pane: pane,
          groupSessionKey: descriptor.groupSessionKey,
        ));
      } else if (descriptor.sessionId != null) {
        final mc = isLeadTab(
            sessionId: descriptor.sessionId, title: descriptor.title);
        if (mc &&
            restored
                .any((t) => t.isLead && t.instanceUrl == inst.url)) {
          continue;
        }
        restored.add(_ShellTab.session(
          client: client,
          instanceUrl: inst.url,
          sessionId: mc ? 'lead' : descriptor.sessionId,
          title: mc ? 'Lead' : descriptor.title,
          profile: descriptor.profile,
          pane: pane,
          groupSessionKey: descriptor.groupSessionKey,
        ));
      }
      if (restored.length > before) order.add(restored.last);
      if (identical(descriptor, activeD) && restored.length > before) {
        activeTab = restored.last;
      }
    }
    if (!mounted) return;
    _setState(() {
      if (restored.isNotEmpty) {
        _tabs
          ..clear()
          ..addAll(restored);
        _activeIndex = activeTab != null
            ? restored.indexOf(activeTab)
            : saved.activeIndex.clamp(0, restored.length - 1);
        _normalizeActiveIndex();
        final active = _activeIndex >= 0 ? _tabs[_activeIndex] : null;
        _active = active == null ? null : byUrl[active.instanceUrl];
        _client =
            _active == null ? null : DaemonClient(_active!.url, _active!.token);
      }
    });
    if (chats.isNotEmpty) _chatRestorePending[this] = true;
    _ensurePinnedLead();
    _persistTabs();
    _syncPage();
    if (chats.isEmpty) return;
    final isChatActive = activeD?.chat != null;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await _reopenChatTabs(chats);
      } finally {
        _chatRestorePending[this] = false;
      }
      if (!mounted) return;
      _restoreTabOrder(order);
      // Opening a chat focuses it; give focus back to the tab that had it.
      final want = isChatActive
          ? _tabs.where((t) => _chatOf(t) == activeD!.chat).lastOrNull
          : activeTab;
      if (want != null) _activateTabAt(want);
      _persistTabs();
    });
  }

  /// Chats reopen at the end of the strip; put every saved tab back in its
  /// saved slot, leaving tabs opened since then where they are.
  void _restoreTabOrder(List<Object> order) {
    final wanted = <_ShellTab>{
      for (final o in order)
        if (o is _ShellTab)
          o
        else if (_tabs.where((t) => _chatOf(t) == o).firstOrNull
            case final t?)
          t,
    }.where(_tabs.contains).toList();
    final slots = [
      for (var i = 0; i < _tabs.length; i++)
        if (wanted.contains(_tabs[i])) i
    ];
    if (slots.length != wanted.length) return;
    final active = _activeTab;
    _setState(() {
      for (var k = 0; k < slots.length; k++) {
        _tabs[slots[k]] = wanted[k];
      }
      if (active != null) _activeIndex = _tabs.indexOf(active);
    });
  }

  /// Reopens saved agent and group chat tabs, in their saved order. A chat
  /// that is gone, or on another machine, is skipped.
  Future<void> _reopenChatTabs(List<OpenTabDescriptor> chats) async {
    final client = _client;
    final url = _active?.url;
    if (client == null || url == null) return;
    List<CoordinationAgent>? agents;
    for (final d in chats) {
      if (!mounted) return;
      if (d.instanceUrl != url) continue;
      final chat = d.chat!;
      try {
        if (chat.startsWith('agent:')) {
          final id = chat.substring('agent:'.length);
          agents ??= await client.coordinationAgents();
          final a = agents.where((a) => a.id == id).firstOrNull;
          if (a != null && mounted) _openRightAgent(a);
        } else if (chat.startsWith('conv:')) {
          final ctx = _panelScopeKey.currentContext;
          if (ctx == null) return;
          await reopenConversation(
              ctx, client, chat.substring('conv:'.length), d.title);
        }
      } catch (_) {}
    }
  }

  _ShellTab _mcTabFor(Instance inst) => _ShellTab.session(
        client: DaemonClient(inst.url, inst.token),
        instanceUrl: inst.url,
        sessionId: 'lead',
        title: 'Lead',
      );

  void _ensurePinnedLead() {
    final inst = _active;
    final client = _client;
    if (inst == null) return;
    if (client != null) unawaited(client.leadOpen().catchError((_) => ''));
    if (!kMobile) return _ensureMainTab(inst);
    var same = 0;
    var foreign = 0;
    var extras = 0;
    var leftover = false;
    for (final t in _tabs) {
      if (!t.isLead) continue;
      if (t.instanceUrl != inst.url) {
        foreign++;
        continue;
      }
      if (same == 0) {
        leftover =
            !isDedicatedLeadSession(t.sessionId) || t.title != 'Lead';
      } else {
        extras++;
      }
      same++;
    }
    final alreadyPinned = same == 1 &&
        extras == 0 &&
        foreign == 0 &&
        !leftover &&
        _tabs.isNotEmpty &&
        _tabs.first.isLead &&
        _tabs.first.instanceUrl == inst.url;
    if (alreadyPinned) {
      if (_activeIndex < 0) {
        _setState(() => _activeIndex = 0);
        _persistTabs();
        _syncPage();
      }
      return;
    }
    if (foreign > 0 || extras > 0 || leftover) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    _setState(() {
      final activeKey = (_activeIndex >= 0 && _activeIndex < _tabs.length)
          ? _tabs[_activeIndex].key
          : null;
      SharedInbound? share;
      _ShellTab? kept;
      final next = <_ShellTab>[];
      for (final t in _tabs) {
        if (!t.isLead) {
          next.add(t);
          continue;
        }
        if (t.instanceUrl != inst.url) {
          _clearTabState(t.key);
          continue;
        }
        if (kept == null) {
          kept = t;
          share = t.inboundShare;
        } else {
          _clearTabState(t.key);
        }
      }
      if (kept == null ||
          !isDedicatedLeadSession(kept.sessionId) ||
          kept.title != 'Lead') {
        kept = _mcTabFor(inst)..inboundShare = share ?? kept?.inboundShare;
      }
      next.insert(0, kept);
      _tabs
        ..clear()
        ..addAll(next);
      final idx =
          activeKey == null ? 0 : _tabs.indexWhere((t) => t.key == activeKey);
      _activeIndex = idx >= 0 ? idx : 0;
    });
    _persistTabs();
    _syncPage();
  }

  /// Desktop: Lead is an ordinary tab. It opens by itself only when there
  /// would be none, and a Lead from another machine goes.
  void _ensureMainTab(Instance inst) {
    final foreign = [
      for (final t in _tabs)
        if (t.isLead && t.instanceUrl != inst.url) t
    ];
    if (foreign.isEmpty && _mainTabs.isNotEmpty) {
      if (_activeIndex < 0) _setState(_normalizeActiveIndex);
      return;
    }
    final active = _activeTab;
    _setState(() {
      for (final t in foreign) {
        _tabs.remove(t);
        _clearTabState(t.key);
      }
      if (_mainTabs.isEmpty) _tabs.add(_mcTabFor(inst));
      _activeIndex = active == null ? -1 : _tabs.indexOf(active);
      _normalizeActiveIndex();
      final t = _tabs[_activeIndex];
      _groupRootKey[t.pane] = t.key;
      _activeKey[t.pane] = t.key;
    });
    _persistTabs();
    _syncPage();
  }

  void _openLeadTab() {
    final inst = _active;
    if (inst == null) return;
    if (!kMobile) {
      final i =
          _tabs.indexWhere((t) => t.isLead && t.instanceUrl == inst.url);
      _openMainTab(i >= 0 ? null : _mcTabFor(inst), i);
      return;
    }
    _ensurePinnedLead();
    final i = _tabs
        .indexWhere((t) => t.isLead && t.instanceUrl == inst.url);
    if (i >= 0) {
      _activateTab(i);
      if (kMobile) {
        _setState(() {
          _mobileChatsOpen = false;
          _pushMobileRoute(_MobileRoute(
            home: _mobileHome,
            agent: _mobileAgent,
            inSession: true,
            sessionTabIndex: i,
          ));
        });
      }
    }
  }

  void _closeOthers(int keep) {
    if (keep < 0 || keep >= _tabs.length) return;
    final kept = _tabs[keep];
    final url = _active?.url;
    // Lead is pinned on the phone only.
    final survivors = <_ShellTab>[
      for (final tab in _tabs)
        if (identical(tab, kept) ||
            (kMobile && tab.isLead && tab.instanceUrl == url) ||
            (!kMobile && tab.groupSessionKey == kept.key))
          tab,
    ];
    final keptKeys = survivors.map((tab) => tab.key).toSet();
    final removed = _tabs
        .where((tab) => !keptKeys.contains(tab.key))
        .toList();
    final removedKeys = removed.map((tab) => tab.key).toList();
    for (final tab in removed) {
      tab.readout?.request?.complete();
    }
    _setState(() {
      _tabs
        ..clear()
        ..addAll(survivors);
      _activeIndex = _tabs.indexWhere((tab) => identical(tab, kept));
      if (_activeIndex < 0) _activeIndex = 0;
      for (final key in removedKeys) {
        _clearTabState(key);
      }
    });
    _ensurePinnedLead();
    _persistTabs();
    _syncPage();
  }

  void _closeAllTabs() {
    final url = _active?.url;
    _setState(() {
      for (final tab in _tabs.where((t) =>
          !t.isLead || (url != null && t.instanceUrl != url))) {
        tab.readout?.request?.complete();
        _clearTabState(tab.key);
      }
      _tabs.removeWhere(
          (t) => !t.isLead || (url != null && t.instanceUrl != url));
      _activeIndex = _tabs.isEmpty ? -1 : 0;
    });
    _ensurePinnedLead();
    _persistTabs();
    _syncPage();
  }

  bool _canCloseTab(_ShellTab t) =>
      (_isAuxiliary(t) && !t.isTerminal) ||
      t.isPrs ||
      t.isDraft ||
      t.isReadout ||
      t.isBoard;

  /// The last Lead tab stays: there is always something to read.
  bool _canCloseTopTab(_ShellTab t) =>
      !t.isLead || (!kMobile && _mainTabs.length > 1);

  void _closeTab(int i, {bool force = false}) {
    if (i < 0 || i >= _tabs.length) return;
    if (!force && !_canCloseTab(_tabs[i])) return;
    final closing = _tabs[i];
    closing.readout?.request?.complete();
    final key = closing.key;
    _setState(() {
      final orphans = [
        for (final t in _tabs)
          if (t.groupSessionKey == key) t,
      ];
      for (final t in orphans) {
        t.readout?.request?.complete();
        _clearTabState(t.key);
        _activeKey.removeWhere((_, k) => k == t.key);
      }
      _tabs.removeWhere((t) => t.groupSessionKey == key);

      _clearTabState(key);
      _activeKey.removeWhere((_, k) => k == key);
      _tabs.removeWhere((t) => t.key == key);
      _groupRootKey.removeWhere((_, root) => !_tabs.any((t) => t.key == root));
      _normalizeActiveIndex(i);
    });
    final inst = _active;
    if (!kMobile && inst != null) _ensureMainTab(inst);
    _persistTabs();
    _syncPage();
  }

  void _normalizeActiveIndex([int removedAt = -1]) {
    if (_tabs.isEmpty) {
      _activeIndex = -1;
      return;
    }
    if (removedAt >= 0 && removedAt < _activeIndex) _activeIndex--;
    final i = _activeIndex;
    if (i >= 0 && i < _tabs.length && !_isAuxiliary(_tabs[i])) return;
    _activeIndex = _tabs.indexWhere((t) => !_isAuxiliary(t));
  }

  void _activateTab(int i) {
    if (i < 0 || i >= _tabs.length) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _setState(() {
      _activeIndex = i;
      final tab = _tabs[i];
      _activePane = tab.pane;
      _groupRootKey[tab.pane] = tab.key;
      _activeKey[tab.pane] = tab.key;
    });
    _persistTabs();
    _syncPage();
  }

  (_ShellTab?, _RightTab?) _shownItemInPane(_Pane p) {
    final list = _tabsIn(p);
    final readouts = [
      for (final r in _rightTabs)
        if (r.pane == p) r
    ];
    final key = _activeKey[p];

    final selectedTab = list.where((t) => t.key == key).firstOrNull;
    _RightTab? selectedReadout;
    for (final r in readouts) {
      if (r.key == key) selectedReadout = r;
    }
    final shownTab = selectedTab ??
        (selectedReadout == null && list.isNotEmpty ? list.first : null);
    final shownReadout = selectedReadout ??
        (shownTab == null && readouts.isNotEmpty ? readouts.first : null);
    return (shownTab, shownReadout);
  }

  void _closeActiveTab() {
    final primaryPane = _focusedPane;
    final secondaryPane = primaryPane == _Pane.left ? _Pane.right : _Pane.left;

    bool tryCloseInwardTabIn(_Pane p) {
      if (p == _Pane.right &&
          _rightCollapsed &&
          _tabsIn(p).isEmpty &&
          !_rightTabs.any((r) => r.pane == p)) {
        return false;
      }
      final (shownTab, shownReadout) = _shownItemInPane(p);
      if (shownReadout != null) {
        final navigator = shownReadout.request?.navigatorKey.currentState;
        if (navigator != null && navigator.canPop()) {
          navigator.pop();
          return true;
        }
        _closeRightTab(shownReadout.key);
        return true;
      }
      if (shownTab != null && _isAuxiliary(shownTab)) {
        if (shownTab.isTerminal) {
          _hideTabView(p, shownTab);
        } else {
          _closePaneTab(shownTab);
        }
        return true;
      }
      return false;
    }

    if (tryCloseInwardTabIn(primaryPane)) return;
    if (!_rightCollapsed && tryCloseInwardTabIn(secondaryPane)) return;

    final active = _activeTab;
    if (active != null && _canCloseTopTab(active)) {
      _closeTabAt(active, force: true);
    }
  }

  void _activateMainTab(int index) {
    final mains = _mainTabs;
    if (mains.isEmpty) return;
    if (index >= mains.length) {
      index = mains.length - 1;
    }
    if (index < 0) index = 0;
    _activateTabAt(mains[index]);
  }

  void _activateRelativeMainTab(int delta) {
    final mains = _mainTabs;
    if (mains.length < 2) return;
    final active = _activeTab;
    final currentIndex = active != null ? mains.indexOf(active) : -1;
    final nextIndex =
        currentIndex >= 0 ? (currentIndex + delta) % mains.length : 0;
    final target = mains[nextIndex < 0 ? nextIndex + mains.length : nextIndex];
    _activateTabAt(target);
  }

  void _openPrsTab(GithubStatus status) {
    final root = _activeTab;
    if (root == null || root.sessionId == null) return;
    final existing =
        _tabs.indexWhere((t) => t.isPrs && t.instanceUrl == root.instanceUrl);
    _openMainTab(
        existing >= 0
            ? null
            : _ShellTab.prs(
                client: root.client,
                instanceUrl: root.instanceUrl,
                session: root.sessionId!,
                github: status,
              ),
        existing);
  }

  /// Click model A: a sidebar or list click switches to the tab if it is open,
  /// else loads into the active tab. Cmd or Ctrl asks for a new tab.
  bool get _newTabIntent =>
      !kMobile &&
      (middleClickOpen ||
          HardwareKeyboard.instance.isMetaPressed ||
          HardwareKeyboard.instance.isControlPressed);

  /// The index a new page may take over, or -1 when it must be a new tab.
  int _replaceableIndex() {
    if (kMobile || _newTabIntent || _forceNewTab) return -1;
    final i = _activeIndex;
    if (i < 0 || i >= _tabs.length) return -1;
    final t = _tabs[i];
    if (t.pane != _Pane.left || _isAuxiliary(t) || t.isDraft) return -1;
    // A file, a diff or a terminal you can see hangs off this tab. Shells
    // that are only waiting in the background move to the next one.
    if (_tabs.any((x) => x.groupSessionKey == t.key && !_isWaitingShell(x))) {
      return -1;
    }
    // Place pages are where you open things from; keep them.
    if (_isPlaceTab(t)) return -1;
    return i;
  }

  bool _isWaitingShell(_ShellTab t) =>
      t.isTerminal && t.termSessionKey == null && _hiddenTabs.contains(t.key);

  /// Sessions, Tasks, Artifacts, Agents and PRs: destinations that always
  /// get their own tab and are never replaced.
  bool _isPlaceTab(_ShellTab t) {
    if (t.isBoard || t.isPrs) return true;
    final purpose = t.readout?.request?.purpose;
    return purpose == ShellPanelPurpose.sessions ||
        purpose == ShellPanelPurpose.agents ||
        purpose == ShellPanelPurpose.artifacts ||
        purpose == ShellPanelPurpose.pullRequests;
  }

  /// Puts [tab] in the active tab's place, else appends it. Returns its index.
  int _placeTab(_ShellTab tab) {
    final r = _isPlaceTab(tab) ? -1 : _replaceableIndex();
    if (r < 0) {
      _tabs.add(tab);
      return _tabs.length - 1;
    }
    final old = _tabs[r];
    old.readout?.request?.complete();
    _tabs[r] = tab;
    for (final t in _tabs) {
      if (t.groupSessionKey == old.key) t.groupSessionKey = tab.key;
    }
    _clearTabState(old.key);
    _activeKey.removeWhere((_, k) => k == old.key);
    _groupRootKey.removeWhere((_, k) => k == old.key);
    return r;
  }

  /// The sidebar place a tab shows (Sessions, Tasks or Artifacts), or null.
  String? _placeOf(_ShellTab t) {
    if (t.isBoard) return 'tasks';
    return switch (t.readout?.request?.purpose) {
      ShellPanelPurpose.sessions => 'sessions',
      ShellPanelPurpose.artifacts => 'artifacts',
      _ => null,
    };
  }

  /// Desktop: the sidebar's places share one tab. Opening one takes the slot
  /// of another that is open, so clicking Sessions, then Tasks, then
  /// Artifacts leaves one tab, not three.
  int _placeSlot(_ShellTab tab) {
    if (kMobile || _newTabIntent || _forceNewTab) return -1;
    final place = _placeOf(tab);
    if (place == null) return -1;
    return _tabs.indexWhere((t) {
      final p = _placeOf(t);
      return p != null && p != place && t.instanceUrl == tab.instanceUrl;
    });
  }

  void _openMainTab(_ShellTab? tab, int existing) {
    if (tab != null && existing < 0) {
      final slot = _placeSlot(tab);
      if (slot >= 0) {
        _setState(() {
          _listOver = false;
          final old = _tabs[slot];
          old.readout?.request?.complete();
          tab.pane = _Pane.left;
          _tabs[slot] = tab;
          _activeIndex = slot;
          _activePane = _Pane.left;
          for (final p in _Pane.values) {
            if (_activeKey[p] == old.key) _activeKey.remove(p);
            if (_groupRootKey[p] == old.key) _groupRootKey.remove(p);
          }
          _groupRootKey[_Pane.left] = tab.key;
          _activeKey[_Pane.left] = tab.key;
        });
        _persistTabs();
        _syncPage();
        return;
      }
    }
    if (_newTabIntent && !_forceNewTab) {
      // Middle or Cmd/Ctrl click opens beside, without taking focus.
      if (existing < 0) {
        _setState(() => _placeTab(tab!..pane = _Pane.left));
        _persistTabs();
      }
      return;
    }
    _setState(() {
      _listOver = false;
      if (existing >= 0) {
        _activeIndex = existing;
      } else {
        _activeIndex = _placeTab(tab!..pane = _Pane.left);
      }
      final t = _tabs[_activeIndex];
      _activePane = _Pane.left;
      _groupRootKey[_Pane.left] = t.key;
      _activeKey[_Pane.left] = t.key;
    });
    _persistTabs();
    _syncPage();
  }

  void _openReadoutTab(_RightTab r) {
    final root = _activeTab;
    final c = _client;
    final url = _active?.url;
    if (c == null || url == null) return;
    final probe = _ShellTab.readoutTab(
        client: c, instanceUrl: url, tab: r, origin: root?.key);
    final existing = _tabs.indexWhere((t) => t.key == probe.key);
    _setState(() {
      _rightTabs.removeWhere((x) => x.key == r.key);
      _activeKey.removeWhere((_, k) => k == r.key);
    });
    final inner = !kMobile &&
        root != null &&
        root.sessionId != null &&
        !r.isAgent &&
        r.request?.purpose != ShellPanelPurpose.conversation &&
        // The canvas needs the wide main area, never the side pane.
        r.request?.purpose != ShellPanelPurpose.canvas &&
        r.request?.purpose != ShellPanelPurpose.artifacts &&
        r.request?.purpose != ShellPanelPurpose.sessions &&
        // Pull requests are a place of their own: a main tab, never a panel.
        r.request?.purpose != ShellPanelPurpose.pullRequests;
    if (inner) {
      _openInnerTab(probe, existing);
    } else {
      _openMainTab(existing >= 0 ? null : probe, existing);
    }
  }

  /// Desktop: docks a session view beside the session's Chat tab.
  /// Where images, files, artifacts and session views open: beside the chat
  /// when the secondary pane is open, so the chat stays in view.
  _Pane get _canvasPane =>
      !kMobile && !_rightCollapsed ? _Pane.right : _focusedPane;

  void _openInnerTab(_ShellTab probe, int existing) {
    final pane = _canvasPane;
    final group = _activeGroupKeyFor(pane) ?? _activeTab?.key;
    if (group == null) return;
    sessionRailCollapsed.value = true;
    _setState(() {
      final t = existing >= 0 ? _tabs[existing] : probe;
      t
        ..pane = pane
        ..groupSessionKey = group;
      if (existing < 0) _tabs.add(t);
      _groupRootKey[pane] = group;
      _dockAux(pane, t.key);
    });
    _syncPage();
  }

  void _openFileTab(DaemonClient client, String url, String path, String name) {
    // Desktop: files open in the main pane beside the chat, so the panel they
    // were picked from stays where it is.
    final pane = kMobile ? _canvasPane : _Pane.left;
    final group = _activeGroupKeyFor(pane) ?? _activeTab?.key;
    if (group == null) return;
    if (kMobile) sessionRailCollapsed.value = true;
    final existing = _tabs.indexWhere(
        (t) => t.isFile && t.instanceUrl == url && t.filePath == path);
    _setState(() {
      if (existing >= 0) {
        final t = _tabs[existing];
        t
          ..pane = pane
          ..groupSessionKey = group;
        _dockAux(pane, t.key);
      } else {
        _tabs.add(_ShellTab.file(
          client: client,
          instanceUrl: url,
          filePath: path,
          title: name,
          pane: pane,
          groupSessionKey: group,
        ));
        _dockAux(pane, _tabs.last.key);
      }
    });
    _persistTabs();
    _syncPage();
  }

  Future<void> _openTaskTabById(DaemonClient client, String taskId) async {
    final url = _active?.url ?? '';
    try {
      final task = await client.getTask(taskId);
      if (mounted) _openTaskTab(client, url, task);
    } catch (_) {}
  }

  void _openTaskTab(DaemonClient client, String url, TaskItem task) {
    final pane = _focusedPane;
    final group = _activeGroupKeyFor(pane) ?? _activeTab?.key;
    if (group == null) return;
    final existing = _tabs.indexWhere(
        (t) => t.isTask && t.instanceUrl == url && t.taskId == task.id);
    _setState(() {
      if (existing >= 0) {
        final t = _tabs[existing];
        t
          ..pane = pane
          ..groupSessionKey = group;
        _dockAux(pane, t.key);
      } else {
        _tabs.add(_ShellTab.task(
          client: client,
          instanceUrl: url,
          taskId: task.id,
          title: task.title.trim().isEmpty ? 'Task' : task.title.trim(),
          pane: pane,
          groupSessionKey: group,
        ));
        _dockAux(pane, _tabs.last.key);
      }
    });
    _syncPage();
  }

  void _openDiffTab(
    DaemonClient client,
    String url,
    String sessionId,
    GitFile f,
  ) {
    final pane = kMobile ? _focusedPane : _Pane.left;
    final group = _activeGroupKeyFor(pane) ?? _activeTab?.key;
    if (group == null) return;
    final staged = f.staged && !f.unstaged;
    final name = lastPathSegment(f.path, ifEmpty: f.path);
    final existing = _tabs.indexWhere((t) =>
        t.isDiff &&
        t.instanceUrl == url &&
        t.sessionId == sessionId &&
        t.diffPath == f.path &&
        t.diffStaged == staged &&
        t.diffUntracked == f.untracked);
    _setState(() {
      if (existing >= 0) {
        final t = _tabs[existing];
        t
          ..pane = pane
          ..groupSessionKey = group;
        _dockAux(pane, t.key);
      } else {
        _tabs.add(_ShellTab.diff(
          client: client,
          instanceUrl: url,
          sessionId: sessionId,
          diffPath: f.path,
          title: name,
          diffStaged: staged,
          diffUntracked: f.untracked,
          pane: pane,
          groupSessionKey: group,
        ));
        _dockAux(pane, _tabs.last.key);
      }
    });
    _persistTabs();
    _syncPage();
  }

  /// Opens the session's workspace as a top-level tab, focusing an existing one.
  void _openWorkspaceTab(DaemonClient client, String url, String sessionId,
      String project, String path) {
    final existing = _tabs.indexWhere((t) =>
        t.isWorkspace &&
        t.instanceUrl == url &&
        t.workspaceSession == sessionId);
    if (!kMobile && _activeTab?.sessionId == sessionId) {
      _openInnerTab(
          existing >= 0
              ? _tabs[existing]
              : _ShellTab.workspace(
                  client: client,
                  instanceUrl: url,
                  session: sessionId,
                  project: project,
                  path: path,
                ),
          existing);
      return;
    }
    _openMainTab(
        existing >= 0
            ? null
            : _ShellTab.workspace(
                client: client,
                instanceUrl: url,
                session: sessionId,
                project: project,
                path: path,
              ),
        existing);
  }

  void _closeTabByKey(String key) {
    final t = _tabs.where((t) => t.key == key).firstOrNull;
    if (t != null) {
      _closePaneTab(t);
    } else {
      final i = _tabs.indexWhere((t) => t.key == key);
      if (i >= 0) _closeTab(i);
    }
  }

  void _recordTabHistory() {
    final valid = {for (final t in _mainTabs) t.key};
    for (var i = _tabHistory.length - 1; i >= 0; i--) {
      if (!valid.contains(_tabHistory[i])) {
        _tabHistory.removeAt(i);
        if (i <= _tabHistoryPos) _tabHistoryPos--;
      }
    }
    for (var i = _tabHistory.length - 1; i > 0; i--) {
      if (_tabHistory[i] == _tabHistory[i - 1]) {
        _tabHistory.removeAt(i);
        if (i <= _tabHistoryPos) _tabHistoryPos--;
      }
    }
    if (_tabHistory.isEmpty) {
      _tabHistoryPos = -1;
    } else {
      _tabHistoryPos = _tabHistoryPos.clamp(0, _tabHistory.length - 1);
    }
    final active = _activeTab;
    if (active != null && !_navigatingHistory) {
      if (_tabHistoryPos < 0 || _tabHistory[_tabHistoryPos] != active.key) {
        if (_tabHistoryPos + 1 < _tabHistory.length) {
          _tabHistory.removeRange(_tabHistoryPos + 1, _tabHistory.length);
        }
        _tabHistory.add(active.key);
        _tabHistoryPos = _tabHistory.length - 1;
      }
    }
    _navigatingHistory = false;
  }

  bool get _canNavigateBack => _tabHistoryPos > 0;
  bool get _canNavigateForward =>
      _tabHistoryPos >= 0 && _tabHistoryPos < _tabHistory.length - 1;

  void _navigateBack() {
    if (!_canNavigateBack) return;
    final targetKey = _tabHistory[_tabHistoryPos - 1];
    final i = _tabs.indexWhere((t) => t.key == targetKey);
    if (i < 0) return;
    _navigatingHistory = true;
    TabEnter.direction = -1;
    _tabHistoryPos--;
    _activateTab(i);
  }

  void _navigateForward() {
    if (!_canNavigateForward) return;
    final targetKey = _tabHistory[_tabHistoryPos + 1];
    final i = _tabs.indexWhere((t) => t.key == targetKey);
    if (i < 0) return;
    _navigatingHistory = true;
    TabEnter.direction = 1;
    _tabHistoryPos++;
    _activateTab(i);
  }

  void _activateTabAt(_ShellTab t) {
    final i = _tabs.indexOf(t);
    if (i >= 0) _activateTab(i);
  }

  void _openNeedsYou() {
    final directory = {for (final a in _coordinationAgents) a.id: a};
    final sessions = [
      for (final s in _sessions ?? const <SessionInfo>[])
        if (directory[crewOwner(s)]?.needsYouItems == null &&
            sessionNeedsYou(s))
          s
    ];
    final owners = {
      for (final s in sessions)
        if (crewOwner(s) != null) crewOwner(s)!
    };
    final asks = [
      for (final a in _coordinationAgents)
        if (a.needsYouCount > 0 && !owners.contains(a.id)) a
    ];
    if (sessions.length + asks.length == 1) {
      if (sessions.isNotEmpty) {
        final s = sessions.first;
        _openSession(s.id, s.title, s.profile);
      } else {
        final agent = asks.first;
        final client = _client;
        if (client != null && agent.nextAttention != null) {
          unawaited(openAgentAttentionList(context, client, agent,
              sessions: _sessions ?? const [],
              onSession: (s) => _openSession(s.id, s.title, s.profile),
              onFallback: () => _openRightAgent(agent)));
        } else {
          _openRightAgent(agent);
        }
      }
      return;
    }
    SidebarState.openSessionsPage(
        filter: sessions.isEmpty ? null : SessionsFilter.needsYou);
  }

  void _openTasksTab() {
    final client = _client;
    final url = _active?.url;
    if (client == null || url == null) return;
    final existing = _tabs.indexWhere((t) => t.isBoard && t.instanceUrl == url);
    _openMainTab(
        existing >= 0
            ? null
            : _ShellTab.board(client: client, instanceUrl: url),
        existing);
  }

  /// The session the machine-wide tiles borrow when they need one: the open
  /// chat, else the newest session in the list.
  String? _tileSessionId() {
    final t = _activeTab;
    if (t != null && t.sessionId != null && !t.isLead) {
      return t.sessionId;
    }
    final list = _sessions ?? const <SessionInfo>[];
    return list.isEmpty ? null : list.first.id;
  }

  Future<void> _openPullRequestsTile() async {
    final client = _client;
    final url = _active?.url;
    final session = _tileSessionId();
    if (client == null || url == null) return;
    if (session == null) {
      toast(context, 'Open a session to browse its pull requests.');
      return;
    }
    final existing = _tabs.indexWhere((t) => t.isPrs && t.instanceUrl == url);
    if (existing >= 0) {
      _openMainTab(null, existing);
      return;
    }
    GithubStatus? status;
    try {
      status = await client.githubStatus(session);
    } catch (_) {}
    if (!mounted) return;
    if (status == null) {
      toast(context, 'No GitHub repository found for this session.');
      return;
    }
    _openMainTab(
        _ShellTab.prs(
            client: client, instanceUrl: url, session: session, github: status),
        -1);
  }

  void _openWakesTile() {
    final client = _client;
    if (client == null) return;
    _openReadoutTab(_RightTab.request(ShellPanelRequest(
      purpose: ShellPanelPurpose.wakes,
      id: 'wakes',
      client: client,
      title: 'Wakes',
      builder: (_, close) => WakesScreen(client: client, embedded: true, tab: true),
    )));
  }

  void _openThreadsTab() {
    final client = _client;
    if (client == null) return;
    _openReadoutTab(_RightTab.request(ShellPanelRequest(
      purpose: ShellPanelPurpose.openThreads,
      id: 'open-threads',
      client: client,
      title: 'Open threads',
      builder: (_, close) =>
          OpenThreadsScreen(client: client, tab: true),
    )));
  }

  String? _agentForTab(_ShellTab t) {
    if (t.isReadout && t.readout?.isAgent == true) return t.readout!.agent!.id;
    final id = t.sessionId;
    if (id == null) return null;
    return displayAgentIdForSessionId(id, _sessions ?? const <SessionInfo>[]);
  }

  /// Waiting sessions plus daemon-reported agent asks, deduplicated by agent,
  /// for the Lead tab badge and the status bar.
  int get _mcAttentionCount => shellNeedsYouCount(
        _sessions ?? const <SessionInfo>[],
        _coordinationAgents,
      );

  String? _folderForTab(_ShellTab t) {
    if (t.isLead || t.isBoard || t.isReadout) {
      return null;
    }
    if (t.isDraft) {
      final f = t.draftFolder?.trim() ?? '';
      return f.isEmpty ? null : lastPathSegment(f, ifEmpty: f);
    }
    if (t.sessionId != null) {
      for (final s in _sessions ?? const <SessionInfo>[]) {
        if (s.id == t.sessionId) {
          final f = s.projectFolder.trim();
          return f.isEmpty ? null : lastPathSegment(f, ifEmpty: f);
        }
      }
      final ws = _macSessionStatuses[t.key]?.state?.workspace.trim() ?? '';
      return ws.isEmpty ? null : lastPathSegment(ws, ifEmpty: ws);
    }
    if (t.isFile) {
      final path = t.filePath ?? '';
      final slash = path.lastIndexOf('/');
      final parent = slash > 0 ? path.substring(0, slash) : '';
      return parent.isEmpty ? null : lastPathSegment(parent, ifEmpty: parent);
    }
    return null;
  }

  /// A finished session the user has not looked at since it finished.
  bool _tabUnread(ShellTab t) {
    final id = t.sessionId;
    if (id == null || t.isLead) return false;
    final s = _sessions?.where((x) => x.id == id).firstOrNull;
    final done = s?.finishedAt;
    if (s == null || done == null || s.running) return false;
    final local = _seenLocal[id];
    if (local != null && local >= done) return false;
    final seen = s.userSeenAt;
    return seen == null || seen < done;
  }

  /// Every tab in the reader: the main ones, each followed by the files,
  /// diffs and terminals open under it while it is the current one.
  List<_ShellTab> get _stripTabs {
    final active = _activeTab;
    final shown = _tabsIn(_Pane.left);
    return [
      for (final t in _mainTabs) ...[
        t,
        if (t == active)
          for (final x in shown)
            if (_isAuxiliary(x)) x,
      ],
    ];
  }

  /// The strip over the reader; nothing with a single tab.
  Widget _readerStrip(
      VoidCallback onDragStarted, void Function(DraggableDetails) onDragEnd) {
    final tabs = _stripTabs;
    final desk = _activeAgent;
    return ListenableBuilder(
      listenable: agentWorkView,
      builder: (context, _) {
        final onDesk = desk != null &&
            desk.id != 'lead' &&
            agentWorkView.value.contains(desk.id);
        if (tabs.length < 2 && !onDesk) return const SizedBox.shrink();
        return ShellTabStripFrame(
          tabs: _mainTabsRow(tabs, onDragStarted, onDragEnd),
          trailing: [
            if (onDesk)
              _DeskWorkChip(onClose: () => setAgentWorkView(desk.id, false)),
          ],
        );
      },
    );
  }

  Widget _mainTabsRow(List<_ShellTab> tabs, VoidCallback onDragStarted,
          void Function(DraggableDetails) onDragEnd) =>
      MainTabsStrip(
        controller: _stripController,
        tabs: tabs,
        activeTab: _shownItemInPane(_Pane.left).$1 ?? _activeTab,
        statusForTab: _statusForTab,
        canCloseTab: (t) => _isAuxiliary(t) || _canCloseTopTab(t),
        onActivateTab: (t) => _isAuxiliary(t)
            ? _activateIn(_Pane.left, t)
            : _activateTabAt(t),
        onCloseTab: (t) => t.isTerminal
            ? _hideTabView(_Pane.left, t)
            : _isAuxiliary(t)
                ? _closePaneTab(t)
                : _closeTabAt(t, force: true),
        draggable: _isAuxiliary,
        onDragStarted: onDragStarted,
        onDragEnd: onDragEnd,
        onNewSession: _newSessionFlow,
        chipKeyFor: (key) => _chipKeys.putIfAbsent(key, () => GlobalKey()),
        providerFor: (t) => _tabProviders[t.profile],
        agentFor: _agentForTab,
        folderFor: _folderForTab,
        unreadFor: _tabUnread,
        onCloseOthers: () {
          final a = _activeTab;
          final i = a == null ? -1 : _tabs.indexOf(a);
          if (i >= 0) _closeOthers(i);
        },
        onCloseAll: _closeAllTabs,
      );

  /// Opens a list item by its seam key, in the current tab.
  void _openDeskItem(String key) => SidebarState.openItem(key);

}

/// Says the agent's desk is showing instead of its chat, with the way back.
class _DeskWorkChip extends StatelessWidget {
  const _DeskWorkChip({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Row(
        key: const ValueKey('desk-work-chip'),
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon('layers', size: 13, color: AppColors.fg3),
          const SizedBox(width: 6),
          Text('Desk work', style: sans(12, color: AppColors.fg1)),
          IconBtn('x',
              size: 28, iconSize: 11, tooltip: 'Back to chat', onTap: onClose),
        ],
      );
}
