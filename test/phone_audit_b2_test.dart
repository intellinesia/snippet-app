import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/signal_row.dart' show agentNames;
import 'package:snippet/models.dart';
import 'package:snippet/needs_you.dart';
import 'package:snippet/screens/memory_screen.dart';
import 'package:snippet/screens/mobile_home/wake_reach_phone.dart';
import 'package:snippet/screens/settings_panel.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';

import 'support/wake_fakes.dart';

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

Future<void> pumpPhone(WidgetTester tester, Widget child) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(430, 1000);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(body: child),
  ));
  await tester.pumpAndSettle();
}

void main() {
  test('one needs-you predicate covers sessions, tasks and agent evidence', () {
    expect(
        needsUserAttention(UserAttention(
            sessionStatus: 'waiting_for_input', sessionSettled: false)),
        isTrue);
    expect(needsUserAttention(UserAttention.task(TaskStatus.failed)), isTrue);
    expect(needsUserAttention(UserAttention.agent(presenceState: 'blocked')),
        isTrue);
    expect(needsUserAttention(UserAttention.agent(openCount: 2)), isTrue);
    expect(
        needsUserAttention(UserAttention(
            sessionStatus: 'waiting_for_input', sessionSettled: true)),
        isFalse);
    expect(
        needsUserAttention(UserAttention.task(TaskStatus.inProgress)), isFalse);
  });

  test('wake entry prefers the human title over the wake slug', () {
    final j = wakeJson(name: 'morning-build-sweep');
    j['title'] = 'Morning build sweep';
    final entry = WakeEntry.every(WakeSchedule.fromJson(j), now: nowSecs);
    expect(entry.title, 'Morning build sweep');
  });

  phone('agent wake page lists one-offs, failures and human wake titles',
      (tester) async {
    freezeWakeClock();
    final j =
        wakeJson(name: 'morning-build-sweep', lastError: 'Session was busy');
    j['title'] = 'Morning build sweep';
    final c = FakeWakeClient(wakeState: WakeSchedule.fromJson(j))
      ..onceList = [
        OnceWake.fromJson({
          'id': 'once-1',
          'owner': 'scout',
          'owner_kind': 'agent',
          'title': 'Check launch once',
          'note': 'Check the launch once',
          'session_id': 'inbox-scout',
          'next_run_at': nowSecs + 600,
        })
      ];
    await pumpPhone(
        tester, PhoneWakePage(client: c, owner: 'scout', name: 'Scout'));
    expect(find.text('Morning build sweep'), findsOneWidget);
    expect(find.textContaining('failed: Session was busy'), findsOneWidget);
    expect(find.text('One-offs'), findsOneWidget);
    expect(find.text('Check launch once'), findsOneWidget);
    expect(find.text('morning-build-sweep'), findsNothing);
  });

  phone('settings wakes plus opens the owner picker', (tester) async {
    freezeWakeClock();
    final c = FakeWakeClient(wakeState: WakeSchedule.fromJson(wakeJson()));
    await pumpPhone(
        tester,
        SettingsSectionView(
          client: c,
          instances: const [],
          active: null,
          page: SettingsPage.wakes,
          onRemove: (_) {},
        ));
    expect(find.text('New wake'), findsOneWidget);
    await tester.tap(find.text('New wake'));
    await tester.pumpAndSettle();
    expect(find.text('Wake who?'), findsOneWidget);
    expect(find.text('Lead'), findsOneWidget);
    expect(find.text('Revenue Scout'), findsWidgets);
  });

  test('memory agent scopes use the shared nickname map', () {
    final before = Map<String, String>.of(agentNames.value);
    agentNames.value = {...before, 'mobile-design': 'Mira'};
    addTearDown(() => agentNames.value = before);
    final scope = MemoryScope.fromJson({
      'key': 'agent:mobile-design',
      'kind': 'agent',
      'label': 'Mobile-design',
    });
    expect(scopeTitle(scope, scope.key), 'Mira');
  });
}
