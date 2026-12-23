import '../../wake_feed.dart';
import '../../wake_models.dart';
import '../desk_list_model.dart' show deskDate;

const wakeFilters = [
  (null, 'All'),
  (WakeType.once, 'Once'),
  (WakeType.every, 'Repeating'),
  (WakeType.watch, 'Watching'),
];

typedef WakeSection = ({String label, List<WakeEntry> wakes});

/// Tells wakes of every kind apart.
String wakeKey(WakeEntry e) =>
    '${e.type.name}-${e.id.isEmpty ? '${e.owner}-${e.wakeName ?? ''}' : e.id}';

/// Wakes under the day they next fire, then watches, paused ones, and
/// one-offs that went while the list was open. Keeps the given order.
List<WakeSection> wakeSections(Iterable<WakeEntry> wakes, DateTime now) {
  final today = DateTime.utc(now.year, now.month, now.day);
  final secs = now.millisecondsSinceEpoch ~/ 1000;
  (int, String) place(WakeEntry e) {
    if (e.status == WakeStatus.paused) return (100003, 'Paused');
    if (!e.status.live) return (100004, 'Finished');
    if (e.type == WakeType.watch) return (100002, 'Watching');
    final next = e.nextAt;
    if (next == null) return (100001, 'Not scheduled');
    if (next < secs) return (-1, 'Due now');
    final t = DateTime.fromMillisecondsSinceEpoch(next * 1000);
    // Calendar days in UTC, so a clock change never makes a day 23 hours long.
    final days = DateTime.utc(t.year, t.month, t.day).difference(today).inDays;
    return (
      days,
      switch (days) {
        0 => 'Later today',
        1 => 'Tomorrow',
        _ => deskDate(t, now),
      }
    );
  }

  final found = <(int, String), List<WakeEntry>>{};
  for (final e in wakes) {
    (found[place(e)] ??= []).add(e);
  }
  final order = found.keys.toList()..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final k in order) (label: k.$2, wakes: found[k]!)];
}

/// What the desktop Wakes list and its reader share.
class WakesModel extends WakeFeed {
  WakesModel(super.client);

  String query = '';
  WakeType? filter;
  String? _picked;

  void search(String text) {
    query = text;
    notifyListeners();
  }

  void pick(WakeType? type) {
    filter = type;
    notifyListeners();
  }

  void select(String key) {
    _picked = key;
    notifyListeners();
  }

  List<WakeSection> get sections {
    final q = query.trim().toLowerCase();
    return wakeSections([
      for (final e in entries)
        if ((filter == null || e.type == filter) &&
            (q.isEmpty ||
                '${wakeTitle(e, ownerName(e.owner))} ${ownerName(e.owner)} ${e.detail}'
                    .toLowerCase()
                    .contains(q)))
          e
    ], wakeClock());
  }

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
