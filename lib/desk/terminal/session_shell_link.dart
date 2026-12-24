import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../../api.dart';

/// Which shells the service lists, by id, and whether each still runs. Null
/// when it sent no readable list.
Map<String, bool>? shellInventory(Object? shells) => shells is! List
    ? null
    : {
        for (final s in shells)
          if (s is Map && s['id'] is String) s['id'] as String: s['alive'] == true
      };

/// Reaches the shells of a session whose screen is not up.
///
/// It only listens until told to send: the daemon starts a new shell on
/// `open`, `resize` or `in` for one that has exited.
class SessionShellLink {
  SessionShellLink(this.client, this.sessionId,
      {this.onOut, this.onList, this.onChange}) {
    _connect();
  }

  final DaemonClient client;
  final String sessionId;

  /// Output of shell [id], and whether it still runs.
  final void Function(String id, Uint8List bytes, bool alive)? onOut;

  /// The shells the service has, on every connection to one that lists them.
  final void Function(Map<String, bool> alive)? onList;

  /// [attached] changed.
  final void Function()? onChange;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _retry;
  bool _ready = false;
  bool _closed = false;
  final _waiting = <String>[];

  void _connect() {
    if (_closed) return;
    try {
      final ch = client.attach(sessionId, inventory: true);
      _channel = ch;
      _sub = ch.stream.listen(_onFrame,
          onError: (_) => _again(), onDone: _again, cancelOnError: true);
    } catch (_) {
      _again();
    }
  }

  void _again() {
    if (_ready) {
      _ready = false;
      onChange?.call();
    }
    _sub?.cancel();
    _sub = null;
    _channel = null;
    if (_closed) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 2), _connect);
  }

  void _onFrame(dynamic msg) {
    final raw = switch (msg) {
      final String s => s,
      final List<int> b => utf8.decode(b, allowMalformed: true),
      _ => '',
    };
    // The same socket carries the transcript; skip it without decoding.
    Map? j;
    if (raw.contains('"wire":"term"')) {
      try {
        if (jsonDecode(raw) case final Map m when m['wire'] == 'term') j = m;
      } catch (_) {}
    }
    if (j?['op'] == 'list') {
      if (shellInventory(j!['shells']) case final alive?) onList?.call(alive);
    }
    if (!_ready) {
      _ready = true;
      _waiting.forEach(_channel!.sink.add);
      _waiting.clear();
      onChange?.call();
    }
    if (j == null || j['op'] != 'out') return;
    try {
      final data = j['data'] as String? ?? '';
      onOut?.call('${j['id'] ?? '0'}',
          data.isEmpty ? Uint8List(0) : base64Decode(data), j['alive'] == true);
    } catch (_) {}
  }

  /// Whether the session has answered on this connection. An older service does
  /// not say on it which shells still run.
  bool get attached => _ready;

  /// Tries again now.
  void retry() {
    if (_ready || _closed) return;
    _channel?.sink.close();
    _again();
    _retry?.cancel();
    _connect();
  }

  /// Typing and sizes sent while the connection is down are dropped: the shell
  /// may be a different one by the time it is back.
  void send(String op, String id, [Map<String, Object?> more = const {}]) {
    if (!_ready && const {'in', 'resize'}.contains(op)) return;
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
