part of 'session_rail.dart';

/// The panel's pages: the Overview, and the pages reached from it or from More.
extension _RailPages on _SessionRailState {
  void _go(String? page, {bool under = false}) => _set(() {
        _page = page;
        _under = under;
        _file = null;
        _laneFilter = 0;
        _armedRewind = null;
      });

  void _takeFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _keys.requestFocus();
      });

  void _openFile(ChangedFile f) {
    _set(() => _file = f);
    _takeFocus();
  }

  bool get _turnFileOpen =>
      _page == 'turn' && sessionRailTurn.value?.file != null;

  bool get _deeper =>
      _file != null || _turnFileOpen || (_page != null && _under);

  void _back() {
    if (_file != null) {
      _set(() => _file = null);
    } else if (_turnFileOpen) {
      final t = sessionRailTurn.value!;
      sessionRailTurn.value = (event: t.event, file: null);
    } else if (_deeper) {
      _go(null);
    } else {
      return _close();
    }
    _takeFocus();
  }

  void _close() {
    widget.floating
        ? sessionRailFloating.value = false
        : setSessionRailCollapsed(true);
    final opener = sessionRailOpener;
    sessionRailOpener = null;
    if (_keys.hasFocus && (opener?.context?.mounted ?? false)) {
      opener!.requestFocus();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      if (e is KeyDownEvent) {
        movingByKeyboard.value = true;
        _back();
      }
      return KeyEventResult.handled;
    }
    return node.hasPrimaryFocus && (_changes.currentState?.onKey(e) ?? false)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  Widget _pane() => Focus(
        focusNode: _keys,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [_head(), Expanded(child: _pageBody())],
        ),
      );

  static String? _tabLabel(String page) => switch (page) {
        'lanes' => 'Lanes',
        'jobs' => 'Jobs',
        'checkpoints' => 'Checkpoints',
        'wakes' => 'Wakes',
        'usage' => 'Usage',
        'memory' => 'Memory',
        'changes' => 'Changes',
        'files' => 'Files',
        'turn' => 'Files changed',
        _ => null,
      };

  Widget _head() {
    final turn = _page == 'turn' ? sessionRailTurn.value : null;
    final title = _file?.name ??
        turn?.file?.name ??
        (turn != null
            ? turnChangesTitle(turn.event)
            : _page == null
                ? null
                : _tabLabel(_page!));
    return PanelTitleBar(
      title: title ?? 'Overview',
      onBack: _deeper || widget.floating ? _back : null,
      onMore: _railMenu,
      onClose: _close,
    );
  }

  String get _resumeLabel => switch (widget.resumeMode) {
        'lean' => 'Lean',
        'full' => 'Full',
        _ => 'Ask',
      };

  void _railMenu(BuildContext ctx) {
    final w = widget;
    final s = w.state;
    final cps = s?.checkpoints.length ?? 0;
    final lanes = s?.lanes.where((l) => l.running).length ?? 0;
    final jobs = _procsFailed
        ? 0
        : (_procs ?? const []).where((p) => p['running'] == true).length;
    final files = _git?.ok == true && !_gitFailed ? _git!.files.length : 0;
    final wide = sessionRailWide.value;
    String? count(int n) => n > 0 ? '$n' : null;
    PaneAddEntry e(String page, {String? meta}) => PaneAddEntry(
        label: _tabLabel(page)!,
        meta: meta,
        checked: _page == page,
        onTap: () {
          _go(page);
          _takeFocus();
        });
    final own = _changes.currentState?.menu ?? const <PaneAddEntry>[];
    final pages = [
      if (_page != null)
        PaneAddEntry(
            label: 'Overview',
            onTap: () {
              _go(null);
              _takeFocus();
            }),
      if (w.onChanges != null) e('changes', meta: count(files)),
      if (w.onFiles != null) e('files'),
      if (w.onShell != null)
        PaneAddEntry(label: 'Terminal', onTap: w.onShell!),
      e('checkpoints', meta: count(cps)),
      e('memory'),
      if (w.onDeliverables != null)
        PaneAddEntry(
            label: 'Shared files',
            meta: count(_artifacts.length),
            onTap: w.onDeliverables!),
      if (w.onPullRequests != null)
        PaneAddEntry(
            label: 'Pull requests',
            onTap: w.onPullRequests!),
      e('lanes', meta: lanes > 0 ? '$lanes running' : null),
      e('jobs', meta: jobs > 0 ? '$jobs running' : null),
      PaneAddEntry(
          label: 'Model and effort',
          meta: w.profileLabel,
          onTap: w.onModel),
      PaneAddEntry(
          label: 'Cold resume',
          meta: _resumeLabel,
          onTap: w.onCycleResume),
      e('wakes'),
      e('usage'),
      if (!w.floating)
        PaneAddEntry(
            label: wide ? 'Restore width' : 'Widen panel',
            onTap: () => sessionRailWide.value = !wide),
    ];
    showPaneAddMenu(
      ctx,
      title: own.isEmpty ? 'Panel' : _file?.name ?? 'Changes',
      views: own.isEmpty ? pages : own,
      pages: own.isEmpty ? const [] : pages,
    );
  }

  /// Changes, Files and Memory scroll themselves and carry their own insets.
  Widget _pageBody() => switch (_page) {
        'turn' => _turnPage(),
        'memory' => DeskMemoryView(
            client: widget.client,
            sessionId: widget.sessionId,
            workspace: widget.state?.workspace),
        'changes' => ChangesPanel(
            key: _changes,
            client: widget.client,
            workspace: (widget.state?.workspace ?? '').trim(),
            sessionId: widget.sessionId,
            events: widget.state?.events,
            file: _file,
            focused: _keysOn,
            onOpen: _openFile,
            onWorkspace: widget.onChanges,
            onOpenTab: widget.onOpenDiff,
          ),
        'files' => FileTreeSidebarPanel(
            client: widget.client,
            workspacePath: (widget.state?.workspace ?? '').trim(),
            showHeader: false,
            onOpenFile: widget.onOpenFile ?? (_, __) {},
          ),
        _ => SingleChildScrollView(
            key: ValueKey('rail-${_page ?? 'root'}'),
            padding:
                const EdgeInsets.fromLTRB(kPanelRowSide, 0, kPanelRowSide, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: switch (_page) {
                'lanes' => _lanesPage(),
                'jobs' => _jobsPage(),
                'checkpoints' => _checkpointsPage(),
                'usage' => _usagePage(),
                'wakes' => [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: AgentWakePanel(
                        client: widget.client,
                        owner: widget.sessionId,
                        name: _titleOr(widget.sessionId),
                        onChanged: _load,
                      ),
                    )
                  ],
                _ => _overview(),
              },
            ),
          ),
      };

  /// One turn's files, and a file's changes one level under them.
  Widget _turnPage() {
    final t = sessionRailTurn.value;
    // This page fills the panel itself, outside the pages' padded column,
    // so its words take the panel's whole text inset.
    if (t == null) {
      return Align(
          alignment: Alignment.topCenter,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: kPanelRowSide),
              child: _empty('Nothing to show.')));
    }
    final f = t.file;
    if (f == null) {
      return TurnChangesList(
        key: const ValueKey('rail-turn'),
        event: t.event,
        onOpenFile: (file) {
          sessionRailTurn.value = (event: t.event, file: file);
          _takeFocus();
        },
      );
    }
    final from = t.event['from']?.toString() ?? '';
    final to = t.event['to']?.toString() ?? '';
    if (from.isEmpty || to.isEmpty) {
      // An older service keeps no snapshots: show the file as it is now.
      // Under the title, as the other pages' notes are, not in the middle
      // of the panel this page fills.
      return Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: kPanelSide),
            child: DeskLineNote(
              f.status == 'deleted'
                  ? '${f.name} was deleted in this turn.'
                  : 'The computer keeps no copy of this turn\u2019s changes.',
              side: 0,
              action: f.status == 'deleted' || widget.onOpenFile == null
                  ? null
                  : DeskAct('Open file',
                      onTap: () =>
                          widget.onOpenFile!(_fullPath(f.path), f.name)),
            ),
          ));
    }
    return GitFileDiffView(
      key: ValueKey('rail-turn-${f.path}'),
      client: widget.client,
      sessionId: widget.sessionId,
      file: f.path,
      staged: false,
      untracked: false,
      embedded: true,
      nameInHeader: false,
      load: () => widget.client.turnDiff(widget.sessionId,
          from: from, to: to, path: f.path, old: f.from),
    );
  }

  String _fullPath(String rel) {
    final ws = (widget.state?.workspace ?? '').trim();
    return rel.startsWith('/') || ws.isEmpty
        ? rel
        : '${ws.endsWith('/') ? ws : '$ws/'}$rel';
  }

  String _titleOr(String other) {
    final t = (widget.state?.title ?? '').trim();
    return t.isEmpty ? other : t;
  }

  Widget _padded(Widget child, {double top = 0}) => Padding(
      padding: EdgeInsets.fromLTRB(kPanelBleed, top, kPanelBleed, 0),
      child: child);

  Widget _empty(String text) =>
      _padded(Text(text, style: panelText(color: AppColors.fg2)), top: 8);

  Widget _failure(String text, String retry, VoidCallback onTap) =>
      Semantics(
          liveRegion: true,
          child: DeskLineNote(text,
              side: 0, action: DeskAct(retry, onTap: onTap)));

  List<Widget> _overview() {
    final s = widget.state;
    final w = widget;
    if (s == null && _loading) {
      return const [
        DeskLate(child: DeskLineLoading('Loading details', side: kPanelBleed)),
      ];
    }
    if (s == null && _loadFailed) {
      return [
        _padded(_failure("Couldn't load details. The session still runs.",
            'Retry', _load)),
      ];
    }
    final t = _tasks.where((t) => t.sessionId == w.sessionId).firstOrNull;
    final git = _git;
    final gitFiles = git != null && git.ok ? git.files : const <GitFile>[];
    // Neither an unread Git nor what was edited earlier is a count of now.
    final unread = (s?.workspace ?? '').trim().isNotEmpty &&
        (_gitFailed || (git != null && !git.ok && !git.notRepo));
    final ws = (s?.workspace ?? '').trim();
    final pct = _contextPct(s);
    final shared = _artifacts.reversed.take(4).toList();
    final pr = w.session?.pr;
    final lines = w.session?.shownChanges;
    final lifetime = lines == null || lines.added + lines.removed == 0
        ? null
        : [
            '+${compactCount(lines.added)} \u2212${compactCount(lines.removed)}',
            if (lines.files > 0)
              'in ${lines.files} ${lines.files == 1 ? 'file' : 'files'}',
          ].join(' ');

    return [
      _hero(s),
      if (pct != null)
        _padded(
            top: 11,
            DeskPanelMeter(
                label: 'Context used',
                value: '${pct.round()}%',
                fraction: pct / 100)),
      const DeskPanelLabel('Open'),
      // The session's own pull request, which its report page used to show.
      if (pr != null && pr.number > 0)
        DeskPanelRow(
            icon: 'git-pull-request-arrow',
            label: 'Pull request',
            value: ['#${pr.number}', if (pr.state.isNotEmpty) pr.state]
                .join(' '),
            chevron: w.onOpenPullRequest != null,
            onTap: w.onOpenPullRequest == null
                ? null
                : () => w.onOpenPullRequest!(pr.number)),
      DeskPanelRow(
          leading: const DeskDiffGlyph(),
          label: 'Changes',
          // What the session changed over its whole life, quietly under
          // what Git has open now; once committed, only this is left.
          sub: lifetime,
          value: unread
              ? 'Not checked'
              : git == null
                  ? null
                  : git.ok
                      ? switch (gitFiles.length) {
                          0 => 'No changes',
                          1 => '1 file',
                          final n => '$n files',
                        }
                      : 'No Git',
          chevron: true,
          onTap: () => _go('changes', under: true)),
      if (w.onFiles != null)
        DeskPanelRow(
            icon: 'folder',
            label: 'Files',
            value: ws.isEmpty ? null : lastPathSegment(ws, ifEmpty: ws),
            chevron: true,
            onTap: () => _go('files', under: true)),
      if (w.onShell != null)
        DeskPanelRow(
            icon: 'terminal',
            label: 'Terminal',
            chevron: true,
            onTap: w.onShell),
      if (unread)
        _padded(
            top: 8,
            _failure("Couldn't check Git for current changes.", 'Retry status',
                _retryLive)),
      // The changed files and the last steps live under Changes and in
      // the chat itself; the overview keeps to what to open.
      if (shared.isNotEmpty) DeskPanelLabel('Artifacts', count: _artifacts.length),
      for (final a in shared)
        DeskPanelRow(
            icon: artifactIcon(a.kind),
            label: a.title.isEmpty ? a.id : a.title,
            value:
                a.versions.length > 1 ? '${a.versions.length} versions' : null,
            chevron: true,
            onTap: () => w.onOpenArtifact != null
                ? w.onOpenArtifact!(a.id)
                : w.onDeliverables?.call()),
      if (t != null) ...[
        const DeskPanelLabel('Task'),
        DeskPanelRow(
            icon: 'tasks',
            label: t.title,
            maxLines: null,
            value: t.status.label,
            chevron: w.onOpenTask != null,
            onTap: w.onOpenTask == null ? null : () => w.onOpenTask!(t.id)),
      ],
      const DeskPanelLabel('Set up'),
      DeskPanelRow(
          icon: 'machine',
          label: 'Model and effort',
          value: w.profileLabel.trim(),
          chevron: true,
          onTap: w.onModel),
      if (w.onAutonomy != null)
        DeskPanelRow(
            icon: 'activity',
            label: 'Automated wakes',
            chevron: true,
            onTap: w.onAutonomy),
      // Rarely changed, so two small chips, each opening its choices.
      const SizedBox(height: 6),
      _padded(Wrap(spacing: 6, runSpacing: 6, children: [
        Builder(
          builder: (anchor) => _SetUpChip(
            key: const ValueKey('set-up-resume'),
            icon: 'repeat',
            label: 'Resume: $_resumeLabel',
            tip: 'Cold resume: how a cold session picks up its history',
            onTap: w.onResumeMode == null
                ? w.onCycleResume
                : () => _pickResume(anchor),
          ),
        ),
        if (w.autoSettle case final on? when w.onAutoSettle != null)
          Builder(
            builder: (anchor) => _SetUpChip(
              key: const ValueKey('set-up-settle'),
              icon: 'archive',
              label: on ? 'Settle after 12h' : 'Settle: Off',
              tip: 'Auto-settle: saves memory and parks this chat after '
                  '12 hours idle',
              onTap: () => _pickSettle(anchor, on),
            ),
          ),
      ])),
      if (_settleFailed case final wanted?)
        _padded(_failure("Couldn't change Auto-settle.", 'Retry',
            () => _settle(wanted))),
    ];
  }

  Future<void> _pickResume(BuildContext anchor) async {
    final now = widget.resumeMode;
    final pick = await showAppMenu<String>(anchor, anchor: anchor, items: [
      appMenuRow<String>(
          value: 'ask',
          icon: 'help-circle',
          label: 'Ask',
          description: 'Ask each time it wakes up cold',
          selected: now != 'lean' && now != 'full'),
      appMenuRow<String>(
          value: 'lean',
          icon: 'zap',
          label: 'Lean',
          description: 'Pick up from a short summary',
          selected: now == 'lean'),
      appMenuRow<String>(
          value: 'full',
          icon: 'book',
          label: 'Full',
          description: 'Read the whole history again',
          selected: now == 'full'),
      appMenuNote<String>('How a cold session picks up its history'),
    ]);
    if (pick == null || !mounted) return;
    widget.onResumeMode?.call(pick);
  }

  Future<void> _pickSettle(BuildContext anchor, bool on) async {
    final pick = await showAppMenu<bool>(anchor, anchor: anchor, items: [
      appMenuRow<bool>(
          value: true,
          icon: 'archive',
          label: 'After 12 hours idle',
          description: 'Saves memory and parks this chat',
          selected: on),
      appMenuRow<bool>(
          value: false,
          icon: 'close',
          label: 'Off',
          description: 'This chat stays awake',
          selected: !on),
    ]);
    if (pick == null || pick == on || !mounted) return;
    await _settle(pick);
  }

  Future<void> _settle(bool on) async {
    _set(() => _settleFailed = null);
    final saved = await widget.onAutoSettle!(on);
    if (mounted && !saved) _set(() => _settleFailed = on);
  }

  /// Whose session it is, how it stands and since when.
  Widget _hero(HarnessState? s) {
    final agentId = (widget.agentId ?? widget.ownAgent ?? 'snippet').trim();
    final waiting = s?.pendingQuestion != null ||
        (s?.status.startsWith('waiting_') ?? false);
    final live =
        !waiting && const {'running', 'thinking', 'tool'}.contains(s?.status);
    // When it last did anything: its newest event, or for a session too old
    // to carry times on its events, when the list says it finished.
    final last = [
          for (final e in s?.events ?? const <Map<String, dynamic>>[])
            if (e['at_ms'] case final num at) at.toInt()
        ].lastOrNull ??
        switch (widget.session?.finishedAt) {
          final int at when at > 0 => at * 1000,
          _ => null,
        };
    final word = waiting
        ? 'Needs you'
        : live
            ? 'Working'
            : s?.status == 'failed' || s?.status == 'error'
                ? 'Failed'
                : last == null
                    ? 'Idle'
                    : 'Finished';
    final started = DateTime.tryParse(s?.turnStartedAt ?? '');
    final ago = last == null ? '' : relativeTime(last ~/ 1000);
    final when = live && started != null
        ? relativeTime(started.millisecondsSinceEpoch ~/ 1000)
        : ago.isEmpty || ago == 'now'
            ? ago
            : '$ago ago';
    final others = _others(agentId, s);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPanelBleed, 6, kPanelBleed, 0),
      child: Row(children: [
        AgentMochi(agentId.isEmpty ? 'snippet' : agentId,
            size: 24, tile: false),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(word,
                  style: panelText(
                      weight: W.label,
                      color: waiting ? AppColors.run : null)),
              const SizedBox(height: 1),
              if (when.isNotEmpty) Text(when, style: panelNote(size: 12)),
            ],
          ),
        ),
        for (final (id, name, role) in others) ...[
          const SizedBox(width: 6),
          Tooltip(
              message: role.isEmpty ? name : '$name, $role',
              child: AgentMochi(id, size: 20)),
        ],
      ]),
    );
  }

  /// The other agents working here, once each: (id, name, what they do).
  List<(String, String, String)> _others(String agentId, HarnessState? s) {
    final seen = <String>{agentId};
    return [
      for (final lane in s?.lanes ?? const <LaneInfo>[])
        if ((lane.agent ?? '').trim() case final who
            when who.isNotEmpty && seen.add(who))
          (who, '${who[0].toUpperCase()}${who.substring(1)}', lane.title)
    ].take(4).toList();
  }


  Widget _stop(VoidCallback onTap) =>
      Btn('Stop', small: true, variant: BtnVariant.surface, onTap: onTap);

  List<Widget> _lanesPage() {
    final lanes = widget.state?.lanes ?? const <LaneInfo>[];
    final run = lanes.where((l) => l.running).toList();
    final done = lanes.where((l) => !l.running).toList();
    if (lanes.isEmpty) {
      return [
        _empty(widget.state == null
            ? 'Lanes have not loaded yet.'
            : 'No lanes yet.')
      ];
    }
    return [
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Wrap(spacing: 2, runSpacing: 2, children: [
          for (final (i, label) in [
            'All ${lanes.length}',
            'Running ${run.length}',
            'Completed ${done.length}',
          ].indexed)
            DeskPanelFilter(
                label: label,
                selected: _laneFilter == i,
                onTap: () => _set(() => _laneFilter = i)),
        ]),
      ),
      if (_laneFilter != 2 && run.isNotEmpty) ...[
        const DeskPanelLabel('Running'),
        for (final l in run) _laneRow(l),
      ],
      if (_laneFilter != 1 && done.isNotEmpty) ...[
        const DeskPanelLabel('Completed'),
        for (final l in done) _laneRow(l),
      ],
    ];
  }

  Widget _laneRow(LaneInfo l) {
    final t = DateTime.tryParse(l.startedAt);
    final doing = (l.activity ?? '').trim();
    return DeskPanelRow(
      leading:
          SizedBox.square(dimension: 18, child: Center(child: _laneMark(l))),
      label: l.title.isEmpty ? l.id : l.title,
      maxLines: 2,
      sub: l.running
          ? (doing.isEmpty ? 'Running' : doing)
          : l.status == 'failed'
              ? 'Failed'
              : 'Completed',
      value: l.running || t == null
          ? null
          : relativeTime(t.millisecondsSinceEpoch ~/ 1000),
      trailing: l.running ? _stop(() => _stopLane(l)) : null,
      chevron: !l.running,
      onTap: () => openLaneView(context, l,
          client: widget.client,
          sessionId: widget.sessionId,
          liveLanes: () => widget.state?.lanes ?? [l]),
    );
  }

  List<Widget> _jobsPage() {
    // Old finished commands are history, so only the latest show.
    final known = _procs;
    final sorted = [...?known]..sort((a, b) =>
        '${b['started_at'] ?? ''}'.compareTo('${a['started_at'] ?? ''}'));
    final live = sorted.where((p) => p['running'] == true).toList();
    final done = sorted.where((p) => p['running'] != true).take(20).toList();
    Widget row(Map<String, dynamic> p) {
      final running = p['running'] == true;
      final st = '${p['status'] ?? ''}';
      final stopping =
          running && JobStops.instance.has(widget.sessionId, p['id']);
      return DeskPanelRow(
          icon: 'terminal',
          label: _jobTitle(p),
          value: running
              ? (stopping ? 'Stopping' : null)
              : st.isEmpty
                  ? 'Done'
                  : switch (int.tryParse(st)) {
                      null => st,
                      0 => 'Done',
                      _ => 'Failed',
                    },
          trailing: running && !stopping
              ? _stop(() => JobStops.instance.stop(context, widget.client,
                  session: widget.sessionId,
                  id: '${p['id'] ?? ''}',
                  name: _jobTitle(p),
                  refresh: _loadLive))
              : null,
          onTap: widget.onProcesses);
    }

    return [
      if (_procsFailed)
        _padded(
            top: 16,
            _failure(
                known == null
                    ? "Couldn't load background jobs."
                    : "Couldn't refresh. This is how the jobs last looked.",
                'Retry jobs',
                _retryLive))
      else if (known == null)
        _empty('Loading jobs')
      else if (known.isEmpty)
        _empty('No background jobs.'),
      if (live.isNotEmpty) const DeskPanelLabel('Running'),
      for (final p in live) row(p),
      if (done.isNotEmpty) const DeskPanelLabel('Recent'),
      for (final p in done) row(p),
      if (sorted.length > live.length + done.length)
        DeskPanelRow(
            icon: 'history',
            label: 'All jobs',
            value: '${sorted.length}',
            chevron: true,
            onTap: widget.onProcesses),
    ];
  }

  /// A label if the agent gave one, else the command without its `cd … &&` prefix.
  String _jobTitle(Map<String, dynamic> p) {
    final label = '${p['label'] ?? ''}'.trim();
    if (label.isNotEmpty) return label;
    var c = '${p['command'] ?? p['id'] ?? ''}'.replaceAll('\n', ' ').trim();
    final m = RegExp(r'^cd\s+\S+\s*(&&|;)\s*').firstMatch(c);
    if (m != null) c = c.substring(m.end);
    return c;
  }

  /// The first tap asks in place before files go back.
  List<Widget> _checkpointsPage() {
    final all = (widget.state?.checkpoints ?? const <Checkpoint>[]).reversed;
    if (all.isEmpty) {
      return [
        _empty(widget.state == null
            ? 'Checkpoints have not loaded yet.'
            : 'No checkpoints yet.')
      ];
    }
    return [
      const SizedBox(height: 6),
      for (final (i, c) in all.indexed) ...[
        DeskPanelRow(
          icon: 'history',
          label: c.label.isEmpty ? c.id : c.label,
          maxLines: 2,
          sub: '${i == 0 ? 'Latest, after' : 'After'} message '
              '${c.messageIndex + 1}',
          value: switch (DateTime.tryParse(c.createdAt)) {
            null => null,
            final t => relativeTime(t.millisecondsSinceEpoch ~/ 1000),
          },
          onTap: () =>
              _set(() => _armedRewind = _armedRewind == c.id ? null : c.id),
        ),
        Reveal(
          show: _armedRewind == c.id,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(40, 2, kPanelBleed, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Restore here? Files return to this point.',
                    style: panelNote()),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  Btn('Restore', small: true, onTap: () {
                    if (widget.onRewindNow != null) {
                      _go(null);
                      widget.onRewindNow!(c);
                    } else {
                      widget.onCheckpoints?.call();
                    }
                  }),
                  Btn('Cancel',
                      small: true,
                      variant: BtnVariant.surface,
                      onTap: () => _set(() => _armedRewind = null)),
                ]),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _usagePage() {
    final s = widget.state;
    final pct = _contextPct(s);
    final r = s?.rateSecondary;
    Widget count(String label, int n) =>
        DeskPanelRow(label: label, value: fmtSi(n));
    return [
      const DeskPanelLabel('Effective model', top: 10),
      _effectiveModel(),
      if (s != null && s.contextWindow > 0) ...[
        const DeskPanelLabel('Context window'),
        _padded(
            top: 6,
            DeskPanelMeter(
                label: '${fmtSi(s.lastPromptTokens)} of '
                    '${fmtSi(s.contextWindow)} tokens',
                value: '${(pct ?? 0).round()}%',
                fraction: (pct ?? 0) / 100)),
      ],
      if (s != null && s.totalTokens > 0) ...[
        const DeskPanelLabel('Tokens this session'),
        count('Total', s.totalTokens),
        count('Input', s.promptTokens),
        count('Cached', s.cacheReadTokens),
        count('Output', s.completionTokens),
      ],
      if (r != null && r.isReported && !r.isExpired) ...[
        const DeskPanelLabel('Limit'),
        _padded(
            top: 6,
            DeskPanelMeter(
                label: limitWindowLabel(r) == '7d'
                    ? 'This week'
                    : 'Window ${limitWindowLabel(r)}',
                value: '${r.usedPercent.clamp(0, 100).round()}%',
                fraction: r.usedPercent.clamp(0, 100) / 100)),
      ],
    ];
  }

  /// The model the session actually runs, resolved from its profile.
  Widget _effectiveModel() => FutureBuilder<ServerConfig>(
        future: widget.client.getConfig(),
        builder: (_, snap) {
          final w = widget;
          final name = w.ownProfile ?? w.profileLabel;
          final p = snap.data?.profiles
              .where((x) => x.name == name || x.name == w.profileLabel)
              .firstOrNull;
          final model = (p?.model ?? '').trim();
          final provider = p?.provider ??
              w.providers[w.ownProfile] ??
              w.providers[w.profileLabel] ??
              '';
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DeskPanelRow(
                    leading: provider.isEmpty
                        ? null
                        : ProviderLogo(provider, size: 18),
                    label: model.isEmpty ? w.profileLabel : model,
                    sub: p != null && p.contextWindow > 0
                        ? '${fmtSi(p.contextWindow)} context'
                        : null,
                    value: 'Switch',
                    chevron: true,
                    onTap: w.onModel),
                DeskPanelRow(
                    label: 'Profile', value: w.profileLabel),
                DeskPanelRow(
                    label: 'Provider',
                    value: provider.isEmpty ? 'Unknown' : provider),
              ]);
        },
      );
}


/// A small setting in Set up: its value on a chip that opens its choices.
class _SetUpChip extends StatelessWidget {
  const _SetUpChip({
    super.key,
    required this.icon,
    required this.label,
    required this.tip,
    required this.onTap,
  });
  final String icon;
  final String label;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DeskTip(
        title: tip,
        child: DeskPress(
          label: '$label. $tip',
          onTap: onTap,
          builder: (context, state) => Container(
            constraints: const BoxConstraints(minHeight: 28),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: state.hover ? Desk.hoverFill : Desk.searchFill,
              borderRadius: BorderRadius.circular(14),
            ),
            foregroundDecoration: deskFocusRing(state.focus, 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(icon, size: 13, color: Desk.secondText),
              const SizedBox(width: 6),
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12.5, height: 16 / 12.5, color: Desk.listTitle)),
              ),
            ]),
          ),
        ),
      );
}
