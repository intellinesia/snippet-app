import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snippet/api.dart';
import 'package:snippet/call_tracking.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/voice_screen.dart';
import 'package:snippet/theme.dart';

class _Fake extends DaemonClient {
  _Fake(this.policy, {String baseUrl = 'http://x'}) : super(baseUrl, 't');
  final RecordingPolicy? policy;
  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'voice': {'enabled': true, 'max_seconds': 180},
      });
  @override
  Future<AmbientSettings> getAmbientSettings() async =>
      AmbientSettings.fromJson({'stt': 'flux', 'tts_provider': 'deepgram'});
  @override
  Future<RecordingPolicy?> getRecording() async => policy;
}

class _ClassifierKeys extends _Fake {
  _ClassifierKeys({required this.legacy})
      : super(null, baseUrl: 'https://daemon.example');

  final bool legacy;
  final roomRequests = <String>[];

  late final VoiceRoomClient _roomClient = VoiceRoomClient(
    baseUrl: baseUrl,
    token: token,
    httpClient: MockClient((request) async {
      roomRequests.add('${request.method} ${request.url.path}');
      expect(request.url.path, '/voice/v1/capabilities');
      if (legacy) return http.Response('{}', 404);
      return http.Response(
        jsonEncode({
          'enabled': true,
          'media_ready': false,
          'passive_input_ready': true,
          'gemini_model': 'gemini-live-duplex-1',
          'modes': ['ambient'],
          'providers': ['gemini_live'],
        }),
        200,
      );
    }),
  );

  @override
  VoiceRoomClient get voiceRooms => _roomClient;

  @override
  Future<AmbientSettings> getAmbientSettings() async =>
      AmbientSettings.fromJson({'watcher_key_set': true});

  @override
  Future<ClassifierSettingsStatus?> classifierSettings() async => legacy
      ? null
      : const ClassifierSettingsStatus(jevKeySet: true, geminiKeySet: false);
}

final _json = {
  'retention_days': 30,
  'snooze_until': null,
  'rules': [
    {
      'id': 'r1',
      'label': 'Monday standup',
      'mode': 'auto',
      'basis': 'always record my Monday standup',
      'when': {
        'keywords': ['standup'],
        'weekdays': [1],
        'from_hhmm': '09:00',
        'to_hhmm': null,
      },
      'created_at': 1,
    },
    {
      'id': 'r2',
      'label': 'Family calls',
      'mode': 'never',
      'basis': '',
      'when': {'keywords': [], 'weekdays': null},
      'created_at': 2,
    },
  ],
  'windows': [
    {
      'id': 'w1',
      'label': 'Lunch off',
      'mode': 'never',
      'basis': '',
      'from_ms': 1000,
      'to_ms': 2000,
      'created_at': 3,
    },
  ],
  'recordings': [
    {
      'id': 'a',
      'started': '2023-11-14T22:13:20+00:00',
      'ended': '2023-11-14T22:23:20+00:00',
      'lines': 12,
      'path': '/x'
    }
  ],
};

void main() {
  test('policy parsing', () {
    final p = RecordingPolicy.fromJson(_json);
    expect(p.retentionDays, 30);
    expect(p.snoozeUntil, isNull);
    expect(p.rules[0].weekdays, [1]);
    expect(p.rules[0].keywords, ['standup']);
    expect(p.rules[0].fromHhmm, '09:00');
    expect(p.rules[1].weekdays, isNull);
    expect(p.windows.single.toMs, 2000);
    expect(p.recordings.single.lines, 12);
    expect(p.recordings.single.started, 1700000000000);
    expect(p.recordings.single.ended, 1700000600000);
  });

  test('a recording time may be a number, and a missing one is zero', () {
    final e = RecordingEntry.fromJson({'id': 'b', 'started': 5, 'ended': ''});
    expect((e.started, e.ended), (5, 0));
  });

  test('auto call_state carries the label', () {
    final e = parseCallEvent({
      'type': 'call_state',
      'call_id': 'c1',
      'state': 'tracking',
      'auto': true,
      'label': 'Monday standup',
    })!;
    expect(e.auto, isTrue);
    final t = CallTracker();
    t.apply('u', e);
    expect(t.state.value!.auto, isTrue);
    expect(t.state.value!.label, 'Monday standup');
  });

  Future<void> pump(WidgetTester t, RecordingPolicy? p,
      {DaemonClient? client}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 3000);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(body: VoiceScreen(client: client ?? _Fake(p))),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 600));
  }

  for (final legacy in [false, true]) {
    testWidgets(
      'Voice API keys stay separate from passive mic consent (legacy: $legacy)',
      (t) async {
        final original = debugDefaultTargetPlatformOverride;
        try {
          final client = _ClassifierKeys(legacy: legacy);
          await pump(t, null, client: client);
          final passive = find.text(legacy
              ? 'Passive live listening unavailable'
              : 'Start listening');
          expect(passive, findsOneWidget);
          expect(find.byKey(const ValueKey('voice-jev-consent')), findsNothing);
          expect(client.roomRequests, ['GET /voice/v1/capabilities']);

          await t.tap(find.text('API keys'));
          await t.pumpAndSettle();
          expect(find.text('API keys'), findsOneWidget);
          expect(find.text('Jev'), findsOneWidget);
          expect(find.text('Gemini'), findsOneWidget);
          expect(find.text('Requires a newer daemon.'),
              legacy ? findsOneWidget : findsNothing);
          await t.tap(find.byTooltip('Back'));
          await t.pumpAndSettle();

          expect(passive, findsOneWidget);
          expect(client.roomRequests, ['GET /voice/v1/capabilities'],
              reason: 'Looking at configured keys must not create a room');
        } finally {
          debugDefaultTargetPlatformOverride = original;
        }
      },
    );
  }

  testWidgets(
    'saved recordings keep retention controls but not old auto rules',
    (t) async {
      await pump(t, RecordingPolicy.fromJson(_json));
      expect(sectionHeader('Recording history'), findsOneWidget);
      expect(find.text('Keep recordings'), findsOneWidget);
      expect(find.text('30 days'), findsOneWidget);
      expect(find.text('12 lines'), findsOneWidget);
      expect(find.text('Snooze'), findsNothing);
      expect(find.text('Monday standup'), findsNothing);
      expect(find.text('Voice notes'), findsWidgets);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('empty recording history remains visible', (t) async {
    await pump(
      t,
      RecordingPolicy.fromJson({
        'retention_days': 0,
        'rules': [],
        'windows': [],
        'recordings': [],
      }),
    );
    expect(find.text('No recordings yet'), findsOneWidget);
    expect(find.text('Forever'), findsOneWidget);
    expect(find.textContaining('Ask Lead, for example'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a 404 hides recording history, not manual voice settings', (
    t,
  ) async {
    await pump(t, null);
    expect(sectionHeader('Recording history'), findsNothing);
    expect(sectionHeader('Recordings'), findsNothing);
    expect(sectionHeader('Voice notes'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}

Finder sectionHeader(String text) => find.descendant(
  of: find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.header == true,
  ),
  matching: find.text(text),
);
