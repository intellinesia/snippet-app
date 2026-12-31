part of 'session.dart';

final _mdMarks = RegExp(r'[*_`#>\[\]]|\(https?://[^)]*\)');

/// How wide the last line of a plain message runs at [width], or infinity
/// when it ends in a list, code, a table or a picture, where nothing should
/// sit beside it.
double plainLastLine(String text, double width, TextScaler scaler) {
  final paras = text.trim().split(RegExp(r'\n\s*\n'));
  final last = paras.last;
  if (last.isEmpty ||
      RegExp(r'^\s*([-*+]|\d+\.|```|\||!\[)', multiLine: true)
          .hasMatch(last)) {
    return double.infinity;
  }
  final p = TextPainter(
    text: TextSpan(text: last.replaceAll(_mdMarks, ''), style: readerBody()),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout(maxWidth: width);
  final lines = p.computeLineMetrics();
  // A little slack: markdown can wrap a word earlier than plain text does.
  return lines.isEmpty ? double.infinity : lines.last.width + 24;
}

extension _SessionScreenTranscriptExt on _SessionScreenState {
  /// A session's transcript shows no faces, so it lays out without their
  /// column; its builders run above the screen's own face setting.
  TranscriptGrid get _sessionGrid => !kTightChat
      ? TranscriptGrid.faces
      : _bare
          ? TranscriptGrid.plain
          : TranscriptGrid.flat;

  List<Widget> _transcript(List<Map<String, dynamic>> events) {
    final view = classifySession(
      events,
      SessionCtx(
        sessionId: widget.sessionId,
        phone: kMobile,
        transcriptStart: _transcriptStart,
        sessionRunning: _state?.status == 'running',
        questionOpen: _questionOpen,
        approval: pendingApprovalRequest(events),
        lanes: _state?.lanes ?? const <LaneInfo>[],
        agentEvents: _agentEvents,
      ),
    );

    _view = view;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _viewFeed.value = view;
    });

    final out = <Widget>[];
    TranscriptItem? before;
    // The last message or other row that is not quiet work, so a tool line
    // between two of the agent's messages keeps them one run.
    TranscriptItem? said;
    // Tight: whether the agent holds the floor, so its name shows once.
    var talking = false;
    // A finished run sits at the right of the message it led to.
    final ledTo = <String, ToolRunItem>{};
    if (kStepsRight) {
      final items = view.items;
      bool said(TranscriptItem? m) =>
          m is AgentReplyItem && !m.quiet && !ledTo.containsKey(m.key);
      // First the message a run led to, then the one just before it.
      for (var i = 0; i + 1 < items.length; i++) {
        final r = items[i], m = items[i + 1];
        if (r is ToolRunItem && _tagged(r) && said(m)) ledTo[m.key] = r;
      }
      final placed = {for (final r in ledTo.values) r.key};
      for (var i = 1; i < items.length; i++) {
        final r = items[i], m = items[i - 1];
        if (r is ToolRunItem &&
            _tagged(r) &&
            !placed.contains(r.key) &&
            said(m)) {
          ledTo[m.key] = r;
        }
      }
    }
    final beside = {for (final r in ledTo.values) r.key};
    // Messages with other agents: a few faces at the right of a message.
    final notesAt = <String, List<AgentNote>>{};
    final notesAlone = <String, List<AgentNote>>{};
    if (kNotesRight) {
      final items = view.items;
      var i = 0;
      while (i < items.length) {
        final first = _noteOf(items[i]);
        if (first == null) {
          i++;
          continue;
        }
        final group = <AgentNote>[first];
        var j = i + 1;
        while (j < items.length) {
          final n = _noteOf(items[j]);
          if (n == null) break;
          group.add(n);
          j++;
        }
        bool host(int k) {
          if (k < 0 || k >= items.length) return false;
          final m = items[k];
          return m is AgentReplyItem && !m.quiet && !notesAt.containsKey(m.key);
        }

        // By the answer to it, past a run between; else the message before.
        var at = j;
        if (at < items.length && items[at] is ToolRunItem) at++;
        final before = i >= 1 ? items[i - 1] : null;
        if (host(at)) {
          notesAt[items[at].key] = group;
        } else if (host(i - 1)) {
          notesAt[items[i - 1].key] = group;
        } else if (before is AgentReplyItem &&
            !before.quiet &&
            notesAt.containsKey(before.key)) {
          // Notes after a message that already holds some, in the same
          // turn, join them: one count by the message, not a row of its own.
          notesAt[before.key] = [...notesAt[before.key]!, ...group];
        } else if (i >= 2 && items[i - 1] is ToolRunItem && host(i - 2)) {
          notesAt[items[i - 2].key] = group;
        } else {
          notesAlone[group.first.key] = group;
        }
        for (final n in group) {
          beside.add(n.key);
        }
        i = j;
      }
      for (final g in notesAlone.values) {
        beside.remove(g.first.key);
      }
    }
    // Desktop: everything between two messages, runs and messages with
    // other agents alike, is one line beside the message it led to.
    final groupAt = <String, List<TranscriptItem>>{};
    final groupAlone = <String, List<TranscriptItem>>{};
    final liveAt = <String, List<TranscriptItem>>{};
    if (!kMobile && kStepsRight && kNotesRight) {
      final items = view.items;
      ledTo.clear();
      notesAt.clear();
      notesAlone.clear();
      beside.clear();
      for (final g in groupWork(items.length,
          isWork: (i) =>
              (items[i] is ToolRunItem &&
                  (_tagged(items[i] as ToolRunItem) ||
                      _liveWork(items[i] as ToolRunItem))) ||
              _noteOf(items[i]) != null,
          canHost: (i) =>
              items[i] is AgentReplyItem &&
              !(items[i] as AgentReplyItem).quiet)) {
        final held = [for (final i in g.items) items[i]];
        final host = g.host;
        // A group with a run still going is its live line, where that run
        // stands: what it is doing now and the time, then the faces,
        // circles and counts of the whole group so far. Its message holds
        // no line of its own until the run ends.
        final live = held.lastWhere((e) => e is ToolRunItem && _liveWork(e),
            orElse: () => held.first);
        if (live is ToolRunItem && _liveWork(live)) {
          // Only the stretch the run belongs to: work on the far side of the
          // message stays beside that message.
          final after = [
            for (final k in g.items)
              if (host == null || k > host) items[k]
          ];
          final before = [
            for (final k in g.items)
              if (host != null && k < host) items[k]
          ];
          liveAt[live.key] = after;
          beside.addAll(after.where((e) => e != live).map((e) => e.key));
          if (before.isNotEmpty && host != null) {
            groupAt[items[host].key] = before;
            beside.addAll(before.map((e) => e.key));
          }
          continue;
        }
        if (host != null) {
          groupAt[items[host].key] = held;
          beside.addAll(held.map((e) => e.key));
        } else {
          groupAlone[held.first.key] = held;
          beside.addAll(held.skip(1).map((e) => e.key));
        }
      }
    }
    // Desktop: artifacts and pictures shown one after another are one stack,
    // on the first one's row, in the order they came.
    // Phone: the same runs, as one row of rounded tiles to swipe, or one
    // that fills the message width.
    final stackAt = <String, List<TranscriptItem>>{};
    if (kMobile || kStepsRight) {
      List<TranscriptItem>? run;
      for (final item in view.items) {
        final part = item is ArtifactItem ||
            (item is PresentedFilesItem &&
                (kMobile ? _allPictures(item.files) : _stacked(item.files)));
        if (!part) {
          run = null;
          continue;
        }
        if (run == null) {
          run = stackAt[item.key] = [item];
        } else {
          run.add(item);
          beside.add(item.key);
        }
      }
    }
    // The quiet rows between two messages (lane notes, model switches,
    // system notes, loose tool counts) fold into one line once there are
    // two or more: one fold for the whole gap, in their order. A lane that
    // asks or failed stays out, under the fold.
    final foldAt = <String, List<_FoldPart>>{};
    var seq = view.items;
    {
      final order = <TranscriptItem>[];
      final gap = <TranscriptItem>[];
      final parts = <_FoldPart>[];
      void close() {
        if (parts.length < 2) {
          order.addAll(gap);
        } else {
          final head = parts.first.item;
          foldAt[head.key] = List.of(parts);
          beside.addAll(parts.skip(1).map((p) => p.item.key));
          order.add(head);
          order.addAll(gap.where((i) => i != head));
        }
        gap.clear();
        parts.clear();
      }

      for (final item in view.items) {
        final skipped = beside.contains(item.key) ||
            (kMobile && item is ToolRunItem && _heldOnPhone(item));
        final part = skipped
            ? null
            : _foldPart(item,
                group: groupAlone[item.key], notes: notesAlone[item.key]);
        if (part != null) {
          parts.add(part);
          gap.add(item);
        } else if (skipped || item is LaneThreadItem) {
          // Rows with no line of their own, and lanes that stay out, keep
          // the gap open.
          gap.add(item);
        } else {
          close();
          order.add(item);
        }
      }
      close();
      seq = order;
    }
    // The row before, for the gap above each row: three gaps, everywhere.
    RowKind? prev;
    double gapTo(RowKind kind) {
      var g = rowGap(prev, kind);
      // On the phone, rows keep some room inside themselves; the gap gives
      // it back so it holds between what you see.
      if (kMobile && prev != null) g -= phoneEdge(prev) + phoneEdge(kind);
      prev = kind;
      return g < 0 ? 0 : g;
    }

    for (final item in seq) {
      if (beside.contains(item.key)) continue;
      if (foldAt[item.key] case final parts?) {
        out.add(KeyedSubtree(
          key: ValueKey(item.key),
          child: Padding(
            padding: EdgeInsets.only(top: gapTo(RowKind.quiet)),
            child: _quietFold(parts, events),
          ),
        ));
        before = item;
        continue;
      }
      if (stackAt[item.key] case final stack?) {
        out.add(KeyedSubtree(
            key: ValueKey(item.key),
            child: Padding(
                padding: EdgeInsets.only(top: gapTo(RowKind.block)),
                child: _artifactStack(stack))));
        before = item;
        continue;
      }
      if (liveAt[item.key] case final group? when group.length > 1) {
        out.add(KeyedSubtree(
          key: ValueKey(item.key),
          child: Padding(
              padding: EdgeInsets.only(top: gapTo(RowKind.quiet)),
              child: _liveGroup(item as ToolRunItem, group)),
        ));
        before = item;
        continue;
      }
      if (groupAlone[item.key] case final group?) {
        out.add(KeyedSubtree(
          key: ValueKey(item.key),
          child: Padding(
              padding: EdgeInsets.only(top: gapTo(RowKind.quiet)),
              child: Align(
                  alignment: Alignment.centerRight, child: _groupTag(group))),
        ));
        before = item;
        continue;
      }
      if (notesAlone[item.key] case final group?) {
        out.add(KeyedSubtree(
          key: ValueKey(item.key),
          child: Padding(
              padding: EdgeInsets.only(top: gapTo(RowKind.quiet)),
              child: kMobile
                  ? PhoneRunTag(notes: group, client: widget.client)
                  : _notesRow(group)),
        ));
        before = item;
        continue;
      }
      if (item is AgentEventItem) {
        out.add(Padding(
            padding: EdgeInsets.only(top: gapTo(RowKind.quiet)),
            child: _agentEventRow(item.event, item.order)));
        continue;
      }
      // Phone: a message's run and its notes with other agents sit as one
      // line of marks under it, on the chat's right edge.
      final phoneRun = kMobile ? ledTo[item.key] : null;
      final phoneNotes = kMobile ? notesAt[item.key] : null;
      if (phoneRun != null || phoneNotes != null) {
        out.add(KeyedSubtree(
          key: ValueKey(item.key),
          child: Padding(
            padding: EdgeInsets.only(top: gapTo(_kindOf(item))),
            child: Builder(builder: (ctx) {
              final steps = phoneRun?.steps ?? const <ToolStep>[];
              final notes = phoneNotes ?? const <AgentNote>[];
              final tag = PhoneRunTag(
                  steps: steps,
                  notes: notes,
                  client: widget.client,
                  took: phoneRun?.took,
                  onOpenFile: _openChangedFile);
              final text = item is AgentReplyItem ? item.text : '';
              return PhoneMarkedReply(
                text: text,
                style: agentMarkdownStyle(ctx).p,
                tagWidth: phoneRunTagWidth(ctx, steps: steps, notes: notes),
                tag: tag,
                child: _transcriptRow(item, events),
              );
            }),
          ),
        ));
        continue;
      }
      if (!kMobile && kTightChat) {
        // Who is talking: a turn the agent starts with work leads with its
        // name, and the messages after stay in that run.
        final leads = _quietWork(item) && !talking && !_bare;
        Widget row = _deskRow(item, events,
            before: _quietWork(before) ? said : before,
            run: talking,
            steps: ledTo[item.key],
            notes: notesAt[item.key],
            group: groupAt[item.key]);
        if (leads) row = _agentLead(row, at: eventTime(events[item.index]));
        out.add(KeyedSubtree(
          key: ValueKey(item.key),
          child: Padding(
              padding: EdgeInsets.only(
                  top: gapTo(_kindOf(item)),
                  bottom: identical(item, view.items.last) ? 5 : 0),
              child: row),
        ));
        before = item;
        if (!_quietWork(item)) said = item;
        // Your turn, another agent's message, or your answer under a
        // question each end the agent's run.
        if (item is UserTurnItem ||
            item is DayItem ||
            item is AgentMessageItem ||
            item is QuestionRecordItem) {
          talking = false;
        } else if (leads || item is AgentReplyItem && !item.quiet) {
          talking = true;
        }
        continue;
      }
      if (!kMobile) {
        out.add(KeyedSubtree(
          key: ValueKey(item.key),
          child: Padding(
              padding: EdgeInsets.only(
                  top: _deskGap(before, item),
                  bottom: identical(item, view.items.last) ? 5 : 0),
              child: _deskRow(item, events,
                  before: kCompactTools && _quietWork(before) ? said : before)),
        ));
        before = item;
        if (!_quietWork(item)) said = item;
        continue;
      }
      // A held step shows in its ask, so its run has no row and no gap.
      if (kMobile && item is ToolRunItem && _heldOnPhone(item)) continue;
      out.add(KeyedSubtree(
        key: ValueKey(item.key),
        child: Padding(
            padding: EdgeInsets.only(top: gapTo(_kindOf(item))),
            child: _transcriptRow(item, events)),
      ));
    }

    for (final e in _leadUnshown()) {
      final key = 'lead-message-${e.eventId}';
      out.add(KeyedSubtree(
        key: ValueKey(key),
        child: Padding(
          padding: const EdgeInsets.only(top: kBubbleTurnGap, bottom: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _deskPost(key,
                  text: e.body,
                  mine: false,
                  at: DateTime.tryParse(e.createdAt)?.toLocal(),
                  attachments: e.payload['attachments']),
              if (e.payload['artifact'] case final Map a)
                SharedArtifactLine(
                  client: widget.client,
                  session: '${a['session'] ?? widget.sessionId}',
                  id: '${a['id'] ?? ''}',
                  version: (a['version'] as num?)?.toInt() ?? 1,
                  title: '${a['title'] ?? ''}',
                  kind: '${a['kind'] ?? ''}',
                  url: '${a['url'] ?? ''}',
                ),
            ],
          ),
        ),
      ));
    }

    if (kMobile && isDedicatedLeadSession(widget.sessionId)) {
      final delegations = [
        for (final s in knownSessions.values)
          if (s.ownerAgentId == 'lead' && s.workerAgentId != null && !s.settled)
            Delegation(s.workerAgentId!, agentDisplayName(s.workerAgentId!),
                s.title, sessionBusy(s) ? 'Working' : 'Done'),
      ];
      if (delegations.isNotEmpty) {
        out.add(Padding(
            padding: const EdgeInsets.only(top: 12),
            child: DelegationsCard(items: delegations)));
      }
    }
    return out;
  }

  /// What a row is, for the one gap rule every chat shares.
  RowKind _kindOf(TranscriptItem item) => switch (item) {
        UserTurnItem() => RowKind.you,
        AgentReplyItem(:final quiet) => quiet ? RowKind.quiet : RowKind.said,
        SpeakItem() => RowKind.said,
        DayItem() => RowKind.day,
        ArtifactItem() ||
        PresentedFilesItem() ||
        SharedArtifactItem() ||
        SharedCanvasItem() ||
        QuestionRecordItem() ||
        LimitItem() ||
        EnvelopeItem() =>
          RowKind.block,
        _ => RowKind.quiet,
      };

  /// Cards that close sit 8 apart; everything else keeps the usual gap.
  double _rowGap(TranscriptItem item) =>
      item is EnvelopeItem || item is AgentMessageItem || item is LaneThreadItem
          ? 8
          : transcriptGap;

  /// A change of speaker stands apart, one speaker's messages sit close, and
  /// work keeps its own gap.
  /// Work and notices that sit quietly between messages.
  static bool _quietWork(TranscriptItem? i) =>
      i is ToolRunItem ||
      i is NoticeItem ||
      i is SystemLineItem ||
      i is TurnChangesItem ||
      i is QuietWakesItem;

  /// The agent's face and name over work it starts a turn with: the face on
  /// the icon line, centred on the first line under the name.
  Widget _agentLead(Widget child, {DateTime? at}) {
    final agent = (_meAgentName ?? '').trim();
    final name = _isLead ? 'Lead' : (agent.isEmpty ? 'Snippet' : agent);
    final face = _isLead ? 'lead' : (_sessionAgentId ?? 'snippet');
    return Stack(clipBehavior: Clip.none, children: [
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.only(left: _sessionGrid.text, bottom: 2),
          child: Row(children: [
            Flexible(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: readerStrong(13, height: 18 / 13)),
            ),
            if (at != null) ...[
              const SizedBox(width: 7),
              Text(wallClock(at),
                  style: sans(12, height: 18 / 12, color: Desk.time)),
            ],
          ]),
        ),
        child,
      ]),
      if (ChatFaces.of(context))
        Positioned(
          left: kGridIcon - 14,
          top: 18 + 2 + 10 - 14,
          child: AgentMochi(face, size: 28, tile: false),
        ),
    ]);
  }

  double _deskGap(TranscriptItem? before, TranscriptItem item,
      {bool? talking}) {
    if (before == null) return _rowGap(item) / 2;
    if (kTightChat && talking != null) {
      // One gap inside a speaker's run, one bigger gap between speakers.
      if (before is DayItem || item is DayItem) return transcriptGap;
      final you = item is UserTurnItem;
      // An answered question ends with your answer.
      final wasYou = before is UserTurnItem || before is QuestionRecordItem;
      return you == wasYou && (you || talking) ? kBubbleRunGap : kBubbleTurnGap;
    }
    bool message(TranscriptItem i) =>
        i is UserTurnItem || (i is AgentReplyItem && !i.quiet);
    if (message(before) && message(item)) {
      return (before is UserTurnItem) == (item is UserTurnItem)
          ? kBubbleRunGap
          : kBubbleTurnGap;
    }
    if (message(before) || message(item)) return kBubbleWorkGap;
    return before is DayItem || item is DayItem
        ? transcriptGap
        : kTightChat
            ? kBubbleRunGap
            : 4;
  }

  /// Desktop: your turns and the agent's answers read as chat messages.
  /// A finished run that shows as circles and a count at the right: not
  /// one under way, and not one that holds an ask.
  bool _tagged(ToolRunItem r) =>
      kStepsRight &&
      !r.docked &&
      !r.live &&
      r.steps.isNotEmpty &&
      !r.steps.any((s) =>
          s.mark == StepMark.waiting ||
          (s.args is Map && (s.args as Map)['to'] == 'human'));

  /// A run under way that can share a line with the work beside it: not
  /// docked, holding no ask and sending nothing to you.
  bool _liveWork(ToolRunItem r) =>
      kStepsRight &&
      !r.docked &&
      r.live &&
      r.steps.isNotEmpty &&
      !r.steps.any((s) =>
          s.mark == StepMark.waiting ||
          (s.args is Map && (s.args as Map)['to'] == 'human'));

  /// Pictures, or several things shown at once, go in a stack; one file
  /// that is not a picture keeps its quiet row.
  bool _allPictures(List<({String path, String caption})> files) =>
      files.isNotEmpty &&
      files.every((f) => mediaKindOf(f.path) == MediaKind.image);

  bool _stacked(List<({String path, String caption})> files) =>
      !kMobile &&
      kStepsRight &&
      files.isNotEmpty &&
      (files.length > 1 || mediaKindOf(files.first.path) == MediaKind.image);

  /// A session's own agent shows no face or name: it is the only one there.
  bool get _bare => kStepsRight && !_isLead;

  /// A lane's notes, as its one quiet line.
  Widget _laneCard(LaneThreadItem l, {bool inFold = false}) {
    ensureAgentNames(widget.client);
    final lane = l.lane;
    return LaneMessageCard(
      laneTitle: l.title,
      notes: l.notes,
      reply: l.reply,
      replyAt: l.replyAt,
      meId: _sessionAgentId,
      meName: _meAgentName,
      waiting: l.waiting,
      failed: lane?.status == 'failed',
      inFold: inFold,
      onOpenLane: lane == null
          ? null
          : () => openLaneView(context, lane,
              client: widget.client,
              sessionId: widget.sessionId,
              liveLanes: () => _state?.lanes ?? const <LaneInfo>[]),
    );
  }

  /// A lane note that can fold in with others: not a question still
  /// waiting for an answer, and not from a lane that failed.
  /// One row that can go in the fold, or null if it must stay out.
  _FoldPart? _foldPart(TranscriptItem item,
      {List<TranscriptItem>? group, List<AgentNote>? notes}) {
    if (_quietLane(item)) {
      final l = item as LaneThreadItem;
      return _FoldPart(item, updates: math.max(1, l.notes.length), lane: l);
    }
    if (group != null) {
      final steps = [
        for (final r in group.whereType<ToolRunItem>()) ...r.steps
      ];
      if (group.any((r) => r is ToolRunItem && (r.live || !_tagged(r)))) {
        return null;
      }
      return _FoldPart(item,
          updates: group.where((g) => _noteOf(g) != null).length,
          tools: steps.length,
          failed: steps.where((s) => s.failed).length,
          group: group);
    }
    if (notes != null) {
      return _FoldPart(item, updates: notes.length, notes: notes);
    }
    switch (item) {
      case ToolRunItem r when kMobile && _tagged(r):
        return _FoldPart(item,
            tools: r.steps.length,
            failed: r.steps.where((s) => s.failed).length);
      case SignalItem(:final kind)
          when kind != SignalKind.limitWait:
        return _FoldPart(item, updates: 1);
      case NoticeItem(:final error) when !error:
        return _FoldPart(item, updates: 1);
      case SystemLineItem() || QuietWakesItem() || AgentEventItem():
        return _FoldPart(item, updates: 1);
      default:
        return null;
    }
  }

  Widget _quietFold(List<_FoldPart> parts, List<Map<String, dynamic>> events) {
    final g = _sessionGrid;
    // Lines inside start where a lane's name does, under the fold's words.
    final inset = kMobile ? 28.0 : g.afterIcon - g.iconLeft;
    // Tools are a line like the others; pressing it opens their steps.
    Widget toolsLine(List<ToolRunItem> runs, int count, int failed) {
      final motions = [for (final r in runs) _motion(r)];
      return ListenableBuilder(
        listenable: Listenable.merge(motions),
        builder: (_, __) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            FoldToolsLine(
              tools: count,
              failed: failed,
              open: motions.any((m) => m.open),
              onTap: () {
                final open = motions.any((m) => m.open);
                for (final m in motions) {
                  if (m.open == open) m.toggle();
                }
              },
            ),
            for (final r in runs)
              Padding(
                  padding: EdgeInsets.only(left: inset),
                  child: _runSteps(r)),
          ],
        ),
      );
    }

    Widget line(_FoldPart p) {
      if (p.lane case final l?) return _laneCard(l, inFold: true);
      if (p.group case final group?) {
        final runs = group.whereType<ToolRunItem>().toList();
        final notes = [
          for (final g in group)
            if (_noteOf(g) case final n?) n
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (runs.isNotEmpty) toolsLine(runs, p.tools, p.failed),
            if (notes.isNotEmpty)
              Align(
                  alignment: Alignment.centerRight,
                  child: kMobile
                      ? PhoneRunTag(notes: notes, client: widget.client)
                      : _notesRow(notes)),
          ],
        );
      }
      if (p.notes case final notes?) {
        return Align(
            alignment: Alignment.centerRight,
            child: kMobile
                ? PhoneRunTag(notes: notes, client: widget.client)
                : _notesRow(notes));
      }
      if (p.item case final ToolRunItem r) {
        return toolsLine([r], p.tools, p.failed);
      }
      final row = kMobile
          ? _transcriptRow(p.item, events)
          : _deskRow(p.item, events);
      return Padding(padding: EdgeInsets.only(left: inset), child: row);
    }

    final lanes = [for (final p in parts) if (p.lane != null) p.lane!];
    final updates = parts.fold(0, (n, p) => n + p.updates);
    final tools = parts.fold(0, (n, p) => n + p.tools);
    final failed = parts.fold(0, (n, p) => n + p.failed);
    final summary = lanes.length == parts.length
        ? '$updates updates from ${{for (final l in lanes) l.laneId}.length} '
            '${{for (final l in lanes) l.laneId}.length == 1 ? 'lane' : 'lanes'}'
        : [
            if (updates > 0) '$updates ${updates == 1 ? 'update' : 'updates'}',
            if (tools > 0) '$tools ${tools == 1 ? 'tool' : 'tools'}',
          ].join(', ');
    return LaneNotesFold(
      summary: summary,
      failed: failed,
      lines: [for (final p in parts) line(p)],
    );
  }

  bool _quietLane(TranscriptItem item) =>
      item is LaneThreadItem &&
      item.lane?.status != 'failed' &&
      !(item.reply == null &&
          laneStatusWord(notes: item.notes) == 'asks');

  Widget _deskRow(TranscriptItem item, List<Map<String, dynamic>> events,
      {TranscriptItem? before,
      bool? run,
      ToolRunItem? steps,
      List<AgentNote>? notes,
      List<TranscriptItem>? group}) {
    switch (item) {
      case UserTurnItem(:final text, :final attachments):
        if (_skipNextUserEnter.remove(_normEchoText(text))) {
          _shownRows.add(ValueKey(item.key));
        }
        return _deskPost(
          item.key,
          text: text,
          mine: true,
          at: eventTime(events[item.index]),
          attachments: attachments,
        );
      case AgentReplyItem(:final text, quiet: false):
        return _deskPost(
          item.key,
          text: text,
          mine: false,
          at: eventTime(events[item.index]),
          // The face and name lead a run: after your turn or other work.
          firstOfRun:
              run != null ? !run : !(before is AgentReplyItem && !before.quiet),
          steps: steps,
          notes: notes,
          group: group,
        );
      case DayItem day:
        return ChatDayDivider(chatDayLabel(day.when));
      case QuestionRecordItem(:final event, :final answer) when kTightChat:
        return _QuestionRecord(event,
            answer: answer,
            agentId: _isLead ? 'lead' : _sessionAgentId,
            agentName: _isLead ? 'Lead' : _meAgentName,
            bare: _bare,
            firstOfRun: run != null
                ? !run
                : !(before is AgentReplyItem && !before.quiet));
      default:
        return _transcriptRow(item, events);
    }
  }

  Widget _deskPost(
    String key, {
    required String text,
    required bool mine,
    DateTime? at,
    Object? attachments,
    bool firstOfRun = true,
    ToolRunItem? steps,
    List<AgentNote>? notes,
    List<TranscriptItem>? group,
  }) {
    final found = _isLead && _search.open && _search.current == key;
    return KeyedSubtree(
      key: _isLead ? _postKeys.putIfAbsent(key, GlobalKey.new) : null,
      child: CardJump(
          jump: found ? 'search' : null,
          child: MessageBubbleInteractive(
            text: text,
            mine: mine,
            at: at,
            onQuote: (words) {
              final anchor = kMobile ? null : DeskReplyAnchor.take();
              if (anchor != null) {
                openDeskReplyBox(context, anchor: anchor, quote: words,
                    onSend: (text) {
                  if (!mounted) return;
                  final draft = _input.text;
                  _input.text = '${quoteWords(words)}\n\n$text';
                  unawaited(_sendMessage().whenComplete(() {
                    if (mounted &&
                        draft.trim().isNotEmpty &&
                        _input.text.isEmpty) {
                      _input.text = draft;
                    }
                  }));
                }, onClose: (text) {
                  if (!mounted || text.trim().isEmpty) return;
                  final all = '${quoteWords(words)}\n\n$text';
                  _input.value = TextEditingValue(
                      text: all,
                      selection: TextSelection.collapsed(offset: all.length));
                  _inputFocus.requestFocus();
                });
                return;
              }
              final own = _input.text;
              final all = '${quoteWords(words)}\n\n$own';
              _input.value = TextEditingValue(
                  text: all,
                  selection: TextSelection.collapsed(offset: all.length));
              _inputFocus.requestFocus();
            },
            builder: (_, __, bubbleKey) => _deskMessage(
              key: bubbleKey,
              text: text,
              mine: mine,
              attachments: attachments,
              found: found,
              firstOfRun: firstOfRun,
              at: at,
              steps: steps,
              notes: notes,
              group: group,
            ),
          )),
    );
  }

  Widget _deskMessage({
    Key? key,
    required String text,
    required bool mine,
    bool sending = false,
    Object? attachments,
    bool found = false,
    bool firstOfRun = true,
    DateTime? at,
    ToolRunItem? steps,
    List<AgentNote>? notes,
    List<TranscriptItem>? group,
  }) {
    final body = ChatMessageWithAttachments(
      client: widget.client,
      body: text,
      mine: mine,
      attachments: attachments,
    );
    final agent = (_meAgentName ?? '').trim();
    // A session's agent writes plain text: no bubble, its tools at the
    // right of its last line when that line leaves room.
    final plain = !mine && _bare;
    final scaler = MediaQuery.textScalerOf(context);
    return ReaderBubble(
      key: key,
      mine: mine,
      boxed: !plain,
      lastLine: plain ? (w) => plainLastLine(text, w, scaler) : null,
      name: mine
          ? 'You'
          : _isLead
              ? 'Lead'
              : agent.isEmpty
                  ? 'Snippet'
                  : agent,
      sending: sending,
      found: found,
      faceId: mine ? null : (_isLead ? 'lead' : (_sessionAgentId ?? 'snippet')),
      firstOfRun: firstOfRun,
      time: at == null ? null : wallClock(at),
      bare: !mine && _bare,
      trailing: group != null
          ? _groupTag(group)
          : steps == null && notes == null
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  if (notes != null) _noteTag(notes),
                  // Messages and tools read apart: a little room between them.
                  if (notes != null && steps != null) const SizedBox(width: 2),
                  if (steps != null) _runTag(steps, stopped: steps.stopped),
                ]),
      below: steps == null && notes == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (notes != null && !kGlassSteps) _noteSteps(notes),
                if (steps != null && !kGlassSteps) _runSteps(steps),
              ],
            ),
      child: body,
    );
  }

  /// What another agent said, or this one sent: as a note, else null.
  AgentNote? _noteOf(TranscriptItem item) => switch (item) {
        AgentMessageItem(:final agentId, :final body, :final outbound)
            when !agentId.startsWith('lane ') =>
          (
            key: item.key,
            // The same id the agents list keys its faces by, or '' when it
            // names no agent: never a face made from some other string.
            agentId: senderAgentId(agentId) ?? '',
            body: body,
            outbound: outbound,
            urgent: false
          ),
        EnvelopeItem(:final kind, :final parsed)
            when (kind == EnvelopeKind.direct ||
                    kind == EnvelopeKind.coordinationReply) &&
                parsed is DirectMessage =>
          (
            key: item.key,
            agentId: senderAgentId(parsed.fromId) ?? '',
            body: parsed.body,
            outbound: false,
            urgent: parsed.urgent
          ),
        EnvelopeItem(:final kind, :final parsed)
            when kind == EnvelopeKind.board && parsed is BoardMessage =>
          (
            key: item.key,
            agentId: senderAgentId(parsed.fromId) ?? '',
            body: parsed.body,
            outbound: false,
            urgent: false
          ),
        _ => null,
      };

  RunMotion _noteMotion(List<AgentNote> notes) => _runMotion.putIfAbsent(
      'notes ${notes.first.key}', () => RunMotion()..flyer = faceFlyer);

  /// Unanswered: the last one came in and the agent has said nothing since.
  bool _fresh(List<AgentNote> notes) {
    final last = notes.last;
    if (last.outbound) return false;
    final items = _view.items;
    final at = items.indexWhere((i) => i.key == last.key);
    if (at < 0) return false;
    return !items.skip(at + 1).any((i) =>
        (i is AgentReplyItem && !i.quiet) || _noteOf(i)?.outbound == true);
  }

  Widget _noteTag(List<AgentNote> notes) {
    ensureAgentNames(widget.client);
    return NoteTag(
        notes: notes, motion: _noteMotion(notes), fresh: _fresh(notes));
  }

  Widget _noteSteps(List<AgentNote> notes) {
    final m = _noteMotion(notes);
    return HoldPlace(
      motion: m,
      child: StepsUnfold(
        motion: m,
        builder: (m) => Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: NoteBubbles(notes: notes, motion: m),
        ),
      ),
    );
  }

  /// Messages with no message of this agent's beside them: their faces at
  /// the right on a line of their own.
  Widget _notesRow(List<AgentNote> notes) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(alignment: Alignment.centerRight, child: _noteTag(notes)),
          if (!kGlassSteps) _noteSteps(notes),
        ],
      );

  RunMotion _motion(ToolRunItem run) => _runMotion.putIfAbsent(run.key, () {
        final m = RunMotion(open: _toolRunOpen[run.key] ?? false);
        m.addListener(() => _toolRunOpen[run.key] = m.open);
        return m;
      });

  /// One line for everything between two messages: the faces of the agents
  /// written to or from, the tool circles, and one count. A group of
  /// messages alone keeps their own tag, and so does a run alone.
  Widget _groupTag(List<TranscriptItem> group) {
    final runs = group.whereType<ToolRunItem>().toList();
    final notes = <(int, AgentNote)>[];
    final steps = <ToolStep>[];
    for (final item in group) {
      if (item is ToolRunItem) {
        steps.addAll(item.steps);
      } else if (_noteOf(item) case final n?) {
        notes.add((steps.length, n));
      }
    }
    // With faces, messages alone keep their own tag of faces; without, they
    // are circles like the steps, on the same tag.
    if (runs.isEmpty && ChatFaces.of(context)) {
      return _noteTag([for (final (_, n) in notes) n]);
    }
    if (runs.isEmpty) {
      return RunTag(
          key: ValueKey('group-${group.first.key}'),
          steps: const [],
          notes: notes,
          open: false,
          run: group.first.key,
          onTap: () {});
    }
    if (notes.isEmpty && runs.length == 1) {
      return _runTag(runs.single, stopped: runs.single.stopped);
    }
    var took = Duration.zero;
    for (final r in runs) {
      took += r.took ?? Duration.zero;
    }
    return RunTag(
        key: ValueKey('group-${group.first.key}'),
        steps: steps,
        notes: notes,
        open: false,
        run: runs.first.key,
        stopped: runs.last.stopped,
        took: took == Duration.zero ? null : took,
        onTap: () {});
  }

  /// The live line for a group with a run under way: the run's step now
  /// and its time, then every face, circle and count in the group so far.
  Widget _liveGroup(ToolRunItem run, List<TranscriptItem> group) {
    final notes = <(int, AgentNote)>[];
    final steps = <ToolStep>[];
    for (final item in group) {
      if (item is ToolRunItem) {
        steps.addAll(item.steps);
      } else if (_noteOf(item) case final n?) {
        notes.add((steps.length, n));
      }
    }
    ensureAgentNames(widget.client);
    return WorkFold(
        key: ValueKey('live-group-${run.key}'),
        steps: steps,
        notes: notes,
        open: false,
        running: true,
        took: run.took,
        run: run.key,
        onTap: () {});
  }

  /// Artifacts and pictures in a row as one stack, in the middle of the
  /// chat between the text line and the right edge, with no bubble or name.
  Widget _artifactStack(List<TranscriptItem> stack) {
    final items = <StackItem>[];
    final artifacts = <String, StackArtifact>{};
    for (final it in stack) {
      if (it is ArtifactItem) {
        final a = (
          session: widget.sessionId,
          id: it.id,
          version: it.version,
          title: it.title,
          kind: it.kind,
          caption: it.caption,
        );
        final si = stackItemOf(a);
        items.add(si);
        artifacts[si.path] = a;
      } else if (it is PresentedFilesItem) {
        items.addAll(it.files);
      }
    }
    final files = [
      for (final i in items)
        if (!artifacts.containsKey(i.path)) i.path
    ];
    if (kMobile) {
      return Padding(
        padding: EdgeInsets.zero,
        child: PhoneBubbleWidth(
          child: PhoneArtifactRow(
            client: widget.client,
            items: items,
            artifacts: artifacts,
            onOpenFile: (f) =>
                openMedia(context, widget.client, f.path, gallery: files),
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(left: _sessionGrid.card),
      child: Center(
        child: ArtifactStack(
          client: widget.client,
          items: items,
          artifacts: artifacts,
          onOpenFile: (f) =>
              openMedia(context, widget.client, f.path, gallery: files),
          onDownload: (f) async {
            final msg = await downloadRemoteFileWithCancel(
                context, widget.client,
                path: f.path, name: baseName(f.path));
            if (msg != null && mounted) toast(context, msg);
          },
        ),
      ),
    );
  }

  Widget _runTag(ToolRunItem run, {bool stopped = false}) => RunTag(
      steps: run.steps,
      open: _toolRunOpen[run.key] ?? false,
      motion: _motion(run),
      run: run.key,
      stopped: stopped,
      took: run.took,
      onTap: () => _motion(run).toggle());

  /// The run's steps, full width on the grid, under the message it led to.
  /// The clicked row holds still while they open; the chat moves instead.
  Widget _runSteps(ToolRunItem run) {
    final m = _motion(run);
    return HoldPlace(
      motion: m,
      child: StepsUnfold(
        motion: m,
        builder: (m) => Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: StepBubbles(
            motion: m,
            onOpenFile: _openChangedFile,
            steps: [
              for (final e in run.entries)
                if (e case StepEntry(:final key, :final step)) (key, step),
            ],
          ),
        ),
      ),
    );
  }

  void _showPost(String key) {
    int target() => _view.items.indexWhere((i) => i.key == key);
    unawaited(revealRow(
      _scroll,
      count: () => _view.items.length,
      target: target,
      rowContext: (i) => _postKeys[_view.items[i].key]?.currentContext,
      current: () => mounted,
    ));
  }

  Widget _transcriptRow(
      TranscriptItem item, List<Map<String, dynamic>> events) {
    final leadPhone = kMobile && isDedicatedLeadSession(widget.sessionId);
    switch (item) {
      case QuietWakesItem(:final run):
        return QuietWakesRow(run: run);
      case SpeakItem(:final text, :final expecting):
        return SpeakCard(text: text, expecting: expecting);
      case SharedArtifactItem a:
        return PhoneBubbleWidth(
            child: SharedArtifactLine(
          client: widget.client,
          session: a.session.isEmpty ? widget.sessionId : a.session,
          id: a.id,
          version: a.version,
          title: a.title,
          kind: a.kind,
          url: a.url,
          to: a.to,
        ));
      case SharedCanvasItem(:final title, :final ref):
        // The same large preview as a canvas shared in any chat.
        return PhoneBubbleWidth(
            child: linkCardFor(
                CanvasCardSegment(
                    title: title, rawHref: ref.format(), ref: ref),
                widget.client));
      case ToolRunItem run:
        return _toolRun(run);
      case EnvelopeItem(:final kind, :final parsed):
        return switch (kind) {
          EnvelopeKind.mission =>
            MissionEnvelopeCard(envelope: parsed as MissionEnvelope),
          EnvelopeKind.autonomousRound =>
            AutonomousRoundCard(round: parsed as AutonomousRound),
          EnvelopeKind.workerQuestion =>
            WorkerQuestionCard(question: parsed as WorkerQuestion),
          EnvelopeKind.board =>
            BoardMessageCard(message: parsed as BoardMessage),
          EnvelopeKind.direct ||
          EnvelopeKind.coordinationReply =>
            DirectMessageCard(
                message: parsed as DirectMessage, client: widget.client),
          EnvelopeKind.group => GroupMessageCard(
              message: parsed as GroupMessage, client: widget.client),
          EnvelopeKind.watch =>
            WatchEnvelopeCard(watch: parsed as WatchEnvelope),
          EnvelopeKind.wakeNote => WakeNoteCard(note: parsed as String),
          EnvelopeKind.parent => ParentMessageCard(body: parsed as String),
          EnvelopeKind.assignment =>
            AssignmentCard(assignment: parsed as AssignmentEnvelope),
          EnvelopeKind.systemNotice =>
            SystemNoticeLine(notice: parsed as SystemNotice),
          // The classifier turns these into notes and ambient turns.
          EnvelopeKind.ambientResume ||
          EnvelopeKind.routingNote ||
          EnvelopeKind.ambientAlert ||
          EnvelopeKind.ambientCheckIn ||
          EnvelopeKind.ambientTurn =>
            const SizedBox.shrink(),
        };
      case AmbientTurnItem(:final turn):
        if (leadPhone && turn.text.isNotEmpty) {
          return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(children: [
                LeadUserBubble(turn.text),
                HeardLine(turn.text),
              ]));
        }
        return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: AmbientTurnCard(turn: turn));
      case UserTurnItem(:final text, :final direct, :final attachments):
        if (direct) {
          return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Bubble(mine: true, text: text, client: widget.client));
        }
        if (_skipNextUserEnter.remove(_normEchoText(text))) {
          _shownRows.add(ValueKey(item.key));
        }
        return KeyedSubtree(
          child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: leadPhone
                  ? LeadUserBubble(text)
                  : Bubble(
                      mine: true,
                      text: text,
                      attachments: attachments,
                      client: widget.client)),
        );
      case DayItem d:
        return _PhoneDayLine(d.when);
      case AgentReplyItem(:final text, :final quiet):
        if (quiet) return QuietAside(text: text);
        if (!leadPhone) return Bubble(mine: false, text: text);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              AgentMochi('lead', size: 22),
              const SizedBox(width: 8),
              Text(
                  ['Lead', _nearestTime(events, item.index)]
                      .where((x) => x.isNotEmpty)
                      .join(' · '),
                  style: sans(13, color: AppColors.fg3)),
            ]),
            const SizedBox(height: 6),
            Bubble(mine: false, text: text, plain: true),
          ],
        );
      case LaneThreadItem l:
        return _laneCard(l);
      case AgentMessageItem m:
        ensureAgentNames(widget.client);
        return AgentMessageCard(
          client: widget.client,
          agentId: m.agentId,
          body: m.body,
          outbound: m.outbound,
          laneTitle: _laneTitleFor(m.agentId),
          meId: _sessionAgentId,
          meName: _meAgentName,
          time: formatEventTime(m.at),
        );
      case ErrorRunItem(:final message, :final count, :final latest):
        final firstLine = message.split('\n').first.trim();
        final shortMsg = firstLine.length > 90
            ? '${firstLine.substring(0, 89)}…'
            : firstLine;
        final who =
            (_meAgentName ?? '').trim().isEmpty ? 'The agent' : _meAgentName!;
        return Builder(
          builder: (ctx) => latest && kMobile
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: TranscriptStateCard(
                    // Stopped: the square glyph, amber because it needs you.
                    glyph: 'stop',
                    glyphColor: quietAmber,
                    title: '$who stopped and needs you',
                    detail:
                        '${message.trim().isEmpty ? 'Model error' : message.trim()}'
                        '${count > 1 ? ' (×$count)' : ''}',
                    actions: [
                      StateCardAction('Retry',
                          primary: true, onTap: _retryAfterError),
                    ],
                  ),
                )
              : latest
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: QuietNeedsYou(
                        title: '$who stopped and needs you',
                        detail: '${shortMsg.isEmpty ? 'Model error' : shortMsg}'
                            '${count > 1 ? ' ×$count' : ''}',
                        action: 'Retry',
                        onAction: _retryAfterError,
                        secondary: 'Details',
                        onSecondary: () => showSignalDetails(ctx,
                            title: 'Model error', body: message),
                      ),
                    )
                  : QuietRecoveredLine(
                      summary: 'Model error, then carried on', detail: message),
        );
      case SignalItem(:final kind, :final event):
        final time = formatEventTime(event['at'] ?? event['created_at']);
        switch (kind) {
          case SignalKind.profileSwitched:
            return SignalRow(
              leading: ProviderLogo(_s(event['to']),
                  size: kMobile ? 16 : 14, color: AppColors.fg2),
              text: '**${prettyProfile(_s(event['from']))}** hit its limit'
                  ' · now on **${prettyProfile(_s(event['to']))}**',
              time: time,
            );
          case SignalKind.handoff:
            ensureAgentNames(widget.client);
            return HandoffNotice(event: event);
          case SignalKind.taskDispatched:
            ensureAgentNames(widget.client);
            final by = _s(event['by']);
            final title = _s(event['title']).trim();
            return AgentNamesBuilder(
              builder: (_, names) => SignalRow(
                icon: 'send',
                tone: SignalTone.accent,
                leading: by.isEmpty || !ChatFaces.of(context)
                    ? null
                    : AgentMochi(by.replaceFirst('agent:', ''), size: 20),
                text: '**${agentDisplayName(by, names)}** dispatched '
                    '${title.isEmpty ? 'a task' : '**$title**'}',
                time: time,
              ),
            );
          case SignalKind.limitWait:
            final at = (event['resets_at'] as num?)?.toInt() ?? 0;
            final profile = prettyProfile(_s(event['profile']));
            return SignalRow(
              icon: 'clock',
              tone: SignalTone.run,
              text: at > 0
                  ? 'Waiting for **$profile** to reset at ${limitLabel(at)}'
                  : 'Waiting for **$profile** to reset',
              time: time,
            );
        }
      case LimitItem l:
        return LimitCard(
          client: widget.client,
          session: widget.sessionId,
          profile: l.profile,
          resetsAt: l.resetsAt,
          options: l.options,
          settled: l.settled,
        );
      case NoticeItem n when n.error && kMobile:
        final limit = RegExp(r'(session|usage|rate) limit')
            .hasMatch(n.text.toLowerCase());
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: TranscriptStateCard(
            glyph: limit ? 'clock' : 'alert-circle',
            title:
                n.label ?? (limit ? 'Limit reached' : 'Something went wrong'),
            detail: n.text,
          ),
        );
      // Desktop: a quiet note sits on the grid of the tool rows.
      case NoticeItem n when !kMobile && !n.error:
        return EventLine(
          lead: AppIcon(n.icon ?? systemNoteIcon(n.text),
              size: 14, color: Desk.time),
          words: [TextSpan(text: n.text)],
        );
      case NoticeItem n:
        return NoteLine(n.text, icon: n.icon, error: n.error, label: n.label);
      case SystemLineItem s when kMobile && s.step == 'runtime_reseeded':
        // A resume asks nothing of you: one quiet line, the why a tap away.
        return TranscriptStateLine(
          glyph: 'play',
          title: 'Resumed in a fresh conversation',
          detail: s.reasoning,
        );
      case SystemLineItem s:
        return SystemRow(
            step: s.step, reasoning: s.reasoning, time: formatEventTime(s.at));
      case TurnChangesItem(:final event):
        void openChange(TurnFileChange f) => kMobile
            ? openTurnFileChange(context,
                client: widget.client,
                session: widget.sessionId,
                event: event,
                file: f,
                onOpenFile: _openChangedFile)
            : _openTurnPanel(event, f);
        return TurnChangesCard(
          event: event,
          onOpenFile: _openChangedFile,
          onOpenAll: () => kMobile
              ? openTurnChanges(context, event: event, onOpenFile: openChange)
              : _openTurnPanel(event, null),
        );
      case PresentedFilesItem(:final files) when _stacked(files):
        // What the agent showed, as one stack in the middle of the chat:
        // no bubble or name, between the text line and the right edge.
        return Padding(
          padding: EdgeInsets.only(left: _sessionGrid.card),
          child: Center(
            child: PictureStack(
              client: widget.client,
              items: files,
              onOpen: (f) => openMedia(context, widget.client, f.path,
                  gallery: [for (final x in files) x.path]),
              onDownload: (f) async {
                final msg = await downloadRemoteFileWithCancel(
                    context, widget.client,
                    path: f.path, name: baseName(f.path));
                if (msg != null && mounted) toast(context, msg);
              },
            ),
          ),
        );
      case PresentedFilesItem(:final files):
        return Padding(
          // Tight: a file or artifact starts on the text line.
          padding: kTightChat && !kMobile
              ? EdgeInsets.only(left: _sessionGrid.card)
              : EdgeInsets.zero,
          child: PhoneBubbleWidth(
            child: PresentedFiles(
              client: widget.client,
              files: files,
              onOpenFileTab: widget.onOpenFileTab,
            ),
          ),
        );
      case ArtifactItem a:
        return Padding(
          // Tight: a file or artifact starts on the text line.
          padding: kTightChat && !kMobile
              ? EdgeInsets.only(left: _sessionGrid.card)
              : EdgeInsets.zero,
          child: PhoneBubbleWidth(
            child: a.newest && artifactShowsInline(a.kind, a.display)
                ? ArtifactInline(
                    key: ValueKey('artifact-inline-${a.id}-${a.version}'),
                    client: widget.client,
                    session: widget.sessionId,
                    id: a.id,
                    version: a.version,
                    title: a.title,
                    kind: a.kind,
                    caption: a.caption,
                  )
                : ArtifactRow(
                    client: widget.client,
                    session: widget.sessionId,
                    id: a.id,
                    version: a.version,
                    title: a.title,
                    kind: a.kind,
                    caption: a.caption,
                  ),
          ),
        );
      case QuestionRecordItem(:final event, :final answer):
        return _QuestionRecord(event,
            answer: answer,
            agentId: _isLead ? 'lead' : _sessionAgentId,
            agentName: _isLead ? 'Lead' : _meAgentName);
      case AgentEventItem(:final event, :final order):
        return _agentEventRow(event, order);
    }
  }

  bool _heldOnPhone(ToolRunItem run) =>
      !run.live && run.steps.every((s) => s.running);

  Widget _toolRun(ToolRunItem run) {
    // With no message beside it, a finished run still keeps its circles
    // and count at the right, on a line of its own.
    // Phone: a step held for your answer shows in the ask itself.
    if (kMobile && _heldOnPhone(run)) {
      return const SizedBox.shrink();
    }
    if (kMobile && _tagged(run)) {
      return PhoneRunTag(
          steps: run.steps,
          client: widget.client,
          took: run.took,
          onOpenFile: _openChangedFile);
    }
    if (_tagged(run)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
              alignment: Alignment.centerRight,
              child: _runTag(run, stopped: run.stopped)),
          if (!kGlassSteps) _runSteps(run),
        ],
      );
    }
    if (kMobile && run.steps.isNotEmpty) {
      final steps = run.steps;
      return ActivityPill(
        agentId: _sessionAgentId ?? 'snippet',
        steps: steps,
        took: run.took,
        onOpen: (i) => showActivitySheet(context,
            client: widget.client,
            batch: ValueNotifier<ToolBatch>(ToolBatch(steps)),
            initial: i,
            took: run.took,
            onOpenFile: _openChangedFile),
      );
    }
    return CollapsedActivity(
      [
        for (final e in run.entries)
          switch (e) {
            StepEntry(:final key, :final step) => _toolRow(key, step),
            WatchEntry w => SystemRow(
                key: ValueKey(w.key),
                step: w.step,
                reasoning: w.reasoning,
                time: formatEventTime(w.at)),
          },
      ],
      running: run.live,
      stopped: run.stopped,
      took: run.took,
      run: run.key,
      open: _toolRunOpen[run.key] ?? false,
      onOpenChanged: (nextOpen) {
        if (!mounted) return;
        _setState(() {
          _toolRunOpen[run.key] = nextOpen;
          // Rebuild cached transcript so CollapsedActivity reflects open immediately.
          _transcriptDirty = true;
        });
      },
    );
  }

  DenseToolRow _toolRow(String key, ToolStep step) => DenseToolRow(
        step,
        key: ValueKey('tool-row-$key'),
        open: _openToolRows.contains(key),
        onOpenChanged: (next) {
          if (!mounted) return;
          _setState(() {
            if (next) {
              _openToolRows.add(key);
            } else {
              _openToolRows.remove(key);
            }
            _transcriptDirty = true;
          });
        },
      );

  String? _laneTitleFor(String agentId) {
    if (!agentId.startsWith('lane ')) return null;
    final id = agentId.substring(5).trim();
    for (final l in _state?.lanes ?? const <LaneInfo>[]) {
      if (l.id == id) return l.title;
    }
    return null;
  }

  String _s(dynamic v) => v?.toString() ?? '';

  /// Live thought stays until this turn produces a tool/action the user can see.
  bool _turnHasVisibleAction(List<Map<String, dynamic>> events) {
    for (var i = events.length - 1; i >= 0; i--) {
      switch (events[i]['kind'] as String? ?? '') {
        case 'user_input':
        case 'steer':
          return false;
        case 'tool_call':
        case 'tool_result':
        case 'invalid_tool_call':
        case 'file_presented':
        case 'artifact_presented':
        case 'user_question':
        case 'approval_request':
        case 'assistant_text':
          return true;
      }
    }
    return false;
  }

  Future<void> _switchModel([BuildContext? anchor]) async {
    if (kMobile && _switchingModel) {
      _toast('Still switching the model');
      return;
    }
    ServerConfig cfg;
    try {
      cfg = await widget.client.getConfig();
    } catch (e) {
      if (!kMobile) {
        _toast(thrownText(e));
      } else if (mounted && await _retryProfiles(thrownText(e)) && mounted) {
        await _switchModel();
      }
      return;
    }
    if (!mounted) return;
    if (cfg.profiles.isEmpty && !kMobile) {
      _toast('No inference profiles');
      return;
    }
    final current = _modelLabel;
    final pinLine = _modelPin != null
        ? 'Pinned to $_modelPin'
        : _modelFollowing != null
            ? "Following $_modelFollowing's profile"
            : 'Following the default model';
    final picked = await showAppMenu<String>(
      context,
      title: 'Inference profile',
      anchor: anchor?.mounted == true ? anchor : context,
      verticalAnchor: _composerCardKey.currentContext,
      items: [
        if (!kMobile) appMenuHeading<String>('Inference profile'),
        if (kMobile)
          appMenuRow<String>(
            value: '',
            icon: 'info',
            label: pinLine,
            description: 'Picking a profile pins it to this session',
            enabled: false,
          ),
        for (final p in cfg.profiles)
          profileMenuRow<String>(
            value: p.name,
            name: p.name,
            provider: p.provider,
            model: p.model,
            note: !p.usable ? 'No API key saved' : null,
            selected: p.name == current,
          ),
        // Desktop: where the session stands, as a quiet line under the rows.
        if (!kMobile && cfg.profiles.isNotEmpty)
          appMenuNote<String>('$pinLine. Picking one pins it here.'),
        if (cfg.profiles.isEmpty)
          appMenuRow<String>(
              value: _addProfile,
              icon: 'plus',
              label: 'Add profile',
              description: 'No inference profiles yet'),
      ],
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    if (picked == _addProfile) {
      final saved = await Navigator.of(context).push<bool>(AppPageRoute<bool>(
        builder: (ctx) => InferenceProfileEditor(
          client: widget.client,
          onClose: () => Navigator.pop(ctx),
          onSaved: () => Navigator.pop(ctx, true),
        ),
      ));
      if (saved != true || !mounted) return;
      widget.client.invalidateConfig();
      await _switchModel();
      return;
    }
    // On a phone, picking the followed profile is how it gets pinned.
    if (picked == (kMobile ? _modelPin : current)) return;
    await _pinModel(picked);
  }

  static const _addProfile = '\u0000add';

  Future<bool> _retryProfiles(String error) async =>
      await showAppMenu<bool>(
        context,
        title: 'Inference profile',
        items: [
          appMenuRow<bool>(
              value: false,
              icon: 'info',
              label: "Couldn't load profiles",
              description: error,
              enabled: false),
          appMenuItem<bool>(value: true, icon: 'refresh', label: 'Retry'),
        ],
      ) ==
      true;

  Future<void> _pinModel(String picked) async {
    if (kMobile && _switchingModel) return;
    final before = _currentProfile;
    final pinBefore = _modelPin;
    final followingBefore = _modelFollowing;
    _switchingModel = true;
    _setState(() {
      _currentProfile = picked;
      _modelPin = picked;
      _modelFollowing = null;
    });
    try {
      await widget.client.setSessionModel(widget.sessionId, picked);
      // This session reloads its model from here too, as do open panels.
      modelsRevision.value++;
      if (mounted) _connect();
    } catch (e) {
      if (!mounted) return;
      _setState(() {
        _currentProfile = before;
        if (kMobile) {
          _modelPin = pinBefore;
          _modelFollowing = followingBefore;
        }
      });
      if (!kMobile) {
        _toast(thrownText(e));
        return;
      }
      _loadModel();
      toast(context, "Couldn't switch model: ${thrownText(e)}",
          danger: true, actionLabel: 'Retry', onAction: () {
        if (mounted) _pinModel(picked);
      });
    } finally {
      _switchingModel = false;
    }
  }

  void _showLanes() {
    if ((_state?.lanes ?? const <LaneInfo>[]).isEmpty) return;
    presentScreen(
      context,
      style: PanelStyle.drawer,
      purpose: ShellPanelPurpose.lanes,
      originClient: widget.client,
      originSessionId: widget.sessionId,
      builder: (_, close) => LanesScreen(
        liveLanes: () => _state?.lanes ?? const <LaneInfo>[],
        onClose: close,
        client: widget.client,
        sessionId: widget.sessionId,
        sessionTitle: _title,
        sessionAgentId: _sessionAgentId,
        sessionAgentName: _meAgentName,
      ),
    );
  }

  /// Message an agent from THIS session.
  ///
  /// The message carries this session as its origin, so the agent knows which
  /// session to reply in and which session to request dispatch on. Nothing here
  /// creates work: dispatching belongs to Lead.
  Future<void> _giveWork() async {
    final sent = await showAgentWorkSheet(
      context,
      client: widget.client,
      sessionId: widget.sessionId,
      workspaceLabel: _state?.workspace,
    );
    if (sent && mounted) {
      _toast('Sent — the agent replies in this session');
    }
  }

  void _showCheckpoints() {
    final s = _state;
    if (s == null) return;
    final events = s.events;
    final steps = sessionChangeSteps(events);
    final shell = shellChanges(events, fileChanges(steps));
    Widget panel({required bool embedded}) => SessionCheckpointsPanel(
          client: widget.client,
          sessionId: widget.sessionId,
          checkpoints: s.checkpoints.reversed.toList(),
          embedded: embedded,
          onRewind: _confirmRewind,
          onFork: (c) => _confirmFork(c, sheet: true),
          below: embedded
              ? FileChangesSection(
                  steps: steps, shell: shell, onOpenFile: _openChangedFile)
              : null,
        );
    if (kMobile) {
      Navigator.of(context).push(AppPageRoute<void>(
          builder: (_) => Scaffold(
                backgroundColor: AppColors.paneBg,
                body: SafeArea(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const MobileBackBar(title: 'Checkpoints'),
                        Expanded(child: panel(embedded: false)),
                      ]),
                ),
              )));
    } else {
      presentScreen(context,
          style: PanelStyle.drawer,
          purpose: ShellPanelPurpose.checkpoints,
          originClient: widget.client,
          originSessionId: widget.sessionId,
          builder: (_, close) => _SessionActionPanel(
              title: 'Checkpoints',
              onClose: close,
              child: panel(embedded: true)));
    }
  }

  /// Resolve a checkpoint id sent from the shell's right pane against live
  /// state, so the pane never holds a stale copy.
  Checkpoint? _checkpointById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final c in _state?.checkpoints ?? const <Checkpoint>[]) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> _confirmRewind(Checkpoint c) async {
    final ok = await confirmAction(
      context,
      title: 'Restore to ${c.label.isEmpty ? c.id : c.label}?',
      body: 'Later changes in this session are kept as a checkpoint',
      confirmLabel: 'Restore',
      danger: false,
    );
    if (!ok) return;
    if (mounted) Navigator.pop(context); // close the sheet
    await _rewindTo(c);
  }

  Future<void> _rewindTo(Checkpoint c) async {
    try {
      await widget.client.rewind(widget.sessionId, c.id);
      _toast('Workspace restored');
    } catch (e) {
      _toast(thrownText(e));
    }
  }

  // Kept temporarily for compatibility with any in-flight route callbacks; the
  // user-facing fork entry now lives only inside Checkpoints.
  // ignore: unused_element
  void _showForkPoints() {
    final s = _state;
    if (s == null) return;
    final cps = s.checkpoints.reversed.toList();
    showAppSheet(context,
        title: 'Fork conversation',
        maxWidth: 500,
        maxHeight: 600,
        child: Column(children: [
          Padding(
            padding: EdgeInsets.only(bottom: S.s12),
            child: Text(
              'Creates a new session with history up to the point you pick. '
              'This chat is left unchanged. Workspace files are shared.',
              style: sans(12, height: 1.45, color: AppColors.fg3),
            ),
          ),
          if (cps.isEmpty)
            Padding(
              padding: EdgeInsets.all(S.s12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      'No checkpoints yet — you can still fork the full history.',
                      style: TS.meta()),
                  SizedBox(height: S.s12),
                  Btn('Fork full history',
                      onTap: () => _confirmFork(null, sheet: true)),
                ],
              ),
            )
          else ...[
            Padding(
              padding: EdgeInsets.only(bottom: S.s8),
              child: AppCard(
                padding: EdgeInsets.all(S.of(13)),
                onTap: () => _confirmFork(null, sheet: true),
                child: Row(children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppColors.surface2,
                      borderRadius: BorderRadius.circular(R.md),
                    ),
                    child: AppIcon('git-branch',
                        size: 17, color: AppColors.accent),
                  ),
                  SizedBox(width: S.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Full history', style: TS.rowTitle()),
                        SizedBox(height: S.of(3)),
                        Text('Branch everything so far', style: TS.meta()),
                      ],
                    ),
                  ),
                  AppIcon('chevron-right', size: 16, color: AppColors.fg3),
                ]),
              ),
            ),
            ...cps.map((c) => Padding(
                  padding: EdgeInsets.only(bottom: S.s8),
                  child: AppCard(
                    padding: EdgeInsets.all(S.of(13)),
                    onTap: () => _confirmFork(c, sheet: true),
                    child: Row(children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: AppColors.surface2,
                          borderRadius: BorderRadius.circular(R.md),
                        ),
                        child: AppIcon('git-branch',
                            size: 17, color: AppColors.fg3),
                      ),
                      SizedBox(width: S.s12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(c.label.isEmpty ? c.id : c.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TS.rowTitle()),
                            SizedBox(height: S.of(3)),
                            Text(formatCheckpointDate(c.createdAt),
                                style: TS.meta()),
                          ],
                        ),
                      ),
                      AppIcon('chevron-right', size: 16, color: AppColors.fg3),
                    ]),
                  ),
                )),
          ],
        ]));
  }

  Future<void> _confirmFork(Checkpoint? c, {bool sheet = false}) async {
    final label =
        c == null ? 'the latest message' : (c.label.isEmpty ? c.id : c.label);
    // The loaded events are a paged window; count from the window start.
    final events = _transcriptStart + (_state?.events.length ?? 0);
    final choice = await showForkSheet(
      context,
      fromLabel: label,
      totalMessages: events > 0 ? events : null,
      origin: c == null ? lastChipOrigin : null,
      latest: c == null,
    );
    lastChipOrigin = null;
    if (choice == null || !mounted) return;
    if (sheet) Navigator.pop(context);
    await _forkFrom(choice.fromHere ? c : null, name: choice.title);
  }

  /// Fork at [cut], or the whole conversation when null, and open the fork.
  Future<void> _forkFrom(Checkpoint? cut, {String? name}) async {
    try {
      // No event index: the daemon forks the full conversation, not the
      // paged window this screen happens to hold.
      final result = await widget.client.forkSession(
        widget.sessionId,
        checkpoint: cut?.id,
        title: name,
      );
      final id = result['id']?.toString() ?? '';
      final title = result['title']?.toString() ?? 'fork';
      if (id.isEmpty) {
        _toast('Fork created but no session id returned');
        return;
      }
      final open = widget.onOpenSession;
      if (open != null) {
        open(id, title, widget.profile);
      } else {
        _toast('Forked → $title');
      }
    } catch (e) {
      _toast(thrownText(e));
    }
  }
}

extension _SessionActivityExt on _SessionScreenState {
  /// Phone: the run in flight, shown as the dock above the composer.
  DockRun? get _dockRun {
    final dock = _view.dock;
    if (dock == null) return null;
    final startMs = dock.startMs;
    return DockRun(
        ToolBatch(dock.steps, running: true),
        startMs != null
            ? DateTime.fromMillisecondsSinceEpoch(startMs)
            : _dockSeen.putIfAbsent(dock.key, DateTime.now));
  }

  void _openLiveActivity(int? index) {
    final run = _dockRun;
    showActivitySheet(context,
        client: widget.client,
        batch: _LiveBatch(_viewFeed),
        initial: index,
        startedAt: run?.startedAt,
        onOpenFile: _openChangedFile);
  }
}

class CollapsedActivity extends StatefulWidget {
  final List<Widget> rows;
  final bool running;
  final bool stopped;
  final Duration? took;
  final bool open;
  final ValueChanged<bool>? onOpenChanged;

  /// The run's key, for its circles to glide to the message.
  final String? run;

  const CollapsedActivity(
    this.rows, {
    super.key,
    this.run,
    this.running = false,
    this.stopped = false,
    this.took,
    this.open = false,
    this.onOpenChanged,
  });

  @override
  State<CollapsedActivity> createState() => _CollapsedActivityState();
}

class _CollapsedActivityState extends State<CollapsedActivity> {
  bool _localOpen = false;

  bool get _open => widget.onOpenChanged != null ? widget.open : _localOpen;

  void _toggle() {
    if (widget.onOpenChanged != null) {
      widget.onOpenChanged!(!widget.open);
    } else {
      setState(() => _localOpen = !_localOpen);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ActivityFold(
        rows: widget.rows,
        running: widget.running,
        stopped: widget.stopped,
        took: widget.took,
        open: _open,
        run: widget.run,
        onTap: _toggle);
  }
}

/// The gap between any two transcript items.
double get transcriptGap => kMobile ? 12 : 10;

/// Replies carry no time of their own; use the nearest earlier event's.
String _nearestTime(List<Map<String, dynamic>> events, int idx) {
  for (var j = idx; j >= 0; j--) {
    final t = formatEventTime(events[j]['at'] ?? events[j]['created_at']);
    // Board meta reads 9:20, not 09:20.
    if (t != null) return t.startsWith('0') ? t.substring(1) : t;
  }
  return '';
}

/// A quiet centred "Today" above the day's first message.
class _PhoneDayLine extends StatelessWidget {
  const _PhoneDayLine(this.at);
  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final n = DateTime.now();
    final days = DateTime(n.year, n.month, n.day)
        .difference(DateTime(at.year, at.month, at.day))
        .inDays;
    const week = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday'
    ];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    final day = days == 0
        ? 'Today'
        : days == 1
            ? 'Yesterday'
            : days < 7
                ? week[at.weekday - 1]
                : '${at.day} ${months[at.month - 1]}';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Center(
        child: Text(day, style: sans(12, color: AppColors.fg3, tabular: true)),
      ),
    );
  }
}

/// The live sheet's steps: the dock run while it is in flight, then its last
/// steps once the turn ends.
class _LiveBatch implements ValueListenable<ToolBatch> {
  _LiveBatch(this.view);
  final ValueListenable<SessionView> view;
  ToolBatch _last = const ToolBatch([]);

  @override
  ToolBatch get value {
    final dock = view.value.dock;
    if (dock != null) _last = ToolBatch(dock.steps, running: true);
    return dock != null ? _last : ToolBatch(_last.steps);
  }

  @override
  void addListener(VoidCallback listener) => view.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => view.removeListener(listener);
}

/// A row in a fold of quiet rows, and what it adds to the fold's count.
class _FoldPart {
  const _FoldPart(this.item,
      {this.updates = 0,
      this.tools = 0,
      this.failed = 0,
      this.lane,
      this.group,
      this.notes});
  final TranscriptItem item;
  final int updates;
  final int tools;
  final int failed;
  final LaneThreadItem? lane;
  final List<TranscriptItem>? group;
  final List<AgentNote>? notes;
}
