// Wake schedules, one-offs and watches (one /wakes resource) and their runs,
// as the daemon reports them.

import 'models.dart' show AgentWatch;
import 'clock.dart';

int? _int(dynamic v) => v is num ? v.toInt() : null;
String? _str(dynamic v) {
  final s = v is String ? v.trim() : '';
  return s.isEmpty ? null : s;
}

class WakeQuietHours {
  final String start;
  final String end;
  const WakeQuietHours(this.start, this.end);

  static WakeQuietHours? parse(dynamic raw) {
    if (raw is! Map) return null;
    final s = _str(raw['start']);
    final e = _str(raw['end']);
    return s == null || e == null ? null : WakeQuietHours(s, e);
  }

  String get label => '$start to $end';
}

/// Where a wake's result is sent: lead, user, task_room, group or none.
class WakeReport {
  final String to;
  final String? taskId;
  final String? group;
  final bool onlyOnChange;
  const WakeReport(
      {this.to = 'lead', this.taskId, this.group, this.onlyOnChange = true});

  factory WakeReport.fromJson(dynamic j) => j is Map
      ? WakeReport(
          to: _str(j['to']) ?? 'lead',
          taskId: _str(j['task_id']),
          group: _str(j['group']),
          onlyOnChange: j['only_on_change'] as bool? ?? true)
      : const WakeReport();

  Map<String, dynamic> toJson() => {
        'to': to,
        'task_id': taskId,
        if (group != null) 'group': group,
        'only_on_change': onlyOnChange
      };

  static String labelFor(String to) => switch (to) {
        'lead' => 'Lead',
        'user' => 'You',
        'task_room' => 'Task room',
        'group' => 'Group',
        'none' => 'Nobody',
        _ => to,
      };

  String get label => labelFor(to);
}

class WakeSchedule {
  /// The wake's id in /wakes/{id}.
  final String id;
  final String owner;

  /// Tells one owner's wakes apart; null is the owner's default wake.
  final String? name;
  final String ownerKind;
  final String jobId;
  final String sessionId;
  final String title;
  final String brief;

  /// A file the daemon appends to the brief on every run.
  final String? planPath;
  final String schedule;
  final String scheduleText;
  final bool enabled;
  final WakeQuietHours? quietHours;
  final int? utcOffsetMinutes;
  final WakeReport report;
  final String setBy;
  final int maxRunsPerDay;
  final int runsLastDay;
  final int nextRunAt;
  final int? lastRunAt;
  final String? lastStatus;
  final String? lastResult;
  final String? lastError;
  final bool queued;

  WakeSchedule.fromJson(Map<String, dynamic> j)
      : id = _str(j['id']) ?? _str(j['job_id']) ?? '',
        owner = j['owner'] as String? ?? '',
        name = _str(j['name']),
        ownerKind = j['owner_kind'] as String? ?? 'agent',
        jobId = j['job_id'] as String? ?? '',
        sessionId = j['session_id'] as String? ?? '',
        title = j['title'] as String? ?? '',
        brief = j['brief'] as String? ?? '',
        planPath = _str(j['plan_path']),
        schedule = j['schedule'] is String ? j['schedule'] as String : '',
        scheduleText = _str(j['schedule_text']) ??
            (j['schedule'] is String ? j['schedule'] as String : ''),
        enabled = j['enabled'] as bool? ?? true,
        quietHours = WakeQuietHours.parse(j['quiet_hours']),
        utcOffsetMinutes = _int(j['utc_offset_minutes']),
        report = WakeReport.fromJson(j['report']),
        setBy = j['set_by'] as String? ?? '',
        maxRunsPerDay = _int(j['max_runs_per_day']) ?? 0,
        runsLastDay = _int(j['runs_last_day']) ?? 0,
        nextRunAt = _int(j['next_run_at']) ?? 0,
        lastRunAt = _int(j['last_run_at']),
        lastStatus = _str(j['last_status']),
        lastResult = _str(j['last_result']),
        lastError = _str(j['last_error']),
        queued = j['queued'] as bool? ?? false;

  /// A job made by the user or a session rather than an agent's wake policy.
  bool get legacy => setBy.isEmpty;

  /// A named wake's title, else its slug as words; empty for a default wake,
  /// whose title is generated.
  String get givenName {
    final slug = name;
    if (slug == null) return '';
    if (title.trim().isNotEmpty && title.trim() != slug) return title.trim();
    final words = slug.replaceAll(RegExp(r'[-_\s]+'), ' ').trim();
    return words.isEmpty ? slug : words[0].toUpperCase() + words.substring(1);
  }

  /// The text to put back in the schedule field when editing.
  String get editableSchedule => schedule.isNotEmpty ? schedule : scheduleText;
}

class WakeLimits {
  final int minUserIntervalSecs;
  final int minAgentIntervalSecs;
  final int maxRunsPerDayUser;
  final int defaultMaxRunsPerDay;

  const WakeLimits(
      {this.minUserIntervalSecs = 900,
      this.minAgentIntervalSecs = 900,
      this.maxRunsPerDayUser = 96,
      this.defaultMaxRunsPerDay = 24});

  factory WakeLimits.fromJson(dynamic j) {
    if (j is! Map) return const WakeLimits();
    final mins = j['min_interval_secs'];
    final caps = j['max_runs_per_day'];
    return WakeLimits(
      minUserIntervalSecs: mins is Map ? _int(mins['user']) ?? 900 : 900,
      minAgentIntervalSecs: mins is Map ? _int(mins['agent']) ?? 900 : 900,
      maxRunsPerDayUser: caps is Map ? _int(caps['user']) ?? 96 : 96,
      defaultMaxRunsPerDay: _int(j['default_max_runs_per_day']) ?? 24,
    );
  }
}

class WakeList {
  final List<WakeSchedule> wakes;
  final WakeLimits limits;
  const WakeList(this.wakes, this.limits);

  factory WakeList.fromJson(Map<String, dynamic> j) => WakeList([
        for (final w in (j['wakes'] as List?) ?? const [])
          if (w is Map<String, dynamic> &&
              (w['kind'] ?? 'every') == 'every' &&
              (w['set_by'] as String? ?? '').isNotEmpty)
            WakeSchedule.fromJson(w)
      ], WakeLimits.fromJson(j['limits']));
}

/// A one-off wake: a pending follow-up. It cannot be edited, only cancelled.
class OnceWake {
  final String id;
  final String owner;
  final String ownerKind;
  final String title;
  final String note;
  final String sessionId;
  final int? dueAt;

  OnceWake.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        owner = j['owner'] as String? ?? '',
        ownerKind = j['owner_kind'] as String? ?? 'session',
        title = j['title'] as String? ?? '',
        note = j['note'] as String? ?? '',
        sessionId = j['session_id'] as String? ?? '',
        dueAt = _int(j['next_run_at']);
}

/// Everything GET /wakes returns: schedules (`every`), one-offs and watches.
class WakeBook {
  final List<WakeSchedule> every;
  final List<OnceWake> once;
  final List<AgentWatch> watches;
  final WakeLimits limits;
  const WakeBook(this.every, this.once, this.watches, this.limits);

  bool get isEmpty => every.isEmpty && once.isEmpty && watches.isEmpty;

  factory WakeBook.fromJson(Map<String, dynamic> j) {
    final every = <WakeSchedule>[];
    final once = <OnceWake>[];
    final watches = <AgentWatch>[];
    for (final w in (j['wakes'] as List?) ?? const []) {
      if (w is! Map<String, dynamic>) continue;
      switch (w['kind']) {
        case 'once':
          once.add(OnceWake.fromJson(w));
        case 'watch':
          watches.add(AgentWatch.fromJson(w));
        default:
          every.add(WakeSchedule.fromJson(w));
      }
    }
    return WakeBook(every, once, watches, WakeLimits.fromJson(j['limits']));
  }
}

/// The clock wake times are read against; tests freeze it.
DateTime Function() wakeClock = DateTime.now;

/// The one clock format for wake times: "today 09:00", "tomorrow 09:00",
/// "yesterday 09:00", "Mon 09:00" within a week either side, else "12 Dec 09:00".
String wakeTime(int unixSec, DateTime now) {
  final t = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
  final hm = wallClock(t);
  final days = DateTime(t.year, t.month, t.day)
      .difference(DateTime(now.year, now.month, now.day))
      .inDays;
  const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec'
  ];
  final day = switch (days) {
    0 => 'today',
    1 => 'tomorrow',
    -1 => 'yesterday',
    _ when days.abs() < 7 => names[t.weekday - 1],
    _ => '${t.day} ${months[t.month - 1]}',
  };
  return '$day $hm';
}

enum WakeType {
  once('Once'),
  every('Every'),
  watch('Watch');

  const WakeType(this.label);
  final String label;
}

/// What the client can honestly say about a wake from what the daemon returns.
enum WakeStatus {
  pending('Pending'),
  queued('Queued'),
  overdue('Overdue'),
  watching('Watching'),
  failed('Failed'),
  paused('Paused'),
  // One-offs leave GET /wakes once they fire or are cancelled; the list keeps
  // the ones it saw go so the change is visible.
  fired('Fired'),
  cancelled('Cancelled');

  const WakeStatus(this.label);
  final String label;

  bool get live => index <= WakeStatus.failed.index;
}

/// One row of the wake list: a one-off, a recurring wake or a watch.
class WakeEntry {
  final WakeType type;
  final String id;
  final String owner;
  final String ownerKind;
  final String title;

  /// A recurring wake's name in /wakes; null is the owner's default wake.
  final String? wakeName;

  /// The timetable, note or watch mode under the title.
  final String detail;
  final WakeStatus status;
  final int? nextAt;
  final int? lastAt;
  final String? error;
  final bool enabled;

  const WakeEntry({
    required this.type,
    required this.id,
    required this.owner,
    required this.ownerKind,
    required this.title,
    this.wakeName,
    required this.detail,
    required this.status,
    this.nextAt,
    this.lastAt,
    this.error,
    this.enabled = true,
  });

  WakeEntry withStatus(WakeStatus s) => WakeEntry(
      type: type,
      id: id,
      owner: owner,
      ownerKind: ownerKind,
      title: title,
      wakeName: wakeName,
      detail: detail,
      status: s,
      nextAt: nextAt,
      lastAt: lastAt,
      error: error,
      enabled: false);

  factory WakeEntry.every(WakeSchedule w, {required int now}) {
    final next = w.enabled && w.nextRunAt > 0 ? w.nextRunAt : null;
    final status = !w.enabled
        ? WakeStatus.paused
        : w.lastError != null
            ? WakeStatus.failed
            : w.queued
                ? WakeStatus.queued
                : next != null && next < now
                    ? WakeStatus.overdue
                    : WakeStatus.pending;
    return WakeEntry(
      type: WakeType.every,
      id: w.id,
      owner: w.owner,
      ownerKind: w.ownerKind,
      // Empty for a default wake, so the row says "Default wake".
      title: w.name == null && w.legacy ? w.title.trim() : w.givenName,
      wakeName: w.name,
      detail: w.scheduleText.isEmpty ? w.schedule : w.scheduleText,
      status: status,
      nextAt: next,
      lastAt: w.lastRunAt,
      error: w.lastError,
      enabled: w.enabled,
    );
  }

  factory WakeEntry.once(OnceWake w, {required int now}) {
    final due = w.dueAt;
    final note = w.note.trim().split('\n').first;
    return WakeEntry(
      type: WakeType.once,
      id: w.id,
      owner: w.owner,
      ownerKind: w.ownerKind,
      title: w.title.trim(),
      detail: note == w.title.trim() ? '' : note,
      status:
          due != null && due < now ? WakeStatus.overdue : WakeStatus.pending,
      nextAt: due,
    );
  }

  factory WakeEntry.watch(AgentWatch w) => WakeEntry(
        type: WakeType.watch,
        id: w.id,
        owner: w.owner,
        ownerKind: 'agent',
        title: w.name,
        detail: w.modeLabel,
        status: !w.enabled
            ? WakeStatus.paused
            : w.lastError != null
                ? WakeStatus.failed
                : WakeStatus.watching,
        nextAt: w.enabled ? w.nextRunAt : null,
        lastAt: w.lastFiredAt,
        error: w.lastError,
        enabled: w.enabled,
      );

  /// Every wake in one list: live ones by next fire time, then paused, then
  /// one-offs that went since the list was last loaded.
  static List<WakeEntry> list(WakeBook book,
      {required int now, Iterable<WakeEntry> gone = const []}) {
    final all = [
      for (final w in book.every) WakeEntry.every(w, now: now),
      for (final w in book.once) WakeEntry.once(w, now: now),
      for (final w in book.watches) WakeEntry.watch(w),
      ...gone,
    ];
    int rank(WakeEntry e) => e.status.live
        ? 0
        : e.status == WakeStatus.paused
            ? 1
            : 2;
    all.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      final an = a.nextAt, bn = b.nextAt;
      if (an != null && bn != null) return an.compareTo(bn);
      if (an != null) return -1;
      if (bn != null) return 1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return all;
  }
}

class WakeRun {
  final int id;
  final String jobId;
  final String? owner;
  final String sessionId;
  final int firedAt;
  final int? finishedAt;
  final String status;
  final String? summary;
  final String? reportedTo;

  WakeRun.fromJson(Map<String, dynamic> j)
      : id = _int(j['id']) ?? 0,
        jobId = j['job_id'] as String? ?? '',
        owner = _str(j['owner']),
        sessionId = j['session_id'] as String? ?? '',
        firedAt = _int(j['fired_at']) ?? 0,
        finishedAt = _int(j['finished_at']),
        status = j['status'] as String? ?? '',
        summary = _str(j['summary']),
        reportedTo = _str(j['reported_to']);
}

/// Smallest context ceiling the daemon accepts.
const kMinAgentContextTokens = 16000;

/// Turns a stored token count into "128k" style text.
String tokensLabel(int tokens) {
  if (tokens >= 1000000 && tokens % 100000 == 0) {
    return '${tokens / 1000000}M'.replaceAll('.0M', 'M');
  }
  if (tokens >= 1000) return '${(tokens / 1000).round()}k';
  return '$tokens';
}

/// Parses "128k", "200000" or "1m"; null when it is not a count.
int? parseTokens(String raw) {
  final t = raw.trim().toLowerCase().replaceAll(',', '').replaceAll('_', '');
  final m = RegExp(r'^(\d+(?:\.\d+)?)\s*([km]?)$').firstMatch(t);
  if (m == null) return null;
  final n = double.parse(m.group(1)!);
  final mult = switch (m.group(2)) { 'k' => 1000, 'm' => 1000000, _ => 1 };
  return (n * mult).round();
}

/// A wake with no title of its own is named for its kind.
String wakeTitle(WakeEntry e, String ownerName) => e.title.isNotEmpty
    ? e.title
    : switch (e.type) {
        WakeType.once => 'One-off wake',
        WakeType.every => 'Default wake',
        WakeType.watch => ownerName,
      };
