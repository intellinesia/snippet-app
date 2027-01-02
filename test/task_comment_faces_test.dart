import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/models.dart';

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

/// The names over the runs, top to bottom.
List<String?> _speakers(WidgetTester t) {
  final found = find
      .byWidgetPredicate((w) => w is ReaderBubble && !w.mine && w.firstOfRun)
      .evaluate()
      .toList()
    ..sort((a, b) => t
        .getTopLeft(find.byWidget(a.widget))
        .dy
        .compareTo(t.getTopLeft(find.byWidget(b.widget)).dy));
  return [for (final e in found) (e.widget as ReaderBubble).faceId];
}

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

  _desk('the conversation reads down, an author named once over a run',
      (t) async {
    await _show(t, [
      _post('moss', 'First pass is up', kind: 'status'),
      _post('ada', 'Looks right to me', kind: 'note'),
      _post('ada', 'One nit on the copy', kind: 'note'),
      _post('moss', 'Nit fixed', kind: 'status'),
    ]);
    expect(_speakers(t), ['moss', 'ada', 'moss']);
    expect(find.text('Ada'), findsOneWidget);
    double top(String words) => t.getTopLeft(find.textContaining(words)).dy;
    expect(top('First pass'), lessThan(top('Looks right')));
    expect(top('Looks right'), lessThan(top('One nit')));
    expect(top('One nit'), lessThan(top('Nit fixed')));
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
    expect(find.byType(ReaderBubble), findsNWidgets(2));
    expect(_speakers(t), ['moss']);
  });

  _desk('your words sit on the right and end a run', (t) async {
    await _show(t, [
      _post('moss', 'Before', kind: 'status'),
      _post('local', 'Please check the light theme', actor: 'human'),
      _post('moss', 'After', kind: 'status'),
    ]);
    expect(_speakers(t), ['moss', 'moss']);
    expect(t.getTopLeft(find.textContaining('light theme')).dx,
        greaterThan(t.getTopLeft(find.text('After')).dx));
  });

  _desk('an approval is one quiet line and ends a run', (t) async {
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
    expect(find.text('Ada approved this'), findsOneWidget);
    expect(_speakers(t), ['ada', 'ada']);
  });

  _desk('the page fits at 200% text', (t) async {
    await _show(
        t,
        [
          _post('moss', 'First pass is up', kind: 'status'),
          _post('ada', 'Which theme should go first?', kind: 'question'),
        ],
        scale: 2);
    expect(_speakers(t), ['moss', 'ada']);
    expect(t.takeException(), isNull);
  });
}
