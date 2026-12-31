import '../../tool_activity.dart';
import 'step.dart';

/// Above this many steps, a run's open list folds neighbouring steps of one
/// kind into one line. A short run reads fine one line per step.
const kFoldAbove = 12;

/// A line in a run's open list: one step, or several neighbouring steps of
/// one kind folded together ("Read 24 files").
class StepGroup {
  StepGroup._(this.kind, this.first, this.count);

  final StepKind kind;

  /// Where the group starts in the run, and how many steps it holds.
  final int first;
  int count;

  int get end => first + count;
  bool get folded => count > 1;

  /// The same group, [by] steps further on: for a stretch of a longer list.
  StepGroup shift(int by) => StepGroup._(kind, first + by, count);

  /// The group's place in the run, the same however the run grows: a fold
  /// that's open stays open as new steps arrive.
  String get key => '$first';
}

/// A run's steps as lines, in the order they happened. Steps of one kind in a
/// row fold into one line once the run is longer than [kFoldAbove]. A failed
/// step and the step under way are never folded: each keeps a line of its
/// own, so it can't hide inside a count.
///
/// [fold] decides for a stretch of a longer list, which folds by its whole
/// length.
List<StepGroup> foldSteps(List<ToolStep> steps,
    {bool live = false, bool? fold}) {
  final out = <StepGroup>[];
  fold ??= steps.length > kFoldAbove;
  for (final (i, s) in steps.indexed) {
    final kind = _kinds[s] ??= stepKind(s);
    final alone = !fold || _alone(s, live);
    final last = out.isEmpty ? null : out.last;
    if (!alone &&
        last != null &&
        last.kind == kind &&
        !_alone(steps[last.first], live)) {
      last.count++;
    } else {
      out.add(StepGroup._(kind, i, 1));
    }
  }
  return out;
}

// A step's kind never changes, and a long run is folded again on every
// event, so each step's is worked out once.
final _kinds = Expando<StepKind>();

final _failed = Expando<bool>();

bool _alone(ToolStep s, bool live) {
  if (s.running) return live;
  // A finished step's result is fixed, so whether it failed is too.
  return _failed[s] ??= stepStatus(s, live: live) == StepStatus.failed;
}

/// What a folded line says: "Read 24 files", "Edited 6 files" with the lines
/// added and taken out, "Ran 8 commands".
({String words, int added, int removed}) foldedSentence(
    StepKind kind, Iterable<ToolStep> steps) {
  final list = steps.toList();
  final n = list.length;
  String many(int n, String one, String more) => '$n ${n == 1 ? one : more}';
  switch (kind) {
    case StepKind.read:
      return (
        words: 'Read ${many(_distinct(list) ?? n, 'file', 'files')}',
        added: 0,
        removed: 0
      );
    case StepKind.edit:
      final changes = fileChanges(list);
      final files = {for (final c in changes) c.path}.length;
      return (
        words: 'Edited ${many(files == 0 ? n : files, 'file', 'files')}',
        added: changes.fold(0, (t, c) => t + c.added),
        removed: changes.fold(0, (t, c) => t + c.removed),
      );
    case StepKind.search:
      return (words: 'Searched ${many(n, 'time', 'times')}', added: 0, removed: 0);
    case StepKind.web:
      return (
        words: 'Looked on the web ${many(n, 'time', 'times')}',
        added: 0,
        removed: 0
      );
    case StepKind.command:
      return (words: 'Ran ${many(n, 'command', 'commands')}', added: 0, removed: 0);
    case StepKind.other:
      return (words: many(n, 'other step', 'other steps'), added: 0, removed: 0);
  }
}

/// How many different files a run of reads opened, when every read names one.
int? _distinct(List<ToolStep> reads) {
  final paths = <String>{};
  for (final s in reads) {
    final a = s.args;
    final p = a is Map
        ? '${a['path'] ?? a['AbsolutePath'] ?? a['file_path'] ?? ''}'.trim()
        : '';
    if (p.isEmpty) return null;
    paths.add(p);
  }
  return paths.length;
}
