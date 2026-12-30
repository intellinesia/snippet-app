/// What sits between two chat messages, gathered into one place: the runs of
/// tool steps and the messages with other agents, in the order they came.
/// The desktop draws each group as one line beside the message it belongs
/// to; the phone can use the same rule.
class WorkGroup {
  const WorkGroup(this.first, this.end, this.host);

  /// The items the group holds: [first] up to, not including, [end].
  final int first, end;

  /// The message the group's line sits beside, or null for a line of its own.
  final int? host;

  int get length => end - first;
  Iterable<int> get items sync* {
    for (var i = first; i < end; i++) {
      yield i;
    }
  }
}

/// Neighbouring items that [isWork] takes, as groups. Anything else breaks a
/// group: a message, an ask, a question, changed files, a picture, a wake-up.
/// A group sits beside the message it led to, the one after it, when
/// [canHost] takes that one, else beside the message before it, else on a
/// line of its own. A message
/// holds at most one group.
List<WorkGroup> groupWork(int length,
    {required bool Function(int i) isWork,
    required bool Function(int i) canHost}) {
  final out = <WorkGroup>[];
  final hosting = <int>{};
  bool free(int i) =>
      i >= 0 && i < length && !hosting.contains(i) && canHost(i);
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
    final host = free(j)
        ? j
        : free(i - 1)
            ? i - 1
            : null;
    if (host != null) hosting.add(host);
    out.add(WorkGroup(i, j, host));
    i = j;
  }
  return out;
}
