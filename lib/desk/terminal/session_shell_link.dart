import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../../api.dart';

/// Reaches the shells of a session whose screen is not up.
///
/// It only listens until told to send: the daemon starts a new shell on
/// `open`, `resize` or `in` for one that has exited.
class SessionShellLink {
  SessionShellLink(this.client, this.sessionId, {this.onOut}) {
    _connect();
  }

  final DaemonClient client;
  final String sessionId;

  /// Output of shell [id], and whether it still runs.
  final void Function(String id, Uint8List bytes, bool alive)? onOut;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _retry;
  bool _ready = false;
  bool _closed = false;
  final _waiting = <String>[];

  void _connect() {
    if (_closed) return;
    try {
      final ch = client.attach(sessionId);
      _channel = ch;
      _sub = ch.stream.listen(_onFrame,
          onError: (_) => _again(), onDone: _again, cancelOnError: true);
    } catch (_) {
      _again();
    }
  }

  void _again() {
    _ready = false;
    _sub?.cancel();
    _sub = null;
    _channel = null;
    if (_closed) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 2), _connect);
  }

  void _onFrame(dynamic msg) {
    if (!_ready) {
      _ready = true;
      _waiting.forEach(_channel!.sink.add);
      _waiting.clear();
    }
    final raw = switch (msg) {
      final String s => s,
      final List<int> b => utf8.decode(b, allowMalformed: true),
      _ => '',
    };
    // The same socket carries the transcript; skip it without decoding.
    if (!raw.contains('"wire":"term"')) return;
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['wire'] != 'term' || j['op'] != 'out') return;
      final data = j['data'] as String? ?? '';
      onOut?.call('${j['id'] ?? '0'}',
          data.isEmpty ? Uint8List(0) : base64Decode(data), j['alive'] == true);
    } catch (_) {}
  }

  void send(String op, String id, [Map<String, Object?> more = const {}]) {
    final frame = jsonEncode({'wire': 'term', 'op': op, 'id': id, ...more});
    _ready ? _channel!.sink.add(frame) : _waiting.add(frame);
  }

  /// Drops the connection. The shells keep running.
  void dispose() {
    _closed = true;
    _retry?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
  }

  /// Closes one shell of [sessionId], then the connection made for it.
  static void closeShell(DaemonClient client, String sessionId, String id) {
    final link = SessionShellLink(client, sessionId)..send('close', id);
    Timer(const Duration(seconds: 15), link.dispose);
  }
}
