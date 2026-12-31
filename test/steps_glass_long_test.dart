import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/desk/reader/work_log.dart';
import 'package:snippet/theme.dart';

// A run of a hundred steps or more: the glass folds neighbours of one kind
// into one line, keeps each failure on a line of its own, opens at the first
// failure from "failed", and builds only the lines in view.

ToolStep _read(int i) => ToolStep(
    tool: 'read_file',
    args: {'path': '/src/file$i.dart'},
    result: {'status': 'ok', 'data': {'content': 'a\nb'}},
    startMs: 1000,
    endMs: 1100);
ToolStep _edit(int i) => ToolStep(
    tool: 'change_files',
    args: {
      'changes': [
        {'action': 'replace', 'path': '/src/e$i.dart', 'find': 'a', 'with': 'b\nc'}
      ]
    },
    result: {'status': 'ok', 'data': {}},
    startMs: 1000,
    endMs: 1100);
ToolStep _bash(String c, {int code = 0}) => ToolStep(
    tool: 'bash',
    args: {'command': c},
    result: {
      'status': 'ok',
      'data': {'exit_code': code, 'stdout': code == 0 ? 'ok' : 'Expected: 1'}
    },
    startMs: 1000,
    endMs: 4000);

/// Reads, edits and commands in turns of 12, with a failed test every 100.
List<ToolStep> run(int n) => [
      for (var i = 0; i < n; i++)
        if (i % 100 == 60)
          _bash('flutter test test/t$i.dart', code: 1)
        else
          switch ((i ~/ 12) % 3) {
            0 => _read(i),
            1 => _edit(i),
            _ => _bash('dart analyze lib/f$i.dart'),
          }
    ];

Widget _app(List<ToolStep> steps) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: RunTag(steps: steps, open: false, onTap: () {}),
          ),
        ),
      ),
    );

Widget _wrap(Widget child) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: Padding(
              padding: const EdgeInsets.all(40),
              child: SizedBox(width: 700, child: child)),
        ),
      ),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  Future<void> big(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1200, 900);
    addTearDown(t.view.reset);
  }

  testWidgets('120 steps fold by kind; a group unfolds in place',
      variant: mac, (t) async {
    await big(t);
    await t.pumpWidget(_app(run(120)));
    await t.tap(find.text('120'));
    await t.pumpAndSettle();
    expect(find.text('Read 12 files'), findsNWidgets(4));
    expect(find.text('Edited 12 files'), findsNWidgets(3));
    // The failure stands alone, between the commands around it.
    expect(find.text('Ran 11 commands'), findsOneWidget);
    expect(find.textContaining('flutter test'), findsOneWidget);
    await t.tap(find.text('Read 12 files').first);
    await t.pumpAndSettle();
    expect(find.textContaining('file0.dart'), findsOneWidget);
    expect(find.textContaining('file11.dart'), findsOneWidget);
    await t.tap(find.text('Read 12 files').first);
    await t.pumpAndSettle();
    expect(find.textContaining('file0.dart'), findsNothing);
    // An edit's lines taken out read with a real minus, as the group's do.
    await t.tap(find.text('Edited 12 files').first);
    await t.pumpAndSettle();
    expect(find.textContaining('+2 −1'), findsWidgets);
    expect(find.textContaining('-1'), findsNothing);
  });

  testWidgets('"failed" opens the steps at the first failure', variant: mac,
      (t) async {
    await big(t);
    await t.pumpWidget(_app(run(1000)));
    // The red count opens the steps at the first failure.
    await t.tap(find.byKey(const ValueKey('run-failed-count')));
    await t.pumpAndSettle();
    final glass = t.getRect(find.bySemanticsLabel('Steps'));
    final fail = t.getRect(find.textContaining('t60.dart'));
    expect(glass.contains(fail.center), isTrue);
  });

  testWidgets('a run still going opens at its newest step and follows it',
      variant: mac, (t) async {
    await big(t);
    final running =
        ToolStep(tool: 'bash', args: {'command': 'make step'}, startMs: 1000);
    var steps = [...run(200), running];
    Finder inGlass(String w) => find
        .descendant(
            of: find.bySemanticsLabel('Steps'),
            matching: find.textContaining(w))
        .last;
    late StateSetter set;
    await t.pumpWidget(_wrap(StatefulBuilder(builder: (c, s) {
      set = s;
      return WorkFold(steps: steps, open: false, onTap: () {}, running: true);
    })));
    await t.tap(find.text('201'));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 100));
    final glass = t.getRect(find.bySemanticsLabel('Steps'));
    expect(glass.contains(t.getRect(inGlass('make step')).center), isTrue);
    // Two more steps come in: the newest is still in view.
    set(() => steps = [
          ...run(200),
          _bash('make step'),
          ToolStep(tool: 'bash', args: {'command': 'make last'}, startMs: 1000),
        ]);
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(glass.contains(t.getRect(inGlass('make last')).center), isTrue);
  });

  for (final n in [10, 100, 300, 1000]) {
    testWidgets('$n steps open quickly and build only what shows',
        variant: mac, (t) async {
      await big(t);
      final steps = run(n);
      await t.pumpWidget(_app(steps));
      // Warm up once, so the timing is the glass and not the first frame.
      await t.tap(find.text('$n'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      final w = Stopwatch()..start();
      await t.tap(find.text('$n'));
      await t.pump();
      final first = w.elapsedMicroseconds;
      await t.pumpAndSettle();
      w.stop();
      // ignore: avoid_print
      print('STEPS $n: first frame ${(first / 1000).toStringAsFixed(1)} ms, '
          'open ${(w.elapsedMicroseconds / 1000).toStringAsFixed(1)} ms');
      expect(find.text('Read 12 files').evaluate().length, lessThan(40));
      expect(find.byType(StepDot).evaluate().length, lessThan(80));
      // Before folding, 1,000 steps took about 870 ms here.
      expect(first, lessThan(600000));
    });
  }
}
