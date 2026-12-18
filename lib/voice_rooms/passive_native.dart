import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:record/record.dart';

import '../api.dart';
import 'passive_capture.dart';

PassiveCaptureController nativePassiveCapture(DaemonClient daemon) {
  if (!passiveDaemonAddressAllowed(daemon.baseUrl)) {
    throw const FormatException('Passive audio requires a secure daemon.');
  }
  return PassiveCaptureController(
    rooms: daemon.voiceRooms,
    connect: (roomId) => _PassiveWebSocket.connect(daemon, roomId),
    microphone: _RecordMicrophone.new,
  );
}

class _RecordMicrophone implements PassiveMicrophone {
  final _recorder = AudioRecorder();

  @override
  Future<bool> hasPermission() => _recorder.hasPermission(request: false);

  @override
  Future<Stream<Uint8List>> start() => _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          echoCancel: true,
          noiseSuppress: true,
          audioInterruption: AudioInterruptionMode.none,
          androidConfig: AndroidRecordConfig(manageBluetooth: false),
        ),
      );

  @override
  Future<void> interruptStart() => _recorder.cancel();

  @override
  Future<void> close() async {
    try {
      // Cancel rather than flushing post-stop samples into an audio stream.
      await _recorder.cancel();
    } catch (_) {
      // Successful native disposal can still confirm that the mic is released.
    }
    await _recorder.dispose();
  }
}

class _PassiveWebSocket implements PassiveAudioSocket {
  _PassiveWebSocket(this._socket, this._client);

  final WebSocket _socket;
  final HttpClient _client;

  static Future<_PassiveWebSocket> connect(
    DaemonClient daemon,
    String roomId,
  ) async {
    if (!passiveDaemonAddressAllowed(daemon.baseUrl)) {
      throw const FormatException('Passive audio requires a secure daemon.');
    }
    final base = Uri.parse(daemon.baseUrl);
    final scheme = switch (base.scheme) {
      'http' => 'ws',
      'https' => 'wss',
      _ => throw const FormatException('Invalid daemon address.'),
    };
    final uri = base.replace(
      scheme: scheme,
      pathSegments: ['voice', 'v1', 'rooms', roomId, 'passive-audio'],
      queryParameters: {'token': daemon.token},
      fragment: '',
    );
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    var abandoned = false;
    try {
      final pending = WebSocket.connect(
        uri.toString(),
        customClient: _NoRedirectClient(client),
        compression: CompressionOptions.compressionOff,
      ).then((socket) {
        if (abandoned) unawaited(socket.close());
        return socket;
      });
      final socket = await pending.timeout(const Duration(seconds: 8));
      return _PassiveWebSocket(socket, client);
    } catch (_) {
      abandoned = true;
      client.close(force: true);
      rethrow;
    }
  }

  @override
  Stream<Object?> get events => _socket;

  @override
  Future<void> send(Uint8List frame) =>
      _socket.addStream(Stream<Uint8List>.value(frame));

  @override
  Future<void> close() async {
    try {
      await _socket.close().timeout(const Duration(seconds: 1));
    } finally {
      _client.close(force: true);
    }
  }
}

/// Dart's WebSocket.connect otherwise follows HTTP redirects on the upgrade.
class _NoRedirectClient implements HttpClient {
  const _NoRedirectClient(this.client);

  final HttpClient client;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      (await client.openUrl(method, url))..followRedirects = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
