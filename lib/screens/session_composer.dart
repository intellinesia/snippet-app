part of 'session.dart';

final _slashControllers = Expando<SlashController>('slash');

extension _SessionScreenComposerExt on _SessionScreenState {
  void _send(Map<String, dynamic> m, {bool tracked = false}) {
    final kind = m['kind'];
    if (kind == 'user_message' ||
        kind == 'queue' ||
        kind == 'steer_queued' ||
        kind == 'interrupt') {
      unawaited(
          AmbientController.instance.voice.value?.stopNow() ?? Future.value());
    }
    if (kind == 'user_message' && _settled) _setState(() => _settled = false);
    final payload = jsonEncode(m);
    // A stop kept for later would end some other turn.
    if (!kMobile && kind == 'interrupt') tracked = true;
    final ch = _channel;
    if (ch == null) {
      if (!tracked) _outbox.add(payload); // untracked messages use outbox
      _ensureConnected();
      return;
    }
    try {
      ch.sink.add(payload);
    } catch (_) {
      if (!tracked) _outbox.add(payload);
      _scheduleReconnect(ch);
    }
  }

  /// [steer] sends into the running turn now instead of queueing after it.
  Future<void> _sendMessage({bool steer = false}) async {
    // The composer can be triggered by both the send button and keyboard submit;
    // serialize the entire async path so a rapid double tap cannot create two
    // distinct nonces and two server turns.
    if (_sendingMessage) return;
    _sendingMessage = true;
    try {
      await _sendMessageOnce(steer: steer);
    } finally {
      _sendingMessage = false;
    }
  }

  Future<void> _sendMessageOnce({bool steer = false}) async {
    if (_sendingAudio || _voice.isConfirming) return;
    // The line over the composer says why; the draft stays.
    if (!kMobile && _connError != null) return;

    // Attachment guards come before touching the recorder: a rejected send
    // must never stop, attach or discard the user's open voice take.
    if (_anyUploading) {
      _toast('Please wait for attachments to upload');
      return;
    }
    _Attachment? blocked;
    for (final a in _attachments) {
      if (a.failed) {
        blocked = a;
        break;
      }
    }
    if (blocked != null) {
      _toast(blocked.missing
          ? 'Remove missing files before sending.'
          : 'Retry or remove failed uploads before sending.');
      focusFailedAttachment(blocked);
      return;
    }
    if (_fileAttachmentCount > maxMessageAttachments) {
      _toast('Keep up to $maxMessageAttachments attachments before sending.');
      return;
    }

    // Audio can be sent directly from the composer: stop the live take, upload
    // it through the normal attachment path, then continue with the same send.
    if (_voice.isActive) {
      _sendingAudio = true;
      Diag.crumb('send audio tapped');
      if (mounted) _setState(() {});
      try {
        if (_voice.isRecording) await _voice.stop();
        if (_voice.hasTake && !await _voice.confirmTake()) return;
      } finally {
        _sendingAudio = false;
        if (mounted) _setState(() {});
      }
    }
    final t = _input.text.trim();
    final ready = _attachments.where((a) => a.ready).toList();
    if (t.isEmpty && ready.isEmpty) return;

    // A question waits: what's typed is your own answer to it.
    final asked = _state?.pendingQuestion;
    if (_composerAnswers && asked != null && t.isNotEmpty && ready.isEmpty) {
      final q = (asked['questions'] as List).first as Map;
      _sendDecision({'kind': 'answer', 'value': '${q['text']}\n→ $t'});
      _input.clear();
      return;
    }

    // A selected recipient turns this into a DIRECT MESSAGE to that agent: it
    // goes to the agent's own inbox and never becomes a turn in this session, so
    // the conversation and the work stay separate.
    final recipient = _recipientAgentId;
    if (recipient != null && recipient.isNotEmpty) {
      _sendDirectMessage(recipient, t, ready);
      return;
    }

    final running = _state?.status == 'running';
    if (!running && !await _resolveCold()) return;
    final (:body, :files) = _outgoing(t, ready);
    final wire = {
      if (files.isNotEmpty) 'attachments': [for (final f in files) f.toSend()],
    };
    // The daemon appends each file's marker; local rows show that same text
    // so the echo replaces them.
    final msg = [if (body.isNotEmpty) body, for (final f in files) f.marker]
        .join('\n\n');
    final nonce = _nextNonce();
    _setState(() {
      if (running && steer) {
        // Steer rides the queue: hold it, then pull it into the turn at once.
        final item = QueuedInput(id: _nextNonce(), text: body);
        _queueHidden.add(item.id);
        _send({'kind': 'queue', 'value': item, 'nonce': nonce, ...wire});
        final steerNonce = _nextNonce();
        _trackPending(msg, steerNonce);
        _optimisticQueuedNonce[item.id] = nonce;
        _steering[item.id] = steerNonce;
        _send({'kind': 'steer_queued', 'value': item.id, 'nonce': steerNonce});
      } else if (running) {
        // Hold on the daemon so TUI/app/desktop all see the same queue.
        final item = QueuedInput(id: _nextNonce(), text: msg);
        _optimisticQueuedBase[item.id] =
            _userEchoCount(_state?.events ?? const []);
        _optimisticQueuedNonce[item.id] = nonce;
        _optimisticQueued.add(item);
        _send({
          'kind': 'queue',
          'value': QueuedInput(id: item.id, text: body),
          'nonce': nonce,
          ...wire,
        });
      } else {
        _send({'kind': 'user_message', 'value': body, 'nonce': nonce, ...wire},
            tracked: true);
        _trackPending(msg, nonce); // faint bubble until daemon echoes it
      }
      _attachments.clear();
    });
    if (!running) widget.onMacStatus?.call(_state, true);
    _input.clear();
    _armAckWatchdog(); // recover if this send silently dies on a dead socket
    // Sending is an explicit action — re-pin and smoothly scroll to the bottom.
    _stickToBottom = true;
    _scheduleBottom(smooth: true);
  }

  /// A cold session in 'ask' mode needs a resume choice before its next turn;
  /// 'lean'/'full' let the daemon resume, so the send only waits on the check.
  Future<bool> _resolveCold() async {
    if (_cold != null) {
      if (_resumeMode == 'ask') {
        toast(context, 'Choose Lean or Full first.');
        return false;
      }
      return true;
    }
    final seen = _warmSeenAt;
    if (seen != null && DateTime.now().difference(seen).inSeconds < 240) {
      return true;
    }
    await _checkCold();
    if (!mounted) return false;
    if (_resumeMode != 'ask') return true;
    if (_cold != null) {
      toast(context, 'Choose Lean or Full first.');
      return false;
    }
    return true;
  }

  /// Send the composer's text to a selected agent as a direct message.
  ///
  /// Deliberately separate from the session send path: a direct message goes to
  /// the agent's own inbox and must NOT become a turn in this session's
  /// transcript, so nothing here touches the socket. The recipient is cleared
  /// afterwards because the message will not appear in this transcript — leaving
  /// the composer targeted would invite sending the next thought to the wrong
  /// place.
  Future<void> _sendDirectMessage(
    String agentId,
    String text,
    List<_Attachment> ready,
  ) async {
    if (text.isEmpty && ready.isEmpty) return;
    final (:body, :files) = _outgoing(text, ready);
    final name = _recipientAgentName ?? agentId;
    final draftKey = _draftKey;
    _setState(() {
      _recipientAgentId = null;
      _recipientAgentName = null;
      _attachments.clear();
    });
    _input.clear();
    try {
      await widget.client.sendAgentMessage(
        toAgentId: agentId,
        body: body,
        idempotencyKey: _nextNonce(),
        attachments: files,
        // Ask FROM this session, so the agent's reply comes back here rather
        // than only into its own inbox. Without it the exchange is one-way from
        // the session's point of view: nothing here records what was asked.
        originSession: widget.sessionId,
      );
      // No optimistic row here: the daemon records the sent message as an
      // `agent_message` event in THIS session, which now renders in the
      // transcript. A local row on top of that would show the same send twice.
      _toast('Sent to $name');
    } catch (e) {
      // Put it back: a failed send must not cost the user what they wrote.
      if (kMobile) {
        _input.text = body;
      } else if (!mounted || _draftKey != draftKey) {
        Drafts.instance.putBack(draftKey,
            Draft(text: text, attachments: [for (final a in ready) a.toDraft()]));
      } else {
        _setState(() {
          _attachments.insertAll(0, ready);
          _recipientAgentId ??= agentId;
          _recipientAgentName ??= name;
        });
        _putBackText(text);
      }
      _toast(thrownText(e));
    }
  }

  /// Puts [text] ahead of anything typed since, without reading it as a paste.
  void _putBackText(String text) {
    final all = joinDraftText(text, _input.text);
    _restoringInput = true;
    _input.value = TextEditingValue(
        text: all, selection: TextSelection.collapsed(offset: all.length));
    _restoringInput = false;
    _lastInput = all;
  }

  /// Asks the turn to stop, once. Says so when it does not.
  void _interrupt() {
    if (kMobile) {
      _send({'kind': 'interrupt'});
      return;
    }
    if (_stopping != null || _state?.status != 'running') return;
    if (_channel == null) {
      _toast('Reconnecting. The turn was not stopped.');
      return;
    }
    _setState(() => _stopping = Timer(const Duration(seconds: 12), () {
          if (!mounted) return;
          _setState(() => _stopping = null);
          toast(context, "Couldn't confirm the turn stopped. Try again.",
              danger: true);
        }));
    _send({'kind': 'interrupt'});
  }

  void _stopSettled() {
    _stopping?.cancel();
    _stopping = null;
  }

  /// [text] with pasted blocks inline, and the uploaded files that ride
  /// the `attachments` field.
  ({String body, List<MessageAttachment> files}) _outgoing(
      String text, List<_Attachment> ready) {
    final body = [
      if (text.isNotEmpty) text,
      for (final a in ready)
        if (a.pastedText case final p?) pastedTextBlock(p),
    ].join('\n\n');
    final files = [
      for (final a in ready)
        if (a.file case final f?) f,
    ];
    return (body: body, files: files);
  }

  bool _isImageName(String n) {
    final l = n.toLowerCase();
    return const [
      '.png',
      '.jpg',
      '.jpeg',
      '.gif',
      '.webp',
      '.bmp',
      '.heic',
      '.heif'
    ].any(l.endsWith);
  }

  // `+` tapped: desktop opens a file picker directly; mobile shows a small
  Future<void> _confirmCompact() async {
    if (_state?.compacting == true) {
      _toast('Already compacting');
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Compact history?',
      body:
          'Older conversation history will be summarized into a context table. Recent messages stay. This cannot be undone.',
      confirmLabel: 'Compact',
      danger: false,
    );
    if (!ok || !mounted) return;
    _compactNow();
  }

  void _compactNow() {
    if (_state?.compacting == true) {
      _toast('Already compacting');
      return;
    }
    _send({'kind': 'compact'});
    _toast('Compacting history');
  }

  List<QueuedInput> get _heldQueue {
    final live = _state?.queuedInputs ?? const <QueuedInput>[];
    final extra = <QueuedInput>[];
    for (final item in _optimisticQueued) {
      if (!live.any((liveItem) => liveItem.id == item.id)) extra.add(item);
    }
    final all = extra.isEmpty ? live : [...live, ...extra];
    return _queueHidden.isEmpty
        ? all
        : all.where((item) => !_queueHidden.contains(item.id)).toList();
  }

  void _syncOptimisticQueue(List<QueuedInput> live) {
    _optimisticQueued.removeWhere((item) {
      final seen = live.any((liveItem) => liveItem.id == item.id);
      if (seen) {
        _optimisticQueuedBase.remove(item.id);
        _optimisticQueuedNonce.remove(item.id);
      }
      return seen;
    });
  }

  /// The waiting message with this [id]. The queue moves on its own, so a place
  /// in it can mean another message by the time a menu closes.
  QueuedInput? _stillQueued(String id) {
    final item = _heldQueue.where((item) => item.id == id).firstOrNull;
    if (item == null) {
      _toast(kMobile ? 'Already sent' : 'That message is no longer waiting.');
    }
    return item;
  }

  void _cancelQueued(String id) {
    if (_stillQueued(id) == null) return;
    _setState(() => _queueHidden.add(id));
    _send({'kind': 'unqueue', 'value': id, 'nonce': _nextNonce()});
  }

  void _editQueued(String id) {
    final item = _stillQueued(id);
    if (item == null) return;
    final files = parseAttachmentMarkers(item.text);
    if (_fileAttachmentCount + files.length > maxMessageAttachments) {
      _toast('Remove files from the message box first. '
          'A message carries up to $maxMessageAttachments.');
      return;
    }
    _putBackMessage(item.text);
    _cancelQueued(id);
    _inputFocus.requestFocus();
  }

  /// Puts a message that did not go back in the box, files and all.
  void _putBackMessage(String message) {
    _putBackText(_queuedText(message));
    _attachments.addAll([
      for (final f in parseAttachmentMarkers(message))
        _Attachment.fromDraft(DraftAttachment(
            name: f.name,
            isImage: f.isImage,
            isAudio: f.isAudio,
            voiceNote: f.voiceNote,
            remotePath: f.path)),
    ]);
  }

  void _steerAllQueued() {
    final items = List<QueuedInput>.from(_heldQueue);
    for (final item in items) {
      final nonce = _nextNonce();
      _setState(() {
        _queueHidden.add(item.id);
        _optimisticQueued.removeWhere((queued) => queued.id == item.id);
        _trackPending(item.text, nonce);
        _steering[item.id] = nonce;
      });
      _send({'kind': 'steer_queued', 'value': item.id, 'nonce': nonce});
    }
    if (items.isNotEmpty) _armAckWatchdog();
  }

  void _cancelAllQueued() {
    _setState(() => _queueHidden.addAll(_heldQueue.map((item) => item.id)));
    _send({'kind': 'drop_queued'});
  }

  void _steerQueued(String id) {
    final item = _stillQueued(id);
    if (item == null) return;
    final nonce = _nextNonce();
    _setState(() {
      _queueHidden.add(item.id);
      _optimisticQueued.removeWhere((queued) => queued.id == item.id);
      _trackPending(item.text, nonce);
      _steering[item.id] = nonce;
    });
    _send({'kind': 'steer_queued', 'value': item.id, 'nonce': nonce});
    _armAckWatchdog();
  }

  void _interruptAndSendQueued(String id) {
    if (_stillQueued(id) == null) return;
    _interrupt();
    _steerQueued(id);
  }

  /// A wake-up or limit wait that only matters while it lasts, shown above
  /// the composer instead of as a transcript row.
  Widget _waitLine() {
    // Whatever stops the message is said alone.
    if (!kMobile && (_connError != null || _fileProblem != null)) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<SessionView>(
      valueListenable: _viewFeed,
      builder: (context, view, _) {
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final lines = <Widget>[
          // A stop that is the newest thing in the chat: a limit, an error,
          // a restart. It leaves once anyone moves on.
          for (final item in view.above)
            KeyedSubtree(
              key: ValueKey('above-${item.key}'),
              child: switch (item) {
                // Lines that ask nothing read as the same quiet line as a
                // pending wake-up; cards keep their actions.
                NoticeItem(:final text, :final kind, error: false) => kind ==
                        NoticeKind.restart
                    ? const ComposerWaitLine(
                        icon: 'refresh',
                        text:
                            'Restarted mid-turn. Your next message picks it up')
                    : ComposerWaitLine(icon: 'alert-circle', text: text),
                SystemLineItem() => const ComposerWaitLine(
                    icon: 'play', text: 'Resumed in a fresh conversation'),
                _ => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _transcriptRow(item, const []),
                  ),
              },
            ),
        ];
        final limit = view.limitWait;
        if (limit != null) {
          final who = prettyProfile(limit.profile);
          lines.add(ComposerWaitLine(
            key: const ValueKey('wait-limit'),
            icon: 'timer',
            text: limit.resetsAt > now
                ? 'Waiting for $who to reset at ${limitLabel(limit.resetsAt)}'
                : 'Waiting for $who to reset',
          ));
        }
        final at = _me?.nextWakeAt ?? 0;
        final wake = view.pendingWake;
        if (wake != null || at > now) {
          final due = at > 0 ? at : wake?.dueAt ?? 0;
          lines.add(ComposerWaitLine(
            key: const ValueKey('wait-wake'),
            icon: 'clock',
            text: due <= 0
                ? 'Wake-up pending'
                : due > now
                    ? 'Wake-up pending at ${limitLabel(due)}'
                    : 'Wake-up due since ${limitLabel(due)}',
            onTap: () => _openWake(due),
          ));
        }
        return AnimatedSize(
          duration: Motion.base,
          curve: Motion.enter,
          alignment: Alignment.bottomCenter,
          child: Column(mainAxisSize: MainAxisSize.min, children: lines),
        );
      },
    );
  }

  Widget _queuedCard() {
    final queue = _heldQueue;
    if (queue.isEmpty) return const SizedBox.shrink();
    if (!kMobile) {
      return DeskQueueCard(
        entries: [
          for (final item in queue)
            () {
              final e = _queuedEntry(item);
              return DeskQueueEntry(
                label: e.label,
                muted: e.muted,
                lead: e.lead,
                extra: e.extra,
                onSendNow: () => _interruptAndSendQueued(item.id),
                onEdit: () => _editQueued(item.id),
                onRemove: () => _cancelQueued(item.id),
              );
            }(),
        ],
        onLeave: _inputFocus.requestFocus,
      );
    }
    return ComposerQueueList(
      entries: [
        for (final item in queue) _queuedEntry(item),
      ],
      onClear: _cancelAllQueued,
      onSendAll: _steerAllQueued,
    );
  }

  ComposerQueueEntry _queuedEntry(QueuedInput item) {
    final text = _queuedText(item.text);
    final counts = _queuedAttachCounts(item.text);
    final images = _queuedImagePaths(item.text);
    final others = counts.$1 + counts.$3;
    final envelope = queuedEnvelopeLabel(text);
    final label = envelope ??
        (text.isNotEmpty
            ? text.replaceAll('\n', ' ')
            : images.isNotEmpty
                ? (images.length == 1 ? 'Image' : '${images.length} images')
                : 'Attachment');
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Widget thumb(String path) => Container(
          width: 28,
          height: 28,
          margin: EdgeInsets.only(right: S.s4),
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(R.of(6)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image(
            image: ResizeImage(widget.client.imageProvider(path),
                width: (28 * dpr).round()),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) =>
                Center(child: AppIcon('image', size: 13, color: AppColors.fg3)),
          ),
        );
    return ComposerQueueEntry(
      label: label,
      muted: text.isEmpty,
      lead: images.isEmpty
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: [
              for (final path in images.take(3)) thumb(path),
              if (images.length > 3)
                Text('+${images.length - 3}',
                    style: sans(12, tabular: true, color: AppColors.fg3)),
            ]),
      extra: others > 0
          ? AttachmentPill(audio: counts.$1, images: 0, files: counts.$3)
          : null,
      onSend: () => _steerQueued(item.id),
      onMore: (anchor) => _queuedMore(item.id, anchor),
    );
  }

  Future<void> _queuedMore(String id, BuildContext anchor) async {
    final item = _stillQueued(id);
    if (item == null) return;
    final running = _state?.status == 'running';
    final said = _queuedText(item.text).replaceAll('\n', ' ');
    final pick = await showAppMenu<String>(
      context,
      title: said.isEmpty
          ? 'Queued attachment'
          : said.characters.length > 60
              ? '${said.characters.take(60)}…'
              : said,
      anchor: anchor,
      alignEnd: true,
      items: [
        appMenuItem(value: 'edit', icon: 'edit', label: 'Edit'),
        if (running)
          appMenuItem(
              value: 'interrupt', icon: 'stop', label: 'Interrupt and send'),
        const PopupMenuDivider(),
        appMenuItem(value: 'remove', icon: 'x', label: 'Remove', danger: true),
      ],
    );
    if (!mounted) return;
    switch (pick) {
      case 'edit':
        _editQueued(id);
      case 'interrupt':
        // The turn may have ended while the sheet was open.
        _state?.status == 'running'
            ? _interruptAndSendQueued(id)
            : _steerQueued(id);
      case 'remove':
        _cancelQueued(id);
    }
  }

  // Clean text for a held/pending message (markers stripped). Attachments
  // surface as AttachmentPill beside the text — same as a real Bubble.
  String _queuedText(String m) => hideAttachmentMarkers(m);

  List<String> _queuedImagePaths(String m) => [
        for (final a in parseAttachmentMarkers(m))
          if (a.isImage) a.path
      ];

  (int audio, int images, int files) _queuedAttachCounts(String m) {
    final items = parseAttachmentMarkers(m);
    final audio = items.where((a) => a.isAudio).length;
    final images = items.where((a) => a.isImage).length;
    return (audio, images, items.length - images - audio);
  }

  void _toast(String m) {
    if (mounted) toast(context, m);
  }

  /// Enter may attempt a send whenever the composer holds something, even
  /// while Send itself is disabled for an upload: the attempt explains why.
  bool get _canAttemptSend =>
      _voice.isActive ||
      _input.text.trim().isNotEmpty ||
      _attachments.isNotEmpty;

  bool get _canSend => _canAttemptSend && !_anyUploading && !_sendingAudio;

  String? get _fileProblem => _attachments.any((a) => a.failed && a.missing)
      ? missingFileNotice
      : _attachments.any((a) => a.failed)
          ? failedFileNotice
          : null;

  /// Enter waits for the turn; this goes into it.
  void _sendNow() {
    if (_canAttemptSend) {
      _sendMessage(steer: !kMobile && _state?.status == 'running');
    }
  }

  bool get _dropsOn =>
      widget.acceptDrops || (mounted && TickerMode.valuesOf(context).enabled);

  Future<void> _ingestDroppedFiles(DropDoneDetails details) async {
    if (!kMacOS || !_dropsOn) return;
    _setState(() => _draggingFiles = false);
    final files = details.files.whereType<DropItemFile>().map((item) {
      final bookmark = item.extraAppleBookmark;
      return (
        name: item.name,
        localPath: item.path,
        readBytes: () async {
          var accessed = false;
          try {
            if (bookmark != null && bookmark.isNotEmpty) {
              accessed = await DesktopDrop.instance
                  .startAccessingSecurityScopedResource(bookmark: bookmark);
            }
            return await item.readAsBytes();
          } finally {
            if (accessed) {
              await DesktopDrop.instance
                  .stopAccessingSecurityScopedResource(bookmark: bookmark!);
            }
          }
        },
      );
    }).toList();
    await _ingest(files);
  }

  /// One composer footer control: icon + label + disclosure chevron.
  /// A composer chip. When [onClear] is set the chip is in a CHOSEN state: it
  /// shows the value, and the trailing affordance clears it instead of opening
  /// the picker — so a selected dispatch is dismissible without a second trip
  /// through the menu.
  Widget _composerChip({
    required String icon,
    required String label,
    required VoidCallback onTap,
    VoidCallback? onClear,
    bool selected = false,
    bool compact = false,
  }) =>
      ComposerChip(
          compact: compact,
          icon: icon,
          label: label,
          onTap: onTap,
          onClear: onClear,
          selected: selected);

  /// Pick (or clear) the direct-message recipient for the composer.
  /// Retry after a stop: ask the agent to carry on from where it left off.
  void _retryAfterError() {
    if (_state?.status == 'running') return;
    const msg = 'Retry: carry on from where you left off.';
    final nonce = _nextNonce();
    _setState(() {
      _send({'kind': 'user_message', 'value': msg, 'nonce': nonce},
          tracked: true);
      _trackPending(msg, nonce);
    });
    _armAckWatchdog();
  }

  Future<void> _pickRecipient(BuildContext anchor) async {
    final current = _recipientAgentId;
    final picked = await pickAgentId(
      context,
      widget.client,
      title: 'Send to',
      // An agent already on this session is not offered again: it is reached by
      // messaging the session itself, so listing it twice would be ambiguous.
      exclude: _sessionAgentIds,
      currentAgentId: current,
      anchor: anchor,
      verticalAnchor: _composerCardKey.currentContext,
    );
    if (picked == null || !mounted) return;
    _setState(() {
      _recipientAgentId = picked.id;
      _recipientAgentName = picked.humanName;
    });
    // Pin it to the session so the composer shows WHO can be reached without
    // walking the directory again next time.
    _pinSessionAgent(picked.id);
    _toast('Sending to $_recipientAgentName');
  }

  void _clearRecipient() {
    _setState(() {
      _recipientAgentId = null;
      _recipientAgentName = null;
    });
    _toast('Back to this chat');
  }

  /// Record that `agentId` belongs to this session's roster.
  ///
  /// Session membership is tracked locally for now: choosing an agent here is
  /// what puts it on this session, and the set is what stops the picker
  /// offering the same agent twice.
  void _pinSessionAgent(String agentId) {
    if (agentId.isEmpty) return;
    _setState(() => _sessionAgentIds.add(agentId));
  }

  Map<ShortcutActivator, VoidCallback> get _composerShortcuts => {
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (_mentionMatches.isNotEmpty) {
            _applyMention(_mentionMatches[_mentionIndex]);
          } else if (!kMobile && _canAttemptSend) {
            _sendMessage();
          }
        },
        if (_mentionMatches.isNotEmpty) ...{
          const SingleActivator(LogicalKeyboardKey.tab): () =>
              _applyMention(_mentionMatches[_mentionIndex]),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _setState(
              () =>
                  _mentionIndex = (_mentionIndex + 1) % _mentionMatches.length),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _setState(
              () => _mentionIndex =
                  (_mentionIndex - 1 + _mentionMatches.length) %
                      _mentionMatches.length),
        },
        if (_mentionQuery != null)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _setState(() => _mentionQuery = null),
        if (!kMobile)
          SingleActivator(LogicalKeyboardKey.keyV,
              meta: kMacOS, control: !kMacOS): _pasteFromShortcut,
        SingleActivator(LogicalKeyboardKey.enter,
            meta: kMacOS, control: !kMacOS): _sendNow,
        SingleActivator(LogicalKeyboardKey.enter,
            meta: !kMacOS, control: kMacOS): () {
          if (_canAttemptSend) _sendMessage();
        },
      };

  Widget? _recipientChip() {
    if (_isLead || _recipientAgentId == null) return null;
    if (!kMobile) {
      return Builder(
        builder: (ctx) => DeskRecipientChip(
          leading: AgentMochi(_recipientAgentId!, size: 14),
          label: 'Send to ${_recipientAgentName ?? _recipientAgentId!}',
          onTap: () => _pickRecipient(ctx),
          onClear: _clearRecipient,
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: S.s4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Builder(
          builder: (ctx) => _composerChip(
            icon: 'agent',
            label: _recipientAgentName ?? _recipientAgentId!,
            selected: true,
            onTap: () => _pickRecipient(ctx),
            onClear: _clearRecipient,
          ),
        ),
      ),
    );
  }

  /// How full the context is, as "62% of 200k".
  ({double share, String label})? get _contextUse {
    final win = _state?.contextWindow ?? 0;
    final used = _state?.lastPromptTokens ?? 0;
    if (win <= 0 || used <= 0) return null;
    final f = (used / win).clamp(0.0, 1.0);
    final k = win >= 1000 ? '${(win / 1000).round()}k' : '$win';
    return (share: f, label: '${(f * 100).round()}% of $k');
  }

  void _openUsage() {
    sessionRailPageRequest.value = 'usage';
    if (sessionRailCollapsed.value) setSessionRailCollapsed(false);
    sessionRailFloating.value = true;
  }

  Widget _modelChip(bool compact) => Builder(
      builder: (chipCtx) => _composerChip(
            icon: _modelProvider == null ? 'cpu' : 'provider:$_modelProvider',
            label: _modelLabel ?? 'Auto',
            compact: compact,
            onTap: () => _switchModel(chipCtx),
          ));

  void _trackMention() {
    if (_isLead) return;
    final v = _input.value;
    final sel = v.selection;
    String? query;
    if (sel.isValid && sel.isCollapsed && sel.baseOffset <= v.text.length) {
      query = RegExp(r'(?:^|\s)@([\w.\-]*)$')
          .firstMatch(v.text.substring(0, sel.baseOffset))
          ?.group(1);
    }
    if (query == _mentionQuery) return;
    _setState(() {
      _mentionQuery = query;
      _mentionIndex = 0;
    });
    if (query != null && _mentionAgents == null && !_mentionLoading) {
      _loadMentionAgents();
    }
  }

  List<(String, String)>? _slashAgents() {
    if (!_agentsAsked) {
      _agentsAsked = true;
      widget.client.coordinationAgents().then((all) {
        final owner = _me?.ownerAgentId ?? _me?.displayAgentId ?? '';
        if (mounted) {
          _setState(() => _handoffAgents = [
                for (final a in all)
                  if (a.available && !a.isLead && a.id != owner)
                    (a.id, a.displayName),
              ]);
        }
      }).catchError((_) {
        if (mounted) _setState(() => _handoffAgents = const []);
      });
    }
    return _handoffAgents;
  }

  /// The + menu's Skills and commands: a "/" in an empty box opens the menu.
  void _startCommand() {
    if (_input.text.trim().isEmpty) {
      _input.value = const TextEditingValue(
          text: '/', selection: TextSelection.collapsed(offset: 1));
    }
    _inputFocus.requestFocus();
  }

  /// Desktop "/" menu state lives outside the screen state, keyed by it.
  SlashController get _slash {
    final c = _slashControllers[this] ??= SlashController(_input);
    c.env = SlashEnv(
      isMc: _isLead,
      resumeMode: _resumeMode,
      settleOn: !_keepAwake,
      resumeTokens: (_cold?['resume_tokens'] as num?)?.toInt(),
      handoffAgents: _isLead ? null : _slashAgents(),
      onHandOff: (id, name) async {
        final note = _input.text.trim();
        try {
          final res = await widget.client
              .handOffSession(widget.sessionId, id, note: note);
          if (!mounted) return;
          _input.clear();
          _toast(res['pending'] == true
              ? 'Hands to $name after this turn'
              : 'Handed to $name');
        } catch (e) {
          if (mounted) _toast('Hand off failed: ${thrownText(e)}');
        }
      },
      onCommand: (cmd) {
        switch (cmd) {
          case SlashCmd.compact:
            _performMacAction('compact');
          case SlashCmd.fork:
            _performMacAction('fork');
          case SlashCmd.wakes:
            _performMacAction('autonomy');
          default:
        }
        _inputFocus.requestFocus();
      },
      onResume: (m) {
        _setResumeMode(m);
        _inputFocus.requestFocus();
      },
      onSettle: (on) {
        _setAutoSettle(on);
        _setState(() {});
        _inputFocus.requestFocus();
      },
    );
    return c;
  }

  Future<void> _loadMentionAgents() async {
    _mentionLoading = true;
    try {
      final agents = (await widget.client.coordinationAgents())
          .where((a) => !a.isLead)
          .toList()
        ..sort((a, b) => a.displayName.compareTo(b.displayName));
      if (mounted) _setState(() => _mentionAgents = agents);
    } catch (_) {
    } finally {
      _mentionLoading = false;
      if (mounted) _setState(() {});
    }
  }

  List<CoordinationAgent> get _mentionMatches {
    final q = _mentionQuery?.toLowerCase();
    if (q == null || _isLead) return const [];
    return (_mentionAgents ?? const <CoordinationAgent>[])
        .where((a) =>
            a.displayName.toLowerCase().contains(q) ||
            a.handle.toLowerCase().contains(q) ||
            a.id.toLowerCase().contains(q))
        .take(6)
        .toList();
  }

  void _applyMention(CoordinationAgent agent) {
    final v = _input.value;
    final cut = v.selection.baseOffset.clamp(0, v.text.length);
    final m = RegExp(r'@([\w.\-]*)$').firstMatch(v.text.substring(0, cut));
    final start = m?.start ?? cut;
    _input.value = TextEditingValue(
      text: v.text.replaceRange(start, cut, ''),
      selection: TextSelection.collapsed(offset: start),
    );
    _setState(() {
      _mentionQuery = null;
      _recipientAgentId = agent.id;
      _recipientAgentName = agent.humanName;
    });
    _pinSessionAgent(agent.id);
    _inputFocus.requestFocus();
  }

  Widget _mentionList() {
    final matches = _mentionMatches;
    final loading = _mentionAgents == null && _mentionLoading;
    final list = Container(
      margin: kMobile ? EdgeInsets.only(bottom: S.s6) : null,
      padding: EdgeInsets.all(S.s4),
      decoration: kMobile
          ? BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(10))
          : null,
      child: matches.isEmpty
          ? Padding(
              padding:
                  EdgeInsets.symmetric(horizontal: S.of(10), vertical: S.of(9)),
              child: Text(
                  loading
                      ? 'Loading agents…'
                      : _mentionAgents == null
                          ? 'Could not load agents'
                          : 'No agent matches @${_mentionQuery ?? ''}',
                  style: sans(13, color: AppColors.fg3)),
            )
          : Column(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < matches.length; i++)
                Material(
                  color: i == _mentionIndex
                      ? (kMobile ? AppColors.surface3 : AppColors.surface2)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(R.md),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(R.md),
                    onTap: () => _applyMention(matches[i]),
                    child: Container(
                      height: kMobile ? 48 : 34,
                      padding: EdgeInsets.symmetric(horizontal: S.of(10)),
                      child: Row(children: [
                        if (kMobile) ...[
                          Container(
                            width: 2,
                            height: 36,
                            color: i == _mentionIndex
                                ? AppColors.fg1
                                : Colors.transparent,
                          ),
                          const SizedBox(width: 8),
                          AgentMochi(matches[i].id, size: 28),
                          const SizedBox(width: 10),
                        ] else ...[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: matches[i].status == 'disabled'
                                  ? AppColors.fgDisabled
                                  : AppColors.fg2,
                            ),
                          ),
                          SizedBox(width: S.of(10)),
                        ],
                        Flexible(
                          child: Text(matches[i].humanName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(kMobile ? 14 : 13,
                                  weight: kMobile ? FontWeight.w500 : null,
                                  color: AppColors.fg1)),
                        ),
                      ]),
                    ),
                  ),
                ),
            ]),
    );
    if (kMobile) return list;
    // A menu above the box, as wide as its names need.
    return Padding(
      padding: EdgeInsets.only(bottom: S.s6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 200, maxWidth: 320),
          child: IntrinsicWidth(child: DeskGlass(radius: R.lg, child: list)),
        ),
      ),
    );
  }

  bool _showsCold(bool running) => !running && !_settled && _cold != null;

  bool get _hasDraft =>
      _input.text.trim().isNotEmpty || _attachments.isNotEmpty;

  Widget _inputBar(bool running, {Widget? top}) {
    var agent = (_meAgentName ?? '').trim();
    // A desk session belongs to its agent; never address it as "Snippet".
    if (agent.isEmpty && _inboxAgentId(widget.sessionId) != null) {
      agent = widget.title.trim();
    }
    final hint = _composerAnswers
        ? 'Type your own answer'
        : _isLead
        ? 'Ask Lead…'
        : !_transcriptOpen && _finishedReport != null
            ? 'Follow up with ${agent.isEmpty ? 'Snippet' : agent} on this session'
            : (agent.isEmpty ? 'Reply to Snippet' : 'Message $agent');
    final rcpt = _recipientChip();
    final ownModel = _inboxAgentId(widget.sessionId) == null;
    return ChatComposer(
      input: _input,
      focus: _inputFocus,
      fieldKey: _inputFieldKey,
      cardKey: _composerCardKey,
      hint: hint,
      voice: _voice,
      attentionExclude: widget.sessionId,
      highlight: _draggingFiles,
      quietCapsule: true,
      shortcuts: _composerShortcuts,
      contentInsertion: _keyboardContent,
      fieldWrapper: (field) => SlashKeys(controller: _slash, child: field),
      banner: kMobile && rcpt != null ? rcpt : null,
      above: [
        composerPinCardForSession(widget.sessionId),
        if (_heldQueue.isNotEmpty) _queuedCard(),
        if (_mentionQuery != null && !_isLead) _mentionList(),
        SlashMenuPopover(controller: _slash),
        if (top != null) top,
        _waitLine(),
      ],
      attachments: () => _attachments.isNotEmpty ? _attachmentBar() : null,
      attach: _composerPlus(),
      deskAttach: kMobile
          ? null
          : DeskComposerPlusButton(
              onPhoto: () => unawaited(_pickDesktopPhoto()),
              onFile: () => unawaited(_pickFiles()),
              onCanvas: () => unawaited(_newCanvasFromComposer()),
              onCommands: _startCommand,
              usage: _contextUse?.label,
              onUsage: _openUsage,
            ),
      deskModel: kMobile || !ownModel
          ? null
          : (compact) => Builder(
                // Keyed so panel actions (Usage > Switch) anchor to it.
                key: _modelChipKey,
                builder: (chip) => DeskModelChip(
                  icon: _modelProvider == null
                      ? 'cpu'
                      : 'provider:$_modelProvider',
                  label: _modelLabel ?? 'Auto',
                  compact: compact,
                  quiet: true,
                  onTap: () => _switchModel(chip),
                ),
              ),
      onAttach: _onAttachTap,
      // The phone tray carries the model.
      trailing: kMobile && !_showsQuickActions && ownModel && !_isLead
          ? _modelChip
          : null,
      deskNotes: kMobile
          ? const []
          : [
              if ((_contextUse?.share ?? 0) > 0.8)
                TextAction('Context ${_contextUse!.label} full',
                    icon: 'gauge', onTap: _openUsage),
              if (_showsCold(running))
                ColdChip(
                    mode: _resumeMode,
                    resumeTokens: (_cold!['resume_tokens'] as num?)?.toInt(),
                    onPick: _onColdPick),
              if (rcpt != null) rcpt,
            ],
      running: running,
      sending: _sendingAudio,
      fileCount: _fileAttachmentCount,
      uploading: _anyUploading,
      hasDraft: () => _hasDraft,
      canSend: () => _canSend,
      onSend: () => _sendMessage(),
      onSteer: () => _sendMessage(steer: true),
      onStop: _interrupt,
      offline: _connError != null,
      stopping: _stopping != null,
      fileProblem: () => _fileProblem,
      lastSent: () => _view.items.reversed
          .whereType<UserTurnItem>()
          .map((i) => hideAttachmentMarkers(i.text).trim())
          .firstWhere((text) => text.isNotEmpty, orElse: () => ''),
    );
  }

  bool get _showsQuickActions =>
      !_isLead && !widget.readOnly && _inboxAgentId(widget.sessionId) == null;

  /// The composer's "+": on phone sessions with actions it opens the actions
  /// sheet; elsewhere it attaches directly.
  Widget _composerPlus() {
    if (!(kMobile && _showsQuickActions)) {
      return Builder(
          builder: (btn) => ComposerIconButton('plus',
              tooltip: 'Attach', onTap: () => _onAttachTap(anchor: btn)));
    }
    return ComposerIconButton('plus',
        tooltip: 'Actions', onTap: () => unawaited(_openPlusSheet()));
  }

  /// The "+" actions as a modal sheet over the composer; sub-pages swap in
  /// place through [_tray], and closing the tray dismisses the sheet.
  Future<void> _openPlusSheet() async {
    if (_tray.open) return;
    _tray.show(ComposerTrayController.menu);
    BuildContext? sheet;
    void onTray() {
      final c = sheet;
      if (!_tray.open && c != null && c.mounted) {
        sheet = null;
        Navigator.of(c).pop();
      }
    }

    _tray.addListener(onTray);
    await showMkSheet<void>(context, builder: (ctx) {
      sheet = ctx;
      return ListenableBuilder(
        listenable: Listenable.merge([_tray, _input]),
        builder: (_, __) => SingleChildScrollView(
            child: _trayPage(_state?.status == 'running')),
      );
    });
    sheet = null;
    _tray.removeListener(onTray);
    _tray.close();
  }

  // On phone the panels sit on the tray sheet's own edge, like the header.
  double get _trayPanelX => kMobile ? 0 : S.of(10);

  /// The tray's current page: the action list, or the hand-off or fork
  /// picker swapped in place of it.
  Widget _trayPage(bool running) {
    switch (_tray.view) {
      case 'handoff':
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ComposerTrayHeader(
                title: 'Hand off to',
                subtitle: 'They take this session after the current turn.',
                onBack: _tray.back),
            Padding(
              padding:
                  EdgeInsets.fromLTRB(_trayPanelX, 0, _trayPanelX, S.of(10)),
              child: SessionHandOffPanel(
                client: widget.client,
                sessionId: widget.sessionId,
                onHandedOff: (name, pending) {
                  _tray.close();
                  _toast(pending
                      ? 'Hands to $name after this turn'
                      : 'Handed to $name');
                },
              ),
            ),
          ],
        );
      case 'fork':
        final events = _transcriptStart + (_state?.events.length ?? 0);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ComposerTrayHeader(
                title: 'Fork this conversation',
                subtitle:
                    'A new session; this one stays as it is. Files on disk are shared.',
                onBack: _tray.back),
            Padding(
              padding:
                  EdgeInsets.fromLTRB(_trayPanelX, 0, _trayPanelX, S.of(10)),
              child: SessionForkPanel(
                fromLabel: 'the latest message',
                total: events > 0 ? events : null,
                latest: true,
                onChoose: (_, title) {
                  _tray.close();
                  _forkFromLatest(name: title);
                },
              ),
            ),
          ],
        );
    }
    final lanes = _state?.lanes ?? const <LaneInfo>[];
    final live = lanes.where((l) => l.status == 'running').length;
    void run(VoidCallback fn) {
      _tray.close();
      fn();
    }

    final agent = (_meAgentName ?? '').trim();
    final heading = [if (agent.isNotEmpty) agent, if (_title.isNotEmpty) _title]
        .join(' \u00b7 ');
    final groups = <Widget>[
      if (running && _canSend)
        ComposerGroup(children: [
          ComposerTrayRow(
              icon: 'stop',
              label: 'Interrupt',
              subtitle: 'Stop this step, then send',
              onTap: () => run(() => _send({'kind': 'interrupt'}))),
        ]),
      _plusTiles(run),
      ComposerGroup(children: [
        ComposerTrayRow(
            icon: 'arrow-right',
            label: 'Hand off',
            subtitle: 'To another agent, after this turn',
            chevron: true,
            onTap: () => _tray.show('handoff')),
        ComposerTrayRow(
            icon: 'git-branch',
            label: 'Fork from here',
            subtitle: 'A new session; this one stays',
            chevron: true,
            onTap: () => _tray.show('fork')),
        if (lanes.isNotEmpty)
          ComposerTrayRow(
              icon: 'layers',
              label: 'Lanes',
              value: live > 0 ? '$live running' : null,
              chevron: true,
              onTap: () => run(_showLanes)),
      ]),
      ComposerGroup(children: [
        ComposerTrayRow(
            icon: _modelProvider == null ? 'cpu' : 'provider:$_modelProvider',
            label: 'Model',
            value: _modelLabel ?? 'Auto',
            chevron: true,
            onTap: () => run(() => _switchModel(context))),
      ]),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!kMobile && heading.isNotEmpty)
          ComposerTrayItem(index: 0, child: ComposerTrayHeading(heading)),
        for (var i = 0; i < groups.length; i++) ...[
          if (i > 0) SizedBox(height: S.s12),
          ComposerTrayItem(index: i + 1, child: groups[i]),
        ],
      ],
    );
  }

  // Mirrors _confirmFork(null). No event index: the daemon forks the full
  // conversation, not the paged window this screen holds.
  Future<void> _forkFromLatest({String? name}) async {
    try {
      final result = await widget.client.forkSession(
        widget.sessionId,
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

  // Composer attachment row: image thumbnails and file cards, each with its
  // own remove button and an upload overlay until the file reaches the daemon.
  Widget _attachmentBar() => ComposerAttachmentBar(
      tiles: [for (final a in _attachments) _attachmentTile(a)]);

  Widget _attachmentTile(_Attachment a) {
    Widget? body;
    final pasted = a.pastedText;
    if (pasted != null) {
      body = PastedAttachmentBody(text: pasted);
    } else if (a.isImage &&
        !(a.localPath != null && File(a.localPath!).existsSync()) &&
        a.remotePath != null) {
      // A restored draft may have lost its local file; the uploaded copy stands in.
      body = Container(
        width: ComposerAttachmentTile.side,
        height: ComposerAttachmentTile.side,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Image(
            image: ResizeImage(widget.client.imageProvider(a.remotePath!),
                width: 168, height: 168),
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => ColoredBox(
                color: AppColors.surface2,
                child: Center(
                    child: AppIcon('image', size: 16, color: AppColors.fg3)))),
      );
    }
    return ComposerAttachmentTile(
      name: a.name,
      isImage: a.isImage,
      isAudio: a.isAudio,
      uploading: a.uploading,
      progress: a.progress,
      onRetry: a.retry,
      missing: a.missing,
      voiceNote: a.voiceNote,
      remotePath: a.remotePath,
      client: widget.client,
      bytes: a.bytes,
      attachmentId: a,
      localPath: a.localPath,
      body: body,
      pastedText: pasted,
      imageProvider: a.remotePath == null
          ? null
          : widget.client.imageProvider(a.remotePath!),
      onOpen: () => _previewAttachment(a),
      onRemove: () => _setState(() => _removeAttachment(a)),
      onPutBack: pasted == null
          ? null
          : () => _setState(() {
                _removeAttachment(a);
                _putBackText(pasted);
              }),
    );
  }

  PreviewAttachment _toPreview(_Attachment a) {
    final remote = a.remotePath;
    return PreviewAttachment(
      name: a.name,
      isImage: a.isImage,
      isAudio: a.isAudio,
      localPath: a.localPath,
      pastedText: a.pastedText,
      imageProvider:
          remote == null ? null : widget.client.imageProvider(remote),
      remotePath: remote,
    );
  }

  /// Preview any attachment; pasted text can be edited, moved back into the
  /// message as plain text, or dropped.
  Future<void> _previewAttachment(_Attachment a) async {
    final pairs = {for (final x in _attachments) _toPreview(x): x};
    final items = pairs.keys.toList();
    await showAttachmentPreview(
      context,
      items,
      _attachments.indexOf(a),
      onRemove: (p) => _setState(() => _removeAttachment(pairs[p])),
      onEditText: (p, text) => _setState(() {
        final t = pairs[p]!;
        if (text.trim().isEmpty) {
          _removeAttachment(t);
        } else {
          t.pastedText = text;
        }
      }),
      onInsertText: (p, text) => _setState(() {
        _removeAttachment(pairs[p]);
        _putBackText(text);
      }),
    );
  }

  // ---- event → widget (pairs tool_call with its tool_result) ----
}
