import 'package:flutter_test/flutter_test.dart' show addTearDown;
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_wake_panel.dart';
import 'package:snippet/wake_models.dart';

final _frozen = DateTime(2026, 10, 31, 10);
final nowSecs = _frozen.millisecondsSinceEpoch ~/ 1000;

void freezeWakeClock() {
  wakeClock = () => _frozen;
  addTearDown(() => wakeClock = DateTime.now);
}

Map<String, dynamic> wakeJson({
  String owner = 'scout',
  String? name,
  bool enabled = true,
  String? lastError,
}) =>
    {
      'owner': owner,
      'name': name,
      'owner_kind': 'agent',
      'job_id': name == null ? 'wake-$owner' : 'wake-$owner-$name',
      'session_id': 'inbox-$owner',
      'title': 'Wake Scout',
      'brief': 'Check the revenue pipeline and flag anything stalled.',
      'schedule': 'weekdays 09:00',
      'schedule_text': 'Weekdays at 09:00',
      'enabled': enabled,
      'quiet_hours': {'start': '22:00', 'end': '07:00'},
      'utc_offset_minutes': 60,
      'report': {
        'to': 'lead',
        'task_id': null,
        'only_on_change': true
      },
      'set_by': 'user',
      'max_runs_per_day': 24,
      'runs_last_day': 1,
      'next_run_at': nowSecs + 5400,
      'last_run_at': nowSecs - 7200,
      'last_status': lastError == null ? 'ok' : 'failed',
      'last_result': 'Two deals stalled; nothing else changed.',
      'last_error': lastError,
      'queued': false,
      'created_at': nowSecs - 86400,
      'updated_at': nowSecs - 3600,
    };

Map<String, dynamic> keepWarmJson({
  bool enabled = true,
  String? skipped,
  String? provider,
  String owner = 'scout',
  String ownerKind = 'agent',
  String sessionId = 'inbox-scout',
}) =>
    {
      'owner': owner,
      'owner_kind': ownerKind,
      'session_id': sessionId,
      'enabled': enabled,
      'interval_minutes': 4,
      'max_idle_hours': 2,
      'set_by': 'user',
      'updated_at': nowSecs,
      'last_warm_at': null,
      'last_cache_read_tokens': null,
      'last_cache_creation_tokens': null,
      'skipped_reason': skipped,
      'provider_reason': provider,
      'warms': 0,
    };

List<WakeRun> sampleRuns() => [
      WakeRun.fromJson({
        'id': 12,
        'job_id': 'wake-scout',
        'owner': 'scout',
        'session_id': 'inbox-scout',
        'fired_at': nowSecs - 7200,
        'finished_at': nowSecs - 7100,
        'status': 'ok',
        'summary': 'Two deals stalled',
        'reported_to': 'lead',
      }),
      WakeRun.fromJson({
        'id': 11,
        'job_id': 'wake-scout',
        'owner': 'scout',
        'session_id': 'inbox-scout',
        'fired_at': nowSecs - 93600,
        'status': 'failed',
        'summary': 'Session was busy',
      }),
    ];

class FakeWakeClient extends DaemonClient {
  FakeWakeClient({
    this.wakeState,
    this.warmState,
    this.runs,
  }) : super('https://daemon.invalid', 'test');

  WakeSchedule? wakeState;

  /// Named wakes beside [wakeState], keyed by name.
  final named = <String, WakeSchedule>{};
  List<GroupSummary> groupList = const [];
  final clearedNames = <String?>[];
  List<SessionInfo> sessionList = const [];

  @override
  Future<List<GroupSummary>> groups() async => groupList;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      sessionList;

  KeepWarmEntry? warmState;
  List<WakeRun>? runs;
  List<AgentWatch> watchList = const [];
  final puts = <Map<String, dynamic>>[];
  final warmPuts = <Map<String, dynamic>>[];
  final contexts = <int?>[];
  bool cleared = false;

  @override
  Future<WakeSchedule?> wake(String owner, {String? name}) async =>
      name == null ? wakeState : named[name];

  @override
  Future<WakeBook> wakeBook({String? owner, String? kind}) async => WakeBook(
      [if (wakeState != null) wakeState!, ...named.values],
      const [],
      watchList,
      const WakeLimits());

  @override
  Future<WakeList> wakes() async => WakeList(
      [if (wakeState != null) wakeState!, ...named.values], const WakeLimits());

  @override
  Future<List<WakeRun>> wakeRuns({String? owner, int limit = 10}) async =>
      runs ?? const [];

  @override
  Future<List<AgentWatch>> agentWatches(String agentId) async => watchList;

  @override
  Future<KeepWarmEntry?> keepWarmFor(String owner) async => warmState;

  @override
  Future<KeepWarmList> keepWarm() async =>
      KeepWarmList([if (warmState != null) warmState!], const KeepWarmLimits(),
          calls7d: 0);

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson(
            {'id': 'scout', 'display_name': 'Revenue Scout'}),
      ];

  @override
  Future<WakeSchedule> setWake(String owner, Map<String, dynamic> body) async {
    puts.add(body);
    final name = body['name'] as String?;
    final merged = wakeJson(owner: owner, name: name);
    if (body['schedule'] is String) merged['schedule'] = body['schedule'];
    if (body['schedule'] is String) merged['schedule_text'] = body['schedule'];
    if (body['enabled'] is bool) merged['enabled'] = body['enabled'];
    if (body['report'] is Map) merged['report'] = body['report'];
    final wake = WakeSchedule.fromJson(merged);
    if (name != null) return named[name] = wake;
    return wakeState = wake;
  }

  @override
  Future<void> clearWake(String owner, {String? name}) async {
    cleared = true;
    clearedNames.add(name);
    if (name == null) {
      wakeState = null;
    } else {
      named.remove(name);
    }
  }

  final deletedIds = <String>[];

  @override
  Future<void> deleteWake(String id) async {
    deletedIds.add(id);
    if (wakeState?.id == id) wakeState = null;
    named.removeWhere((_, w) => w.id == id);
  }

  @override
  Future<KeepWarmEntry> setKeepWarm(String owner,
      {required bool enabled, int? intervalMinutes, int? maxIdleHours}) async {
    warmPuts.add({
      'enabled': enabled,
      'interval_minutes': intervalMinutes,
      'max_idle_hours': maxIdleHours,
    });
    return warmState = KeepWarmEntry.fromJson(keepWarmJson(enabled: enabled));
  }

  @override
  Future<List<TaskItem>> recentTasks(
          {required String status, required int limit}) async =>
      (await tasks())
          .where((t) => t.status.wire == status)
          .take(limit)
          .toList();

  @override
  Future<List<TaskItem>> tasks({
    String? status,
    String? agentId,
    int? limit,
  }) async =>
      [
        TaskItem.fromJson({
          'id': '63f9ce5c-9728-4364-9eb0-349c4e889ea9',
          'title': 'Secure Access walkthrough v6',
          'status': 'in_progress',
        }),
        TaskItem.fromJson({
          'id': '9c2f52a7-4aed-4533-ab43-47c44057099f',
          'title': 'De-slop Secure Access policy checker blog',
          'status': 'done',
        }),
      ];

  @override
  Future<void> setAgentContext(String agentId, int? tokens) async {
    contexts.add(tokens);
  }
}
