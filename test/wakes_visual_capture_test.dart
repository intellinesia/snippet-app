import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/agent_character.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/wakes_screen.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';

import 'support/wake_fakes.dart';

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

WakeSchedule _wake({
  required String owner,
  String? name,
  String title = '',
  String schedule = 'Every day',
  bool enabled = true,
  int next = 0,
  int last = 0,
  String? error,
}) {
  final j =
      wakeJson(owner: owner, name: name, enabled: enabled, lastError: error);
  j['title'] = title;
  j['schedule'] = schedule;
  j['schedule_text'] = schedule;
  j['next_run_at'] = next;
  j['last_run_at'] = last;
  return WakeSchedule.fromJson(j);
}

class _CaptureClient extends FakeWakeClient {
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        for (final id in ['duke', 'hunter', 'sashy'])
          CoordinationAgent.fromJson({
            'id': id,
            'display_name': id[0].toUpperCase() + id.substring(1),
            'handle': id,
          })
      ];
}

_CaptureClient _client(int now) {
  final c = _CaptureClient();
  final day = 86400;
  final today21 = DateTime(2026, 11, 26, 21).millisecondsSinceEpoch ~/ 1000;
  final thu10 = DateTime(2026, 12, 3, 10).millisecondsSinceEpoch ~/ 1000;
  c.wakeState = _wake(
    owner: 'duke',
    title: 'Default wake',
    schedule: 'Every day',
    next: today21,
    last: now - day,
    error: 'last run timed out',
  );
  c.named['hunt'] = _wake(
      owner: 'hunter',
      name: 'hunt',
      title: 'Technoxi linkedin candidates',
      schedule: 'Every day',
      next: today21 + 60,
      last: now - day);
  c.named['lead'] = _wake(
      owner: 'lead',
      name: 'lead',
      title: 'Linkedin sync',
      schedule: 'Every day',
      next: today21 + 120,
      last: now - 8 * day);
  c.named['digest'] = _wake(
      owner: 'lead',
      name: 'digest',
      title: 'LinkedIn fresh posts digest',
      schedule: 'Every day at 08:30',
      enabled: false,
      last: now - 14 * day);
  c.named['cisco'] = _wake(
      owner: 'lead',
      name: 'cisco',
      title: 'Technoxi LinkedIn Cisco AI 6-Hour Sync',
      schedule: 'Every 6 hours',
      enabled: false,
      last: now - 19 * day);
  c.onceList = [
    OnceWake.fromJson({
      'id': 'once-buf',
      'owner': 'duke',
      'owner_kind': 'lead',
      'title': 'Check the RAG film Buffer post',
      'note': 'set by Lead',
      'next_run_at': thu10,
    })
  ];
  c.watchList = [
    AgentWatch.fromJson({
      'id': 'pin',
      'owner': 'sashy',
      'name': 'Pin scan',
      'mode': 'poll',
      'interval_minutes': 5,
      'enabled': true,
      'next_run_at': now + 240,
      'last_fired_at': now - 60,
    })
  ];
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  // The grouped scenes export screenshots but assert no behavior.
  if (const String.fromEnvironment('SHOT_DIR') != '') {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      for (final light in [false, true]) {
        testWidgets('wakes grouped capture', (t) async {
          final now = DateTime(2026, 11, 26, 11, 44);
          wakeClock = () => now;
          addTearDown(() => wakeClock = DateTime.now);
          debugDefaultTargetPlatformOverride = platform;
          await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = const Size(390, 844);
          addTearDown(t.view.reset);
          await t.runAsync(() => CharacterRoster.load());
          await t.pumpWidget(MaterialApp(
            theme: buildAppTheme(),
            home: MediaQuery(
              data: MediaQueryData(
                  padding: EdgeInsets.only(
                      top: platform == TargetPlatform.iOS ? 44 : 24)),
              child: Scaffold(
                body: RepaintBoundary(
                  key: const ValueKey('shot'),
                  child: WakesScreen(
                      client: _client(now.millisecondsSinceEpoch ~/ 1000),
                      embedded: true,
                      onBack: () {}),
                ),
              ),
            ),
          ));
          for (var i = 0; i < 8; i++) {
            await t.pump(const Duration(milliseconds: 150));
          }
          final os = platform == TargetPlatform.iOS ? 'iphone' : 'android';
          await _shot(t, 'wakes-grouped-$os-${light ? 'light' : 'dark'}');
          debugDefaultTargetPlatformOverride = null;
        });
      }
    }
  }

  // Desktop right-click menu on a wake row; the boundary wraps the whole
  // app so the popup route is inside the shot.
  for (final light in [false, true]) {
    testWidgets('wakes desktop context menu capture', (t) async {
      final now = DateTime(2026, 11, 26, 11, 44);
      wakeClock = () => now;
      addTearDown(() => wakeClock = DateTime.now);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 800);
      addTearDown(t.view.reset);
      await t.runAsync(() => CharacterRoster.load());
      await t.pumpWidget(RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: WakesScreen(
                client: _client(now.millisecondsSinceEpoch ~/ 1000),
                embedded: true,
                onBack: () {}),
          ),
        ),
      ));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      final row = find.byKey(const ValueKey('watch-pin'));
      expect(row, findsOneWidget);
      final gesture = await t.startGesture(t.getCenter(row),
          buttons: kSecondaryMouseButton);
      await gesture.up();
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Pause'), findsOneWidget);
      await _shot(t,
          'wakes-context-menu-desktop-${light ? 'light' : 'dark'}');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
