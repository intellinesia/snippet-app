import '../../github_models.dart';

/// Where a pull request stands, in words, and what can be done about it.
enum PrAct { none, ready, merge, resolve, update, reopen, auto }

typedef PrVerdict = ({String title, String detail, bool warn, PrAct act});

const _kReady = 'Ready to merge';

/// Merging is the next step, so Merge is the page's main button, not Review.
bool prMergeIsNext(PrDetail pr) => prVerdict(pr).title == _kReady;

PrVerdict prVerdict(PrDetail pr) {
  final s = pr.summary;
  PrVerdict say(String title, PrAct act,
          {String detail = '', bool warn = false}) =>
      (title: title, detail: detail, warn: warn, act: act);
  if (s.state == 'MERGED') return say('Merged into ${s.base}', PrAct.none);
  if (s.state == 'CLOSED') return say('Closed without merging', PrAct.reopen);
  if (s.draft) return say('This is still a draft', PrAct.ready);
  if (pr.autoMergeMethod.isNotEmpty) {
    final how = switch (pr.autoMergeMethod) {
      'SQUASH' => 'squash',
      'REBASE' => 'rebase',
      _ => 'merge commit',
    };
    final by = pr.autoMergeBy.isEmpty ? '' : ' Turned on by ${pr.autoMergeBy}.';
    return say('Merges by itself when ready', PrAct.auto,
        detail: 'With a $how, once every requirement is met.$by');
  }
  if (pr.mergeState == 'DIRTY' || pr.mergeable == 'CONFLICTING') {
    return say('Conflicts with ${s.base}', PrAct.resolve,
        detail: 'Resolve them on GitHub or locally, then push.', warn: true);
  }
  final failed = s.checks.where((c) => c.state == ChecksState.failing).length;
  final running = s.checks.any((c) => c.state == ChecksState.pending);
  final open = const {'CLEAN', 'HAS_HOOKS', 'UNSTABLE'}.contains(pr.mergeState);
  if (failed > 0) {
    return say('$failed ${failed == 1 ? 'check' : 'checks'} failed',
        pr.mergeState == 'BEHIND' ? PrAct.update : PrAct.merge,
        detail: open ? 'It can still be merged.' : '', warn: true);
  }
  if (s.reviewDecision == 'CHANGES_REQUESTED' && !open) {
    return say('Changes requested', PrAct.merge, warn: true);
  }
  return switch (pr.mergeState) {
    'BEHIND' => say('Out of date with ${s.base}', PrAct.update,
        detail: 'Update it so the merge uses the latest ${s.base}.',
        warn: true),
    'CLEAN' || 'HAS_HOOKS' when !running => say(_kReady, PrAct.merge),
    'CLEAN' || 'HAS_HOOKS' || 'UNSTABLE' => say(
        running ? 'Checks are still running' : _kReady, PrAct.merge,
        detail: running ? 'It can already be merged.' : ''),
    'BLOCKED' when running => say('Checks are still running', PrAct.merge),
    'BLOCKED' when s.reviewDecision != 'APPROVED' =>
      say('Waiting for a review', PrAct.merge, warn: true),
    'BLOCKED' =>
      say("${s.base}'s rules are not met yet", PrAct.merge, warn: true),
    _ => say('Checking whether it can merge', PrAct.none),
  };
}

/// Files under their folders, each folder where it first comes up. Files in
/// the root have no label.
List<({String folder, List<PrFile> files})> prFileGroups(List<PrFile> files) {
  final groups = <String, List<PrFile>>{};
  for (final f in files) {
    final slash = f.path.lastIndexOf('/');
    groups
        .putIfAbsent(slash < 0 ? '' : f.path.substring(0, slash), () => [])
        .add(f);
  }
  return [for (final e in groups.entries) (folder: e.key, files: e.value)];
}

/// Lines a diff leaves out before the hunk at [index]: [count] of them, from
/// [from] in the new file.
typedef DiffGap = ({int index, int from, int count});

final _hunk = RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@');

List<DiffGap> diffGaps(List<DiffLine> lines) {
  final out = <DiffGap>[];
  int? next;
  for (final (i, l) in lines.indexed) {
    if (l.kind != DiffKind.hunk) continue;
    final m = _hunk.firstMatch(l.text);
    if (m == null) continue;
    final len = int.parse(m.group(2) ?? '1');
    // With no new lines, git names the line before the hunk.
    final start = int.parse(m.group(1)!) + (len == 0 ? 1 : 0);
    if (next != null && start > next) {
      out.add((index: i, from: next, count: start - next));
    }
    next = start + len;
  }
  return out;
}

/// The skipped lines out of [content], or null when that is not the file the
/// diff was made from: every line the diff shows must be where it says.
List<String>? gapLines(List<DiffLine> lines, DiffGap gap, String content) {
  final have = content.split('\n');
  for (final l in lines) {
    final n = l.newLine;
    if (n != null && (n > have.length || have[n - 1] != l.text)) return null;
  }
  final end = gap.from - 1 + gap.count;
  return end > have.length ? null : have.sublist(gap.from - 1, end);
}
