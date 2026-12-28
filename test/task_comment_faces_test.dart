import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/models.dart';
import 'package:snippet/mochi.dart';

import 'task_checklist_test.dart' show ChecklistDaemon, showDetail;

var _sequence = 0;

/// Oldest first, as the service sends a room.
CoordinationEvent _post(String by, String body,
        {String? kind,
        String actor = 'agent',
        String type = 'message.posted'}) =>
    CoordinationEvent.fromJson({
      'event_id': 'e${++_sequence}',
      'thread_id': 'room-1',
      'partition_key': 'task:t1',
      'sequence': _sequence,
      'event_type': type,
      'actor_kind': actor,
      'actor_id': by,
      'payload_version': 1,
      'payload': {
        'body': body,
        'task_id': 't1',
        if (kind != null) 'kind': kind,
      },
      'idempotency_key': 'e$_sequence',
      'created_at': DateTime.utc(2026, 12, 20, 9, _sequence).toIso8601String(),
    });

class _Room extends ChecklistDaemon {
  _Room(this.posts, {this.log = const []});
  final List<CoordinationEvent> posts;
  final List<BoardEntry> log;
  @override
  Future<List<CoordinationEvent>> coordinationEvents(String threadId,
          {int afterSequence = 0, int limit = 100}) async =>
      [
        for (final e in posts)
          if (e.sequence > afterSequence) e
      ];
  @override
  Future<List<BoardEntry>> taskLog(String id, {int limit = 50}) async => log;
}

/// The speaker lines on show, top to bottom.
List<String> _speakers(WidgetTester t) {
  final found = find.byType(ReaderSpeaker).evaluate().toList()
    ..sort((a, b) => t
        .getTopLeft(find.byWidget(a.widget))
        .dy
        .compareTo(t.getTopLeft(find.byWidget(b.widget)).dy));
  return [for (final e in found) (e.widget as ReaderSpeaker).id];
}

Finder _card(String words) => find.ancestor(
    of: find.textContaining(words), matching: find.byType(FoldCard));

Future<void> _show(WidgetTester t, List<CoordinationEvent> posts,
    {List<BoardEntry> log = const [], double scale = 1}) async {
  await showDetail(t, _Room(posts, log: log), phone: false, scale: scale);
  t.view.physicalSize = const Size(1100, 1600);
  await t.pump();
}

void _desk(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      try {
        await body(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

void main() {
  setUp(() => _sequence = 0);

  _desk('an author is named once over a run, with group chat\'s face',
      (t) async {
    await _show(t, [
      _post('moss', 'First pass is up', kind: 'status'),
      _post('ada', 'Looks right to me', kind: 'note'),
      _post('ada', 'One nit on the copy', kind: 'note'),
      _post('moss', 'Nit fixed', kind: 'status'),
    ]);
    expect(_speakers(t), ['moss', 'ada', 'moss']);
    for (final e in find.byType(ReaderSpeaker).evaluate()) {
      final face = t.widget<AgentMochi>(find.descendant(
          of: find.byWidget(e.widget), matching: find.byType(AgentMochi)));
      expect((face.size, face.tile), (20, false));
    }
    // The cards under it leave the face and name to it.
    expect(
        find.descendant(
            of: find.byType(FoldCard), matching: find.byType(AgentMochi)),
        findsNothing);
    expect(find.text('Ada'), findsOneWidget);

    double gap(String above, String below) =>
        t.getTopLeft(_card(below)).dy - t.getBottomLeft(_card(above)).dy;
    expect(gap('One nit', 'Looks right'), kBubbleRunGap);
    expect(gap('Nit fixed', 'One nit'), greaterThan(kBubbleTurnGap + 20));
  });

  _desk('log entries and room posts by one agent make one run', (t) async {
    await _show(t, [
      _post('moss', 'Pushed the branch', kind: 'status')
    ], log: [
      BoardEntry.fromJson({
        'id': 7,
        'agent_id': 'moss',
        'kind': 'progress',
        'summary': 'Read the code',
        'created_at': '2026-12-20T08:59:00Z',
      })
    ]);
    expect(find.byType(FoldCard), findsNWidgets(2));
    expect(_speakers(t), ['moss']);
  });

  _desk('your words and quiet lines end a run', (t) async {
    await _show(t, [
      _post('moss', 'Before', kind: 'status'),
      _post('local', 'Please check the light theme', actor: 'human'),
      _post('moss', 'After', kind: 'status'),
    ]);
    expect(_speakers(t), ['moss', 'moss']);
    expect(find.text('You'), findsOneWidget);
  });

  _desk('a review verdict ends a run', (t) async {
    await _show(t, [
      _post('ada', 'Reading it now', kind: 'note'),
      CoordinationEvent.fromJson({
        'event_id': 'v1',
        'thread_id': 'room-1',
        'sequence': _sequence = 2,
        'event_type': 'task.verdict',
        'actor_kind': 'agent',
        'actor_id': 'ada',
        'payload': {
          'at': 1797757320,
          'by': 'ada',
          'findings_count': 0,
          'reason': '',
          'task_id': 't1',
          'task_title': 'Prepare the release',
          'verdict': 'approved',
        },
        'created_at': '2026-12-20T09:02:00Z',
      }),
      _post('ada', 'Good to go', kind: 'note'),
    ]);
    expect(find.textContaining('approved Prepare the release'), findsOneWidget);
    expect(_speakers(t), ['ada', 'ada']);
  });

  _desk('an opened comment starts where its closed line did', (t) async {
    final long = 'Measured every header. ${'More detail. ' * 30}';
    await _show(t, [_post('moss', long, kind: 'status')]);
    final words = find.textContaining('Measured every');
    final closed = t.getTopLeft(words).dx;
    await t.tap(find.byType(FoldCard));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('More detail. More detail.'), findsWidgets);
    expect(t.getTopLeft(words.last).dx, closed);
  });

  _desk('a question always says who asks, with the same face', (t) async {
    await _show(t, [
      _post('moss', 'Which theme first?', kind: 'question'),
      _post('moss', 'Started on the row', kind: 'status'),
    ]);
    expect(_speakers(t), ['moss', 'moss']);
    expect(find.textContaining('question'), findsOneWidget);
    expect(
        t.getTopLeft(find.byType(ReaderSpeaker).last).dy -
            t.getBottomLeft(_card('Started on the row')).dy,
        kBubbleTurnGap);
    expect(t.widgetList<AgentMochi>(find.byType(AgentMochi)).map((f) => f.size),
        isNot(contains(32)));
  });

  _desk('a screen reader hears who wrote every card', (t) async {
    final handle = t.ensureSemantics();
    await _show(t, [
      _post('ada', 'Looks right to me', kind: 'note'),
      _post('ada', 'One nit on the copy', kind: 'note'),
    ]);
    for (final words in ['Looks right', 'One nit']) {
      expect(
          find.ancestor(
              of: _card(words),
              matching: find.byWidgetPredicate(
                  (w) => w is Semantics && w.properties.label == 'Ada')),
          findsOneWidget);
    }
    handle.dispose();
  });

  _desk('speaker lines fit at 200% text', (t) async {
    await _show(
        t,
        [
          _post('moss', 'First pass is up', kind: 'status'),
          _post('ada', 'Which theme should go first?', kind: 'question'),
        ],
        scale: 2);
    expect(_speakers(t), ['ada', 'moss']);
    expect(t.takeException(), isNull);
  });
}
