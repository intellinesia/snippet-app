import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api.dart';
import '../chat/unsend.dart';
import '../models.dart';
import '../plain_error.dart';
import '../swr.dart';
import '../app_activity.dart';

/// Cursor-backed state for one coordination thread. The daemon remains the
/// source of truth; this class only owns paging, deduplication, and send state.
class CoordinationThreadState extends ChangeNotifier {
  CoordinationThreadState({
    required this.client,
    required this.threadId,
    this.refreshInterval = const Duration(seconds: 45),
  });

  final Duration refreshInterval;

  final DaemonClient client;
  final String threadId;
  final List<CoordinationEvent> events = [];
  StreamSubscription<dynamic>? _coordinationSubscription;
  Timer? _refreshTimer;

  /// Attach to persisted coordination events. Reconnect callers should invoke
  /// [refresh] first, then call this method so replay closes any missed range.
  void attachLive() {
    _coordinationSubscription?.cancel();
    _refreshTimer?.cancel();
    _refreshTimer =
        ActivityPoll(refreshInterval, (_) => unawaited(refresh()));
    _coordinationSubscription = client.deviceEvents.stream.listen((frame) {
      if (frame['kind'] == DeviceEventHub.reconnected) {
        unawaited(refresh());
        return;
      }
      final unsent = MessageUnsentFrame.parse(frame);
      if (unsent != null) {
        if (unsent.concerns(threadId)) markUnsent(unsent.eventId);
        return;
      }
      if (frame['kind'] != 'coordination_event') return;
      try {
        final raw = frame['event'] as Map<String, dynamic>;
        // A delivery receipt reuses the message's id but carries no words.
        if (raw['payload'] is! Map) return;
        final event = CoordinationEvent.fromJson(raw);
        if (event.threadId != threadId) return;
        _merge([event], advanceReplayCursor: false);
        notifyListeners();
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _coordinationSubscription?.cancel();
    super.dispose();
  }

  bool loading = false;
  bool sending = false;
  String? error;

  int _replayCursor = 0;
  int get cursor => _replayCursor;
  final Set<String> _unsentIds = {};

  /// Events to draw: unsent messages keep their place in [events] (and the
  /// replay cursor) but are never shown.
  List<CoordinationEvent> get visibleEvents =>
      List.unmodifiable(withoutUnsent(events, _unsentIds));

  /// Hides [eventId] now, ahead of the reload that brings its redacted copy.
  void markUnsent(String eventId) {
    if (!_unsentIds.add(eventId)) return;
    notifyListeners();
  }

  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    error = null;
    try {
      const pageSize = 100;
      while (true) {
        final incoming = await client.coordinationEvents(threadId,
            afterSequence: _replayCursor, limit: pageSize);
        if (incoming.isEmpty) break;
        _merge(incoming, advanceReplayCursor: true);
        if (incoming.length < pageSize) break;
      }
      notifyListeners();
    } catch (e) {
      error = thrownText(e);
    } finally {
      loading = false;
    }
  }

  Future<CoordinationEvent?> send({
    required String actorKind,
    required String actorId,
    required String body,
    String? idempotencyKey,
    List<String> to = const [],
    List<MessageAttachment> attachments = const [],
  }) async {
    if (sending || (body.trim().isEmpty && attachments.isEmpty)) return null;
    sending = true;
    error = null;
    try {
      final event = await client.postCoordinationMessage(threadId,
          actorKind: actorKind,
          actorId: actorId,
          body: body,
          idempotencyKey: idempotencyKey,
          to: to,
          attachments: attachments);
      _merge([event], advanceReplayCursor: false);
      notifyListeners();
      return event;
    } catch (e) {
      error = thrownText(e);
      return null;
    } finally {
      sending = false;
    }
  }

  void _merge(Iterable<CoordinationEvent> incoming,
      {required bool advanceReplayCursor}) {
    final byId = <String, CoordinationEvent>{
      for (final event in events) event.eventId: event,
    };
    for (final event in incoming) {
      byId[event.eventId] = event;
      if (advanceReplayCursor && event.sequence > _replayCursor) {
        _replayCursor = event.sequence;
      }
    }
    events
      ..clear()
      ..addAll(byId.values.toList()
        ..sort((a, b) => a.sequence.compareTo(b.sequence)));
  }
}
