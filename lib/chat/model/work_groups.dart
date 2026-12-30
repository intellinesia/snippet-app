/// What sits between two chat messages, gathered into one place: the runs of
/// tool steps and the messages with other agents, in the order they came.
/// The desktop draws each group as one line beside the message it belongs
/// to; the phone can use the same rule.
class WorkGroup {
  WorkGroup(this.items, this.host);

  /// The items the group holds, in order.
  final List<int> items;

  /// The message the group's line sits beside, or null for a line of its own.
  final int? host;

  int get first => items.first;
  int get length => items.length;
}

/// Neighbouring items that [isWork] takes, as groups. Anything else breaks a
/// group: a message, an ask, a question, changed files, a picture, a wake-up.
/// A group sits beside the message it led to, the one after it, when
/// [canHost] takes that one, else beside the message before it. A message
/// holds one line: work on both sides of it, with nowhere else to go, joins
/// the line it already holds rather than stack a second one under it. Only
/// work with no message beside it at all stands on a line of its own.
List<WorkGroup> groupWork(int length,
    {required bool Function(int i) isWork,
    required bool Function(int i) canHost}) {
  final out = <WorkGroup>[];
  final held = <int, WorkGroup>{};
  bool can(int i) => i >= 0 && i < length && canHost(i);
  var i = 0;
  while (i < length) {
    if (!isWork(i)) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < length && isWork(j)) {
      j++;
    }
    final run = [for (var k = i; k < j; k++) k];
    if (can(j) && !held.containsKey(j)) {
      out.add(held[j] = WorkGroup(run, j));
    } else if (can(i - 1) && !held.containsKey(i - 1)) {
      out.add(held[i - 1] = WorkGroup(run, i - 1));
    } else if (held[i - 1] case final g?) {
      g.items.addAll(run);
    } else {
      out.add(WorkGroup(run, null));
    }
    i = j;
  }
  return out;
}
