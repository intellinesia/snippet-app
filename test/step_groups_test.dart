import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/chat/model/step_groups.dart';

// A long run folds steps of one kind in a row into one line; a failure and
// the step under way keep lines of their own; a short run doesn't fold.

ToolStep read(String p) => ToolStep(
    tool: 'read_file', args: {'path': p}, result: {'content': 'x'});
ToolStep edit(String p) => ToolStep(tool: 'change_files', args: {
      'changes': [
        {'action': 'replace', 'path': p, 'find': 'a', 'with': 'b\nc'}
      ]
    }, result: {'ok': true});
ToolStep cmd(String c, {bool failed = false}) => ToolStep(
    tool: 'bash',
    args: {'command': c},
    result: {'exit_code': failed ? 1 : 0, 'output': ''});

void main() {
  test('a short run keeps a line per step', () {
    final g = foldSteps([for (var i = 0; i < 12; i++) read('/f$i')]);
    expect(g.length, 12);
    expect(g.every((e) => !e.folded), isTrue);
  });

  test('a long run folds neighbours of one kind, in order', () {
    final steps = [
      for (var i = 0; i < 24; i++) read('/f$i'),
      for (var i = 0; i < 6; i++) edit('/e$i'),
      cmd('make'),
      cmd('make test', failed: true),
      cmd('make test'),
      cmd('git push'),
    ];
    final g = foldSteps(steps);
    expect([for (final e in g) (e.kind, e.count)], [
      (StepKind.read, 24),
      (StepKind.edit, 6),
      (StepKind.command, 1),
      (StepKind.command, 1),
      (StepKind.command, 2),
    ]);
    expect(foldedSentence(StepKind.read, steps.take(24)).words, 'Read 24 files');
    final e = foldedSentence(StepKind.edit, steps.skip(24).take(6));
    expect(e.words, 'Edited 6 files');
    expect((e.added, e.removed), (12, 6));
    expect(foldedSentence(StepKind.command, steps.skip(32)).words,
        'Ran 2 commands');
  });

  test('a thousand steps fold quickly', () {
    final steps = [
      for (var i = 0; i < 1000; i++)
        i % 50 == 7 ? cmd('t$i', failed: true) : read('/f${i % 40}')
    ];
    final w = Stopwatch()..start();
    final g = foldSteps(steps);
    w.stop();
    expect(g.where((e) => e.kind == StepKind.command).length, 20);
    expect(foldedSentence(StepKind.read, steps.take(7)).words, 'Read 7 files');
    expect(w.elapsedMilliseconds, lessThan(50));
  });
}
