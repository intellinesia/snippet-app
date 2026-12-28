import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

CoordinationEvent _ev(
  String id,
  int seq,
  String actorKind,
  String body, {
  String actorId = 'growth',
  String threadId = 'thread',
}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': threadId,
      'sequence': seq,
      'actor_kind': actorKind,
      'actor_id': actorKind == 'human' ? 'local' : actorId,
      'idempotency_key': 'k-$id',
      'created_at': DateTime(2026, 11, 12, 10, 0, seq).toIso8601String(),
      'payload': {'body': body},
    });

class _Client extends DaemonClient {
  _Client(this.directEvents, this.groupEventsForThread)
      : super('https://daemon.invalid', 'test-token');

  final List<CoordinationEvent> directEvents;
  final List<CoordinationEvent> groupEventsForThread;
  final _events = DeviceEventHub.local();

  @override
  ImageProvider imageProvider(String path) => MemoryImage(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII='));

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<DirectThreadPage> agentThreadPage({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int? beforeSequence,
    bool latest = false,
    int limit = 100,
  }) async =>
      DirectThreadPage(events: directEvents);

  @override
  Future<List<CoordinationEvent>> groupEvents(String id,
          {int after = 0, int limit = 100}) async =>
      groupEventsForThread;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'growth', 'display_name': 'Growth'}),
        CoordinationAgent.fromJson(
            {'id': 'snippet', 'display_name': 'Snippet'}),
      ];

  @override
  Future<List<InboxEntry>> agentInbox(
    String agentId, {
    String? contains,
    String? kind,
    int? before,
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<void> markAgentThreadRead({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
  }) async {}
}

const _answer =
    '''Found the **invoice total** bug. `formatAmount()` rounded before tax, so ₹1,249.50 showed as ₹1,250 on invoice #1047.

- Moved the rounding after tax
- Added 3 tests for paise, refunds and zero totals
- Kept the old `Invoice.total` getter for the Android build

```dart
final t = roundTo(sub * 1.18, 2);
if (t != 0) log('₹\$t 0O1lI');
```

Ran `flutter test` again: 42 passed, 0 failed. Recap: a quick brown fox jumps over the lazy dog, 0123456789.''';

List<CoordinationEvent> get _fontEvents => [
      _ev('f1', 1, 'human',
          'Can you check why the amount on invoice #1047 is off by ₹0.50?'),
      _ev('f2', 2, 'agent', _answer),
      _ev('f3', 3, 'human', 'Great, ship it to staging and tell Rhea.'),
    ];

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('font-shot')));
    final img = await b.toImage(pixelRatio: 2);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _pump(WidgetTester t, Widget child,
    {required bool light, required bool desktop}) async {
  debugDefaultTargetPlatformOverride =
      desktop ? TargetPlatform.macOS : TargetPlatform.android;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = desktop ? const Size(1100, 780) : const Size(390, 844);
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  await t.pumpWidget(const SizedBox());
  await t.pumpWidget(RepaintBoundary(
    key: const ValueKey('font-shot'),
    child: MaterialApp(
      key: ValueKey('$light/$desktop'),
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: child,
    ),
  ));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  for (final desktop in [false, true]) {
    for (final light in [false, true]) {
      final tag =
          '${desktop ? 'desktop' : 'phone'}-${light ? 'light' : 'dark'}';
      testWidgets('snippet fonts capture $tag', (tester) async {
        addTearDown(tester.view.reset);
        final client = _Client(_fontEvents, const []);
        await _pump(
            tester,
            AgentThreadScreen(
                client: client, agentId: 'growth', agentName: 'Growth'),
            light: light,
            desktop: desktop);
        expect(tester.takeException(), isNull);
        await _shot(tester, tag);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
