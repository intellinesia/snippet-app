part of '../../screens/tasks/task_detail_screen.dart';

/// The width a full view needs before its side column stands beside the text.
const double _kSideMin = 1092;
const double _kSideWidth = 316;
const double _kSideGap = 64;

String _capital(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

bool _doesTheWork(TaskAgent a) => a.role.toLowerCase() == 'implementer';

/// "Moss, Juno, Ada +2": three names, then how many more.
@visibleForTesting
String workDoneBy(List<String> names) =>
    names.take(3).join(', ') +
    (names.length > 3 ? ' +${names.length - 3}' : '');

/// The desktop task: one page in the reader, or the full view with its side
/// column.
extension _DeskTaskView on _TaskDetailScreenState {
  String _agentName(String id) =>
      shortAgentName(_names[id] ?? (id == 'lead' ? 'Lead' : agentIdTitle(id)));

  /// The session's agent, else whoever holds the turn, else who filed it.
  String _ownerId(TaskItem t) {
    final active = roster.where((a) => a.active);
    return taskOwnerAgent(t, _sessionsById, _names)?.id ??
        active.where((a) => a.hasSessionLease).firstOrNull?.agentId ??
        active.firstOrNull?.agentId ??
        (t.createdByKind == 'agent' ? t.createdById : '');
  }

  Widget _deskPage(TaskItem? t) => ReaderBox.wrap(LayoutBuilder(
        builder: (context, box) => Column(children: [
          _deskHeader(t,
              narrow: box.maxWidth < 480 * desktopTextScale(context)),
          Expanded(
            child: t != null
                ? _kit.dropTarget(_deskBody(t))
                : loading
                    ? const DeskPageSkeleton()
                    : _deskProblem(),
          ),
        ]),
      ));

  Widget _deskProblem() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text("Couldn't load this task",
                textAlign: TextAlign.center,
                style: readerStrong(15.5, height: 22 / 15.5)),
            if (error != null) ...[
              const SizedBox(height: 3),
              ErrorText(error!,
                  titled: true,
                  textAlign: TextAlign.center,
                  style: sans(13.5, height: 20 / 13.5, color: Desk.time)),
            ],
            const SizedBox(height: 16),
            DeskRetry(onTap: _retry),
          ]),
        ),
      );

  // Header -----------------------------------------------------------------

  bool get _isFull =>
      widget.full || (widget.onFull == null && !widget.embedded);

  Widget _deskHeader(TaskItem? t, {required bool narrow}) {
    final at = widget.position;
    final step = widget.onStep;
    final session = t != null && t.sessionId.isNotEmpty;
    return ReaderHeader(
      leading: [
        if (widget.embedded && widget.onClose != null)
          ReaderIconButton('chevron-left',
              tooltip: 'Back', onTap: widget.onClose),
        if (step != null) ...[
          ReaderIconButton('chevron-up',
              key: const ValueKey('task-pane-prev'),
              tooltip: 'Previous task',
              onTap: at == null || at.$1 <= 1 ? null : () => step(-1)),
          ReaderIconButton('chevron-down',
              key: const ValueKey('task-pane-next'),
              tooltip: 'Next task',
              onTap: at == null || at.$1 >= at.$2 ? null : () => step(1)),
        ],
      ],
      detail: _isFull || at == null ? 'Tasks' : '${at.$1} of ${at.$2}',
      actions: [
        if (session)
          narrow
              ? ReaderIconButton('open-out',
                  tooltip: 'Open session', onTap: () => _openSession(t))
              : ReaderTextButton('Open session',
                  icon: 'open-out',
                  // A review's main button is Approve.
                  primary: t.status != TaskStatus.inReview,
                  onTap: () => _openSession(t)),
        Builder(
          builder: (anchor) => ReaderIconButton('more-horizontal',
              tooltip: 'More',
              onTap: t == null ? null : () => _moreMenu(anchor, t)),
        ),
        if (_toggleFull case final toggle?)
          ReaderIconButton(_isFull ? 'minimize-2' : 'maximize-2',
              key: const ValueKey('task-full'),
              tooltip: _isFull ? 'Show the list' : 'Open full view',
              onTap: toggle),
      ],
    );
  }

  VoidCallback? get _toggleFull =>
      widget.onFull ??
      (openTasksInTab == null
          ? null
          : () => showDeskTask(widget.client, widget.taskId,
              full: widget.embedded));

  Future<void> _moreMenu(BuildContext anchor, TaskItem t) async {
    final pick = await showAppMenu<Object>(context,
        anchor: anchor,
        below: true,
        alignEnd: true,
        items: [
          appMenuItem(value: 'agent', label: 'Add an agent', icon: 'agent'),
          appMenuItem(value: 'link', label: 'Link a task', icon: 'link'),
          appMenuItem(value: 'copy', label: 'Copy ID', icon: 'copy'),
          appMenuHeading('Change status'),
          for (final s in taskGroupOrder.take(5))
            appMenuItem(
                value: s,
                label: s.label,
                selected: s == t.status,
                enabled: !busy && (s != TaskStatus.done || !t.hasChecklist)),
        ]);
    if (!mounted) return;
    switch (pick) {
      case 'agent':
        await _addAgent();
      case 'link':
        await _linkTask();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: t.id));
        if (mounted) toast(context, 'Copied');
      case final TaskStatus s when s != t.status:
        await _setStatus(s);
    }
  }

  // Page -------------------------------------------------------------------

  Widget _deskBody(TaskItem t) => ListenableBuilder(
        listenable: DeskPrefs.instance,
        builder: (context, _) => LayoutBuilder(builder: (context, box) {
          final width = box.maxWidth;
          final measure = DeskPrefs.instance.chatMeasure;
          // Large text would break words in the side column.
          final wide = _isFull &&
              width >= MediaQuery.textScalerOf(context).scale(_kSideMin);
          final double main, left;
          if (wide) {
            main = math.min(measure, width - 48 - _kSideGap - _kSideWidth);
            // 12 left of centre, where the design puts it.
            left =
                math.max(24, (width - main - _kSideGap - _kSideWidth - 12) / 2);
          } else {
            main = math.max(0, math.min(measure, width - 48));
            left = (width - main) / 2;
          }
          final right = width - left - main;
          final updates = _updates;
          final page = OpenCards(
              chat: t.id,
              child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(left, 32, right, 0),
                sliver: SliverToBoxAdapter(
                    child: _deskIntro(t, wide: wide, updates: updates)),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(left, 0, right, 22),
                sliver: SliverList.separated(
                  itemCount: updates.length,
                  separatorBuilder: (_, i) => SizedBox(
                      height: _startsRun(updates, i + 1)
                          ? kBubbleTurnGap
                          : kBubbleRunGap),
                  itemBuilder: (_, i) => _deskUpdate(updates[i],
                      first: _startsRun(updates, i)),
                ),
              ),
            ],
          ));
          return Column(children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(child: page),
                if (wide)
                  Positioned(
                    left: left + main + _kSideGap,
                    top: 0,
                    bottom: 0,
                    width: _kSideWidth,
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.only(top: 36, bottom: 24),
                      child: _deskSide(t),
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: EdgeInsets.only(
                  left: math.max(0, left - 24), right: math.max(0, right - 24)),
              child: _deskComposer(t),
            ),
          ]);
        }),
      );

  List<TaskUpdate> get _updates => taskUpdates(log, [
        for (final e in room?.visibleEvents ?? const <CoordinationEvent>[])
          if (_verdictLine(e) != null ||
              (e.payload['meta'] is List &&
                  (e.payload['meta'] as List).isNotEmpty) ||
              e.body.trim().isNotEmpty ||
              SentAttachmentMedia.hasAttachments('',
                  field: e.payload['attachments']))
            e
      ]);

  /// Everything above the updates.
  Widget _deskIntro(TaskItem t,
      {required bool wide, required List<TaskUpdate> updates}) {
    final review = t.status == TaskStatus.inReview;
    final brief = t.description.trim().isNotEmpty ? t.description : t.plan;
    final note = _note(t);
    // A stalled task says so in its status, not again under the title.
    final stalled = (t.statusReason ?? '').trim() == 'stalled';
    final line =
        (note.step ?? (stalled ? null : note.reason) ?? note.replacedBy ?? '')
            .trim();
    final files = _changedFiles();
    final commits = [for (final turn in turns) ...turn.commits];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The title and its one quiet line of facts sit on the page's line;
        // everything under them on the chats' text line, as on the pull
        // request pages.
        Semantics(
          header: true,
          child: Text(t.title,
              key: const ValueKey('task-page-title'),
              style: readerStrong(20, height: 27 / 20, spacing: -0.02 * 20)),
        ),
        if (!wide) ...[
          const SizedBox(height: 4),
          Wrap(
            key: const ValueKey('task-facts-line'),
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 2,
            children: [
              for (final (i, (label, value))
                  in _deskFacts(t, all: _isFull, compact: true)
                      // The review row already says it is waiting.
                      .where((f) => f.$1 != 'Status' || !review)
                      .indexed) ...[
                if (i > 0)
                  Text('  \u00b7  ',
                      style: sans(12.5, height: 18 / 12.5, color: Desk.time)),
                Text('$label ',
                    style: sans(12.5, height: 18 / 12.5, color: Desk.time)),
                value,
              ],
            ],
          ),
          const SizedBox(height: 14),
          Container(height: 1, color: Desk.factsLine),
        ],
        // Everything under the title starts on the title's own line.
        Padding(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Row(children: [
              Expanded(
                  child: Text("Couldn't load the latest on this task",
                      style: sans(13.5, height: 20 / 13.5, color: Desk.time))),
              DeskRetry(onTap: _retry),
            ]),
          ),
        if (line.isNotEmpty && !review) ...[
          const SizedBox(height: 16),
          Text(line, style: readerBody()),
        ],
        if (review) ...[
          SizedBox(height: wide ? 22 : 24),
          _deskReview(t),
        ],
        _deskHead('Brief'),
        if (brief.trim().isEmpty)
          Text('No brief yet.',
              style: readerBody(color: Desk.time, bubble: true))
        else
          // A brief keeps the lines it was written in ("Tier: standard" on
          // a line of its own), as markdown would otherwise run them on.
          ChatMessageBody(
              client: widget.client,
              body: brief,
              mine: false,
              blockGap: 12,
              softLineBreak: true),
        TaskChecklistSection(t, foldEarlier: true),
        if (_artifacts.isNotEmpty) ...[
          _deskHead('Artifacts'),
          for (final a in _artifacts) _deskArtifact(t, a),
        ],
        if (files.isNotEmpty || commits.isNotEmpty) ...[
          _deskHead('Changed files'),
          for (final f in files) _deskPath('file', f),
          for (final c in commits) _deskPath('git-branch', c),
        ],
        if (_isFull && !wide) ...[
          const SizedBox(height: 28),
          ..._deskPeople(t),
        ],
        if (updates.isNotEmpty) ...[
          _deskHead('Updates'),
          const SizedBox(height: 8),
        ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _deskHead(String label) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 6),
        child: Semantics(
            header: true,
            child: Text(label, style: readerStrong(13, height: 18 / 13))),
      );

  Widget _deskArtifact(TaskItem t, ArtifactInfo a) {
    final at = a.latest?.createdAt;
    return ReaderPressable(
      label: 'Open ${a.title}',
      radius: 10,
      onTap: () => openArtifact(context,
          client: widget.client,
          session: t.sessionId,
          id: a.id,
          version: a.latest?.n),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(children: [
          AppIcon(artifactIcon(a.kind),
              size: 18, color: Desk.readerIcon),
          const SizedBox(width: 12),
          Expanded(
              child: Text(a.title,
                  style: sans(14.5, height: 22 / 14.5, color: AppColors.fg1))),
          if (at != null) ...[
            const SizedBox(width: 12),
            Text(relativeTime(at),
                style: sans(13, height: 18 / 13, color: Desk.time)),
          ],
        ]),
      ),
    );
  }

  Widget _deskPath(String icon, String text) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(children: [
          AppIcon(icon, size: 15, color: Desk.time),
          const SizedBox(width: 10),
          Expanded(
              child: Text(text, style: codeMono(13, color: Desk.messageBody))),
        ]),
      );

  // Facts ------------------------------------------------------------------

  TextStyle get _factStyle => sans(14.5,
      height: 22 / 14.5, weight: FontWeight.w500, color: AppColors.fg1);

  /// Label and value of each fact this task has. [all] adds what only the
  /// full view shows.
  List<(String, Widget)> _deskFacts(TaskItem t,
      {bool all = false, bool compact = false}) {
    final owner = _ownerId(t);
    final repo = lastPathSegment(session?.projectFolder ?? '');
    final own = _fs(t);
    final branch = (own?.branch ?? '').trim();
    final changes = own?.shownChanges;
    final paths = {
      for (final a in roster)
        if (a.active && a.scope.trim().isNotEmpty) a.scope.trim()
    }.join(', ');
    final started = DateTime.tryParse(t.createdAt);
    final age = started == null
        ? ''
        : relativeTime(started.millisecondsSinceEpoch ~/ 1000);
    Widget text(String s) => Text(s,
        style: compact
            ? sans(12.5, height: 18 / 12.5, color: AppColors.fg2)
            : _factStyle);
    final doing = roster.where(_doesTheWork);
    final workers = {
      for (final a in doing.any((a) => a.active)
          ? doing.where((a) => a.active)
          : doing)
        a.agentId
    };
    // One person who is both owner and worker is named once.
    final sameOwner = all && workers.length == 1 && workers.contains(owner);
    final working = t.status == TaskStatus.inProgress;
    // One status: the service marks a task it has heard nothing from in a
    // while as stalled, though it is still in progress. Said here, once.
    final stalled = (t.statusReason ?? '').trim() == 'stalled';
    final status = (
      'Status',
      text(stalled
          ? 'Stalled, no recent activity'
          : working
              ? 'Working'
              : t.status.label)
    );
    return [
      if (!all) status,
      if (owner.isNotEmpty)
        (
          sameOwner ? 'Work done by' : 'Owner',
          Row(mainAxisSize: MainAxisSize.min, children: [
            AgentMochi(owner,
                size: scaledChrome(context, compact ? 16 : 20), tile: false),
            SizedBox(width: compact ? 5 : 8),
            Flexible(child: text(_agentName(owner))),
          ])
        ),
      if (all && workers.isNotEmpty && !sameOwner)
        (
          'Work done by',
          text(workDoneBy([for (final id in workers) _agentName(id)]))
        ),
      if (all) status,
      ('Priority', text(priorityWord(t.priority))),
      if (repo.isNotEmpty) ('Repo', text(repo)),
      if (all) ...[
        if (age.isNotEmpty)
          ('Started', text(age == 'now' ? 'Just now' : '$age ago')),
        if (branch.isNotEmpty) ('Branch', text(branch)),
        if (changes != null &&
            (changes.files > 0 || changes.added + changes.removed > 0))
          (
            'Changes',
            text([
              diffLabel(changes.added, changes.removed) ?? '',
              if (changes.files > 0)
                'in ${changes.files} ${changes.files == 1 ? 'file' : 'files'}',
            ].where((s) => s.isNotEmpty).join(' '))
          ),
        if (paths.isNotEmpty) ('Owned paths', text(paths)),
      ],
    ];
  }

  Widget _deskSide(TaskItem t) {
    final label = sans(13, height: 18 / 13, color: Desk.time);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (name, value) in _deskFacts(t, all: true))
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                SizedBox(
                    width: MediaQuery.textScalerOf(context).scale(104),
                    child: Text(name, style: label)),
                Expanded(
                    child:
                        Align(alignment: Alignment.centerLeft, child: value)),
              ]),
            ),
          ),
        const SizedBox(height: 16),
        ..._deskPeople(t),
      ],
    );
  }

  /// Agents and Related, each under a line.
  List<Widget> _deskPeople(TaskItem t) {
    Widget head(String label, String add, String tip, VoidCallback onAdd) =>
        Container(
          padding: const EdgeInsets.only(top: 13),
          decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Desk.factsLine))),
          child: Row(children: [
            Expanded(
                child: Semantics(
                    header: true,
                    child: Text(label,
                        style: readerStrong(14.5, height: 20 / 14.5)))),
            ReaderIconButton(add,
                tooltip: tip, size: 30, iconSize: 18, onTap: onAdd),
          ]),
        );
    final quiet = sans(13, height: 18 / 13, color: Desk.time);
    final related = <(String, String)>[
      for (final id in links.blockedBy) ('Blocked by', id),
      for (final l in links.links)
        if (l.kind == TaskLinkKind.relatesTo)
          ('Relates to', l.toTaskId == t.id ? l.fromTaskId : l.toTaskId),
    ];
    return [
      head('Agents', 'plus', 'Add an agent', _addAgent),
      if (roster.isEmpty)
        Text('Nobody assigned yet', style: quiet)
      else
        for (final a in roster) _deskAgent(a),
      const SizedBox(height: 16),
      head('Related', 'plus', 'Link a task', _linkTask),
      if (related.isEmpty) Text('No linked tasks', style: quiet),
      for (final (kind, id) in related)
        ReaderPressable(
          radius: 8,
          onTap: () => openTaskDetail(context, widget.client, id),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(kind, style: quiet),
              Text(titles[id] ?? id, style: _factStyle),
            ]),
          ),
        ),
    ];
  }

  Widget _deskAgent(TaskAgent a) {
    final turn = _lastTurn(a);
    final state = _agentLabel(a);
    final sub = [
      // Holding the turn is the usual case; only the rest is worth a word.
      if (state != 'has the turn' && state != 'in the session') state,
      a.scope,
      if (turn != null && !turn.open) _turnSummary(turn),
    ].where((s) => s.isNotEmpty).join(', ');
    final quiet = sans(13, height: 18 / 13, color: Desk.time);
    final pass = !_closed && a.active && !a.hasSessionLease;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(children: [
        AgentMochi(a.agentId,
            size: 28,
            tile: false,
            state: _holdsTurn(a)
                ? AgentCharacterState.working
                : AgentCharacterState.idle),
        const SizedBox(width: 10),
        Expanded(
          flex: 3,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_agentName(a.agentId),
                style: a.active
                    ? _factStyle
                    : _factStyle.copyWith(color: Desk.time)),
            if (sub.isNotEmpty) Text(sub, style: quiet),
          ]),
        ),
        if (!_doesTheWork(a)) ...[
          const SizedBox(width: 12),
          Expanded(
              flex: 2,
              child: Text(_capital(a.role),
                  textAlign: TextAlign.end, style: quiet)),
        ],
      ]),
    );
    if (!pass && turn == null) return row;
    return Tooltip(
      message: pass ? 'Pass the turn' : 'Show the last turn',
      child: ReaderPressable(
        radius: 10,
        onTap: pass ? () => _transferLeaseTo(a) : () => _showTurn(turn!),
        child: row,
      ),
    );
  }

  // Review -----------------------------------------------------------------

  Widget _deskReview(TaskItem t) {
    final held = t.checklistCompletionHold != null;
    final open = t.checklistTotal - t.checklistDone;
    if (kTightChat) return _tightReview(held, open);
    final words = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
          padding: const EdgeInsets.only(top: 2),
          child: AppIcon('hand', size: 18, color: Desk.needsLabel)),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Ready for your review',
              style: readerStrong(15, height: 21 / 15)),
          Text(
              !held
                  ? 'Approve closes the task. Send back returns it with your note.'
                  : open == 1
                      ? '1 checklist item is still open.'
                      : '$open checklist items are still open.',
              style: sans(13.5, height: 20 / 13.5, color: Desk.needsLabel)),
        ]),
      ),
    ]);
    final buttons = Wrap(spacing: 12, runSpacing: 8, children: [
      DeskCardButton('Send back',
          onTap:
              busy ? null : () => _setStatus(TaskStatus.todo, sendBack: true)),
      DeskCardButton('Approve',
          primary: true,
          onTap: busy || held ? null : () => _setStatus(TaskStatus.done)),
    ]);
    return LayoutBuilder(builder: (context, box) {
      final beside =
          box.maxWidth >= MediaQuery.textScalerOf(context).scale(560);
      return Stack(children: [
        Positioned.fill(
          child: DeskRaised(
              fill: Desk.needsCard, edge: Desk.needsEdge, radius: 14),
        ),
        Padding(
          key: const ValueKey('task-review'),
          padding: const EdgeInsets.fromLTRB(18, 15, 16, 16),
          child: beside
              ? Row(children: [
                  Expanded(child: words),
                  const SizedBox(width: 16),
                  buttons,
                ])
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [words, const SizedBox(height: 12), buttons]),
        ),
      ]);
    });
  }

  /// Tight: the review in the approval's form. An amber dot with the ask
  /// and what each answer does on one line, the two buttons at the right.
  /// No card around it.
  Widget _tightReview(bool held, int open) {
    final hint = !held
        ? 'Approve closes the task. Send back returns it with your note.'
        : open == 1
            ? '1 checklist item is still open.'
            : '$open checklist items are still open.';
    // Like the working line: the mark starts on the page's text edge, under
    // the title, and the words follow at the usual icon gap. The mark is the
    // working mark's still form for "waiting on you".
    final words = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(
          height: 20,
          child: Center(
              child: WorkMark(
                  key: ValueKey('task-review-mark'),
                  state: WorkState.waiting))),
      const SizedBox(width: kInlineIconGap),
      // The hint moves to a line of its own when it doesn't fit beside the
      // ask, so a lone word never wraps.
      Expanded(
        child: Wrap(
          key: const ValueKey('task-review-words'),
          spacing: 8,
          children: [
            Text('Ready for your review',
                style: sans(13, height: 20 / 13, color: AppColors.fg1)),
            Text(hint,
                key: const ValueKey('task-review-hint'),
                style: sans(12, height: 20 / 12, color: AppColors.fg3)),
          ],
        ),
      ),
    ]);
    // Approve first, as an approval in the chat does.
    final buttons = Row(mainAxisSize: MainAxisSize.min, children: [
      DeskNeedsButton('Approve',
          primary: true,
          tall: true,
          ink: true,
          onTap: busy || held ? null : () => _setStatus(TaskStatus.done)),
      const SizedBox(width: 8),
      DeskNeedsButton('Send back',
          tall: true,
          ink: true,
          onTap:
              busy ? null : () => _setStatus(TaskStatus.todo, sendBack: true)),
    ]);
    return LayoutBuilder(
      key: const ValueKey('task-review'),
      builder: (context, box) {
        final beside =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(560);
        return beside
            ? Row(children: [
                Expanded(child: words),
                const SizedBox(width: 12),
                buttons,
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                words,
                const SizedBox(height: 8),
                buttons,
              ]);
      },
    );
  }

  // Updates ----------------------------------------------------------------

  /// The agent an update is shown under, null when it names nobody.
  String? _updateAuthor(TaskUpdate u) {
    final id = switch (u) {
      TaskAutomatic() => '',
      TaskPost(entry: final e?) => e.agentId,
      TaskPost(:final event) =>
        event!.actorKind == 'human' || _verdictLine(event) != null
            ? ''
            : _speakerId(event),
    };
    return id.isEmpty ? null : id;
  }

  bool _asks(CoordinationEvent e) =>
      const {'question', 'blocker'}.contains(e.payload['kind']);

  /// Whether update [i] names its author: a new speaker, or a question, which
  /// always says who asks.
  bool _startsRun(List<TaskUpdate> updates, int i) {
    final u = updates[i];
    if (u case TaskPost(:final event?) when _asks(event)) return true;
    final by = _updateAuthor(u);
    return i == 0 || by == null || by != _updateAuthor(updates[i - 1]);
  }

  Widget _deskUpdate(TaskUpdate u, {required bool first}) => switch (u) {
        TaskAutomatic(:final entries) => _deskAutomatic(entries),
        TaskPost(entry: final e?) => _deskFold(
            id: e.id,
            agentId: e.agentId,
            at: e.createdAt,
            first: first,
            body: taskUpdateText(e)),
        TaskPost(:final event) => _deskMessage(event!, first: first),
      };

  Widget _deskFold({
    required Object id,
    required String agentId,
    required String at,
    required bool first,
    required String body,
    String kind = '',
    Object? attachments,
  }) {
    final files = parseSentAttachments(body, field: attachments).length;
    final name = _agentName(agentId);
    // The name already shows above: "cadence claimed the task" under
    // "Cadence" reads as "Claimed the task".
    var words = hideAttachmentMarkers(body).trim();
    if (agentId.isNotEmpty) {
      final low = words.toLowerCase();
      for (final who in {agentId.toLowerCase(), name.toLowerCase()}) {
        if (who.isNotEmpty && low.startsWith('$who ')) {
          final rest = words.substring(who.length + 1).trimLeft();
          if (rest.isNotEmpty) {
            words = rest[0].toUpperCase() + rest.substring(1);
          }
          break;
        }
      }
    }
    final card = FoldCard(
      folds: true,
      tonal: true,
      id: id,
      icon: agentId.isEmpty ? 'message' : null,
      name: agentId.isEmpty ? name : '',
      kind: kind,
      text: firstWords(words),
      files: files,
      time: taskWhen(at),
      more: files > 0 || moreThanFirstWords(words),
      body: (_) => ChatMessageBody(
          client: widget.client,
          body: body,
          attachments: attachments,
          mine: false),
    );
    // No box: an update reads as a line under its writer's name, on the
    // title's left line, and opens in place when there is more.
    final plain = InBubble(child: card);
    if (agentId.isEmpty) return plain;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: name,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (first) ReaderSpeaker(id: agentId, name: name),
          plain,
        ],
      ),
    );
  }

  Widget _deskMessage(CoordinationEvent e, {required bool first}) {
    final hasItems =
        e.payload['meta'] is List && (e.payload['meta'] as List).isNotEmpty;
    if (_verdictLine(e) case final line?) {
      if (hasItems)
        return ChatMessageBody(
            client: widget.client,
            body: line,
            mine: false,
            meta: e.payload['meta'],
            eventId: e.eventId);
      return Text(line, style: sans(13, height: 18 / 13, color: Desk.time));
    }
    final mine = e.actorKind == 'human';
    final by = _speakerId(e);
    final kind = e.payload['kind']?.toString();
    final to = e.addressedTo.map(_agentName).join(', ');
    final asks = _asks(e);
    // The user's own words, and a question someone may answer, stay open.
    if (!mine && !asks && !hasItems) {
      return _deskFold(
          id: e.eventId,
          agentId: by,
          at: e.createdAt,
          first: first,
          kind: e.eventType == 'task.lease_transferred'
              ? 'passed the turn to ${_agentName('${e.payload['to_agent_id'] ?? ''}')}'
              : (to.isEmpty ? '' : 'to $to'),
          body: e.body,
          attachments: e.payload['attachments']);
    }
    return ReaderPost(
      agentId: mine ? null : by,
      name: mine ? 'You' : _agentName(by),
      time: taskWhen(e.createdAt),
      note: [
        if (e.eventType == 'task.lease_transferred')
          'passed the turn to ${_agentName('${e.payload['to_agent_id'] ?? ''}')}'
        else if (to.isNotEmpty)
          'to $to',
        if (asks) kind!,
      ].join(', '),
      child: ChatMessageBody(
          client: widget.client,
          body: e.body,
          attachments: e.payload['attachments'],
          meta: e.payload['meta'],
          eventId: e.eventId,
          mine: mine),
    );
  }

  Widget _deskAutomatic(List<BoardEntry> entries) {
    final open = _openAutomatic.contains(entries.last.id);
    final n = entries.length;
    final quiet = sans(13.5, height: 20 / 13.5, color: Desk.time);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(
        expanded: open,
        child: ReaderPressable(
          radius: 8,
          onTap: () => _update(() => open
              ? _openAutomatic.remove(entries.last.id)
              : _openAutomatic.add(entries.last.id)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 28),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(width: kReaderIndent),
              Flexible(
                  child: Text('$n automatic ${n == 1 ? 'update' : 'updates'}',
                      style: quiet)),
              const SizedBox(width: 6),
              AppIcon(open ? 'chevron-up' : 'chevron-down',
                  size: 14, color: Desk.time),
              const SizedBox(width: 8),
            ]),
          ),
        ),
      ),
      if (open)
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.fromLTRB(kReaderIndent, 6, 0, 0),
            child: Text(
                '${_agentName(e.agentId)}, ${taskWhen(e.createdAt)}: ${taskUpdateText(e)}',
                style: quiet),
          ),
    ]);
  }

  // Composer ---------------------------------------------------------------

  String get _noteFor {
    final to = addressee;
    if (to != null) return _agentName(to);
    final holder =
        roster.where((a) => a.active && a.hasSessionLease).firstOrNull;
    return holder == null || _closed ? '' : _agentName(holder.agentId);
  }

  Widget _deskComposer(TaskItem t) {
    final to = _noteFor;
    bool has() => _composer.text.trim().isNotEmpty || _attachments.isNotEmpty;
    bool canSend() =>
        !_postingNote &&
        room != null &&
        (has() || _voice.isActive) &&
        !_attachments.isUploading;
    void send() => unawaited(_send());
    return ValueListenableBuilder(
      valueListenable: _kit.dragging,
      builder: (context, dragging, _) => ChatComposer(
        input: _composer,
        focus: _noteFocus,
        hint: _sendBackTo != null
            ? _kSendBackHint
            : to.isEmpty
                ? 'Add a note'
                : 'Add a note to $to',
        voice: _voice,
        listen: _attachments,
        highlight: dragging,
        shortcuts: _kit.shortcuts(canSend: canSend, onSend: send),
        contentInsertion: _kit.keyboardContent,
        attachments: () => _attachments.isEmpty
            ? null
            : IgnorePointer(
                ignoring: _postingNote,
                child: _attachments.buildBar(context,
                    input: _composer, onInsertText: _kit.putBackText)),
        onAttach: () => unawaited(_attachments.pickFiles()),
        deskAttach: Builder(
          builder: (anchor) => DeskRoundPlus(
              onTap: _postingNote ? null : () => _plusMenu(anchor)),
        ),
        sending: _postingNote,
        fileCount: _attachments.fileCount,
        uploading: _attachments.isUploading,
        hasDraft: has,
        canSend: canSend,
        onSend: send,
      ),
    );
  }

  Future<void> _plusMenu(BuildContext anchor) async {
    final members = {
      for (final a in roster)
        if (a.active) a.agentId
    };
    final pick = await showAppMenu<String>(context,
        anchor: anchor,
        items: [
          appMenuItem(value: 'file', label: 'Attach files', icon: 'file'),
          appMenuHeading('Send to'),
          appMenuItem(
              value: 'to:',
              label: 'Everyone on this task',
              selected: addressee == null),
          for (final id in {...members, 'lead'})
            appMenuItem(
                value: 'to:$id',
                label: _agentName(id),
                selected: addressee == id),
        ]);
    if (pick == null || !mounted) return;
    if (pick == 'file') {
      await _attachments.pickFiles();
    } else {
      final id = pick.substring(3);
      _update(() => addressee = id.isEmpty ? null : id);
      _noteFocus.requestFocus();
    }
  }
}
