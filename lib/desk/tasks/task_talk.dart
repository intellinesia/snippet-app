part of '../../screens/tasks/task_detail_screen.dart';

final _listLine = RegExp(r'^\s*(#+|[-*>]|\d+\.)\s+');

/// What the task is for, as one run of plain words: the brief up to its
/// first list or heading.
String taskAbout(TaskItem t) {
  final words = <String>[];
  for (final line in taskBrief(t).split('\n')) {
    if (words.isNotEmpty && _listLine.hasMatch(line)) break;
    final text = line.replaceFirst(_listLine, '').replaceAll(RegExp('[*`]'), '');
    if (text.trim().isNotEmpty) words.add(text.trim());
  }
  return words.join(' ');
}

/// The task as a conversation, on the phone and the desktop: a short head
/// that says what it is and where it stands, then everything written on it,
/// oldest first, with the newest at the message box.
extension _TaskTalk on _TaskDetailScreenState {
  List<TaskPost> get _posts =>
      taskUpdates(log, room?.visibleEvents ?? const []).reversed.toList();

  // Head -------------------------------------------------------------------

  /// The state word and, after it, what is happening now.
  (String, String) _standing(TaskItem t) {
    final note = _note(t);
    final stalled = (t.statusReason ?? '').trim() == 'stalled';
    final word = stalled
        ? 'Stalled'
        : t.status == TaskStatus.inProgress
            ? 'Working'
            : t.status.label;
    final line = (note.step ??
            (stalled ? 'No recent activity' : note.reason) ??
            note.replacedBy ??
            '')
        .trim();
    return (word, line);
  }

  Widget _taskStanding(TaskItem t) {
    final size = kMobile ? 14.5 : 13.5;
    final (word, line) = _standing(t);
    final (glyph, ink) = taskStatusLook(word);
    return Row(
      key: const ValueKey('task-standing'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
            height: MediaQuery.textScalerOf(context).scale(size * 1.45),
            child: Center(
                child: DeskStatusGlyph(glyph,
                    color: ink, size: kMobile ? 14 : 12))),
        SizedBox(width: kMobile ? 8 : 7),
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: word, style: TextStyle(color: ink)),
              if (line.isNotEmpty) ...[
                TextSpan(
                    text: '  \u00b7  ', style: TextStyle(color: AppColors.fg3)),
                TextSpan(text: line),
              ],
            ]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: sans(size, height: 1.45, color: AppColors.fg2),
          ),
        ),
      ],
    );
  }

  /// "2 of 4 steps", "3 files": what the details hold, in the order to
  /// look at it.
  List<String> _taskTally(TaskItem t) {
    String n(int n, String one) => '$n ${n == 1 ? one : '${one}s'}';
    return [
      if (t.hasChecklist && t.checklistTotal > 0)
        '${t.checklistDone} of ${n(t.checklistTotal, 'step')}',
      if (_artifacts.isNotEmpty) n(_artifacts.length, 'file'),
    ];
  }

  /// One quiet button under the head: who is on it, the tally and Details.
  Widget _taskMore(TaskItem t, {required bool open, VoidCallback? onTap}) {
    final faces = [
      for (final a in roster)
        if (a.active) a.agentId
    ];
    if (faces.isEmpty && _ownerId(t).isNotEmpty) faces.add(_ownerId(t));
    final style = sans(kMobile ? 14 : 13, height: 1.4, color: AppColors.fg3);
    return Semantics(
      button: true,
      expanded: kMobile ? null : open,
      child: TapDetector(
        key: const ValueKey('task-more'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: kMobile ? 48 : 32),
          child: Row(children: [
            for (final (i, id) in faces.take(3).indexed)
              Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : 3),
                child: AgentMochi(id, size: kMobile ? 20 : 18, tile: false),
              ),
            if (faces.isNotEmpty) const SizedBox(width: 8),
            Flexible(
              child: Text(
                  [
                    if (!kMobile)
                      faces.length <= 2
                          ? faces.map(_agentName).join(' and ')
                          : '${faces.length} agents',
                    ..._taskTally(t),
                  ].where((s) => s.isNotEmpty).join('  \u00b7  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style),
            ),
            const SizedBox(width: 12),
            Text('Details', style: style.copyWith(color: AppColors.fg1)),
            const SizedBox(width: 4),
            AppIcon(
                kMobile
                    ? 'chevron-right'
                    : open
                        ? 'chevron-up'
                        : 'chevron-down',
                size: 14,
                color: AppColors.fg3),
          ]),
        ),
      ),
    );
  }

  Widget _taskTitle(TaskItem t, {int maxLines = 2}) => Semantics(
        header: true,
        child: Text(t.title,
            key: const ValueKey('task-page-title'),
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: kMobile
                ? sans(21, weight: W.title, height: 27 / 21, color: AppColors.fg1)
                : readerStrong(19, height: 26 / 19, spacing: -0.02 * 19)),
      );

  /// What it is for, in two lines that open in place.
  Widget _taskBrief(TaskItem t) {
    final about = taskAbout(t);
    if (about.isEmpty) return const SizedBox.shrink();
    return TapDetector(
      key: const ValueKey('task-summary'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _update(() => _briefOpen = !_briefOpen),
      child: Text(about,
          maxLines: _briefOpen ? 12 : 2,
          overflow: TextOverflow.ellipsis,
          style: sans(kMobile ? 15 : 14, height: 1.5, color: AppColors.fg2)),
    );
  }

  /// The exact detail the agent works from, closed until asked for.
  List<Widget> _agentNotes(TaskItem t) {
    final notes = taskForTheAgent(t);
    return [
      if (notes.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: TaskFold('Notes for the agent',
              key: const ValueKey('task-agent-notes'),
              child: ChatMessageBody(
                  client: widget.client,
                  body: notes,
                  mine: false,
                  blockGap: 12,
                  softLineBreak: true)),
        ),
    ];
  }

  // Conversation -----------------------------------------------------------

  DateTime? _postedAt(TaskPost p) => DateTime.tryParse(p.at)?.toLocal();

  bool _newDay(List<TaskPost> posts, int i) {
    final at = _postedAt(posts[i]);
    if (at == null) return false;
    final before = i == 0 ? null : _postedAt(posts[i - 1]);
    return before == null || !DateUtils.isSameDay(at, before);
  }

  Widget _taskThread(TaskItem t, {required EdgeInsets padding}) {
    final posts = _posts;
    if (posts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
              _closed
                  ? 'Nothing was written on this task'
                  : roster.any((a) => a.active)
                      ? 'No messages yet. Everyone on the task sees what you write.'
                      : 'No messages yet',
              textAlign: TextAlign.center,
              style: sans(kMobile ? 15 : 13.5,
                  height: 1.45, color: AppColors.fg3)),
        ),
      );
    }
    return OpenCards(
      chat: t.id,
      // Reversed, so the page opens at the newest message.
      child: ListView.builder(
        key: const ValueKey('task-thread'),
        controller: _scroll,
        reverse: true,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: padding,
        itemCount: posts.length,
        itemBuilder: (_, raw) {
          final i = posts.length - 1 - raw;
          final day = _newDay(posts, i);
          final first = day || _startsRun(posts, i);
          final last = i == posts.length - 1 ||
              _newDay(posts, i + 1) ||
              _startsRun(posts, i + 1);
          final row = _taskPost(t, posts[i], first: first, last: last);
          final gap = i == 0
              ? 0.0
              : kMobile
                  ? (first ? ChatColors.groupGap : ChatColors.runGap)
                  : (first ? kBubbleTurnGap : kBubbleRunGap);
          return Padding(
            padding: EdgeInsets.only(top: gap),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (day) ChatDayLine(_postedAt(posts[i])!),
                kMobile ? row : ChatMeasure(child: row),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _taskPost(TaskItem t, TaskPost p,
      {required bool first, required bool last}) {
    final e = p.event;
    if (e != null && _verdictLine(e) != null) {
      // The page is about one task, so its title is left out.
      final line = taskVerdictLine(e, _agentName)!
          .replaceFirst('${e.payload['task_title'] ?? 'the task'}', 'this');
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(line,
            textAlign: TextAlign.center,
            style: sans(kMobile ? 13 : 12, height: 1.4, color: AppColors.fg3)),
      );
    }
    final mine = e?.actorKind == 'human';
    final by = e == null ? p.entry!.agentId : _speakerId(e);
    final said = e == null ? taskUpdateText(p.entry!) : taskPostText(e.body);
    // A report's proof stays a tap away from what it says.
    final (body, proof) = mine ? (said, '') : taskReportParts(said);
    final name = mine ? 'You' : _agentName(by);
    final to = e?.addressedTo.map(_agentName).join(', ') ?? '';
    final at = _postedAt(p);
    Widget content({Widget Function(Widget)? wrap}) =>
        ChatMessageWithAttachments(
          client: widget.client,
          body: body,
          mine: mine,
          attachments: e?.payload['attachments'],
          meta: e?.payload['meta'],
          eventId: e?.eventId,
          softLineBreak: kMobile,
          wrapText: wrap,
        );
    final id = e?.eventId ?? 'log-${p.entry!.id}';
    final checked = proof.isEmpty
        ? null
        : Padding(
            padding: EdgeInsets.only(left: kMobile ? 12 : 0),
            child: TaskFold('How it was checked',
                key: ValueKey('proof-$id'),
                child: ChatMessageBody(
                    client: widget.client,
                    body: proof.replaceFirst(RegExp('^Checked: '), ''),
                    mine: false,
                    blockGap: 12,
                    softLineBreak: true)),
          );
    if (!kMobile) {
      return MessageBubbleInteractive(
        key: ValueKey('post-$id'),
        text: body,
        mine: mine,
        at: at,
        builder: (_, __, bubbleKey) => ReaderBubble(
          key: bubbleKey,
          mine: mine,
          faceId: mine ? null : by,
          speakerId: mine ? null : by,
          firstOfRun: first,
          time: at == null ? null : wallClock(at),
          name: name,
          note: to.isEmpty ? null : 'to $to',
          child: checked == null
              ? content()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [content(), checked]),
        ),
      );
    }
    Widget bubble() => content(
        wrap: (child) => ChatBubble(
            mine: mine,
            first: first,
            tail: last,
            hug: mine ? null : chatHugText(body),
            child: child));
    return Column(
      key: ValueKey('post-$id'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (!mine && first) GroupPostHeader(agentId: by, name: name),
        if (mine && to.isNotEmpty && first)
          Padding(
            padding: const EdgeInsets.only(bottom: 4, right: 4),
            child: Text('To $to', style: sans(13, color: AppColors.fg3)),
          ),
        MessageBubbleInteractive(
          text: body,
          mine: mine,
          at: at,
          focusBuilder: (_) => bubble(),
          builder: (_, __, bubbleKey) => ChatBubbleRow(
              mine: mine,
              child: MessageLiftSlot(key: bubbleKey, child: bubble())),
        ),
        if (checked != null) checked,
      ],
    );
  }
}
