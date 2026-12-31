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

CoordinationEvent _post(int n, String at, String body) =>
    CoordinationEvent.fromJson({
      'event_id': 'e$n',
      'thread_id': 'task:t',
      'sequence': n,
      'event_type': 'coordination_message.posted',
      'actor_kind': 'agent',
      'actor_id': 'acra',
      'payload': {'body': body},
      'created_at': '2026-12-01T$at:00Z',
    });

String _say(TaskUpdate u) => switch (u) {
      TaskAutomatic(:final entries) => 'auto ${entries.length}',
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

  test('log and room merge newest first, with automatic runs folded', () {
    final updates = taskUpdates([
      _entry(4, '10:05', '12 tool calls'),
      _entry(3, '10:04', '3 tool calls'),
      _entry(2, '10:02', 'Wrote the list'),
      _entry(1, '10:01', '1 tool call'),
    ], [
      _post(1, '10:02', 'Wrote the list'),
      _post(2, '10:03', 'Looks right'),
    ]);
    expect(updates.map(_say),
        ['auto 2', 'room Looks right', 'room Wrote the list', 'auto 1']);
  });
}
