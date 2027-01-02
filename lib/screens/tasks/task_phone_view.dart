part of 'task_detail_screen.dart';

/// The phone's task page: the head on the page, the conversation on the
/// rounded sheet every chat has, and the message box. Details take the
/// sheet's place.
extension _TaskPhoneView on _TaskDetailScreenState {
  void _phoneBack() => _details
      ? _update(() => _details = false)
      : (widget.onClose ?? () => Navigator.of(context).maybePop())();

  Widget _phonePage(TaskItem? t) => PopScope(
        canPop: !_details,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _update(() => _details = false);
        },
        child: Scaffold(
          backgroundColor: AppColors.bg,
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _phoneBar(t),
                Expanded(
                  child: t == null
                      ? _phoneProblem()
                      : _details
                          ? MkSubPageSheet(child: _phoneDetails(t))
                          : _kit.dropTarget(_phoneTalk(t)),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _phoneProblem() => loading
      ? const DeskPageSkeleton()
      : EmptyState(
          icon: 'alert-circle',
          title: "Couldn't load this task",
          body: 'Check the connection and try again.',
          action: StateButton('Retry', onTap: _retry),
        );

  Widget _phoneBar(TaskItem? t) {
    // With the keyboard up the head gives its room to the conversation, and
    // the title moves into the bar.
    final title = _details
        ? 'Details'
        : t != null && _phoneTyping
            ? t.title
            : '';
    return ToastAvoid(
      child: SizedBox(
        height: kAndroidLook ? 56 : 48,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: kAndroidLook ? 4 : 12),
          child: Row(children: [
            mkBackButton(_phoneBack),
            const SizedBox(width: 4),
            Expanded(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(17, weight: W.title, color: AppColors.fg1)),
            ),
            if (t != null && _canMarkDone(t) && !_phoneTyping)
              _phonePill(busy ? 'Marking done' : 'Mark done',
                  key: const ValueKey('mark-done'),
                  onTap: busy
                      ? null
                      : () => _setStatus(TaskStatus.done)),
            if (t != null)
              Builder(
                builder: (a) => MkIconButton(
                    icon: 'more-horizontal',
                    label: 'More',
                    onTap: () => _phoneMenu(a, t)),
              ),
          ]),
        ),
      ),
    );
  }

  bool get _phoneTyping => MediaQuery.viewInsetsOf(context).bottom > 80;

  /// A task in review has its own buttons, and one with open steps is
  /// reported by its session first.
  bool _canMarkDone(TaskItem t) =>
      !_details &&
      t.checklistCompletionHold == null &&
      const {TaskStatus.todo, TaskStatus.inProgress}.contains(t.status);

  Widget _phonePill(String label,
          {Key? key,
          bool primary = false,
          bool wide = false,
          VoidCallback? onTap}) =>
      Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Center(
              widthFactor: wide ? null : 1,
              child: Container(
                width: wide ? double.infinity : null,
                constraints: const BoxConstraints(minHeight: 36),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                decoration: BoxDecoration(
                    color: primary ? AppColors.fg1 : AppColors.surface3,
                    borderRadius: BorderRadius.circular(18)),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.35,
                  child: Text(label,
                      textAlign: TextAlign.center,
                      style: sans(15,
                          weight: W.label,
                          height: 22 / 15,
                          color: onTap == null
                              ? AppColors.fg3
                              : primary
                                  ? MK.onPrimary
                                  : AppColors.fg1)),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _phoneTalk(TaskItem t) {
    const side = 20.0;
    return LayoutBuilder(builder: (context, box) {
      final head = !_phoneTyping;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (head)
            ConstrainedBox(
              // Large text never pushes the conversation off the page.
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.5),
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.fromLTRB(side, 0, side, 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _taskTitle(t),
                    const SizedBox(height: 8),
                    _taskStanding(t),
                    if (taskAbout(t).isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _taskBrief(t),
                    ],
                    _taskMore(t,
                        open: false,
                        onTap: () => _update(() => _details = true)),
                  ],
                ),
              ),
            ),
          Expanded(
            child: MkSubPageSheet(
              child: Column(children: [
                Expanded(
                    child: ScrolledTopFadeMask(
                  child: _taskThread(t,
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16)),
                )),
                if (t.status == TaskStatus.inReview) _phoneReview(t),
                _addresseeBar(),
                _deskComposer(t),
              ]),
            ),
          ),
        ],
      );
    });
  }

  Widget _phoneReview(TaskItem t) {
    final held = t.checklistCompletionHold != null;
    final open = t.checklistTotal - t.checklistDone;
    return Padding(
      key: const ValueKey('task-review'),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
              held
                  ? '$open ${open == 1 ? 'step is' : 'steps are'} still open'
                  : 'Ready for your review',
              style: sans(15, height: 1.4, color: AppColors.fg1)),
          Row(children: [
            Expanded(
              child: _phonePill('Send back',
                  wide: true,
                  onTap: busy
                      ? null
                      : () => _setStatus(TaskStatus.todo, sendBack: true)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _phonePill('Approve',
                  wide: true,
                  primary: true,
                  onTap:
                      busy || held ? null : () => _setStatus(TaskStatus.done)),
            ),
          ]),
        ],
      ),
    );
  }

  // Details ----------------------------------------------------------------

  Widget _phoneDetails(TaskItem t) {
    final brief = taskBrief(t);
    final when = taskWhen(t.updatedAt.isNotEmpty ? t.updatedAt : t.createdAt);
    final faces = [
      for (final a in roster)
        if (a.active) a
    ];
    return ListView(
      key: const ValueKey('task-detail-scroll'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        if (brief.isNotEmpty)
          ChatMessageBody(
              client: widget.client,
              body: brief,
              mine: false,
              blockGap: 12,
              softLineBreak: true),
        Padding(
          padding: EdgeInsets.only(top: brief.isEmpty ? 0 : 12),
          child: Text(
              [
                '${priorityWord(t.priority)} priority',
                if (when.isNotEmpty) 'updated $when',
              ].join('  \u00b7  '),
              key: const ValueKey('task-meta'),
              style: sans(14, color: AppColors.fg3)),
        ),
        TaskChecklistSection(t),
        if (_artifacts.isNotEmpty) ...[
          const TaskSheetLabel('Files'),
          for (final a in _artifacts)
            TaskResourceRow(
                key: ValueKey('result-${a.id}'),
                icon: artifactIcon(a.kind),
                title: a.title,
                onTap: () => openArtifact(context,
                    client: widget.client,
                    session: t.sessionId,
                    id: a.id,
                    version: a.latest?.n)),
        ],
        if (faces.isNotEmpty) ...[
          const TaskSheetLabel('Agents'),
          for (final a in faces) _deskAgent(a),
        ],
        if (t.sessionId.isNotEmpty || links.blockedBy.isNotEmpty) ...[
          const TaskSheetLabel('Related'),
          for (final b in links.blockedBy)
            TaskResourceRow(
                key: ValueKey('blocked-$b'),
                icon: 'layers',
                title: titles[b] ?? 'Another task',
                sub: 'Blocks this task',
                onTap: () => openTaskDetail(context, widget.client, b)),
          if (t.sessionId.isNotEmpty)
            TaskResourceRow(
                key: const ValueKey('session-row'),
                icon: 'terminal',
                title: (session?.title ?? '').trim().isEmpty
                    ? 'Session'
                    : session!.title.trim(),
                sub: 'Where the work runs',
                onTap: () => _openSession(t)),
        ],
      ],
    );
  }

  Future<void> _phoneMenu(BuildContext anchor, TaskItem t) async {
    final closed = _closed;
    final picked = await showAnchoredMenu<String>(
      context,
      anchor: anchor,
      sections: [
        AnchoredMenuSection(items: [
          const AnchoredMenuItem(
              value: 'copy', icon: 'link', label: 'Copy link'),
          if (t.sessionId.isNotEmpty)
            const AnchoredMenuItem(
                value: 'session', icon: 'terminal', label: 'Open session'),
          if (closed)
            const AnchoredMenuItem(
                value: 'reopen', icon: 'rotate', label: 'Reopen'),
        ]),
        if (!closed)
          const AnchoredMenuSection(danger: true, items: [
            AnchoredMenuItem(value: 'cancel', icon: 'x', label: 'Cancel task'),
          ]),
      ],
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: 'task:${t.id}'));
        if (mounted) toast(context, 'Link copied');
      case 'session':
        _openSession(t);
      case 'cancel':
        final ok = await confirmAction(context,
            title: 'Cancel this task?',
            body: t.title,
            confirmLabel: 'Cancel task',
            danger: false);
        if (!ok || !mounted) return;
        // It can finish while the question is up.
        if (const {TaskStatus.done, TaskStatus.cancelled}
            .contains(task?.status)) {
          toast(context, 'This task has already finished.');
          return;
        }
        await _setStatus(TaskStatus.cancelled);
      case 'reopen':
        // It can be reopened elsewhere while the menu is up.
        if (!_closed) {
          toast(context, 'This task is already open.');
          return;
        }
        await _setStatus(TaskStatus.todo);
    }
  }
}
