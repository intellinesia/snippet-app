import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snippet/voice_rooms/client.dart';
import 'package:snippet/voice_rooms/passive_capture.dart';

class _Socket implements PassiveAudioSocket {
  final incoming = StreamController<Object?>();
  final sent = <Uint8List>[];
  Completer<void>? write;
  int closes = 0;

  @override
  Stream<Object?> get events => incoming.stream;

  @override
  Future<void> send(Uint8List frame) async {
    sent.add(frame);
    await write?.future;
  }

  @override
  Future<void> close() async => closes++;
}

class _Mic implements PassiveMicrophone {
  final samples = StreamController<Uint8List>.broadcast();
  final opening = Completer<Stream<Uint8List>>();
  bool blocked = false;
  bool permitted = true;
  bool closeFails = false;
  int starts = 0;
  int interrupts = 0;
  int closes = 0;

  @override
  Future<void> interruptStart() async => interrupts++;

  @override
  Future<bool> hasPermission() async => permitted;

  @override
  Future<Stream<Uint8List>> start() async {
    starts++;
    return blocked ? opening.future : samples.stream;
  }

  @override
  Future<void> close() async {
    closes++;
    if (closeFails) throw StateError('native cleanup failed');
  }
}

class _Harness {
  _Harness({
    bool capability = true,
    bool previews = false,
    String roomSpeech = 'passive',
    Duration cleanupWarningAfter = const Duration(seconds: 10),
  }) {
    final rooms = VoiceRoomClient(
      baseUrl: 'https://daemon.example',
      token: 'secret',
      httpClient: MockClient((request) async {
        final endpoint = request.url.path;
        if (endpoint.endsWith('/capabilities')) {
          return _json({
            'enabled': true,
            'media_ready': false,
            'passive_input_ready': capability,
            'passive_proposals_ready': previews,
            'gemini_model': 'gemini-live-duplex-1',
            'modes': ['ambient'],
            'providers': ['gemini_live'],
          });
        }
        final closed = endpoint.endsWith('/close');
        if (closed) {
          closes++;
        } else {
          opens++;
          expect(jsonDecode(request.body), {
            'mode': 'ambient',
            'provider': 'gemini_live',
            'speech_mode': 'passive',
            'target_agent': 'lead',
          });
        }
        return _json({
          'id': 'room-test',
          'mode': 'ambient',
          'provider': 'gemini_live',
          'state': closed ? 'closed' : 'open',
          'speech_mode': roomSpeech,
          'target_agent': 'lead',
          'media_ready': false,
        });
      }),
    );
    capture = PassiveCaptureController(
      rooms: rooms,
      connect: (roomId) async {
        expect(roomId, 'room-test');
        connects++;
        return socket;
      },
      microphone: () {
        micCreates++;
        return mic;
      },
      readyTimeout: const Duration(milliseconds: 300),
      cleanupWarningAfter: cleanupWarningAfter,
    );
  }

  static http.Response _json(Object value) =>
      http.Response(jsonEncode(value), 200);

  final socket = _Socket();
  final mic = _Mic();
  late final PassiveCaptureController capture;
  int opens = 0;
  int connects = 0;
  int micCreates = 0;
  int closes = 0;

  Future<void> waitFor(bool Function() predicate) async {
    for (var i = 0; i < 50; i++) {
      if (predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    fail('Condition did not become true.');
  }

  Future<void> ready(Future<void> started) async {
    await waitFor(() => socket.incoming.hasListener);
    socket.incoming.add('{"type":"ready"}');
    await started;
  }
}

void main() {
  test('only encrypted or exact loopback daemon addresses are allowed', () {
    for (final safe in [
      'https://daemon.example',
      'http://localhost:8787',
      'http://127.0.0.1:8787',
      'http://[::1]:8787',
    ]) {
      expect(passiveDaemonAddressAllowed(safe), isTrue, reason: safe);
    }
    for (final unsafe in [
      'http://192.168.1.30:8787',
      'http://localhost.example',
      'http://localhost@daemon.example',
      'https://secret@daemon.example',
      'file:///tmp/config',
    ]) {
      expect(passiveDaemonAddressAllowed(unsafe), isFalse, reason: unsafe);
    }
  });

  test('no room or microphone if passive capability is unavailable', () async {
    final h = _Harness(capability: false);
    await h.capture.start(targetAgent: 'lead');
    expect(h.opens, 0);
    expect(h.connects, 0);
    expect(h.micCreates, 0);
    expect(h.capture.status.error, PassiveCaptureError.unavailable);
    await h.capture.dispose();
  });

  test('never opens microphone for an active room', () async {
    final h = _Harness(roomSpeech: 'active');
    await h.capture.start(targetAgent: 'lead');
    expect(h.opens, 1);
    expect(h.connects, 0);
    expect(h.micCreates, 0);
    expect(h.closes, 1);
    await h.capture.dispose();
  });

  test(
    'waits for ready; frames 40ms PCM and closes everything on stop',
    () async {
      final h = _Harness();
      final started = h.capture.start(targetAgent: 'lead');
      await h.waitFor(() => h.socket.incoming.hasListener);
      expect(h.micCreates, 0);
      expect(h.socket.sent, isEmpty);
      await h.ready(started);
      expect(h.capture.status.phase, PassiveCapturePhase.listening);
      h.mic.samples.add(Uint8List(203));
      h.mic.samples.add(Uint8List(2377));
      await h.waitFor(() => h.socket.sent.length == 2);
      expect(h.socket.sent.every((frame) => frame.length == 1280), isTrue);
      await h.capture.stop();
      h.mic.samples.add(Uint8List(1280));
      expect(h.socket.sent.length, 2);
      expect(h.mic.closes, 1);
      expect(h.socket.closes, 1);
      expect(h.closes, 1);
      await h.capture.dispose();
    },
  );

  test('server-ended/disconnect closes room and drops unsent audio', () async {
    final h = _Harness();
    await h.ready(h.capture.start(targetAgent: 'lead'));
    await h.socket.incoming.close();
    await h.waitFor(() => h.capture.status.phase == PassiveCapturePhase.idle);
    expect(h.capture.status.error, PassiveCaptureError.ended);
    expect(h.mic.closes, 1);
    expect(h.closes, 1);
    await h.capture.dispose();
  });

  test('denied microphone permission does not start or send', () async {
    final h = _Harness()..mic.permitted = false;
    await h.ready(h.capture.start(targetAgent: 'lead'));
    expect(h.capture.status.error, PassiveCaptureError.permission);
    expect(h.mic.starts, 0);
    expect(h.socket.sent, isEmpty);
    expect(h.closes, 1);
    await h.capture.dispose();
  });

  test('stop before ready cannot start listening later', () async {
    final h = _Harness();
    final started = h.capture.start(targetAgent: 'lead');
    await h.waitFor(() => h.socket.incoming.hasListener);
    final stopped = h.capture.stop();
    h.socket.incoming.add('{"type":"ready"}');
    await Future.wait([stopped, started]);
    expect(h.micCreates, 0);
    expect(h.socket.closes, 1);
    expect(h.closes, 1);
    await h.capture.dispose();
  });

  test(
    'stop during microphone startup closes socket before plugin settles',
    () async {
      final h = _Harness(cleanupWarningAfter: const Duration(milliseconds: 20))
        ..mic.blocked = true;
      final other = _Harness();
      final started = h.capture.start(targetAgent: 'lead');
      await h.waitFor(() => h.socket.incoming.hasListener);
      h.socket.incoming.add('{"type":"ready"}');
      await h.waitFor(() => h.mic.starts == 1);
      final stopped = h.capture.stop();
      await h.waitFor(() => h.closes == 1 && h.socket.closes == 1);
      expect(h.mic.closes, 0);
      expect(h.mic.interrupts, 1);
      await h.waitFor(
        () => h.capture.status.phase == PassiveCapturePhase.cleanupBlocked,
      );
      await h.capture.start(targetAgent: 'lead');
      await other.capture.start(targetAgent: 'lead');
      expect(h.mic.starts, 1);
      expect(other.opens, 0);
      expect(other.capture.status.error, PassiveCaptureError.micBusy);
      h.mic.opening.complete(h.mic.samples.stream);
      h.mic.samples.add(Uint8List(1280));
      await Future.wait([started, stopped]);
      expect(h.mic.closes, 1);
      expect(h.socket.sent, isEmpty);
      expect(h.capture.status.phase, PassiveCapturePhase.idle);
      await other.ready(other.capture.start(targetAgent: 'lead'));
      expect(other.mic.starts, 1);
      await other.capture.dispose();
      await h.capture.dispose();
    },
  );

  test(
    'pending transport is bounded and drops old audio, not new audio',
    () async {
      final h = _Harness();
      await h.ready(h.capture.start(targetAgent: 'lead'));
      h.socket.write = Completer<void>();
      for (var i = 0; i < 10; i++) {
        h.mic.samples.add(Uint8List(1280)..fillRange(0, 1280, i));
      }
      await h.waitFor(() => h.socket.sent.isNotEmpty);
      expect(h.socket.sent.length, 1);
      h.socket.write!.complete();
      await h.waitFor(() => h.socket.sent.length == 5);
      expect(h.socket.sent.map((frame) => frame.first), [0, 6, 7, 8, 9]);
      await h.capture.dispose();
    },
  );
  test(
    'preview reads only bounded, current-run daemon proposals; Stop erases them',
    () async {
      final h = _Harness(previews: true);
      final started = h.capture.start(targetAgent: 'lead');
      await h.waitFor(() => h.socket.incoming.hasListener);
      void proposal(String note) =>
          h.socket.incoming.add(jsonEncode({'type': 'proposal', 'note': note}));
      proposal('before microphone opened');
      await h.ready(started);
      proposal('before Gemini is connected');
      h.socket.incoming.add('{"type":"provider_ready"}');
      h.socket.incoming.add(
        '{"type":"transcript","text":"do not render this"}',
      );
      h.socket.incoming.add('{"type":"proposal","note":{"text":"not a note"}}');
      proposal(' ');
      proposal('bad\ncontrol');
      proposal('🌻' * 241);
      proposal('एक छोटा वादा');
      await h.waitFor(() => h.capture.proposals.isNotEmpty);
      expect(h.capture.proposals, ['एक छोटा वादा']);
      proposal('एक छोटा वादा');
      h.socket.incoming.add('{"type":"provider_idle"}');
      proposal('late output from disconnected provider');
      await h.waitFor(() => !h.capture.providerConnected);
      expect(h.capture.proposals, ['एक छोटा वादा']);
      h.socket.incoming.add('{"type":"provider_ready"}');
      for (var i = 2; i <= 13; i++) {
        proposal('Plan $i');
      }
      await h.waitFor(() => h.capture.proposals.last == 'Plan 12');
      await Future<void>.delayed(Duration.zero);
      expect(h.capture.proposals, ['Plan 10', 'Plan 11', 'Plan 12']);
      proposal('arrived just before Stop');
      final ending = h.capture.stop();
      expect(h.capture.proposals, isEmpty);
      await ending;
      expect(h.capture.proposals, isEmpty);
      expect(h.closes, 1);
      await h.capture.dispose();
    },
  );

  test(
    'a mic-only daemon cannot populate preview, even if it sends a proposal',
    () async {
      final h = _Harness();
      await h.ready(h.capture.start(targetAgent: 'lead'));
      h.socket.incoming.add('{"type":"provider_ready"}');
      h.socket.incoming.add('{"type":"proposal","note":"unexpected"}');
      await Future<void>.delayed(Duration.zero);
      expect(h.capture.previewEnabled, isFalse);
      expect(h.capture.proposals, isEmpty);
      await h.capture.dispose();
    },
  );

  test('unconfirmed native disposal blocks another passive recorder', () async {
    final h = _Harness()..mic.closeFails = true;
    final other = _Harness();
    await h.ready(h.capture.start(targetAgent: 'lead'));
    await h.capture.stop();
    expect(h.capture.status.phase, PassiveCapturePhase.cleanupBlocked);
    expect(h.socket.closes, 1);
    expect(h.closes, 1);
    await other.capture.start(targetAgent: 'lead');
    expect(other.capture.status.error, PassiveCaptureError.micBusy);
    expect(other.opens, 0);
    expect(other.mic.starts, 0);
    await h.capture.dispose();
    await other.capture.dispose();
  });
}
