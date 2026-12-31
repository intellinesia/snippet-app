import '../tool_activity.dart' show ToolStep, quietStep;
import 'group_notice.dart' show groupHandoffBrief;
import 'model/thread_item.dart';

/// Quiet lines in a chat (joins, restarts, turns passed) that follow an
/// agent's message join that message's marks at its right, as rows of their
/// own when the marks open. [marks] holds them by the message's index, and
/// [hidden] the lines that no longer have a row. A line with no agent
/// message before it, since your last message, keeps its own row.
({Map<int, List<ToolStep>> marks, Set<int> hidden}) chatQuietMarks(
    List<ThreadItem> items) {
  final marks = <int, List<ToolStep>>{};
  final hidden = <int>{};
  int? host;
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final e = item.event;
    if (item is ThreadSystemLine && groupHandoffBrief(e) == null) {
      if (host != null && !item.dayBreak) {
        final turn = e.payload['kind'] == 'handoff' ||
            e.eventType == 'group.handoff' ||
            e.eventType == 'task.lease_transferred';
        (marks[host] ??= []).add(quietStep(turn ? 'switch' : 'note', item.text));
        hidden.add(i);
      }
      continue;
    }
    if (e.actorKind == 'human' || item.dayBreak) {
      host = null;
      if (e.actorKind == 'human') continue;
    }
    if (item is ThreadMessage) host = i;
  }
  return (marks: marks, hidden: hidden);
}
