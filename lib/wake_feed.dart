import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';
import 'swr.dart' show DeviceEventHub;
import 'wake_models.dart';

/// Every wake on one machine, kept current from its device events.
class WakeFeed extends ChangeNotifier {
  WakeFeed(this.client) {
    _events = client.deviceEvents.stream.listen((event) {
      final kind = event['kind'];
      if (kind == 'recurring' || kind == DeviceEventHub.reconnected) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 150), refresh);
      }
    });
    unawaited(refresh());
  }

  final DaemonClient client;
  StreamSubscription<Map<String, dynamic>>? _events;
  Timer? _debounce;
  int _gen = 0;
  bool _disposed = false;

  @protected
  bool get closed => _disposed;

  /// Null until the first load; the last good answer after a failed one.
  WakeBook? book;

  /// Null until the first load.
  List<CoordinationAgent>? agents;
  Object? error;

  Map<String, String> _sessionTitles = const {};

  /// One-offs seen on the last load, so one that leaves the list can still
  /// be shown as fired or cancelled.
  Map<String, WakeEntry> _pendingOnce = const {};
  final Map<String, WakeEntry> _gone = {};
  final Set<String> _cancelling = {};

  static int get _now => wakeClock().millisecondsSinceEpoch ~/ 1000;

  List<WakeEntry> get entries => book == null
      ? const []
      : WakeEntry.list(book!, now: _now, gone: _gone.values);

  Future<void> refresh() async {
    if (_disposed) return;
    final gen = ++_gen;
    try {
      final wakes = await client.wakeBook();
      final all = await client
          .coordinationAgents()
          .catchError((_) => <CoordinationAgent>[]);
      final needTitles = wakes.every.any((w) => w.ownerKind == 'session') ||
          wakes.once.any((w) => w.ownerKind == 'session');
      var titles = const <String, String>{};
      if (needTitles) {
        final sessions =
            await client.sessions().catchError((_) => <SessionInfo>[]);
        titles = {
          for (final s in sessions)
            if (s.title.trim().isNotEmpty) s.id: s.title.trim()
        };
      }
      if (gen != _gen || _disposed) return;
      _track(wakes);
      book = wakes;
      agents = all;
      _sessionTitles = titles;
      error = null;
    } catch (e) {
      if (gen != _gen || _disposed) return;
      error = e;
    }
    notifyListeners();
  }

  void _track(WakeBook wakes) {
    final now = _now;
    final once = {
      for (final w in wakes.once) w.id: WakeEntry.once(w, now: now)
    };
    for (final e in _pendingOnce.values) {
      if (once.containsKey(e.id) || _gone.containsKey(e.id)) continue;
      // Gone before its time means someone cancelled it; after, it fired.
      final due = e.nextAt;
      _gone[e.id] = e.withStatus(
          _cancelling.contains(e.id) || (due != null && due > now)
              ? WakeStatus.cancelled
              : WakeStatus.fired);
    }
    _pendingOnce = once;
  }

  String ownerName(String owner) {
    if (owner == 'lead') return 'Lead';
    final title = _sessionTitles[owner];
    if (title != null) return title;
    for (final a in agents ?? const <CoordinationAgent>[]) {
      if (a.id == owner) return a.humanName;
    }
    // Ids are lowercase; a bare id still reads as a name.
    return owner.isEmpty ? owner : owner[0].toUpperCase() + owner.substring(1);
  }

  /// Both changes throw what the daemon said, after the list is current.
  Future<void> setEnabled(String id, bool on) =>
      _change(() => client.patchWake(id, {'enabled': on}));

  Future<void> cancel(WakeEntry e) => _change(() async {
        if (e.type == WakeType.once) _cancelling.add(e.id);
        try {
          await client.deleteWake(e.id);
        } catch (_) {
          _cancelling.remove(e.id);
          rethrow;
        }
      });

  Future<void> _change(Future<void> Function() send) async {
    try {
      await send();
    } finally {
      unawaited(refresh());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _events?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
