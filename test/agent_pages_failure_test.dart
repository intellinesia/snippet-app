import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/open_threads/open_thread.dart';
import 'package:snippet/screens/agent_records.dart';
import 'package:snippet/screens/lead/widgets/autonomy_panel.dart';
import 'package:snippet/screens/mission_board_panel.dart';
import 'package:snippet/screens/open_threads_screen.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

OpenThread _thread(String title, int version) => OpenThread.fromJson({
      'id': 'a',
      'owner': '7f3a9c10',
      'title': title,
      'state': 'open',
      'version': version,
      'cycle': 1,
      'allowed': ['edit'],
    });

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test-token');
  bool down = true;
  final sent = <(int, String?)>[];
  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  T _or<T>(T v) => down ? throw Exception('offline') : v;

  @override
  Future<Map<String, dynamic>> leadAutonomy() async => _or({
        'on': true,
        'round_minutes': 30,
        'utc_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
      });

  @override
  Future<LeadOverview> leadOverview() async => _or(LeadOverview.fromJson({}));

  @override
  Future<List<RecurringJob>> recurringJobs() async => const [];

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => _or([
        CoordinationAgent.fromJson({'id': '7f3a9c10', 'display_name': 'Scout'})
      ]);

  @override
  Future<List<GroupSummary>> groups() async => const [];

  @override
  Future<List<InboxEntry>> agentInbox(String agentId,
          {String? contains, String? kind, int? before, int limit = 50}) async =>
      before != null && down
          ? throw Exception('offline')
          : [
              for (var i = 0; i < (before == null ? limit : 1); i++)
                InboxEntry.fromJson({
                  'id': (before ?? 1000) - i - 1,
                  'title': before == null ? 'New $i' : 'Older one',
                  'text': before == null ? 'New $i' : 'Older one',
                  'created_at': '2026-10-31T09:00:00Z',
                })
            ];

  @override
  Future<OpenThreadPage> openThreads({
    String? owner,
    String? threadId,
    String? state,
    String? cursor,
    int? limit,
  }) async =>
      OpenThreadPage(
          items: [if (state == 'open') _thread('Old title', 1)],
          nextCursor: null,
          counts: const OpenThreadCounts());

  @override
  Future<OpenThread> decideOpenThread(
    String id, {
    required String action,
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
  }) async {
    sent.add((version, title));
    if (version == 1) {
      throw OpenThreadConflict('changed', _thread('Their title', 2));
    }
    return _thread(title!, 3);
  }
}

void _desk(String name, Future<void> Function(WidgetTester t, _Client c) body) =>
    testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1000, 900);
      addTearDown(t.view.reset);
      await body(t, _Client());
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 20));
      debugDefaultTargetPlatformOverride = null;
    });

Future<void> _show(WidgetTester t, Widget child) async {
  await t.pumpWidget(
      MaterialApp(theme: buildAppTheme(), home: Scaffold(body: child)));
  await _settle(t);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  _desk('automated wakes are not called off before they are known',
      (t, c) async {
    await _show(t, AutonomyPanel(client: c));
    expect(find.text("Couldn't load automated wakes"), findsOneWidget);
    expect(find.text('Wakes off'), findsNothing);
    c.down = false;
    await t.tap(find.text('Retry'));
    await _settle(t);
    expect(find.text('Wakes on'), findsOneWidget);
  });

  _desk('a board that did not load is not called quiet', (t, c) async {
    await _show(t, MissionBoardPanel(client: c, onOpenSession: (_, __) {}));
    expect(find.text('All quiet'), findsNothing);
    expect(find.textContaining("Couldn't load"), findsOneWidget);
    c.down = false;
    await t.tap(find.text('Retry'));
    await _settle(t);
    expect(find.text('All quiet'), findsOneWidget);
  });

  _desk('older inbox entries that fail stay retryable at the end',
      (t, c) async {
    await _show(t,
        agentRecordsBody(c, 'scout', 'Scout', board: false));
    final list = find.byType(Scrollable).last;
    for (var i = 0; i < 12; i++) {
      await t.drag(list, const Offset(0, -900));
      await _settle(t);
    }
    expect(find.text("Couldn't load older entries"), findsOneWidget);
    c.down = false;
    await t.tap(find.text('Retry'));
    await _settle(t);
    await t.drag(list, const Offset(0, -900));
    await _settle(t);
    expect(find.text("Couldn't load older entries"), findsNothing);
    expect(find.textContaining('Older one'), findsWidgets);
  });

  _desk('a changed thread keeps the typed title until the user decides',
      (t, c) async {
    await _show(t, OpenThreadsScreen(client: c, tab: true));
    expect(find.textContaining('7f3a'), findsNothing);
    expect(find.textContaining('Owner unavailable', findRichText: true),
        findsWidgets);

    await t.tap(find.text('Edit title').first);
    await _settle(t);
    await t.enterText(find.byType(TextField).last, 'My title');
    await _settle(t);
    await t.tap(find.text('Save'));
    await _settle(t);
    expect(find.textContaining('Their title'), findsWidgets);
    expect(find.textContaining('My title'), findsOneWidget);
    expect(c.sent, [(1, 'My title')]);
    await t.tap(find.text('Use my title'));
    await _settle(t);
    expect(c.sent, [(1, 'My title'), (2, 'My title')]);
  });
}
