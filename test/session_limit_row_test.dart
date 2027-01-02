import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_list_model.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/device_events.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/routing_screen.dart' show limitLabel;
import 'package:snippet/session_status_updates.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

final int _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
final int _reset = _now + 3600;

SessionInfo _row(String id, {String status = 'idle', bool settled = false}) =>
    SessionInfo.fromJson({
      'id': id,
      'title': 'Session $id',
      'folder': '/w/repo',
      'status': status,
      'running': status == 'running',
      'settled': settled,
      'last_active': _now,
      'result_summary': 'Added the export button',
    });

DeviceEvent _stopped(Map<String, dynamic>? why, {bool explicitNull = false}) =>
    DeviceEvent.decode(jsonEncode({
      'session': 's',
      'title': 'Session s',
      'workspace': '/w/repo',
      'kind': 'idle',
      'status': 'idle',
      if (why != null || explicitNull) 'why': why,
    }))!;

Map<String, dynamic> _reached({int? at}) => {
      'kind': 'limit_reached',
      'profile': 'opus',
      'resets_at': at ?? _reset,
      'options': ['astra'],
    };

LimitStop? _limitOf(List<Map<String, dynamic>> events,
        {String status = 'idle', Map<String, dynamic>? why}) =>
    sessionLimitStop(HarnessState.fromJson({
      'status': status,
      'events': events,
      'why': why ?? {'kind': 'turn_end'},
    }));

Future<void> _pump(WidgetTester t, SessionInfo s, {bool selected = false}) =>
    t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Material(
        child: SizedBox(
          width: 360,
          child: DeskListRow(
              item: deskItems(sessions: [s]).single,
              selected: selected,
              onOpen: () {}),
        ),
      ),
    ));

Finder get _timer =>
    find.byWidgetPredicate((w) => w is AppIcon && w.name == 'timer');

void main() {
  group('what a stop says', () {
    test('a live event carries the limit; an ordinary end does not', () {
      expect(_stopped({'kind': 'limit', 'resets_at': _reset}).limit?.resetsAt,
          _reset);
      expect(_stopped({'kind': 'limit'}).limit, (resetsAt: null));
      expect(_stopped({'kind': 'turn_end'}).limit, isNull);
      expect(_stopped(null).limit, isNull);
    });

    test('a transcript that ends at a limit counts, however it was reported',
        () {
      final before = [
        {'kind': 'user_input', 'text': 'Go'},
        {'kind': 'assistant_text', 'text': "You've hit your 5-hour limit"},
      ];
      expect(_limitOf([...before, _reached()])?.resetsAt, _reset);
      expect(
          _limitOf([
            ...before,
            _reached(at: _now),
            {'kind': 'limit_wait', 'profile': 'opus', 'resets_at': _reset},
          ])?.resetsAt,
          _reset);
      expect(_limitOf(before), isNull);
      expect(
          _limitOf(before, why: {'kind': 'limit', 'resets_at': _reset})
              ?.resetsAt,
          _reset);
    });

    test('anything after the limit ends it, and so does running', () {
      for (final next in [
        {'kind': 'user_input', 'text': 'Carry on'},
        {'kind': 'steer', 'text': 'Carry on'},
        {'kind': 'assistant_text', 'text': 'Done'},
        {'kind': 'tool_call', 'name': 'bash'},
        {'kind': 'profile_switched', 'from': 'opus', 'to': 'astra'},
      ]) {
        expect(_limitOf([_reached(), next]), isNull, reason: next['kind']);
      }
      expect(_limitOf([_reached()], status: 'running'), isNull);
      expect(
          _limitOf([
            _reached(),
            {'kind': 'profile_switched', 'from': 'opus', 'to': 'astra'},
          ], why: {
            'kind': 'limit',
            'resets_at': _reset
          }),
          isNull);
    });

    test('a delta frame keeps, then drops, the reason', () {
      final limited = HarnessState.fromJson({'status': 'running', 'events': []})
          .applyDelta({
        'status': 'idle',
        'why': {'kind': 'limit', 'resets_at': _reset},
        'new_events': [],
      });
      expect(sessionLimitStop(limited)?.resetsAt, _reset);
      expect(
          sessionLimitStop(
              limited.applyDelta({'status': 'running', 'new_events': []})),
          isNull);
    });
  });

  group('live updates without a list reload', () {
    late SessionStatusUpdates updates;
    late SessionInfo row;
    const unknown = (resetsAt: null);

    void receive(DeviceEvent event) {
      updates.record(event.session, event.status, limit: event.limit);
      row = updates.apply(row, event.status);
    }

    setUp(() {
      updates = SessionStatusUpdates();
      row = _row('s');
      receive(_stopped({'kind': 'limit'}));
      expect(row.limit, unknown);
      expect(updates.limitFor('s'), unknown);
    });

    test('an expired reset clears a limit with an unknown reset', () {
      receive(_stopped({'kind': 'limit', 'resets_at': _now - 1}));
      expect(row.limit, isNull);
      expect(updates.limitFor('s'), isNull);
      expect(updates.nextReset, isNull);
    });

    test('missing or null why keeps a limit with an unknown reset', () {
      for (final event in [
        _stopped(null),
        _stopped(null, explicitNull: true)
      ]) {
        receive(event);
        expect(row.limit, unknown);
        expect(updates.limitFor('s'), unknown);
        expect(updates.nextReset, isNull);
      }
    });
  });

  group('across list reloads', () {
    final limit = (resetsAt: _reset);

    test('the limit outlives reloads until the session leaves idle', () {
      final updates = SessionStatusUpdates()..record('s', 'idle', limit: limit);
      LimitStop? reload([String status = 'idle']) {
        final rows = [_row('s', status: status), _row('other')];
        updates.merge(rows, since: updates.revision);
        expect(rows.last.limit, isNull);
        return rows.first.limit;
      }

      expect(reload(), limit);
      expect(reload(), limit);
      // The turn end that follows a limit found in the transcript.
      updates.record('s', 'idle');
      expect(reload(), limit);

      expect(reload('running'), isNull);
      expect(reload(), isNull);

      updates.record('s', 'idle', limit: limit);
      updates.record('s', 'running');
      updates.record('s', 'idle');
      expect(reload(), isNull);
    });

    test('a gap in the events or another machine forgets it', () {
      for (final forget in [
        (SessionStatusUpdates u) => u.forgetLimits(),
        (SessionStatusUpdates u) => u.clear(),
        (SessionStatusUpdates u) => u.setLimit('s', null),
      ]) {
        final updates = SessionStatusUpdates()
          ..record('s', 'idle', limit: limit);
        forget(updates);
        final rows = [_row('s')];
        updates.merge(rows, since: updates.revision);
        expect(rows.single.limit, isNull);
      }
    });
  });

  group('the row', () {
    testWidgets('names the limit and its reset instead of the last report',
        (t) async {
      final s = _row('s').withLimit((resetsAt: _reset));
      final text = 'Limit reached, resets ${limitLabel(_reset)}';
      for (final selected in [false, true]) {
        await _pump(t, s, selected: selected);
        expect(find.text(text), findsOneWidget);
        expect(_timer, findsOneWidget);
        expect(find.text('Added the export button'), findsNothing);
      }
      final spoken = deskItemSpoken(deskItems(sessions: [s]).single);
      expect(spoken, contains(text));
      expect(spoken, isNot(contains('Added the export button')));
    });

    testWidgets('an expired limit clears but an unknown reset stays',
        (t) async {
      await _pump(t, _row('s').withLimit((resetsAt: null)));
      expect(find.text('Stopped at a usage limit'), findsOneWidget);
      await _pump(t, _row('s').withLimit((resetsAt: _now - 60)));
      expect(_timer, findsNothing);
      expect(find.text('Added the export button'), findsOneWidget);
    });

    testWidgets('an ordinary, working or settled session is unchanged',
        (t) async {
      final limit = (resetsAt: _reset);
      for (final s in [
        _row('s'),
        _row('s').withLimit(limit).withStatus('running'),
        _row('s', settled: true).withLimit(limit),
      ]) {
        await _pump(t, s);
        expect(_timer, findsNothing);
        expect(find.textContaining('imit'), findsNothing);
      }
    });
  });
}
