import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// The sections of the desktop Tasks list, in order: what needs the user
/// first, then what is stuck, then what is moving.
enum DeskTaskSection {
  needsYou('Needs you'),
  blocked('Blocked'),
  working('Working'),
  todo('To do'),
  done('Done'),
  cancelled('Cancelled');

  const DeskTaskSection(this.label);
  final String label;

  /// Finished work starts closed; the user can open it.
  bool get closedAtFirst => this == done || this == cancelled;

  List<TaskStatus> get statuses => [
        for (final s in TaskStatus.values)
          if (of(s) == this) s
      ];

  /// A review needs the user's verdict. A blocked task cannot move until
  /// someone frees it, so it sits just under, above the work going on.
  static DeskTaskSection of(TaskStatus s) => switch (s) {
        TaskStatus.inReview => needsYou,
        TaskStatus.blocked => blocked,
        TaskStatus.inProgress => working,
        TaskStatus.todo => todo,
        TaskStatus.done => done,
        TaskStatus.failed || TaskStatus.cancelled => cancelled,
      };
}

/// Which sections the user opened or closed, kept on this device.
class DeskTaskFolds {
  DeskTaskFolds._();
  static final instance = DeskTaskFolds._();
  static const _key = 'desk_task_sections';

  final _set = <DeskTaskSection, bool>{};
  bool _loaded = false;

  bool isOpen(DeskTaskSection s) => _set[s] ?? !s.closedAtFirst;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      for (final e in p.getStringList(_key) ?? const <String>[]) {
        final [name, open] = e.split('=');
        final s = DeskTaskSection.values.where((v) => v.name == name);
        if (s.isNotEmpty) _set[s.first] = open == '1';
      }
    } catch (_) {}
  }

  void toggle(DeskTaskSection s) {
    _set[s] = !isOpen(s);
    unawaited(_save());
  }

  void open(DeskTaskSection s) {
    if (isOpen(s)) return;
    _set[s] = true;
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key,
          [for (final e in _set.entries) '${e.key.name}=${e.value ? 1 : 0}']);
    } catch (_) {}
  }

  @visibleForTesting
  void reset() {
    _set.clear();
    _loaded = false;
  }
}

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
