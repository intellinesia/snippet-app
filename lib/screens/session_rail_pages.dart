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

  bool get _deeper => _file != null || (_page != null && _under);

  void _back() {
    if (_file != null) {
      _set(() => _file = null);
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
        _ => null,
      };

  Widget _head() {
    final title = _file?.name ?? (_page == null ? null : _tabLabel(_page!));
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: ReaderHeader.height),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: Row(children: [
          if (_deeper || widget.floating)
            ReaderIconButton('back',
                iconSize: 17, tooltip: 'Back', onTap: _back)
          else
            const SizedBox(width: 9),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title ?? 'Overview',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: panelInk(15, 20, weight: W.label)),
            ),
          ),
          Builder(
            builder: (anchor) => ReaderIconButton('more-horizontal',
                tooltip: 'More', onTap: () => _railMenu(anchor)),
          ),
          ReaderIconButton('x',
              iconSize: 16, tooltip: 'Hide side panel', onTap: _close),
        ]),
      ),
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
    PaneAddEntry e(String page, String icon, {String? meta}) => PaneAddEntry(
        icon: icon,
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
            icon: 'list',
            label: 'Overview',
            onTap: () {
              _go(null);
              _takeFocus();
            }),
      if (w.onChanges != null) e('changes', 'file-diff', meta: count(files)),
      if (w.onFiles != null) e('files', 'folder'),
      if (w.onShell != null)
        PaneAddEntry(icon: 'terminal', label: 'Terminal', onTap: w.onShell!),
      e('checkpoints', 'history', meta: count(cps)),
      e('memory', 'memory'),
      if (w.onDeliverables != null)
        PaneAddEntry(
            icon: 'filetext',
            label: 'Shared files',
            meta: count(_artifacts.length),
            onTap: w.onDeliverables!),
      if (w.onPullRequests != null)
        PaneAddEntry(
            icon: 'pull-request',
            label: 'Pull requests',
            onTap: w.onPullRequests!),
      e('lanes', 'git-branch', meta: lanes > 0 ? '$lanes running' : null),
      e('jobs', 'activity', meta: jobs > 0 ? '$jobs running' : null),
      PaneAddEntry(
          icon: 'machine',
          label: 'Model and effort',
          meta: w.profileLabel,
          onTap: w.onModel),
      PaneAddEntry(
          icon: 'repeat',
          label: 'Cold resume',
          meta: _resumeLabel,
          onTap: w.onCycleResume),
      e('wakes', 'wakes'),
      e('usage', 'gauge'),
      if (!w.floating)
        PaneAddEntry(
            icon: wide ? 'minimize-2' : 'maximize-2',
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

  String _titleOr(String other) {
    final t = (widget.state?.title ?? '').trim();
    return t.isEmpty ? other : t;
  }

  Widget _padded(Widget child, {double top = 0}) => Padding(
      padding: EdgeInsets.fromLTRB(kPanelBleed, top, kPanelBleed, 0),
      child: child);

  Widget _empty(String text) =>
      _padded(Text(text, style: panelNote()), top: 16);

  Widget _failure(String text, String retry, VoidCallback onTap) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(
            liveRegion: true, child: Text(text, style: panelNote())),
        const SizedBox(height: 8),
        Btn(retry, small: true, variant: BtnVariant.outline, onTap: onTap),
      ]);

  List<Widget> _overview() {
    final s = widget.state;
    final w = widget;
    if (s == null && _loading) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: Spinner(size: 16)),
        ),
      ];
    }
    if (s == null && _loadFailed) {
      return [
        _padded(
            top: 16,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Details did not load', style: panelText()),
                const SizedBox(height: 4),
                Text('The session still runs.', style: panelNote()),
                const SizedBox(height: 12),
                Btn('Try again',
                    small: true, variant: BtnVariant.outline, onTap: _load),
              ],
            )),
      ];
    }
    final t = _tasks.where((t) => t.sessionId == w.sessionId).firstOrNull;
    final git = _git;
    final gitFiles = git != null && git.ok ? git.files : const <GitFile>[];
    final fallback = gitFiles.isEmpty
        ? fileChanges(sessionChangeSteps(s?.events ?? const []))
        : const <FileChange>[];
    // Neither an unread Git nor what was edited earlier is a count of now.
    final unread = (s?.workspace ?? '').trim().isNotEmpty &&
        (_gitFailed || (git != null && !git.ok && !git.notRepo));
    final steps = _activitySteps(s);
    final ws = (s?.workspace ?? '').trim();
    final pct = _contextPct(s);
    final shared = _artifacts.reversed.take(4).toList();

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
      DeskPanelRow(
          leading: const DeskDiffGlyph(),
          label: 'Changes',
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
      if (gitFiles.isNotEmpty)
        DeskPanelLabel(_gitFailed ? 'Changes when last checked' : 'Changes')
      else if (fallback.isNotEmpty)
        const DeskPanelLabel('Earlier activity'),
      for (final f in gitFiles.take(6))
        _changeRow(f.path, _lineCounts['${f.path}|${f.staged}|${f.unstaged}'],
            () {
          _go('changes', under: true);
          _openFile(ChangedFile(f.path, git: f));
        }),
      for (final f in fallback.take(6))
        _changeRow(f.path, (f.added, f.removed),
            () => _go('changes', under: true)),
      if (steps.isNotEmpty) const DeskPanelLabel('Last steps'),
      for (final step in steps)
        DeskPanelRow(
            label: toolSentence(step, running: false),
            labelStyle: panelInk(14, 20),
            value: step.startMs == null
                ? null
                : relativeTime(step.startMs! ~/ 1000)),
      if (shared.isNotEmpty) DeskPanelLabel('Artifacts, ${_artifacts.length}'),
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
    ];
  }

  /// Whose session it is, how it stands, since when and on which model.
  Widget _hero(HarnessState? s) {
    final agentId = (widget.agentId ?? widget.ownAgent ?? 'snippet').trim();
    final waiting = s?.pendingQuestion != null ||
        (s?.status.startsWith('waiting_') ?? false);
    final live =
        !waiting && const {'running', 'thinking', 'tool'}.contains(s?.status);
    final last = [
      for (final e in s?.events ?? const <Map<String, dynamic>>[])
        if (e['at_ms'] case final num at) at.toInt()
    ].lastOrNull;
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
    final model = widget.profileLabel.trim();
    final others = _others(agentId, s);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPanelBleed, 15, kPanelBleed, 0),
      child: Row(children: [
        AgentMochi(agentId.isEmpty ? 'snippet' : agentId,
            size: 36, tile: false),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(word,
                  style: panelText(
                      weight: FontWeight.w600,
                      color: waiting ? AppColors.run : null)),
              const SizedBox(height: 1),
              Text(
                  [
                    if (when.isNotEmpty) when,
                    if (model.isNotEmpty) model,
                  ].join(', '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: panelNote()),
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

  Widget _changeRow(String path, (int, int)? counts, VoidCallback onTap) {
    final (added, removed) = counts ?? (0, 0);
    return DeskPanelRow(
      label: lastPathSegment(path, ifEmpty: path),
      labelStyle: mono(12.5, color: AppColors.fg1),
      spoken: counts == null ? path : '$path, $added added, $removed removed',
      trailing: added == 0 && removed == 0
          ? null
          : Text(
              [
                if (added > 0) '+$added',
                if (removed > 0) '\u2212$removed',
              ].join(' '),
              style: mono(12.5, color: Desk.linesAdded)),
      onTap: onTap,
    );
  }

  /// The last few finished steps, newest first.
  List<ToolStep> _activitySteps(HarnessState? s) {
    final out = <ToolStep>[];
    Map<String, dynamic>? pending;
    for (final e in s?.events ?? const <Map<String, dynamic>>[]) {
      final k = e['kind'];
      if (k == 'tool_call') {
        pending = e;
      } else if (k == 'tool_result' && pending != null) {
        final at = pending['at_ms'];
        out.add(ToolStep(
          tool: (pending['tool_name'] ?? e['tool_name'])?.toString() ?? '',
          args: pending['arguments'],
          result: e['result'],
          startMs: at is num ? at.toInt() : null,
        ));
        pending = null;
      }
    }
    return out.reversed.take(4).toList();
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
