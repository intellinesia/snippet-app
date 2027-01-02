part of '../../screens/tasks/task_detail_screen.dart';

/// The width a full view needs before its side column stands beside the text.
const double _kSideMin = 1092;
const double _kSideWidth = 320;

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
          // Large text would break words in the side column.
          final wide = _isFull &&
              width >= MediaQuery.textScalerOf(context).scale(_kSideMin);
          final talk = _deskTalk(t, wide: wide, height: box.maxHeight);
          if (!wide) return talk;
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: talk),
            Container(width: 1, color: Desk.factsLine),
            SizedBox(
              width: _kSideWidth,
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _deskDetails(t, brief: false)),
              ),
            ),
          ]);
        }),
      );

  /// The head, the conversation, and the message box, on one column.
  Widget _deskTalk(TaskItem t, {required bool wide, required double height}) {
    final open = _details && !wide;
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _taskTitle(t),
        const SizedBox(height: 6),
        _taskStanding(t),
        if (!open && taskAbout(t).isNotEmpty) ...[
          const SizedBox(height: 8),
          _taskBrief(t),
        ],
        if (!wide)
          _taskMore(t,
              open: open, onTap: () => _update(() => _details = !_details))
        else
          const SizedBox(height: 14),
      ],
    );
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(
            kTranscriptSide, 20, kTranscriptSide, 0),
        child: ChatMeasure(
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: head)),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(
              kTranscriptSide, 4, kTranscriptSide, 10),
          child: ChatMeasure(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                Expanded(
                    child: Text("Couldn't load the latest on this task",
                        style:
                            sans(13.5, height: 20 / 13.5, color: Desk.time))),
                DeskRetry(onTap: _retry),
              ]),
            ),
          ),
        ),
      Container(height: 1, color: Desk.factsLine),
      Expanded(
        child: open
            ? SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.fromLTRB(
                    kTranscriptSide, 16, kTranscriptSide, 24),
                child: ChatMeasure(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _deskDetails(t, brief: true)),
                  ),
                ),
              )
            : _taskThread(t,
                padding: const EdgeInsets.fromLTRB(kTranscriptSide, 20,
                    kTranscriptSide, kTranscriptEnd)),
      ),
      if (t.status == TaskStatus.inReview)
        Padding(
          padding:
              const EdgeInsets.fromLTRB(kTranscriptSide, 4, kTranscriptSide, 6),
          child: ChatMeasure(
              child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _deskReview(t))),
        ),
      _deskComposer(t),
    ]);
  }

  /// What the page knows about the task besides what was said on it. A part
  /// with nothing in it is left out.
  List<Widget> _deskDetails(TaskItem t, {required bool brief}) {
    final words = taskBrief(t);
    final files = _changedFiles();
    final commits = [for (final turn in turns) ...turn.commits];
    return [
      if (brief && words.isNotEmpty)
        // A brief keeps the lines it was written in, as markdown would
        // otherwise run them on.
        ChatMessageBody(
            client: widget.client,
            body: words,
            mine: false,
            blockGap: 12,
            softLineBreak: true),
      TaskChecklistSection(t, foldEarlier: true),
      if (_artifacts.isNotEmpty) ...[
        _deskHead('Files'),
        for (final a in _artifacts) _deskArtifact(t, a),
      ],
      if (files.isNotEmpty || commits.isNotEmpty) ...[
        _deskHead('Changed files'),
        for (final f in files) _deskPath('file', f),
        for (final c in commits) _deskPath('git-branch', c),
      ],
      _deskHead('About'),
      ..._deskAbout(t),
      ..._deskPeople(t),
    ];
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

  List<Widget> _deskAbout(TaskItem t) {
    final label = sans(13, height: 18 / 13, color: Desk.time);
    return [
      for (final (name, value) in _deskFacts(t, all: true))
        if (name != 'Status')
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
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
    ];
  }

  /// Agents and Related, when there are any; More adds the first.
  List<Widget> _deskPeople(TaskItem t) {
    final quiet = sans(13, height: 18 / 13, color: Desk.time);
    final related = <(String, String)>[
      for (final id in links.blockedBy) ('Blocked by', id),
      for (final l in links.links)
        if (l.kind == TaskLinkKind.relatesTo)
          ('Relates to', l.toTaskId == t.id ? l.fromTaskId : l.toTaskId),
    ];
    return [
      if (roster.isNotEmpty) ...[
        _deskHead('Agents'),
        for (final a in roster) _deskAgent(a),
      ],
      if (related.isNotEmpty) ...[
        _deskHead('Related'),
        for (final (kind, id) in related)
          ReaderPressable(
            radius: 8,
            onTap: () => openTaskDetail(context, widget.client, id),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(kind, style: quiet),
                    Text(titles[id] ?? id, style: _factStyle),
                  ]),
            ),
          ),
      ],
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
  String? _updateAuthor(TaskPost u) {
    final id = switch (u) {
      TaskPost(entry: final e?) => e.agentId,
      TaskPost(:final event) =>
        event!.actorKind == 'human' || _verdictLine(event) != null
            ? ''
            : _speakerId(event),
    };
    return id.isEmpty ? null : id;
  }

  /// Whether post [i], oldest first, names its author.
  bool _startsRun(List<TaskPost> updates, int i) {
    final by = _updateAuthor(updates[i]);
    return i == 0 || by == null || by != _updateAuthor(updates[i - 1]);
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
            // The phone's line above the box already says who gets it.
            : kMobile && roster.where((a) => a.active).length > 1
                ? 'Message'
                : to.isEmpty
                ? 'Message this task'
                : 'Message $to',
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
              label: 'Whoever has it now',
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
