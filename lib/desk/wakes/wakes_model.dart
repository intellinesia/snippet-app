import '../../models.dart' show AgentWatch, SessionInfo;
import '../../wake_feed.dart';
import '../../wake_models.dart';

typedef WakeSection = ({String label, List<WakeEntry> wakes});

/// Tells wakes of every kind apart.
String wakeKey(WakeEntry e) =>
    '${e.type.name}-${e.id.isEmpty ? '${e.owner}-${e.wakeName ?? ''}' : e.id}';

/// Failed wakes first, then today's and later ones, watches, paused ones, and
/// one-offs that went while the list was open. Keeps the given order.
List<WakeSection> wakeSections(Iterable<WakeEntry> wakes, DateTime now,
    {bool Function(WakeEntry e)? running}) {
  final tomorrow =
      DateTime(now.year, now.month, now.day + 1).millisecondsSinceEpoch ~/ 1000;
  (int, String) place(WakeEntry e) {
    if (running?.call(e) ?? false) return (1, 'Today');
    if (e.status == WakeStatus.paused) return (5, 'Paused');
    if (!e.status.live) return (6, 'Finished');
    if (e.status == WakeStatus.failed) return (0, 'Failed');
    if (e.type == WakeType.watch) return (4, 'Watching');
    final next = e.nextAt;
    if (next == null) return (3, 'Not scheduled');
    return next < tomorrow ? (1, 'Today') : (2, 'Later');
  }

  final found = <(int, String), List<WakeEntry>>{};
  for (final e in wakes) {
    (found[place(e)] ??= []).add(e);
  }
  final order = found.keys.toList()..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final k in order) (label: k.$2, wakes: found[k]!)];
}

/// How often a wake runs, short enough for its row.
String wakeRhythm(WakeEntry e, AgentWatch? watch) => switch (e.type) {
      WakeType.once => 'Once',
      WakeType.watch when watch?.mode == 'stream' => 'All the time',
      WakeType.watch => 'Every ${watch?.intervalMinutes ?? 5} min',
      WakeType.every => e.detail.split(' at ').first,
    };

/// What the desktop Wakes list and its reader share.
class WakesModel extends WakeFeed {
  WakesModel(super.client);

  String? _picked;
  List<WakeRun> _runs = const [];
  Map<String, SessionInfo> _sessions = const {};

  /// Sessions of one-offs, which the service drops once they have fired.
  final _onceSessions = <String, String>{};

  /// Set to put the keyboard on the selected row; the list clears it.
  bool focusRow = false;

  @override
  Future<void> refresh() async {
    await super.refresh();
    final b = book;
    if (closed || b == null || error != null) return;
    for (final w in b.once) {
      if (w.sessionId.isNotEmpty) _onceSessions[w.id] = w.sessionId;
    }
    final (runs, sessions) = await (
      client.wakeRuns(limit: 100).then<List<WakeRun>?>((v) => v,
          onError: (_) => null),
      client.sessions().then<List<SessionInfo>?>((v) => v,
          onError: (_) => null),
    ).wait;
    if (closed) return;
    if (runs != null) _runs = runs;
    if (sessions != null) _sessions = {for (final s in sessions) s.id: s};
    notifyListeners();
  }

  /// Redraws ages and wakes that have come due.
  void tick() => notifyListeners();

  void select(String key) {
    _picked = key;
    notifyListeners();
  }

  void focusSelected() {
    focusRow = true;
    notifyListeners();
  }

  AgentWatch? watch(WakeEntry e) => e.type != WakeType.watch
      ? null
      : book?.watches.where((w) => w.id == e.id).firstOrNull;

  /// Its newest run.
  WakeRun? lastRun(WakeEntry e) {
    final job = schedule(e)?.jobId ?? e.id;
    return job.isEmpty ? null : _runs.where((r) => r.jobId == job).firstOrNull;
  }

  /// The run going on now. A run left open by a crash does not count: its
  /// session has to be working too.
  WakeRun? running(WakeEntry e) {
    final r = lastRun(e);
    return r != null &&
            r.finishedAt == null &&
            const {'running', 'started', 'fired'}.contains(r.status) &&
            (_sessions[r.sessionId]?.isWorking ?? false)
        ? r
        : null;
  }

  /// The session its last run used, if one is known.
  String? session(WakeEntry e) {
    final id = lastRun(e)?.sessionId ??
        schedule(e)?.sessionId ??
        _onceSessions[e.id] ??
        '';
    return id.isEmpty ? null : id;
  }

  String sessionTitle(String id) => _sessions[id]?.title ?? '';

  List<WakeSection> get sections =>
      wakeSections(entries, wakeClock(), running: (e) => running(e) != null);

  List<WakeEntry> get order => [for (final s in sections) ...s.wakes];

  /// The picked wake, or the first in the list.
  WakeEntry? get selected {
    for (final e in entries) {
      if (wakeKey(e) == _picked) return e;
    }
    return order.firstOrNull;
  }

  /// The wake due nearest [at] in a session, or its next one. The service
  /// may set it a second or two off the time the session worked out.
  WakeEntry? forSession(String session, int at) {
    final b = book;
    if (b == null) return null;
    final ids = {
      for (final w in b.once)
        if (w.sessionId == session) w.id,
      for (final w in b.every)
        if (w.sessionId == session) w.id,
    };
    final found = [
      for (final e in entries)
        if (ids.contains(e.id) && e.status.live) e
    ]..sort((a, b) => (a.nextAt ?? 1 << 50).compareTo(b.nextAt ?? 1 << 50));
    if (at <= 0) return found.firstOrNull;
    int off(WakeEntry e) => ((e.nextAt ?? 1 << 50) - at).abs();
    return found.fold<WakeEntry?>(
        null, (best, e) => best == null || off(e) < off(best) ? e : best);
  }

  WakeEntry? neighbour(int by) {
    final now = selected;
    final all = order;
    if (now == null) return null;
    final at = all.indexWhere((e) => wakeKey(e) == wakeKey(now));
    final to = at + by;
    return at < 0 || to < 0 || to >= all.length ? null : all[to];
  }

  WakeSchedule? schedule(WakeEntry e) => e.type != WakeType.every
      ? null
      : book?.every
          .where(
              (w) => w.id == e.id && w.owner == e.owner && w.name == e.wakeName)
          .firstOrNull;
}
