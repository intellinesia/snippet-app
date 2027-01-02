import '../../chat/group_notice.dart' show groupHandoffBrief;
import '../../media_views.dart' show SentAttachmentMedia;
import '../../models.dart';
import '../../screens/tasks/task_sheet_parts.dart'
    show taskPostText, taskUpdateText;

/// One entry under a task's Updates, on the phone and the desktop: something
/// an agent or the user wrote, from the task's log or its room.
class TaskPost {
  const TaskPost.log(BoardEntry this.entry) : event = null;
  const TaskPost.room(CoordinationEvent this.event) : entry = null;
  final BoardEntry? entry;
  final CoordinationEvent? event;

  String get at => entry?.createdAt ?? event!.createdAt;
}

final _count = RegExp(r'^\d+ tool calls?\b');

/// A log entry somebody wrote. Older services also logged tool-call counts,
/// starts, and each helper's own notes.
bool _written(BoardEntry e) {
  final text = e.summary.trim();
  return e.kind != 'dispatched' &&
      taskUpdateText(e).isNotEmpty &&
      !text.startsWith('Automatic, ') &&
      !text.startsWith('lane ') &&
      !_count.hasMatch(text);
}

/// What the task's room shows: words, files and choices. Who joined, who has
/// the turn and what changed on the checklist are on the page already.
bool taskRoomPost(CoordinationEvent e) {
  final meta = e.payload['meta'];
  if (meta is List && meta.isNotEmpty) return true;
  switch (e.eventType) {
    case 'task.verdict':
      // Sent back: the findings are an entry of their own.
      return e.payload['verdict'] == 'approved';
    case 'task.lease_transferred':
      return groupHandoffBrief(e) != null;
    case 'task.progress':
      if (e.payload['lane'] != null) return false;
    case 'task.reported' || 'task.review_findings' || 'task.message':
      break;
    default:
      if (e.eventType.startsWith('task.')) return false;
  }
  return e.body.trim().isNotEmpty ||
      SentAttachmentMedia.hasAttachments('', field: e.payload['attachments']);
}

DateTime _time(String iso) =>
    DateTime.tryParse(iso)?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0);

/// The log and the task's room as one feed, newest first.
List<TaskPost> taskUpdates(
    Iterable<BoardEntry> log, Iterable<CoordinationEvent> room) {
  final posts = [
    for (final e in room)
      if (taskRoomPost(e)) e
  ];
  // An update is in both; the room's copy carries its files.
  final said = {for (final e in posts) (e.actorId, taskPostText(e.body))};
  final all = <(DateTime, int, TaskPost)>[];
  for (final e in log) {
    if (!_written(e)) continue;
    if (said.contains((e.agentId, taskPostText(e.summary)))) continue;
    all.add((_time(e.createdAt), all.length, TaskPost.log(e)));
  }
  // Same-second room posts keep their own order, newest first.
  for (final e in posts.reversed) {
    all.add((_time(e.createdAt), all.length, TaskPost.room(e)));
  }
  all.sort((a, b) {
    final t = b.$1.compareTo(a.$1);
    return t != 0 ? t : a.$2.compareTo(b.$2);
  });
  return [for (final (_, _, post) in all) post];
}
