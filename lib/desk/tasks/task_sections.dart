import '../../models.dart';
import '../../screens/tasks/task_phone.dart' show taskOwnerAgent;
import '../../screens/tasks/task_view.dart';

/// The filters above the desktop Tasks list.
enum DeskTaskFilter {
  all('All'),
  open('Open'),
  done('Done'),
  cancelled('Cancelled');

  const DeskTaskFilter(this.label);
  final String label;

  bool matches(TaskStatus s) => switch (this) {
        all => true,
        open => !s.isTerminal,
        done => s == TaskStatus.done,
        cancelled => s == TaskStatus.cancelled || s == TaskStatus.failed,
      };
}

/// The sections of the desktop Tasks list, in order.
enum DeskTaskSection {
  needsYou('Needs you'),
  working('Working now'),
  todo('To do'),
  done('Done'),
  cancelled('Cancelled');

  const DeskTaskSection(this.label);
  final String label;

  /// Finished work folds to its latest few rows.
  bool get folds => this == done || this == cancelled;

  List<TaskStatus> get statuses => [
        for (final s in TaskStatus.values)
          if (of(s) == this) s
      ];

  /// Only a verdict needs the user here. A blocked task waits with the ones
  /// not started, a failed one sits with the ones that came to nothing.
  static DeskTaskSection of(TaskStatus s) => switch (s) {
        TaskStatus.inReview => needsYou,
        TaskStatus.inProgress => working,
        TaskStatus.todo || TaskStatus.blocked => todo,
        TaskStatus.done => done,
        TaskStatus.failed || TaskStatus.cancelled => cancelled,
      };
}

/// How many rows a folded section keeps.
const deskTaskKeep = 3;

typedef DeskTaskGroup = ({DeskTaskSection section, List<TaskItem> tasks});

/// Tasks in their sections, empty ones left out, each sorted by [sort].
List<DeskTaskGroup> deskTaskGroups(Iterable<TaskItem> tasks, TaskSort sort) {
  final by = <DeskTaskSection, List<TaskItem>>{};
  for (final t in sortTasks(tasks, sort)) {
    (by[DeskTaskSection.of(t.status)] ??= []).add(t);
  }
  return [
    for (final s in DeskTaskSection.values)
      if (by[s] case final list?) (section: s, tasks: list),
  ];
}

/// The agent on the task's session, else the agent that filed it, else ''.
String deskTaskOwner(TaskItem t, Map<String, SessionInfo> sessions,
        Map<String, String> names) =>
    taskOwnerAgent(t, sessions, names)?.id ??
    (t.createdByKind == 'agent' ? t.createdById : '');
