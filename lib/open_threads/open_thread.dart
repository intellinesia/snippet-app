import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../models.dart' show CoordinationEvent;
import '../plain_error.dart';

/// A loose end the daemon tracks: something a user message left open with an
/// agent. The daemon owns the state machine; the client only renders
/// [allowed].
class OpenThread {
  const OpenThread({
    required this.id,
    required this.owner,
    required this.title,
    required this.state,
    required this.version,
    required this.cycle,
    this.originMessage,
    this.threadId,
    this.phase = '',
    this.nextCheckAt,
    this.notBefore,
    this.checks = 0,
    this.chases = 0,
    this.taskId,
    this.taskStatus,
    this.taskBlocker,
    this.snoozes = 0,
    this.askedMessage,
    this.askedThread,
    this.chaseDueAt,
    this.actionRequested = false,
    this.settledVia,
    this.settledLink,
    this.queuedAt,
    this.askedAt,
    this.replyMessage,
    this.parkReason,
    this.nextAttemptAt,
    this.allowed = const [],
  });

  final String id;
  final String owner;
  final String title;
  final String? originMessage;
  final String? threadId;

  /// `open|tasked|asked|done|dropped|dormant`.
  final String state;
  final String phase;
  final String? nextCheckAt;
  // These are absent on older daemons. Neither is a retry/watchdog time.
  final DateTime? notBefore;
  final int checks;
  final int chases;
  final String? taskId;
  final String? taskStatus;
  final String? taskBlocker;
  final int version;
  final int cycle;
  final int snoozes;
  final String? askedMessage;
  final String? askedThread;
  final String? chaseDueAt;
  final bool actionRequested;
  final String? settledVia;
  final String? settledLink;
  final String? queuedAt;
  final String? askedAt;
  final String? replyMessage;
  final String? parkReason;
  final String? nextAttemptAt;
  final List<String> allowed;

  bool can(String action) => allowed.contains(action);

  /// Older daemons may omit the question destination. The original thread is
  /// only a fallback for the destination, never for the question's event ID.
  String? get questionThread => askedThread ?? threadId;

  bool isCurrentChase(ChaseItem item, String eventId, String thread) =>
      state == 'asked' &&
      version == item.version &&
      cycle == item.cycle &&
      askedMessage == eventId &&
      (askedThread == null || askedThread == thread);

  bool get closed =>
      state == 'dropped' || state == 'dormant' || state == 'done';

  /// Compatibility time used by older daemons and by the Later receipt.
  DateTime? get nextTime =>
      DateTime.tryParse((state == 'asked' ? chaseDueAt : nextCheckAt) ?? '')
          ?.toLocal();

  static String? _s(Object? v) {
    final s = v is String ? v.trim() : '';
    return s.isEmpty ? null : s;
  }

  static int _i(Object? v) => v is num ? v.toInt() : 0;

  factory OpenThread.fromJson(Map<String, dynamic> j) => OpenThread(
        id: j['id'] as String? ?? '',
        owner: j['owner'] as String? ?? '',
        title: j['title'] as String? ?? '',
        originMessage: _s(j['origin_message']),
        threadId: _s(j['thread_id']),
        state: j['state'] as String? ?? 'open',
        phase: j['phase'] as String? ?? '',
        nextCheckAt: _s(j['next_check_at']),
        notBefore: DateTime.tryParse(_s(j['not_before']) ?? '')?.toLocal(),
        checks: _i(j['checks']),
        chases: _i(j['chases']),
        taskId: _s(j['task_id']),
        taskStatus: _s(j['task_status']),
        taskBlocker: _s(j['task_blocker']),
        version: _i(j['version']),
        cycle: _i(j['cycle']),
        snoozes: _i(j['snoozes']),
        askedMessage: _s(j['asked_message']),
        askedThread: _s(j['asked_thread']),
        chaseDueAt: _s(j['chase_due_at']),
        actionRequested: j['action_requested'] == true,
        settledVia: _s(j['settled_via']),
        settledLink: _s(j['settled_link']),
        queuedAt: _s(j['queued_at']),
        askedAt: _s(j['asked_at']),
        replyMessage: _s(j['reply_message']),
        parkReason: _s(j['park_reason']),
        nextAttemptAt: _s(j['next_attempt_at']),
        allowed: [
          for (final a in (j['allowed'] as List? ?? const []))
            if (a is String) a
        ],
      );
}

class OpenThreadCounts {
  const OpenThreadCounts({this.open = 0, this.asked = 0});
  final int open;
  final int asked;
  int get total => open + asked;
}

class OpenThreadPage {
  const OpenThreadPage(
      {required this.items,
      this.nextCursor,
      this.counts = const OpenThreadCounts()});

  final List<OpenThread> items;
  final String? nextCursor;
  final OpenThreadCounts counts;

  factory OpenThreadPage.fromJson(Map<String, dynamic> j) {
    final c = j['counts'];
    final cursor = j['next_cursor'];
    return OpenThreadPage(
      items: [
        for (final i in (j['items'] as List? ?? const []))
          if (i is Map) OpenThread.fromJson(Map<String, dynamic>.from(i))
      ],
      nextCursor: cursor is String && cursor.isNotEmpty ? cursor : null,
      counts: c is Map
          ? OpenThreadCounts(
              open: OpenThread._i(c['open']), asked: OpenThread._i(c['asked']))
          : const OpenThreadCounts(),
    );
  }
}

/// A 409: the item moved on since it was shown. [item] is the current record.
class OpenThreadConflict implements Exception, PlainlySaid {
  const OpenThreadConflict(this.message, this.item);
  final String message;
  final OpenThread? item;

  @override
  String toString() => message;
}

/// A 400 or other refusal from tracking; [owners] lists the candidates when
/// the message was ambiguous.
class OpenThreadError implements Exception, PlainlySaid {
  const OpenThreadError(this.status, this.message, {this.owners = const []});
  final int status;
  final String message;
  final List<String> owners;

  bool get ambiguous => owners.isNotEmpty;

  @override
  String toString() => message;

  /// Reads "message_id is ambiguous; pass owner from [a, b]".
  static List<String> ownersIn(String message) {
    if (!message.contains('ambiguous')) return const [];
    final m = RegExp(r'\[([^\]]*)\]').firstMatch(message);
    if (m == null) return const [];
    return [
      for (final p in m.group(1)!.split(','))
        if (p.trim().replaceAll(RegExp('["\']'), '').isNotEmpty)
          p.trim().replaceAll(RegExp('["\']'), '')
    ];
  }
}

/// The JSON body for `POST /loose-ends/{id}`. A list action sends only
/// version and cycle; a card tap also names the chase post it came from.
Map<String, dynamic> decideBody(
  String action, {
  required int version,
  required int cycle,
  required String requestKey,
  String? askedMessage,
  String? threadId,
  int? postedVersion,
  String? until,
  String? title,
  String? detail,
  String? reason,
}) {
  final card = askedMessage != null;
  return {
    'action': action,
    'version': version,
    'cycle': cycle,
    'request_key': requestKey,
    'source': card ? 'card' : 'list',
    if (card) 'asked_message': askedMessage,
    if (card && threadId != null) 'thread_id': threadId,
    if (card && postedVersion != null) 'posted_version': postedVersion,
    if (until != null) 'until': until,
    if (title != null) 'title': title,
    if (detail != null) 'detail': detail,
    if (reason != null) 'reason': reason,
  };
}

Map<String, dynamic> trackBody(String messageId,
        {String? title, String? owner, String? requestKey}) =>
    {
      'message_id': messageId,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (owner != null && owner.isNotEmpty) 'owner': owner,
      if (requestKey != null) 'request_key': requestKey,
    };

final _keyRng = math.Random.secure();

/// A fresh idempotency key; reuse it only to retry the same decision.
String newRequestKey() {
  final bits = List.generate(
      4, (_) => _keyRng.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'));
  return 'ot-${bits.join()}';
}

/// One item of a chase post.
class ChaseItem {
  const ChaseItem({
    required this.id,
    required this.cycle,
    required this.version,
    required this.title,
    this.originMessage,
    this.threadId,
  });
  final String id;
  final int cycle;
  final int version;
  final String title;
  final String? originMessage;
  final String? threadId;
}

/// The items of a chase post, or null for any other event.
List<ChaseItem>? chaseItems(CoordinationEvent e) {
  final ot = e.payload['open_threads'];
  if (ot is! Map || ot['v'] != 1) return null;
  final items = ot['items'];
  if (items is! List) return null;
  final out = [
    for (final i in items)
      if (i is Map && '${i['id'] ?? ''}'.isNotEmpty)
        ChaseItem(
          id: '${i['id']}',
          cycle: OpenThread._i(i['cycle']),
          version: OpenThread._i(i['version']),
          title: '${i['title'] ?? ''}'.trim(),
          originMessage: OpenThread._s(i['origin_message']),
          threadId: OpenThread._s(i['thread_id']),
        )
  ];
  return out.isEmpty ? null : out;
}

/// True when the outcome of a request is unknown, so the same request key
/// must be sent again; any other failure settles the decision.
bool isTransientFailure(Object e) =>
    e is TimeoutException || e is SocketException || e is http.ClientException;

/// One idempotency key per pending decision, kept until it settles and
/// reused when the same decision is retried after a timeout.
class RequestKeys {
  final _live = <String, (String, String)>{};

  String take(String id, String signature) {
    final held = _live[id];
    if (held != null && held.$1 == signature) return held.$2;
    final key = newRequestKey();
    _live[id] = (signature, key);
    return key;
  }

  /// Goes on with a key from before a restart.
  void resume(String id, String signature, String key) =>
      _live[id] = (signature, key);

  void settle(String id, {String? key}) {
    if (key == null || _live[id]?.$2 == key) _live.remove(id);
  }

  /// The unsettled send in [id]: what it carried, and its key.
  (String, String)? held(String id) => _live[id];

  bool holds(String id) => _live.containsKey(id);
}
