import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/tasks/task_sections.dart';
import 'package:snippet/desk/tasks/task_updates.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/tasks/task_view.dart';

TaskItem _task(String id, String status, {String by = 'agent'}) =>
    TaskItem.fromJson({
      'id': id,
      'title': id,
      'status': status,
      'created_by_kind': by,
      'created_by_id': 'acra',
      'updated_at': '2026-12-01T10:00:00Z',
    });

BoardEntry _entry(int id, String at, String summary) => BoardEntry.fromJson({
      'id': id,
      'agent_id': 'acra',
      'kind': 'progress',
      'summary': summary,
      'created_at': '2026-12-01T$at:00Z',
    });

CoordinationEvent _post(int n, String at, String body,
        {String type = 'coordination_message.posted',
        Map<String, Object?> more = const {}}) =>
    CoordinationEvent.fromJson({
      'event_id': 'e$n',
      'thread_id': 'task:t',
      'sequence': n,
      'event_type': type,
      'actor_kind': 'agent',
      'actor_id': 'acra',
      'payload': {'body': body, ...more},
      'created_at': '2026-12-01T$at:00Z',
    });

String _say(TaskPost u) => switch (u) {
      TaskPost(:final entry?) => entry.summary,
      TaskPost(:final event) => 'room ${event!.body}',
    };

void main() {
  test('a review needs the user, a blocked task sits under it, and empty '
      'sections are left out', () {
    final groups = deskTaskGroups([
      _task('c', 'cancelled'),
      _task('f', 'failed'),
      _task('b', 'blocked'),
      _task('r', 'in_review'),
    ], TaskSort.updated);
    expect([
      for (final g in groups) g.section
    ], [
      DeskTaskSection.needsYou,
      DeskTaskSection.blocked,
      DeskTaskSection.cancelled,
    ]);
    expect(
        [for (final t in groups.last.tasks) t.id], unorderedEquals(['c', 'f']));
  });

  test('every status is under All and exactly one other filter', () {
    for (final s in TaskStatus.values) {
      expect(DeskTaskFilter.all.matches(s), isTrue);
      expect(DeskTaskFilter.values.skip(1).where((f) => f.matches(s)),
          hasLength(1),
          reason: s.wire);
    }
  });

  test('the owner falls back to the agent that filed it, never a person', () {
    expect(deskTaskOwner(_task('a', 'todo'), const {}, const {}), 'acra');
    expect(
        deskTaskOwner(_task('a', 'todo', by: 'human'), const {}, const {}), '');
  });

  test('the feed is what was written, newest first and once', () {
    final updates = taskUpdates([
      _entry(6, '10:06', 'Automatic, the session wrote no report: 12 tool calls'),
      _entry(5, '10:05', '12 tool calls'),
      _entry(4, '10:04', 'lane Look it up: found it'),
      _entry(3, '10:03', 'All of it works'),
      _entry(2, '10:02', 'Wrote the list'),
      _entry(1, '10:01', 'From before the room held updates'),
    ], [
      _post(1, '10:00', 'Started on it', type: 'task.dispatched'),
      _post(2, '10:02', 'Wrote the list', type: 'task.progress'),
      _post(3, '10:02', 'helper note',
          type: 'task.progress', more: {'lane': 'Look it up'}),
      _post(4, '10:03', 'Task reported done: All of it works',
          type: 'task.reported'),
      _post(5, '10:04', 'acra joined', type: 'task.agent_assigned'),
      _post(6, '10:05', 'Looks right'),
      _post(7, '10:06', '',
          type: 'task.verdict', more: {'verdict': 'approved'}),
      _post(8, '10:07', '',
          type: 'task.verdict', more: {'verdict': 'sent_back'}),
    ]);
    expect(updates.map(_say), [
      'room ',
      'room Looks right',
      'room Task reported done: All of it works',
      'room Wrote the list',
      'From before the room held updates',
    ]);
  });
}
