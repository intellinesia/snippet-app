import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/screens/agent_wake_panel.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';

import 'support/wake_fakes.dart';

class _Offline extends FakeWakeClient {
  bool up = false;

  @override
  Future<WakeBook> wakeBook({String? owner, String? kind}) =>
      up ? super.wakeBook() : Future.error(Exception('offline'));
}

Future<void> _pump(WidgetTester tester, FakeWakeClient client) async {
  freezeWakeClock();
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: SingleChildScrollView(
        child: AgentWakePanel(client: client, owner: 'scout', name: 'Scout'),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a failed load offers Retry, not an empty schedule',
      (tester) async {
    final client = _Offline();
    await _pump(tester, client);
    expect(find.textContaining('No wake schedule'), findsNothing);
    expect(find.text('Set schedule'), findsNothing);
    client.up = true;
    await _tap(tester, find.text('Retry'));
    expect(find.textContaining('No wake schedule'), findsOneWidget);
  });

  testWidgets('a group report cannot be saved without a group', (tester) async {
    final client = FakeWakeClient();
    await _pump(tester, client);
    await _tap(tester, find.text('Set schedule'));
    await tester.enterText(find.byType(TextField).first, 'daily 09:00');
    await _tap(tester, find.text('Report to'));
    expect(find.text('Runs silently'), findsOneWidget);
    await _tap(tester, find.text('Group'));
    await _tap(tester, find.text('Save'));
    expect(client.puts, isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('quiet hours use the time picker', (tester) async {
    final client = FakeWakeClient();
    await _pump(tester, client);
    await _tap(tester, find.text('Set schedule'));
    await tester.enterText(find.byType(TextField).first, 'daily 09:00');
    await _tap(tester, find.text('Quiet from'));
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await _tap(tester, find.text('OK'));
    await _tap(tester, find.text('Save'));
    expect(client.puts.single['quiet_start'], '22:00');
  });
}
