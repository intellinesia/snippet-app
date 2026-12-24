import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/call_tracking.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/voice_screen.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/theme.dart';

class _Fake extends DaemonClient {
  _Fake(this.policy) : super('http://x', 't');
  final RecordingPolicy? policy;
  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'voice': {'enabled': true, 'max_seconds': 180}
      });
  @override
  Future<AmbientSettings> getAmbientSettings() async =>
      AmbientSettings.fromJson({'stt': 'flux', 'tts_provider': 'deepgram'});
  @override
  Future<RecordingPolicy?> getRecording() async => policy;
}

class _VoiceClassifier extends _Fake {
  _VoiceClassifier({this.jevConsent, this.includeChat = false}) : super(null);
  bool? jevConsent;
  final bool includeChat;
  final writes = <bool>[];

  @override
  Future<AmbientTuning> ambientTuning() async =>
      throw StateError('Fixture has no tuning.');

  @override
  Future<AmbientSettings> getAmbientSettings() async =>
      AmbientSettings.fromJson({
        'watcher_key_set': true,
        'watcher_chat_context': includeChat,
        if (jevConsent != null) 'watcher_jev_enabled': jevConsent,
      });

  @override
  Future<ClassifierSettingsStatus?> classifierSettings() async =>
      const ClassifierSettingsStatus(jevKeySet: true, geminiKeySet: false);

  @override
  Future<AmbientSettings> setAmbientSettings({
    bool? enabled,
    String? mode,
    String? watcher,
    bool? watcherChatContext,
    bool? watcherJevEnabled,
    String? typesafeKey,
    int? conversationTimeoutSecs,
    List<String>? wakePhrases,
    String? assemblyaiKey,
    String? deepgramKey,
    String? rimeKey,
    String? ttsProvider,
    String? rimeModel,
    String? rimeVoice,
    String? deepgramHost,
    String? ttsVoice,
    int? ttsSpeed,
    String? stt,
  }) async {
    if (watcherJevEnabled != null) {
      writes.add(watcherJevEnabled);
      jevConsent = watcherJevEnabled;
    }
    return getAmbientSettings();
  }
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
        'to_hhmm': null
      },
      'created_at': 1
    },
    {
      'id': 'r2',
      'label': 'Family calls',
      'mode': 'never',
      'basis': '',
      'when': {'keywords': [], 'weekdays': null},
      'created_at': 2
    }
  ],
  'windows': [
    {
      'id': 'w1',
      'label': 'Lunch off',
      'mode': 'never',
      'basis': '',
      'from_ms': 1000,
      'to_ms': 2000,
      'created_at': 3
    }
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
      'label': 'Monday standup'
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
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: VoiceScreen(client: client ?? _Fake(p))),
    ));
    await t.pump(const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 600));
  }

  for (final includeChat in [false, true]) {
    testWidgets('a saved Jev key is neutral (chat context: $includeChat)', (t) async {
      final client = _VoiceClassifier(jevConsent: false, includeChat: includeChat);
      await pump(t, null, client: client);
      final row = find.byKey(const ValueKey('voice-jev-consent'));
      final control =
          find.descendant(of: row, matching: find.byType(SettingsSwitch));
      expect(t.widget<SettingsSwitch>(control).value, isFalse);
      expect(
        find.text(includeChat
            ? 'When on, Jev receives speech transcripts, recent Lead chat, and tool activity.'
            : 'When on, Jev receives speech transcripts.'),
        findsOneWidget,
      );
      expect(client.writes, isEmpty);

      await t.ensureVisible(control);
      await t.tap(control);
      await t.pumpAndSettle();
      expect(client.writes, [true]);
      expect(t.widget<SettingsSwitch>(control).value, isTrue);

      await t.tap(control);
      await t.pumpAndSettle();
      expect(client.writes, [true, false]);
      expect(t.widget<SettingsSwitch>(control).value, isFalse);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets(
      'older Voice settings keep the Classifiers link without new consent',
      (t) async {
    final client = _VoiceClassifier();
    await pump(t, null, client: client);
    expect(find.byKey(const ValueKey('voice-jev-consent')), findsNothing);
    final link = find.text('API keys');
    await t.ensureVisible(link);
    await t.tap(link);
    await t.pumpAndSettle();
    expect(find.text('API keys'), findsOneWidget);
    expect(find.text('Jev'), findsOneWidget);
    expect(client.writes, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Recording section lists rules, windows and recordings',
      (t) async {
    await pump(t, RecordingPolicy.fromJson(_json));
    expect(sectionHeader('Recording'), findsOneWidget);
    expect(find.text('Snooze'), findsOneWidget);
    expect(find.text('Keep recordings'), findsOneWidget);
    expect(find.text('30 days'), findsOneWidget);
    expect(find.text('Monday standup'), findsOneWidget);
    expect(find.textContaining('always record my Monday standup'),
        findsOneWidget);
    expect(find.text('Family calls'), findsOneWidget);
    expect(find.text('Lunch off'), findsOneWidget);
    expect(find.text('12 lines'), findsOneWidget);
    expect(find.text('Remove'), findsNWidgets(3));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('empty rules show the hint', (t) async {
    await pump(
        t,
        RecordingPolicy.fromJson(
            {'retention_days': 0, 'rules': [], 'windows': [], 'recordings': []}));
    expect(find.textContaining('Ask Lead, for example'),
        findsOneWidget);
    expect(find.text('Forever'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a 404 hides the section', (t) async {
    await pump(t, null);
    expect(sectionHeader('Recording'), findsNothing);
    expect(sectionHeader('Rules'), findsNothing);
    expect(sectionHeader('Replies'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}

Finder sectionHeader(String text) => find.descendant(
      of: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.header == true),
      matching: find.text(text),
    );
