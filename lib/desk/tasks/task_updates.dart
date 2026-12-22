import '../../models.dart';
import '../../screens/tasks/task_sheet_parts.dart' show taskUpdateText;

/// One entry under a task's Updates: a post, or a run of automatic ones.
sealed class TaskUpdate {
  const TaskUpdate();
}

/// Something an agent or the user wrote: a log entry or a room message.
class TaskPost extends TaskUpdate {
  const TaskPost.log(BoardEntry this.entry) : event = null;
  const TaskPost.room(CoordinationEvent this.event) : entry = null;
  final BoardEntry? entry;
  final CoordinationEvent? event;

  String get at => entry?.createdAt ?? event!.createdAt;
}

/// Consecutive entries nobody wrote, such as tool-call counts.
class TaskAutomatic extends TaskUpdate {
  const TaskAutomatic(this.entries);
  final List<BoardEntry> entries;
}

final _count = RegExp(r'^\d+ tool calls?\b');

bool taskEntryAutomatic(BoardEntry e) {
  final text = e.summary.trim();
  return text.isEmpty ||
      text.startsWith('Automatic, ') ||
      _count.hasMatch(taskUpdateText(e));
}

DateTime _time(String iso) =>
    DateTime.tryParse(iso)?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0);

/// The log and the task's room as one feed, newest first.
List<TaskUpdate> taskUpdates(
    Iterable<BoardEntry> log, Iterable<CoordinationEvent> room) {
  // A report can land in both; the room copy carries its files.
  final said = {for (final e in room) (e.actorId, e.body.trim())};
  final all = <(DateTime, int, TaskPost)>[];
  for (final e in log) {
    if (taskUpdateText(e).isEmpty) continue;
    if (said.contains((e.agentId, e.summary.trim()))) continue;
    all.add((_time(e.createdAt), all.length, TaskPost.log(e)));
  }
  // Same-second room posts keep their own order, newest first.
  for (final e in room.toList().reversed) {
    all.add((_time(e.createdAt), all.length, TaskPost.room(e)));
  }
  all.sort((a, b) {
    final t = b.$1.compareTo(a.$1);
    return t != 0 ? t : a.$2.compareTo(b.$2);
  });
  final out = <TaskUpdate>[];
  for (final (_, _, post) in all) {
    final e = post.entry;
    if (e == null || !taskEntryAutomatic(e)) {
      out.add(post);
    } else if (out.lastOrNull case TaskAutomatic(:final entries)) {
      entries.add(e);
    } else {
      out.add(TaskAutomatic([e]));
    }
  }
  return out;
}
