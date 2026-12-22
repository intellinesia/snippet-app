import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/model/classify_session.dart';
import 'package:snippet/chat/model/session_view.dart';
import 'package:snippet/chat/model/transcript_item.dart';
import 'package:snippet/crew_status.dart';
import 'package:snippet/models.dart';
import 'package:snippet/needs_you.dart';
import 'package:snippet/platform.dart';
import 'package:snippet/screens/session_list_row.dart';
import 'package:snippet/theme.dart';

SessionInfo _session(String status, {bool settled = false}) =>
    SessionInfo.fromJson({
      'id': 's1',
      'title': 'Ship it',
      'status': status,
      'settled': settled,
      'agent_id': 'scout',
      'last_active': 1,
    });

Map<String, dynamic> _e(String kind, [Map<String, dynamic> extra = const {}]) =>
    {'kind': kind, ...extra};

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
}

void main() {
  group('B2-F1: model-error stops without presence', () {
    test('a failed session needs the user unless settled', () {
      expect(sessionNeedsYou(_session('failed')), isTrue);
      expect(sessionNeedsYou(_session('failed', settled: true)), isFalse);
      expect(sessionNeedsYou(_session('idle')), isFalse);
      expect(sessionAttentionState(_session('failed')).label, 'Stopped');
    });

    test('crew reads a failed desk as needs-you with no presence at all', () {
      final crew = deriveCrew([
        CoordinationAgent.fromJson({'id': 'scout', 'display_name': 'Scout'})
      ], [
        _session('failed')
      ]);
      expect(crew.single.state, CrewState.needsYou);
    });

    test('transcript alone: the latest model error waits on the user', () {
      final stopped = [
        _e('user_input', {'text': 'go'}),
        _e('assistant_text', {'text': 'Overloaded'}),
        _e('model_error', {'message': 'Overloaded'}),
      ];
      expect(transcriptStoppedAtError(stopped), isTrue);
      expect(
          needsUserAttention(
              UserAttention.transcript(status: 'idle', events: stopped)),
          isTrue);
      // An echo of the error text is not the model moving on.
      expect(
          transcriptStoppedAtError([
            ...stopped,
            _e('assistant_text', {'text': 'Overloaded'})
          ]),
          isTrue);
      final answered = [
        ...stopped,
        _e('user_input', {'text': 'retry'})
      ];
      expect(transcriptStoppedAtError(answered), isFalse);
      expect(
          needsUserAttention(
              UserAttention.transcript(status: 'idle', events: answered)),
          isFalse);
      expect(transcriptStoppedAtError([_e('user_input')]), isFalse);
    });

    test('session rows accept transcript events through the same factory', () {
      final events = [
        _e('model_error', {'message': 'Quota exhausted.'})
      ];
      expect(
          needsUserAttention(
              UserAttention.session(_session('idle'), events: events)),
          isTrue);
    });

    test('the transcript error card agrees with the predicate', () {
      final events = [
        _e('user_input', {'text': 'go'}),
        _e('model_error', {'message': 'Overloaded'}),
      ];
      SessionView view(List<Map<String, dynamic>> ev) =>
          classifySession(ev, const SessionCtx(sessionId: 's1', phone: true));
      // The stop sits above the composer; once got past it is gone.
      bool latest(SessionView v) =>
          v.above.whereType<ErrorRunItem>().any((e) => e.latest);
      expect(latest(view(events)), transcriptStoppedAtError(events));
      final moved = [
        ...events,
        _e('tool_call', {'tool_name': 'bash'})
      ];
      expect(latest(view(moved)), transcriptStoppedAtError(moved));
    });
  });

  group('B2-F2: agents are titled by name, never slug', () {
    test('humanName title-cases the id only when no name is known', () {
      final bare = CoordinationAgent.fromJson({'id': 'market-scout'});
      expect(bare.humanName, 'Market Scout');
      expect(bare.humanShortName, 'Market Scout');
      final named = CoordinationAgent.fromJson(
          {'id': 'market-scout', 'display_name': 'Scottie | Research'});
      expect(named.humanName, 'Scottie | Research');
      expect(named.humanShortName, 'Scottie');
      expect(agentIdTitle('lead'), 'Lead');
    });
  });

  group('flat palettes hold AA ink', () {
    test('fg3 and fg4 clear 4.5:1 on every surface of every flat palette', () {
      for (final p in allPresets) {
        for (final surface in [p.bg, p.surface1, p.surface2, p.surface3]) {
          for (final (token, ink) in [('fg3', p.fg3), ('fg4', p.fg4)]) {
            expect(_contrast(ink, surface), greaterThanOrEqualTo(4.5),
                reason: '${p.name} $token on $surface');
          }
        }
        // The ladder keeps its order: fg2 > fg3 > fg4.
        expect(_contrast(p.fg2, p.surface2),
            greaterThan(_contrast(p.fg3, p.surface2)),
            reason: p.name);
        expect(_contrast(p.fg3, p.surface2),
            greaterThan(_contrast(p.fg4, p.surface2)),
            reason: p.name);
      }
    });
  });

  group('quiet ink holds AA on raised fills', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      ThemeManager.instance.resetForTest();
    });

    // Phone quiet, desktop quiet (its own near-black palette) and quiet-light
    // on both: fg3/fg4 against surface3 and the popover menu fill.
    for (final (platform, name) in [
      (TargetPlatform.android, 'quiet'),
      (TargetPlatform.android, 'quiet-light'),
      (TargetPlatform.linux, 'quiet'),
      (TargetPlatform.linux, 'quiet-light'),
    ]) {
      test('$name on ${platform.name}', () async {
        debugDefaultTargetPlatformOverride = platform;
        final tm = ThemeManager.instance..resetForTest();
        await tm.setName(name);
        final p = currentTheme;
        final menu = kMobile ? p.surface2 : PaneRow.menuPlate;
        for (final (fill, fillName) in [
          (p.surface3, 'surface3'),
          (menu, 'menu')
        ]) {
          for (final (token, ink) in [('fg3', p.fg3), ('fg4', p.fg4)]) {
            expect(_contrast(ink, fill), greaterThanOrEqualTo(4.5),
                reason: '$name/${platform.name} $token on $fillName');
          }
        }
        // Graphite light gives fg3 and fg4 one value by design.
        expect(_contrast(p.fg3, p.surface3),
            greaterThanOrEqualTo(_contrast(p.fg4, p.surface3)),
            reason: '$name/${platform.name} ladder');
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });
}
