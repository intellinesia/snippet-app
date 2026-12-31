import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'client.dart';

enum PassiveCapturePhase {
  idle,
  connecting,
  listening,
  stopping,
  cleanupBlocked,
}

/// Why the last session is over. Some are failures; the rest only say why the
/// microphone went off without a Stop.
enum PassiveCaptureError {
  unavailable,
  permission,
  connection,
  ended,
  micBusy,
  providerUnavailable,
  budgetReached,

  /// Another device holds this machine's one listening room.
  listeningElsewhere,

  /// The service's limit for one session.
  timeLimit,

  /// The person moved to another page or app.
  left,

  /// The person started recording a voice note.
  voiceNote,
}

/// A microphone stream and its daemon token must not traverse cleartext LAN.
bool passiveDaemonAddressAllowed(String address) {
  final uri = Uri.tryParse(address);
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return false;
  if (uri.scheme == 'https') return true;
  return uri.scheme == 'http' &&
      const {'localhost', '127.0.0.1', '::1'}.contains(uri.host);
}

typedef PassiveAudioConnect =
    Future<PassiveAudioSocket> Function(String roomId);

abstract interface class PassiveAudioSocket {
  Stream<Object?> get events;
  Future<void> send(Uint8List frame);
  Future<void> close();
}

abstract interface class PassiveMicrophone {
  Future<bool> hasPermission();
  Future<Stream<Uint8List>> start();
  Future<void> interruptStart();
  Future<void> close();
}

class PassiveCaptureStatus {
  const PassiveCaptureStatus(this.phase, [this.error]);

  final PassiveCapturePhase phase;
  final PassiveCaptureError? error;
}

class _Run {
  final end = Completer<PassiveCaptureError?>();
  final ready = Completer<void>();
  final started = Completer<void>();
  final finished = Completer<void>();

  VoiceRoom? room;
  PassiveAudioSocket? socket;
  PassiveMicrophone? mic;
  Future<Stream<Uint8List>>? micStart;
  bool nativeStartSettled = false;
  bool micCleanupFailed = false;
  StreamSubscription<Object?>? incoming;
  StreamSubscription<Uint8List>? incomingMic;

  final clock = Stopwatch()..start();
  final pending = Queue<({Uint8List bytes, Duration capturedAt})>();
  final frame = Uint8List(PassiveCaptureController.frameBytes);
  int used = 0;
  bool sending = false;
  bool permitsProposals = false;
  bool providerConnected = false;
  int acceptedProposals = 0;
  final proposals = <String>[];
  Future<void> cleaning = Future.value();

  void stop([PassiveCaptureError? error]) {
    if (end.isCompleted) return;
    proposals.clear();
    pending.clear();
    used = 0;
    frame.fillRange(0, frame.length, 0);
    end.complete(error);
  }
}

/// One foreground, opt-in input-only experiment. No local storage or playback.
/// The daemon's socket handshake is not confirmation that Gemini connected.
class PassiveCaptureController {
  PassiveCaptureController({
    required this.rooms,
    required this.connect,
    required this.microphone,
    this.readyTimeout = const Duration(seconds: 12),
    this.cleanupWarningAfter = const Duration(seconds: 10),
  });

  final VoiceRoomClient rooms;
  final PassiveAudioConnect connect;
  final PassiveMicrophone Function() microphone;
  final Duration readyTimeout;
  final Duration cleanupWarningAfter;

  // Retained across settings routes and daemon changes until native shutdown.
  static _Run? _micOwner;

  // 16 kHz * 2 bytes/sample * 40 ms. Transport has at most one write in flight
  // plus four pending frames. Drop lagging audio, never replay it on reconnect.
  static const frameBytes = 1280;
  static const _maxPendingFrames = 4;
  static const _maxEventUnits = 2048;
  static const _maxNoteRunes = 240;
  static const _maxNotesPerRun = 12;
  static const _visibleNotes = 3;
  static final _nonDisplayText = RegExp(
    r'[\x00-\x1F\x7F-\x9F\u2028\u2029\u202A-\u202E\u2066-\u2069]',
  );
  static const _maxFrameAge = Duration(milliseconds: 200);

  final _statuses = StreamController<PassiveCaptureStatus>.broadcast();
  Stream<PassiveCaptureStatus> get statuses => _statuses.stream;
  PassiveCaptureStatus status = const PassiveCaptureStatus(
    PassiveCapturePhase.idle,
  );
  _Run? _current;
  bool _disposed = false;

  bool get previewEnabled =>
      _current?.permitsProposals == true &&
      status.phase == PassiveCapturePhase.listening;

  bool get providerConnected =>
      previewEnabled && _current?.providerConnected == true;

  /// Only summaries from this run are exposed. They never enter status events,
  /// which can outlive the synchronous Stop that clears this volatile buffer.
  List<String> get proposals {
    final current = _current;
    if (current == null || !_live(current) || !previewEnabled) return const [];
    return List.unmodifiable(current.proposals);
  }

  bool _live(_Run run) =>
      !_disposed && identical(run, _current) && !run.end.isCompleted;

  void _report(PassiveCapturePhase phase, [PassiveCaptureError? error]) {
    status = PassiveCaptureStatus(phase, error);
    if (!_disposed) _statuses.add(status);
  }

  /// Invoke only in response to an explicit, disclosed start action.
  Future<void> start({required String targetAgent}) async {
    if (_disposed || _current != null) return;
    if (_micOwner != null) {
      _report(PassiveCapturePhase.idle, PassiveCaptureError.micBusy);
      return;
    }
    final run = _Run();
    _current = run;
    _report(PassiveCapturePhase.connecting);
    unawaited(_run(run, targetAgent));
    await run.started.future;
  }

  Future<void> _run(_Run run, String targetAgent) async {
    try {
      final capabilities = await rooms.capabilities();
      if (!_live(run)) return;
      if (!capabilities.supportsPassiveInput) {
        run.stop(PassiveCaptureError.unavailable);
        return;
      }
      run.permitsProposals = capabilities.passiveProposalsReady;
      run.room = await rooms.open(
        VoiceRoomRequest.ambient(
          provider: VoiceRoomProvider.geminiLive,
          targetAgent: targetAgent,
          speechMode: VoiceRoomSpeechMode.passive,
        ),
      );
      if (!_live(run)) return;
      final room = run.room!;
      if (room.state != VoiceRoomState.open ||
          room.mode != VoiceRoomMode.ambient ||
          room.provider != VoiceRoomProvider.geminiLive ||
          room.speechMode != VoiceRoomSpeechMode.passive ||
          room.targetAgent != targetAgent.trim()) {
        run.stop(PassiveCaptureError.unavailable);
        return;
      }
      run.socket = await connect(room.id);
      if (!_live(run)) return;
      run.incoming = run.socket!.events.listen(
        (data) => _event(run, data),
        onError: (Object _) => run.stop(PassiveCaptureError.connection),
        // The service says "ended" first, so a bare close is a lost connection.
        onDone: () => run.stop(PassiveCaptureError.connection),
      );
      await Future.any<void>([
        run.ready.future,
        run.end.future.then((_) {}),
      ]).timeout(readyTimeout);
      if (!_live(run) || !run.ready.isCompleted) return;
      if (_micOwner != null) {
        run.stop(PassiveCaptureError.micBusy);
        return;
      }
      final mic = run.mic = microphone();
      _micOwner = run;
      if (!await mic.hasPermission()) {
        run.stop(PassiveCaptureError.permission);
        return;
      }
      if (!_live(run)) return;
      final pendingStart = run.micStart = Future<Stream<Uint8List>>.sync(
        mic.start,
      ).whenComplete(() => run.nativeStartSettled = true);
      final audio = await pendingStart.timeout(const Duration(seconds: 8));
      if (!_live(run)) return;
      run.incomingMic = audio.listen(
        (data) => _audio(run, data),
        onError: (Object _) => run.stop(PassiveCaptureError.connection),
        onDone: () => run.stop(PassiveCaptureError.ended),
      );
      _report(PassiveCapturePhase.listening);
      run.started.complete();
      await run.end.future;
    } on VoiceRoomHttpError catch (e) {
      run.stop(switch (e.statusCode) {
        404 => PassiveCaptureError.unavailable,
        409 => PassiveCaptureError.listeningElsewhere,
        _ => PassiveCaptureError.connection,
      });
    } catch (_) {
      run.stop(PassiveCaptureError.connection);
    } finally {
      run.stop();
      if (identical(run, _current) &&
          status.phase != PassiveCapturePhase.cleanupBlocked) {
        _report(PassiveCapturePhase.stopping);
      }
      await _clean(run);
      if (identical(run, _current) && !run.micCleanupFailed) {
        _current = null;
        _report(PassiveCapturePhase.idle, await run.end.future);
      }
      if (!run.started.isCompleted) run.started.complete();
      run.finished.complete();
    }
  }

  void _event(_Run run, Object? data) {
    if (!_live(run) || data is! String || data.length > _maxEventUnits) return;
    try {
      final event = jsonDecode(data);
      if (event is! Map) return;
      if (event['type'] == 'ready' && !run.ready.isCompleted) {
        run.ready.complete();
      } else if (event['type'] == 'ended') {
        run.stop(switch (event['reason']) {
          'provider_unavailable' => PassiveCaptureError.providerUnavailable,
          'budget_exhausted' => PassiveCaptureError.budgetReached,
          'session_expired' => PassiveCaptureError.timeLimit,
          'input_unavailable' => PassiveCaptureError.listeningElsewhere,
          _ => PassiveCaptureError.ended,
        });
      } else if (previewEnabled &&
          (event['type'] == 'provider_ready' ||
              event['type'] == 'provider_idle')) {
        final connected = event['type'] == 'provider_ready';
        if (run.providerConnected != connected) {
          run.providerConnected = connected;
          _report(PassiveCapturePhase.listening);
        }
      } else if (event['type'] == 'proposal' && providerConnected) {
        // Never render provider text, raw transcripts, binary frames or
        // generic messages. Only the daemon's short, plain-text proposal.
        final value = event['note'];
        if (value is! String ||
            value.runes.length > _maxNoteRunes ||
            _nonDisplayText.hasMatch(value) ||
            run.acceptedProposals >= _maxNotesPerRun)
          return;
        final note = value.trim();
        if (note.isEmpty || run.proposals.contains(note)) return;
        if (run.proposals.length == _visibleNotes) run.proposals.removeAt(0);
        run.proposals.add(note);
        run.acceptedProposals++;
        _report(PassiveCapturePhase.listening);
      }
    } on FormatException {
      // Ignore unknown messages and never surface provider/daemon body text.
    }
  }

  void _audio(_Run run, Uint8List chunk) {
    for (var offset = 0; _live(run) && offset < chunk.length;) {
      final space = frameBytes - run.used;
      final left = chunk.length - offset;
      final take = left < space ? left : space;
      run.frame.setRange(run.used, run.used + take, chunk, offset);
      run.used += take;
      offset += take;
      if (run.used == frameBytes) {
        run.used = 0;
        if (run.pending.length == _maxPendingFrames) run.pending.removeFirst();
        run.pending.addLast((
          bytes: Uint8List.fromList(run.frame),
          capturedAt: run.clock.elapsed,
        ));
        if (!run.sending) unawaited(_send(run));
      }
    }
  }

  Future<void> _send(_Run run) async {
    run.sending = true;
    try {
      while (_live(run) && run.pending.isNotEmpty) {
        final socket = run.socket;
        if (socket == null) return;
        final frame = run.pending.removeFirst();
        if (run.clock.elapsed - frame.capturedAt > _maxFrameAge) continue;
        await socket.send(frame.bytes).timeout(const Duration(seconds: 2));
      }
    } catch (_) {
      run.stop(PassiveCaptureError.connection);
    } finally {
      run.sending = false;
    }
  }

  Future<void> _clean(_Run run) {
    final micSub = run.incomingMic;
    final incoming = run.incoming;
    final socket = run.socket;
    final room = run.room;
    final mic = run.mic;
    final pendingStart = run.micStart;
    run.incomingMic = null;
    run.incoming = null;
    run.socket = null;
    run.room = null;
    run.mic = null;
    run.micStart = null;
    // Close transport and invalidate daemon room without waiting on a plugin.
    return run.cleaning = Future.wait<void>([
      run.cleaning,
      if (socket != null) _quiet(socket.close),
      if (room != null)
        _quiet(() async {
          await rooms.close(room.id);
        }),
      if (incoming != null) _quiet(incoming.cancel),
      if (micSub != null) _quiet(micSub.cancel),
      if (mic != null) _releaseMic(run, mic, pendingStart),
    ]).then((_) {});
  }

  Future<void> _releaseMic(
    _Run run,
    PassiveMicrophone mic,
    Future<Stream<Uint8List>>? pendingStart,
  ) async {
    final warning = Timer(cleanupWarningAfter, () {
      if (identical(run, _current)) _report(PassiveCapturePhase.cleanupBlocked);
    });
    try {
      final abort = pendingStart != null && !run.nativeStartSettled
          ? Future<void>.sync(mic.interruptStart).catchError((Object _) {})
          : Future<void>.value();
      try {
        await pendingStart;
      } catch (_) {}
      // Even a successful interrupt cannot prove a late start didn't open
      // the device. Finish native cleanup before releasing the process slot.
      await abort;
      await mic.close();
      if (identical(_micOwner, run)) _micOwner = null;
    } catch (_) {
      run.micCleanupFailed = true;
      if (identical(run, _current)) _report(PassiveCapturePhase.cleanupBlocked);
    } finally {
      warning.cancel();
    }
  }

  /// [why] is kept for the page when the person didn't press Stop.
  Future<void> stop([PassiveCaptureError? why]) async {
    final run = _current;
    if (run == null) return;
    run.stop(why);
    if (status.phase != PassiveCapturePhase.cleanupBlocked) {
      _report(PassiveCapturePhase.stopping);
    }
    final cleaning = _clean(run);
    try {
      await Future.wait([
        cleaning,
        run.finished.future,
      ]).timeout(const Duration(seconds: 2));
    } on TimeoutException {
      // Resources acquired late are still closed by the run's finally path.
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _statuses.close();
  }

  static Future<void> _quiet(Future<void> Function() op) async {
    try {
      await op().timeout(const Duration(seconds: 10));
    } catch (_) {}
  }
}
