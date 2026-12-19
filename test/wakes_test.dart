import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_wake_panel.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/screens/wakes_screen.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'support/wake_fakes.dart';

Future<void> _pump(WidgetTester tester, Widget child,
    {bool scroll = true}) async {
  freezeWakeClock();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 1400);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: scroll
          ? SingleChildScrollView(
              padding: const EdgeInsets.all(12), child: child)
          : child,
    ),
  ));
  await tester.pumpAndSettle();
}

AgentWakePanel _panel(FakeWakeClient c) =>
    AgentWakePanel(client: c, owner: 'scout', name: 'Revenue Scout');

void phone(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Future<void> _pumpMs(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  final _controller = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => _controller.stream;
  @override
  late final WebSocketSink sink = _Sink(_controller.sink);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _Sink implements WebSocketSink {
  final StreamSink _sink;
  _Sink(this._sink);
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => _sink.close();
  @override
  Future get done => _sink.done;
}

void main() {
  group('wake panel', () {
    phone('shows schedule, next and last run, runs, reason and context',
        (tester) async {
      final c = FakeWakeClient(
        wakeState: WakeSchedule.fromJson(wakeJson()),
        runs: sampleRuns(),
      );
      await _pump(tester, _panel(c));
      expect(find.text('Wakes and reporting'), findsOneWidget);
      expect(find.text('Weekdays at 09:00'), findsOneWidget);
      final next = tester.widget<Text>(find.byKey(const ValueKey('wake-next')));
      expect(next.data, matches(RegExp(r'^(today|tomorrow) \d\d:\d\d$')));
      expect(find.text('22:00 to 07:00'), findsOneWidget);
      expect(find.text('Recent runs'), findsOneWidget);
      expect(find.byKey(const ValueKey('run-12')), findsOneWidget);
      expect(find.byKey(const ValueKey('run-11')), findsOneWidget);
      expect(find.text('Context length'), findsNothing);
    });

    phone('no schedule offers to set one', (tester) async {
      final c = FakeWakeClient();
      await _pump(tester, _panel(c));
      expect(find.text('Set schedule'), findsOneWidget);
      expect(find.textContaining('No wake schedule'), findsOneWidget);
      expect(find.text('Context length'), findsNothing);
    });

    phone('saving a new schedule sends the wake body', (tester) async {
      final c = FakeWakeClient();
      await _pump(tester, _panel(c));
      await tester.tap(find.text('Set schedule'));
      await tester.pumpAndSettle();
      // Fields run schedule, quiet from, quiet until, brief, plan file.
      await tester.enterText(find.byType(TextField).first, 'weekdays 09:00');
      await tester.enterText(find.byType(TextField).at(3), 'Check pipeline');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(c.puts, hasLength(1));
      final body = c.puts.single;
      expect(body['schedule'], 'weekdays 09:00');
      expect(body['brief'], 'Check pipeline');
      expect(body['enabled'], isTrue);
      expect(body['report'],
          {'to': 'lead', 'task_id': null, 'only_on_change': true});
      expect(find.byKey(const ValueKey('wake-schedule')), findsOneWidget);
    });

    phone('named wakes switch, save and clear by name', (tester) async {
      final c = FakeWakeClient(wakeState: WakeSchedule.fromJson(wakeJson()));
      c.named['linkedin-sync'] = WakeSchedule.fromJson({
        ...wakeJson(name: 'linkedin-sync'),
        'schedule': 'daily 21:00',
        'schedule_text': 'Daily at 21:00',
        'report': {
          'to': 'group',
          'group': 'group:abc',
          'task_id': null,
          'only_on_change': false
        },
      });
      await _pump(tester, _panel(c));
      expect(find.byKey(const ValueKey('wake-switcher')), findsOneWidget);
      expect(find.text('Default'), findsOneWidget);
      expect(find.text('New wake'), findsOneWidget);
      expect(find.text('Weekdays at 09:00'), findsOneWidget);

      await tester.tap(find.text('linkedin-sync'));
      await tester.pumpAndSettle();
      expect(find.text('Daily at 21:00'), findsOneWidget);
      // One Reports to row names the group; the choices live in its menu.
      expect(find.text('Group'), findsOneWidget);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(c.puts.last['name'], 'linkedin-sync');
      expect((c.puts.last['report'] as Map)['group'], 'group:abc');
      expect(find.text('daily 21:00'), findsOneWidget);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(c.clearedNames, ['linkedin-sync']);
      expect(find.text('Weekdays at 09:00'), findsOneWidget);
    });

    phone('one Reports to row changes who hears about each run',
        (tester) async {
      final c = FakeWakeClient(wakeState: WakeSchedule.fromJson(wakeJson()));
      await _pump(tester, _panel(c));
      // The summary card carries the switch; there is no second report list.
      expect(find.byKey(const ValueKey('wake-summary')), findsOneWidget);
      expect(find.byKey(const ValueKey('wake-enabled')), findsOneWidget);
      expect(find.text('Summarised in its feed'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('wake-report')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('You').last);
      await tester.pumpAndSettle();
      expect((c.puts.single['report'] as Map)['to'], 'user');
    });

    phone('a schedule preset fills the field', (tester) async {
      final c = FakeWakeClient();
      await _pump(tester, _panel(c));
      await tester.tap(find.text('Set schedule'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('wake-preset-daily 09:00')));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(c.puts.single['schedule'], 'daily 09:00');
    });

    phone('a new wake opens in the editor and keeps a plan file',
        (tester) async {
      final c = FakeWakeClient();
      await _pump(
          tester,
          AgentWakePanel(
              client: c, owner: 'scout', name: 'Revenue Scout', create: true));
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Plan file'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'daily 09:00');
      await tester.enterText(find.byType(TextField).at(4), 'notes/plan.md');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(c.puts.single['plan_path'], 'notes/plan.md');
    });

    test('wake names slug like the daemon', () {
      expect(wakeNameSlug('  LinkedIn Sync! '), 'linkedin-sync');
      expect(wakeNameSlug('--'), '');
    });

    phone('overview lists wakes with agent names', (tester) async {
      final c = FakeWakeClient(
        wakeState:
            WakeSchedule.fromJson(wakeJson(lastError: 'Session was busy')),
      );
      await _pump(tester, WakesScreen(client: c, embedded: true),
          scroll: false);
      expect(find.text('Revenue Scout'), findsOneWidget);
      expect(find.byKey(const ValueKey('wake-wake-scout')), findsOneWidget);
      expect(find.textContaining('Session was busy'), findsOneWidget);
    });

    phone('one list carries type, owner and status for every kind',
        (tester) async {
      final c = FakeWakeClient(wakeState: WakeSchedule.fromJson(wakeJson()));
      c.onceList = [
        OnceWake.fromJson({
          'id': 'f-1',
          'kind': 'once',
          'owner': 'lead',
          'owner_kind': 'lead',
          'title': 'Check the deploy',
          'note': 'Check the deploy',
          'next_run_at': nowSecs + 1800,
        }),
      ];
      c.watchList = [
        AgentWatch.fromJson({
          'id': 'w-1',
          'owner': 'scout',
          'name': 'inbox-watch',
          'mode': 'poll',
          'interval_minutes': 10,
          'enabled': false,
        }),
      ];
      await _pump(tester, WakesScreen(client: c, embedded: true),
          scroll: false);
      expect(find.byKey(const ValueKey('wake-type-f-1')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('wake-type-wake-scout')), findsOneWidget);
      expect(find.byKey(const ValueKey('wake-type-w-1')), findsOneWidget);
      expect(find.text('Schedules'), findsNothing);
      expect(find.textContaining('Scheduled'), findsNothing);
      // Soonest first: the one-off fires before the weekday wake; paused last.
      final y = [
        for (final k in ['once-f-1', 'wake-wake-scout', 'watch-w-1'])
          tester.getTopLeft(find.byKey(ValueKey(k))).dy
      ];
      expect(y[0] < y[1] && y[1] < y[2], isTrue, reason: '$y');
      // Phone: no chips; one natural line and a trailing time.
      expect(find.text('Today 10:30'), findsOneWidget);
      expect(find.text('Today 11:30'), findsOneWidget);
      expect(find.textContaining('last ran today 08:00'), findsOneWidget);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.byKey(const ValueKey('wake-more-f-1')), findsNothing);
      expect(find.text('Lead'), findsOneWidget);
      expect(find.text('Revenue Scout'), findsOneWidget);
    });

    phone('a watch with the soonest fire leads its owner section',
        (tester) async {
      final c = FakeWakeClient(wakeState: WakeSchedule.fromJson(wakeJson()));
      c.named['hunt'] = WakeSchedule.fromJson(
          wakeJson(owner: 'scout', name: 'hunt')..['next_run_at'] = nowSecs + 3600);
      c.watchList = [
        AgentWatch.fromJson({
          'id': 'w-1',
          'owner': 'scout',
          'name': 'pin-scan',
          'mode': 'poll',
          'interval_minutes': 5,
          'enabled': true,
          'next_run_at': nowSecs + 300,
        }),
      ];
      await _pump(tester, WakesScreen(client: c, embedded: true),
          scroll: false);
      final watchY =
          tester.getTopLeft(find.byKey(const ValueKey('watch-w-1'))).dy;
      final huntY = tester
          .getTopLeft(find.byKey(const ValueKey('wake-wake-scout-hunt')))
          .dy;
      final defY = tester
          .getTopLeft(find.byKey(const ValueKey('wake-wake-scout')))
          .dy;
      expect(watchY < huntY && huntY < defY, isTrue,
          reason: 'watch=$watchY hunt=$huntY default=$defY');
    });

    phone('a cancelled one-off stays in the list as cancelled', (tester) async {
      final c = FakeWakeClient();
      c.onceList = [
        OnceWake.fromJson({
          'id': 'f-2',
          'owner': 'lead',
          'owner_kind': 'lead',
          'title': 'Ping the boss',
          'next_run_at': nowSecs + 600,
        }),
      ];
      await _pump(tester, WakesScreen(client: c, embedded: true),
          scroll: false);
      // Phone: long-press goes straight to the destructive confirm.
      await tester.longPress(find.byKey(const ValueKey('once-f-2')));
      await tester.pumpAndSettle();
      expect(find.text('Keep wake'), findsOneWidget);
      await tester.tap(find.text('Keep wake'));
      await tester.pumpAndSettle();
      expect(c.deletedWakes, isEmpty);

      await tester.longPress(find.byKey(const ValueKey('once-f-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel wake').last);
      await tester.pumpAndSettle();
      expect(c.deletedWakes, ['f-2']);
      expect(find.text('Cancelled'), findsOneWidget);
      // Nothing left to do with it, and there is no visible overflow button.
      expect(find.byKey(const ValueKey('wake-more-f-2')), findsNothing);
    });

    testWidgets('desktop renders a dense table with hover actions',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final c = FakeWakeClient(wakeState: WakeSchedule.fromJson(wakeJson()));
      c.onceList = [
        OnceWake.fromJson({
          'id': 'f-2',
          'owner': 'lead',
          'owner_kind': 'lead',
          'title': 'Ping the boss',
          'next_run_at': nowSecs + 600,
        }),
      ];
      freezeWakeClock();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(body: WakesScreen(client: c, embedded: true))));
      await tester.pumpAndSettle();
      for (final h in ['Type', 'Wake', 'Owner', 'Status', 'Next', 'Last']) {
        expect(find.text(h), findsOneWidget, reason: h);
      }
      expect(find.byKey(const ValueKey('wake-more-f-2')), findsNothing);
      expect(
          (tester.widget(find.byKey(const ValueKey('wake-next-f-2'))) as Text)
              .data,
          'today 10:10');
      final row = find.byKey(const ValueKey('once-f-2'));
      expect(tester.getSize(row).height, lessThanOrEqualTo(50));
      final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: Offset.zero);
      addTearDown(g.removePointer);
      await g.moveTo(tester.getCenter(row));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('once-cancel-f-2')));
      await tester.pumpAndSettle();
      expect(c.deletedWakes, ['f-2']);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.byKey(const ValueKey('once-cancel-f-2')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    phone('with no schedules the empty state shows', (tester) async {
      final c = FakeWakeClient();
      await _pump(tester, WakesScreen(client: c, embedded: true),
          scroll: false);
      expect(find.text('Nothing wakes on its own yet'), findsOneWidget);
    });
  });

  group('session wakes action', () {
    testWidgets(
        'session actions list contains Wakes for a non-Lead session and opens AgentWakePanel',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      DaemonClient.wsConnector =
          (uri, {connectTimeout, pingInterval}) => _Socket();
      addTearDown(() => DaemonClient.wsConnector = null);
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);

      final client = FakeWakeClient();
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: SessionScreen(
          client: client,
          sessionId: 'conv-42',
          title: 'Feature session',
          onMenu: () {},
        ),
      ));
      await _pumpMs(tester);

      await tester.tap(find.text('Feature session').first);
      await _pumpMs(tester);
      expect(find.text('When this session wakes on its own'), findsOneWidget);
      expect(find.text('All wakes'), findsOneWidget);
      expect(find.textContaining('Scheduled'), findsNothing);
      expect(find.text('Automated wakes'), findsNothing);

      await tester.tap(find.text('When this session wakes on its own'));
      await _pumpMs(tester);
      final panel = tester.widget<AgentWakePanel>(find.byType(AgentWakePanel));
      expect(panel.owner, 'conv-42');
      expect(panel.name, 'Feature session');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('wake models', () {
    test('wake times read the same everywhere', () {
      final now = DateTime(2026, 10, 31, 10); // a Saturday
      int at(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
      expect(wakeTime(at(DateTime(2026, 10, 31, 9, 5)), now), 'today 09:05');
      expect(wakeTime(at(DateTime(2026, 11, 1, 7)), now), 'tomorrow 07:00');
      expect(wakeTime(at(DateTime(2026, 10, 30, 23)), now), 'yesterday 23:00');
      expect(wakeTime(at(DateTime(2026, 11, 4, 18)), now), 'Wed 18:00');
      expect(wakeTime(at(DateTime(2026, 12, 12, 9)), now), '12 Dec 09:00');
    });

    test('entries report honest status', () {
      final now = nowSecs;
      WakeStatus every(Map<String, dynamic> over) =>
          WakeEntry.every(WakeSchedule.fromJson({...wakeJson(), ...over}),
                  now: now)
              .status;
      expect(every({}), WakeStatus.pending);
      expect(every({'enabled': false}), WakeStatus.paused);
      expect(every({'queued': true}), WakeStatus.queued);
      expect(every({'last_error': 'busy'}), WakeStatus.failed);
      expect(every({'next_run_at': now - 60}), WakeStatus.overdue);
      final once = WakeEntry.once(
          OnceWake.fromJson({'id': 'o', 'next_run_at': now - 60}),
          now: now);
      expect(once.status, WakeStatus.overdue);
      expect(once.withStatus(WakeStatus.fired).status.live, isFalse);
    });

    test('wake schedule view parses every field', () {
      final w = WakeSchedule.fromJson(wakeJson());
      expect(w.owner, 'scout');
      expect(w.scheduleText, 'Weekdays at 09:00');
      expect(w.editableSchedule, 'weekdays 09:00');
      expect(w.quietHours?.label, '22:00 to 07:00');
      expect(w.report.to, 'lead');
      expect(w.report.onlyOnChange, isTrue);
      expect(w.maxRunsPerDay, 24);
      expect(w.lastStatus, 'ok');
      expect(w.lastError, isNull);
      expect(w.utcOffsetMinutes, 60);
    });

    test('a sparse wake view falls back to defaults', () {
      final w = WakeSchedule.fromJson({'owner': 'x', 'quiet_hours': null});
      expect(w.quietHours, isNull);
      expect(w.report.to, 'lead');
      expect(w.enabled, isTrue);
      expect(w.nextRunAt, 0);
      expect(w.lastRunAt, isNull);
    });

    test('wake list reads limits and tolerates junk', () {
      final l = WakeList.fromJson({
        'wakes': [wakeJson(), 'junk'],
        'limits': {
          'min_interval_secs': {'user': 900, 'agent': 1800},
          'default_max_runs_per_day': 12,
          'max_runs_per_day': {'user': 96, 'agent': 12},
        },
      });
      expect(l.wakes, hasLength(1));
      expect(l.limits.minAgentIntervalSecs, 1800);
      expect(l.limits.maxRunsPerDayUser, 96);
      expect(l.limits.defaultMaxRunsPerDay, 12);
    });

    test('token text round trips', () {
      expect(parseTokens('128k'), 128000);
      expect(parseTokens('200,000'), 200000);
      expect(parseTokens('1.5m'), 1500000);
      expect(parseTokens('lots'), isNull);
      expect(tokensLabel(128000), '128k');
      expect(tokensLabel(1000000), '1M');
    });

    test('agent reads max_context_tokens, zero and null mean unset', () {
      expect(
          CoordinationAgent.fromJson({'id': 'a', 'max_context_tokens': 64000})
              .maxContextTokens,
          64000);
      expect(
          CoordinationAgent.fromJson({'id': 'a', 'max_context_tokens': 0})
              .maxContextTokens,
          isNull);
      expect(CoordinationAgent.fromJson({'id': 'a'}).maxContextTokens, isNull);
    });

    test('recurring parser tolerates weekly schedules', () {
      RecurringJob job(Map<String, dynamic> schedule) => RecurringJob.fromJson(
          {'id': 'j', 'schedule': schedule, 'session_id': 's'});
      expect(
          job({'kind': 'weekly', 'days': 0x1F, 'hour': 9, 'minute': 0})
              .scheduleLabel,
          'weekdays 09:00');
      final w = job({'kind': 'weekly', 'days': 0x09, 'hour': 18, 'minute': 5});
      expect(w.scheduleKind, 'weekly');
      expect(w.scheduleLabel, 'mon,thu 18:05');
      expect(job({'kind': 'weekly'}).scheduleLabel, 'weekly 00:00');
      expect(job({'kind': 'mystery'}).scheduleLabel, 'mystery');
    });
  });
}
