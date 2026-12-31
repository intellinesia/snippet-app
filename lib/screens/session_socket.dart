part of 'session.dart';

extension _SessionScreenSocketExt on _SessionScreenState {
  void _connect() {
    if (_closed || _parked) return;
    _reconnectTimer?.cancel();
    _bannerTimer
        ?.cancel(); // suppress "Reconnecting…" if we reconnect before 60s
    // Fully detach the old socket first: cancel its subscription so its onDone
    // can't fire _scheduleReconnect against the NEW channel — that cascade
    // orphaned healthy sockets and double-applied every delta.
    _sub?.cancel();
    _sub = null;
    _connectionWatchdog?.cancel();
    _channel?.sink.close();
    // Keep any reconnect status until a frame arrives; clearing it per attempt
    // made the indicator flicker through every backoff step.
    _freshConn = true;
    _termAttached = false;
    // A history request belonging to the dead socket must not block retries forever.
    _loadingOlderTranscript = false;
    _serverSupportsHeartbeat = false;
    _decodeQueue = null;
    _packed.reset();
    _inflater.reset();
    _lastAttachRevision = 0;
    final resume = _noResume ? null : _resumePoint();
    final ch = widget.client.attach(
      widget.sessionId,
      packed: true,
      inventory: !kMobile,
      resumeFrom: resume?.$1,
      resumeAt: resume?.$2,
    );
    _channel = ch;
    _armLivenessWatchdog(ch, initial: true);
    _sub = ch.stream.listen(
      (msg) {
        if (!identical(ch, _channel)) return; // stale socket — ignore
        _armLivenessWatchdog(ch);
        if (_state?.status == 'running') {
          _warmSeenAt = DateTime.now();
          if (_cold != null && mounted) _setState(() => _cold = null);
        }
        // Any frame means a healthy socket — reset backoff + clear the banner.
        if (_reconnectAttempt != 0 || _connError != null) {
          _reconnectAttempt = 0;
          if (mounted) _setState(() => _connError = null);
        }
        // Flush sends queued while the socket was down, in order.
        if (_outbox.isNotEmpty) {
          for (final p in _outbox) {
            ch.sink.add(p);
          }
          _outbox.clear();
        }
        try {
          if (msg is List<int> && isPackedFrame(msg)) {
            final frame = _packed.add(msg);
            if (frame != null) {
              _queuePackedFrame(
                  ch, frame.stream ? _inflater.inflate(frame.bytes) : frame);
            }
            return;
          }
          // web_socket_channel can deliver either a String or binary bytes for
          // the same text frame depending on platform/proxy. Casting only to
          // String throws, the catch resyncs forever, and the canvas stays empty.
          final raw = switch (msg) {
            final String s => s,
            final Uint8List b => utf8.decode(b, allowMalformed: true),
            final List<int> b => utf8.decode(b, allowMalformed: true),
            _ => '',
          };
          if (raw.isEmpty) return;
          if (_decodeQueue == null && raw.length < _kInlineDecodeLimit) {
            _applyFrame(ch, jsonDecode(raw));
            return;
          }
          late final Future<void> queued;
          queued = (_decodeQueue ?? Future<void>.value()).then((_) async {
            final decoded = raw.length < _kInlineDecodeLimit
                ? jsonDecode(raw)
                : await compute(_decodeFrame, raw);
            if (identical(ch, _channel)) _applyFrame(ch, decoded);
          }).catchError((Object _) {
            if (identical(ch, _channel)) _resync(ch);
          }).whenComplete(() {
            if (identical(_decodeQueue, queued)) _decodeQueue = null;
          });
          _decodeQueue = queued;
        } catch (_) {
          _resync(ch);
        }
      },
      onError: (_) => _scheduleReconnect(ch),
      onDone: () => _scheduleReconnect(ch),
      cancelOnError: true,
    );
  }

  /// The service did not take an input. What was waiting on it stops waiting,
  /// and a message goes back to the box.
  void _applyRefused(Map<String, dynamic> j) {
    final nonce = j['nonce'];
    final said = redactToken('${j['error'] ?? ''}'.trim());
    final why = said.isEmpty
        ? 'Try again.'
        : '${said[0].toUpperCase()}${said.substring(1)}'
            '${RegExp(r'[.!?]$').hasMatch(said) ? '' : '.'}';
    if (nonce != null && _pendingDecision?['nonce'] == nonce) {
      _decisionLost("Your answer wasn't taken. $why", refused: true);
      return;
    }
    switch (j['input']) {
      case 'user_message':
        final sent = _pending
            .where((p) => !p.steers && p.nonce == nonce)
            .firstOrNull;
        // A second refusal of a message already put back.
        if (sent == null) return;
        _setState(() => _pending.remove(sent));
        _putBackMessage(sent);
      case 'queue':
        final id = _queuedSends.entries
            .where((e) => e.value.nonce == nonce)
            .firstOrNull
            ?.key;
        if (id == null) return;
        final sent = _queuedSends[id]!;
        _setState(() {
          _optimisticQueued.removeWhere((q) => q.id == id);
          _queuedSends.remove(id);
          final steer = _steering.remove(id);
          _pending.removeWhere((p) => p.nonce == steer);
        });
        _putBackMessage(sent);
      case 'steer_queued':
        if (!_pending.any((p) => p.nonce == nonce)) return;
        // It still waits its turn on the machine.
        _setState(() {
          _pending.removeWhere((p) => p.nonce == nonce);
          _queueHidden.removeWhere((id) => _steering[id] == nonce);
          _steering.removeWhere((_, n) => n == nonce);
        });
      case 'unqueue' || 'drop_queued':
        _setState(() =>
            _queueHidden.removeWhere((id) => !_steering.containsKey(id)));
    }
    _armAckWatchdog();
    toast(
        context,
        j['input'] == 'user_message' || j['input'] == 'queue'
            ? 'Not sent. $why'
            : why,
        danger: true);
  }

  void _applyFrame(WebSocketChannel ch, Object? decoded) {
    try {
      if (decoded is! Map) return;
      final j = decoded.cast<String, dynamic>();
      if (!mounted) return;
      // Only snapshot/delta carry HarnessState. Stream frames are live
      // token/thinking updates with no events — applying them via
      // fromJson wiped the transcript to empty until the next real state
      // frame (often only after a TUI-side persist).
      final wire = j['wire'] as String? ?? 'snapshot';
      // Which shells still run is known before typing or sizes go out again.
      if (wire == 'term' && j['op'] == 'list') {
        if (!kMobile) _applyTermList(j['shells']);
        if (!_termAttached) _termsBack();
        return;
      }
      if (!_termAttached) _termsBack();
      if (wire == 'hb') {
        _serverSupportsHeartbeat = true;
        return;
      }
      if (j['total_events'] is int) {
        _serverSupportsHeartbeat = true;
      }
      if (wire == 'history') {
        final rawEvents = j['events'];
        final older = rawEvents is List
            ? rawEvents
                .whereType<Map>()
                .map((e) => e.cast<String, dynamic>())
                .toList()
            : const <Map<String, dynamic>>[];
        if (older.isNotEmpty) {
          _setState(() {
            _state = _state?.prependEvents(older);
            _transcriptStart = (j['start'] as num?)?.toInt() ?? 0;
            _transcriptDirty = true;
          });
        } else {
          _transcriptStart = 0;
        }
        _setState(() => _loadingOlderTranscript = false);
        return;
      }
      if (wire == 'term') {
        _applyTermFrame(j);
        return;
      }
      if (wire == 'refused') {
        _applyRefused(j);
        return;
      }
      if (wire == 'stream') {
        final append = j['append'] == true;
        final text = append
            ? _streamText + ((j['text'] as String?) ?? '')
            : (j['text'] as String?) ?? '';
        final thinking = append
            ? _streamThinking + ((j['thinking'] as String?) ?? '')
            : (j['thinking'] as String?) ?? '';
        _streamText = text;
        _streamThinking = thinking;
        final visible = j['text_visible'] == true;
        if (!mounted) return;
        // Ignore non-empty stream while the run is idle/stopped — a late
        // frame after commit would re-show thinking/answer next to the
        // durable AssistantText (duplicate bubble + sticky reasoning).
        final status = _state?.status;
        final liveOk = status == null ||
            status == 'running' ||
            status == 'waiting_for_input' ||
            (text.isEmpty && thinking.isEmpty);
        if (!liveOk) {
          if (_liveText.isNotEmpty ||
              _liveThinking.isNotEmpty ||
              _liveTextVisible) {
            _setState(() {
              _liveText = '';
              _liveThinking = '';
              _liveTextVisible = false;
            });
          }
          return;
        }
        // Throttle stream frames: store latest payload and flush at most
        // every 50ms to avoid rebuilding the full widget tree on every token.
        final voice = j['voice'] == true;
        _pendingLiveText = voice ? '' : text;
        _pendingLiveThinking = voice ? text : thinking;
        _pendingLiveTextVisible = visible;
        if (_streamFlushTimer?.isActive ?? false) return;
        _streamFlushTimer =
            Timer(const Duration(milliseconds: 50), () => _flushStreamFrame());
        return;
      }
      if (wire != 'snapshot' && wire != 'delta') return;
      final cur = _state;
      // Reject duplicate/out-of-order attach frames before applying them.
      // Replayed equal revisions are harmless and should not churn a healthy
      // socket; only a non-consecutive newer revision requires resync.
      final revision = j['revision'];
      if (revision is int) {
        if (wire == 'snapshot') {
          _lastAttachRevision = revision;
        } else if (_lastAttachRevision != 0 &&
            revision == _lastAttachRevision) {
          return;
        } else if (_lastAttachRevision != 0 &&
            revision != _lastAttachRevision + 1) {
          _resync(ch);
          return;
        } else {
          _lastAttachRevision = revision;
        }
      }
      final next = (wire == 'delta' && cur != null)
          ? cur.applyDelta(j)
          : HarnessState.fromJson(j);
      // Drift check: our event log must line up with the server's count — a
      // mismatch (dropped/bad frame) resyncs via reconnect, since a fresh
      // socket's first frame is always a full snapshot. Account for older
      // history pages prepended onto `next.events` (`_transcriptStart`).
      final totalEvents = j['total_events'];
      final ec = j['event_count'];
      final expectedLen = totalEvents is int
          ? (totalEvents - _transcriptStart)
          : (ec is int ? ec : next.events.length);
      if (wire == 'delta' && next.events.length != expectedLen) {
        _resync(ch);
        return;
      }
      // A reversed transcript is anchored at offset 0 (latest). No initial
      // jump is needed; preserve whether the user has scrolled into history.
      final follow = _stickToBottom;
      _syncOptimisticQueue(next.queuedInputs);
      _retireDeliveredQueued(next.events);
      _queueHidden.removeWhere((id) =>
          !next.queuedInputs.any((item) => item.id == id) &&
          !_optimisticQueued.any((item) => item.id == id));
      _steering.removeWhere((_, n) => !_pending.any((p) => p.nonce == n));
      _queuedSends.removeWhere((id, _) =>
          !_steering.containsKey(id) &&
          !next.queuedInputs.any((item) => item.id == id) &&
          !_optimisticQueued.any((item) => item.id == id));
      // Held messages live on the daemon (`queued_inputs`) and flush there
      // when the run lands on idle. Clients only display / enqueue / cancel.
      // A pending approval/answer is acknowledged the moment the run leaves
      // waiting_for_input — clear it so its watchdog can't fire a needless
      // resync (and so a resent decision isn't double-applied).
      if (next.status != 'waiting_for_input' && _pendingDecision != null) {
        _pendingDecision = null;
        _decisionTimer?.cancel();
        _decisionGiveUp?.cancel();
      }
      // Retire optimistic bubbles once the daemon has echoed them:
      // 1) FIFO by echo-count delta (prev→next) when we have prior state
      // 2) by per-item baseline (covers missed delta / same-count snapshot)
      // 3) by normalized text match against the authoritative event log
      //    (every frame — not only snapshots — so stuck faint bubbles clear)
      final prevEchoes = cur == null ? null : _userEchoCount(cur.events);
      final nextEchoes = _userEchoCount(next.events);
      if (prevEchoes != null) {
        _pending.removeRange(
            0, (nextEchoes - prevEchoes).clamp(0, _pending.length));
      } else if (wire != 'delta') {
        // first-ever snapshot: nothing optimistic predates it
        _pending.clear();
      }
      if (_pending.isNotEmpty) {
        _retirePendingByBaseline(nextEchoes);
        _retirePendingAlreadyEchoed(next.events);
      }
      // First full snapshot after a (re)connect is authoritative: anything
      // still in _pending was never received by the server — resend it with
      // the same nonce so the server deduplicates if it DID land.
      if (_freshConn && (wire != 'delta' || j['resumed'] == true)) {
        _freshConn = false;
        _onLeadUnread();
        final running = next.status == 'running';
        void again(Map<String, dynamic> frame) {
          final msg = jsonEncode(frame);
          try {
            ch.sink.add(msg);
          } catch (_) {
            _outbox.add(msg);
          }
        }

        for (final sent in List.of(_pending)) {
          final id = sent.shown.id;
          if (!sent.steers || next.queuedInputs.any((q) => q.id == id)) {
            again(sent.frame);
            continue;
          }
          // Its queueing may be what was lost, so that goes first. One queued
          // elsewhere has left the queue: it is in the turn.
          final queued = _queuedSends[id];
          if (queued != null && running) {
            again(queued.queueFrame);
            again(sent.frame);
          } else {
            final at = _pending.indexOf(sent);
            _pending.removeAt(at);
            _steering.remove(id);
            if (queued != null) {
              _pending.insert(at, queued..echoes = sent.echoes);
              again(queued.frame);
            }
          }
        }
        for (final item in List.of(_optimisticQueued)) {
          final queued = _queuedSends[item.id];
          if (queued == null) continue;
          if (running) {
            again(queued.queueFrame);
          } else {
            _optimisticQueued.remove(item);
            _trackPending(queued);
            again(queued.frame);
          }
        }
        // A decision still pending while the snapshot STILL shows the run
        // waiting means it never landed — resend it. (If it had landed, the
        // status/clear above already dropped it, so no double-approve.)
        if (_pendingDecision != null && next.status == 'waiting_for_input') {
          final payload = jsonEncode(_pendingDecision);
          try {
            ch.sink.add(payload);
          } catch (_) {
            _outbox.add(payload);
          }
        }
      }
      // Only rebuild the transcript widget list when events actually
      // changed — status-only deltas waste a full transcript rebuild.
      final eventsChanged = cur == null ||
          wire == 'snapshot' ||
          next.events.length != cur.events.length ||
          (next.events.isNotEmpty &&
              cur.events.isNotEmpty &&
              next.events.last != cur.events.last);
      // The open question moves between the answer bar and the transcript.
      final questionFlipped = cur == null ||
          (next.status == 'waiting_for_input' &&
                  next.pendingQuestion != null) !=
              (cur.status == 'waiting_for_input' &&
                  cur.pendingQuestion != null);
      // The transcript also draws the run spinner and live lane cards.
      final chromeChanged =
          cur == null || next.status != cur.status || j.containsKey('lanes');
      if (eventsChanged || questionFlipped || chromeChanged) {
        _transcriptDirty = true;
      }
      // The header's plan x of y follows the plan, which only the list carries.
      final planMoved = cur != null &&
          next.events.length > cur.events.length &&
          next.events
              .skip(cur.events.length)
              .any((e) => e['kind'] == 'plan_updated');
      if (cur != null && (next.status != cur.status || planMoved)) {
        _loadSettled();
      }
      if (wire == 'snapshot') {
        final offset = (j['event_offset'] as num?)?.toInt();
        _transcriptStart = offset ?? 0;
        _noResume = false;
      }
      final cache = _SessionScreenState._sessionStateCache;
      if (cache.length >= 16 && !cache.containsKey(_cacheKey)) {
        cache.remove(cache.keys.first);
      }
      cache[_cacheKey] = (next, _transcriptStart);
      SessionDiskCache.save(_cacheKey, next, _transcriptStart);
      // A tab opened hidden with nothing cached connects for its first
      // snapshot; without this it stays attached until shown and hidden again.
      if (wire == 'snapshot' && !_live && !_parked) {
        scheduleMicrotask(() {
          if (mounted && !_live) _park();
        });
      }
      if (next.status != 'running') _stopSettled();
      _setState(() {
        _state = next;
        if (next.status == 'running') _transcriptOpen = true;
        if (!_isLead) {
          final nextTitle = next.title ?? widget.title;
          if (nextTitle != _title && nextTitle.isNotEmpty) {
            _title = nextTitle;
            widget.onTitle?.call(nextTitle);
          }
        }
        // Snapshot/delta commit durable events; drop the live answer so it
        // doesn't double-render against AssistantText once it lands.
        if (wire == 'snapshot' || wire == 'delta') {
          _liveText = '';
          _liveTextVisible = false;
          // Thought process is live-only until the first tool/action of
          // this turn. After that the UI should show the action, not
          // leftover reasoning.
          if (next.status != 'running' || _turnHasVisibleAction(next.events)) {
            _liveThinking = '';
            _pendingLiveThinking = '';
            _streamFlushTimer?.cancel();
            _streamFlushTimer = null;
          }
        }
      });
      _settleShared();
      widget.onMacStatus?.call(next, next.status == 'running');
      // The turn just landed: if this screen is showing and the app is in
      // front, the finished result counts as seen for "Came back".
      if (cur != null &&
          cur.status == 'running' &&
          next.status != 'running' &&
          _live &&
          !_parked &&
          !_isLead) {
        final lc = WidgetsBinding.instance.lifecycleState;
        if (lc == null ||
            lc == AppLifecycleState.resumed ||
            (!kMobile && lc == AppLifecycleState.inactive)) {
          _postSeen();
        }
      }
      if (wire == 'delta') {
        widget.client.deviceEvents.addAttachedToolResults(
          j,
          session: widget.sessionId,
          workspace: next.workspace,
        );
        // An agent's session stays quiet here; the service alerts when it
        // needs the user.
        if (kMacOS &&
            (_isLead ||
                (knownSessions[widget.sessionId] ?? _me)?.agentManaged ==
                    false) &&
            cur != null &&
            next.events.length > cur.events.length) {
          final added = next.events.sublist(cur.events.length);
          for (final e in added.reversed) {
            final kind = e['kind'] as String? ?? '';
            var msgText = '';
            if (kind == 'assistant_text' || kind == 'assistant') {
              msgText = ((e['text'] as String?) ?? '').trim();
            } else if (kind == 'user_question') {
              msgText = userQuestionLead(e);
            }
            if (msgText.isNotEmpty) {
              final cleaned = msgText.replaceAll(RegExp(r'\s+'), ' ').trim();
              final title = _isLead
                  ? 'Lead'
                  : (_title.trim().isEmpty ? 'Snippet' : _title.trim());
              MacosNotch.showNotification(
                title: title,
                subtitle: cleaned,
                kind: kind == 'user_question' ? 'waiting' : 'message',
                payload: {
                  'url': widget.client.baseUrl,
                  'session': widget.sessionId,
                  'title': title,
                  'body': cleaned,
                  'destination': {
                    'type': 'session',
                    'id': widget.sessionId,
                  },
                },
              );
              break;
            }
          }
        }
      }
      widget.onMacControls
          ?.call(_interrupt, _performMacAction);
      // Re-arm (or cancel) the ack watchdog against the new _pending state.
      _armAckWatchdog();
      if (follow) _scheduleBottom();
    } catch (_) {
      // A frame we couldn't apply would silently corrupt the transcript —
      // resync instead of swallowing it.
      _resync(ch);
    }
  }

  void _armLivenessWatchdog(WebSocketChannel ch, {bool initial = false}) {
    _connectionWatchdog?.cancel();
    final wait =
        initial ? const Duration(seconds: 10) : const Duration(seconds: 8);
    _connectionWatchdog = Timer(wait, () {
      if (_closed || _parked || !identical(ch, _channel)) return;
      if (initial) {
        _resync(ch);
        return;
      }
      try {
        ch.sink.add('{"kind":"ping"}');
      } catch (_) {
        _resync(ch);
        return;
      }
      if (!_serverSupportsHeartbeat) return;
      _connectionWatchdog = Timer(const Duration(seconds: 3), () {
        if (!_closed && !_parked && identical(ch, _channel)) {
          _resync(ch);
        }
      });
    });
  }

  (int, int)? _resumePoint() {
    final events = _state?.events;
    if (events == null || events.isEmpty) return null;
    final at = events.last['at_ms'];
    if (at is! int) return null;
    return (_transcriptStart + events.length, at);
  }

  void _queuePackedFrame(WebSocketChannel ch, Object frame) {
    late final Future<void> queued;
    queued = (_decodeQueue ?? Future<void>.value()).then((_) async {
      final decoded = switch (frame) {
        final Uint8List b when b.length < _kInlineDecodeLimit =>
          decodeJsonBytes(b),
        final Uint8List b => await compute(decodeJsonBytes, b),
        final PackedFrame f when f.length < _kInlinePackedLimit =>
          decodePackedFrame(f),
        final PackedFrame f => await compute(decodePackedFrame, f),
        _ => null,
      };
      if (identical(ch, _channel)) _applyFrame(ch, decoded);
    }).catchError((Object _) {
      if (identical(ch, _channel)) _resync(ch);
    }).whenComplete(() {
      if (identical(_decodeQueue, queued)) _decodeQueue = null;
    });
    _decodeQueue = queued;
  }

  // Tear down this socket and rejoin — the fresh connection opens with a full
  // snapshot, which reconciles any local drift.
  void _resync(WebSocketChannel ch) {
    if (!identical(ch, _channel)) return;
    _noResume = true;
    ch.sink.close();
    _scheduleReconnect(ch);
  }

  // Reconnect with fast initial retry (200ms, 800ms, 2s, 4s, 8s, 12s). Deduped
  // so onError+onDone don't double-schedule; reset to 0 on any healthy frame or
  // app-resume. Only the CURRENT channel may schedule.
  void _scheduleReconnect(WebSocketChannel ch) {
    if (_closed || _parked) return;
    if (!identical(ch, _channel)) return; // stale socket
    if (_reconnectTimer?.isActive ?? false) return; // already pending
    _connectionWatchdog?.cancel();
    _connectionWatchdog = null;
    _channel = null;
    if (!kMobile && _termAttached) {
      _termAttached = false;
      if (_terms.isNotEmpty && mounted) {
        _setState(() {});
        _publishTerminals();
      }
    }
    const stepsMs = [200, 800, 2000, 4000, 8000, 12000];
    final delayMs = stepsMs[_reconnectAttempt.clamp(0, stepsMs.length - 1)];
    _reconnectAttempt++;
    // Delay the banner briefly so transient handoffs do not flash a warning.
    _bannerTimer?.cancel();
    _bannerTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_closed && _channel == null && _connError == null) {
        _setState(() => _connError = _SessionScreenState._reconnecting);
      }
      if (mounted && !_closed && _channel == null) _firstLoadFailed();
    });
    if (_reconnectAttempt >= 6 &&
        _connError == _SessionScreenState._reconnecting &&
        mounted) {
      _setState(() => _connError = _SessionScreenState._unreachable);
    }
    _reconnectTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!_closed) _connect();
    });
  }

  void _termsBack() {
    _termAttached = true;
    if (kMobile || _terms.isEmpty || !mounted) return;
    _setState(() {});
    if (_termResized) {
      _termResized = false;
      for (final t in _terms) {
        if (t.alive) _termResizeFor(t.id, t.cols, t.rows);
      }
    }
    _publishTerminals();
  }

  // Stream frames may be a full buffer or a tailed snippet (`…\\n\\n` + last
  // N chars). Never shrink what we already show while the run is live.
  String _mergeLiveThinking(String prev, String next) {
    var incoming = next;
    if (incoming.startsWith('…')) {
      incoming = incoming.replaceFirst(RegExp(r'^…+\s*'), '');
    }
    if (incoming.isEmpty) return prev;
    if (prev.isEmpty) return incoming;
    if (incoming == prev) return prev;
    if (incoming.startsWith(prev)) return incoming;
    if (prev.startsWith(incoming)) return prev;
    if (incoming.contains(prev) && incoming.length >= prev.length) {
      return incoming;
    }
    if (prev.endsWith(incoming) || prev.contains(incoming)) return prev;
    // Overlapping tail/head (tailed snapshots) — grow instead of mash.
    final maxOverlap =
        prev.length < incoming.length ? prev.length : incoming.length;
    for (var n = maxOverlap; n >= 24; n--) {
      if (prev.endsWith(incoming.substring(0, n))) {
        return prev + incoming.substring(n);
      }
    }
    // New thought signature: replace the previous snapshot instead of appending.
    return incoming;
  }

  String? _latestCompactionDetail(List<Map<String, dynamic>> events) {
    for (var i = events.length - 1; i >= 0; i--) {
      final e = events[i];
      if (e['type'] != 'system_decision') continue;
      final step = e['step']?.toString() ?? '';
      if (step == 'history_compaction_pass' ||
          step == 'history_compaction_skipped') {
        final r = e['reasoning']?.toString().trim() ?? '';
        return r.isEmpty ? null : r;
      }
    }
    return null;
  }

  // Throttled stream frame flush — called by the 50ms timer.
  void _flushStreamFrame() {
    if (_closed || !mounted) return;
    final hideThought = _turnHasVisibleAction(_state?.events ?? const []);
    final text = _pendingLiveText;
    final thinking = hideThought
        ? ''
        : _mergeLiveThinking(_liveThinking, _pendingLiveThinking);
    final visible = _pendingLiveTextVisible;
    _liveFrame.value = _LiveFrame(
      text: text,
      thinking: thinking,
      visible: visible,
    );
    if (_stickToBottom && (text.isNotEmpty || thinking.isNotEmpty)) {
      _scheduleBottom();
    }
  }
}

const int _kInlineDecodeLimit = 256 * 1024;
const int _kInlinePackedLimit = 48 * 1024;

Object? _decodeFrame(String raw) => jsonDecode(raw);
