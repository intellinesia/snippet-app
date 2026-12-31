import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit.dart' show MkMorph;
import 'package:snippet/chat/activity_dock.dart';
import 'package:snippet/chat/activity_sheet.dart';
import 'package:snippet/chat/tool_call_row.dart';
import 'package:snippet/chat/tool_output_sheet.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/tool_activity.dart';
import 'package:snippet/tool_sheet.dart';
import 'package:snippet/transcript.dart';
import 'package:snippet/turn_changes_card.dart';

Widget wrap(Widget child) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: Center(child: SizedBox(width: 393, child: child))),
    );

void usePhone() {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
}

void resetPlatform() {
  debugDefaultTargetPlatformOverride = null;
}

ToolStep bashStep({bool running = false}) => ToolStep(
      tool: 'bash',
      args: const {'command': 'flutter test'},
      result: running
          ? null
          : const {
              'status': 'ok',
              'data': {'exit_code': 0, 'duration_ms': 8200, 'stdout': 'ok\n'}
            },
      startMs: running
          ? DateTime.now().millisecondsSinceEpoch - 2000
          : DateTime.now().millisecondsSinceEpoch - 8200,
      endMs: running ? null : DateTime.now().millisecondsSinceEpoch,
    );

void main() {
  testWidgets('phone collapsed tool row is a 48-high filled card',
      (tester) async {
    usePhone();
    await tester.pumpWidget(wrap(ToolCallRow(step: bashStep())));
    await tester.pump();

    expect(tester.getSize(find.byType(ToolCallRow)).height, 48);
    expect(find.text('8.2s'), findsOneWidget);
    final box = tester
        .widgetList<DecoratedBox>(find.descendant(
            of: find.byType(ToolCallRow), matching: find.byType(DecoratedBox)))
        .firstWhere((w) => w.decoration is BoxDecoration);
    final deco = box.decoration as BoxDecoration;
    expect(deco.color, AppColors.surface1);
    expect(deco.borderRadius, BorderRadius.circular(6));
    resetPlatform();
  });

  testWidgets('phone terminal card has bash label, neutral footer and copy',
      (tester) async {
    usePhone();
    await tester.pumpWidget(wrap(TerminalBlock(step: bashStep())));
    await tester.pump();

    expect(find.text('bash'), findsOneWidget);
    expect(find.text('exit 0'), findsNothing); // success needs no badge
    expect(find.text('Copy'), findsOneWidget);
    resetPlatform();
  });

  testWidgets('phone turn changes: a few files sit under one quiet line',
      (tester) async {
    usePhone();
    final opened = <String>[];
    await tester.pumpWidget(wrap(TurnChangesCard(
      event: const {
        'total_files': 2,
        'add': 12,
        'del': 3,
        'files': [
          {'path': 'lib/a.dart', 'add': 10, 'del': 2},
          {'path': 'lib/b.dart', 'add': 2, 'del': 1, 'status': 'added'},
        ],
      },
      onOpenChange: (f) => opened.add(f.path),
      onOpenAll: () => opened.add('all'),
    )));
    await tester.pump();

    expect(find.text('2 files changed'), findsOneWidget);
    expect(find.text('Review changes'), findsNothing);
    // No box around it, on the transcript like the work lines.
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('turn-changes-line')),
            matching: find.byWidgetPredicate((w) =>
                w is Container && w.decoration is BoxDecoration)),
        findsNothing);
    expect(find.textContaining('a.dart', findRichText: true), findsOneWidget);
    expect(find.textContaining('new file', findRichText: true), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('turn-change-lib/b.dart')));
    await tester.tap(find.text('2 files changed'));
    expect(opened, ['lib/b.dart'], reason: 'the line opens nothing for a few files');
    resetPlatform();
  });

  testWidgets('phone turn changes: many files open their own page',
      (tester) async {
    usePhone();
    var all = 0;
    await tester.pumpWidget(wrap(TurnChangesCard(
      event: {
        'total_files': 910,
        'add': 96603,
        'del': 38037,
        'files': [
          for (var i = 0; i < 12; i++)
            {'path': 'lib/f$i.dart', 'add': 100 - i, 'del': i},
        ],
      },
      onOpenAll: () => all++,
    )));
    await tester.pump();
    expect(find.text('910 files changed'), findsOneWidget);
    expect(find.text('+96,603'), findsOneWidget);
    expect(find.text('\u221238,037'), findsOneWidget);
    expect(find.textContaining('f0.dart', findRichText: true), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('turn-changes-line'))).height,
        lessThan(50), reason: 'one line, however many files');
    await tester.tap(find.text('910 files changed'));
    expect(all, 1);
    resetPlatform();
  });

  testWidgets(
      'tool output sheet shows the command, output and errors with no tabs',
      (tester) async {
    usePhone();
    await tester.pumpWidget(
        wrap(const ToolOutputSheet(input: 'cmd', output: 'out', error: 'err')));
    await tester.pump();

    expect(find.text('Input'), findsNothing);
    expect(find.text('Output'), findsNothing);
    expect(find.text('Error'), findsNothing);
    expect(find.text('cmd'), findsOneWidget);
    expect(find.text('out'), findsOneWidget);
    expect(find.text('err'), findsOneWidget);
    // One Copy each, all on one vertical line.
    final copies = find.byType(StepCopyButton);
    expect(copies, findsNWidgets(3));
    final rights = {
      for (var i = 0; i < 3; i++) tester.getRect(copies.at(i)).right
    };
    expect(rights.length, 1);
    resetPlatform();
  });

  for (final ios in [false, true]) {
    testWidgets(
        'tool output sheet clears the bottom inset once (${ios ? 'iOS' : 'Android'})',
        (tester) async {
      debugDefaultTargetPlatformOverride =
          ios ? TargetPlatform.iOS : TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => showToolOutputSheet(c,
                        input: 'cmd', output: 'out', error: ''),
                    child: const Text('open')))),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final body =
          tester.getRect(find.byKey(const ValueKey('tool-output-body')));
      final frame = tester.getRect(find.byType(StepOutBlock).last);
      // The inset is cleared once: by the body's own padding on Android, by
      // the card on iPhone, never by both.
      expect(844 - body.bottom, ios ? 56 : 0);
      expect(body.bottom - frame.bottom, ios ? 12 : 46);
      // Short output sizes the sheet to its content.
      expect(frame.top, greaterThan(844 - 260));
      resetPlatform();
    });
  }

  testWidgets('phone activity dock is a quiet centred Working line',
      (tester) async {
    usePhone();
    final batch = ToolBatch([bashStep(running: true)], running: true);
    await tester.pumpWidget(wrap(Align(
      alignment: Alignment.topCenter,
      child: ActivityDock(
          run: DockRun(
              batch, DateTime.now().subtract(const Duration(seconds: 4))),
          agentId: 'Sashy',
          onOpen: (_) {}),
    )));
    await tester.pump();

    // Board: "Working · 4s" with the morph, in a 44 target, no pill.
    final size = tester.getSize(find.byType(ActivityDock));
    expect(size.height, 44);
    expect(find.textContaining('Working · '), findsOneWidget);
    expect(find.byType(MkMorph), findsOneWidget);
    resetPlatform();
  });

  testWidgets('oversized output notice is informational, not failed',
      (tester) async {
    usePhone();
    const path = '/tmp/devin-overflows-1001/67ea4084/content.txt';
    final step = ToolStep(
      tool: 'context_limit',
      result: const {
        'status': 'error',
        'data': {
          'stdout':
              'Output exceeded display limit.\nFull output written to: $path',
        },
      },
    );
    expect(step.failed, isFalse);
    expect(stepChip(step)?.text, 'output saved');

    final batch = ValueNotifier(ToolBatch([step]));
    addTearDown(batch.dispose);
    await tester.pumpWidget(wrap(SizedBox(
      height: 420,
      child: ActivitySheet(batch: batch, scroll: ScrollController()),
    )));
    await tester.pump();

    expect(find.text('Failed'), findsNothing);
    expect(find.text('output saved'), findsOneWidget);
    expect(find.textContaining('Output saved to /tmp/devin-overflows'),
        findsOneWidget);
    resetPlatform();
  });

  testWidgets('a long run folds same-kind steps on the phone panel',
      (tester) async {
    usePhone();
    final now = DateTime.now().millisecondsSinceEpoch;
    ToolStep read(int i) => ToolStep(
          tool: 'read_file',
          args: {'path': 'lib/file_$i.dart'},
          result: const {'status': 'ok', 'data': {'content': 'x'}},
          startMs: now - 100,
          endMs: now,
        );
    final steps = [for (var i = 0; i < 13; i++) read(i), bashStep()];
    final batch = ValueNotifier(ToolBatch(steps));
    addTearDown(batch.dispose);
    await tester.pumpWidget(wrap(SizedBox(
      height: 700,
      child: ActivitySheet(batch: batch, scroll: ScrollController()),
    )));
    await tester.pump();
    // Thirteen reads become one line that says how many; the command stays.
    expect(find.text('Read 13 files'), findsOneWidget);
    expect(find.text('13'), findsNothing);
    expect(find.text('Read lib/file_0.dart'), findsNothing);
    await tester.tap(find.text('Read 13 files'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Read lib/file_0.dart'), findsOneWidget);
    resetPlatform();
  });

  group('phone steps panel, right edge', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    ToolStep read(String path) => ToolStep(
          tool: 'read_file',
          args: {'path': path},
          result: const {'status': 'ok', 'data': {'content': 'x'}},
          startMs: now - 100,
          endMs: now,
        );
    ToolStep other(String name) => ToolStep(
          tool: name,
          args: const {},
          result: const {'status': 'ok', 'data': {}},
          startMs: now - 100,
          endMs: now,
        );
    final failed = ToolStep(
      tool: 'bash',
      args: const {'command': 'make it'},
      result: const {
        'status': 'error',
        'error': {'message': 'exit 2'}
      },
      startMs: now - 100,
      endMs: now,
    );
    List<ToolStep> run() => [
          read('a.dart'), read('b.dart'), read('c.dart'),
          bashStep(),
          other('mystery_one'), other('mystery_two'),
          failed,
          read('d.dart'), read('d.dart'), read('d.dart'),
          bashStep(),
          // Enough steps that neighbours of one kind fold.
          for (var i = 0; i < 6; i++) ...[
            ToolStep(
              tool: 'bash',
              args: {'command': 'echo $i'},
              result: const {'status': 'ok', 'data': {'exit_code': 0}},
              startMs: now - 100,
              endMs: now,
            ),
            read('e$i.dart'),
          ],
        ];

    for (final scale in [1.0, 1.6]) {
      testWidgets('every chevron ends on one edge (text x$scale)',
          (tester) async {
        usePhone();
        addTearDown(resetPlatform);
        final batch = ValueNotifier(ToolBatch(run()));
        addTearDown(batch.dispose);
        await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
                body: Center(
                    child: SizedBox(
                        width: 393,
                        height: 900,
                        child: ActivitySheet(
                            batch: batch, scroll: ScrollController())))),
          ),
        ));
        await tester.pump();
        final groups = find.byKey(const ValueKey('rail-group-chevron'));
        final singles = find.byKey(const ValueKey('rail-step-chevron'));
        expect(groups, findsAtLeastNWidgets(3));
        expect(singles, findsWidgets);
        double right(Element e) =>
            tester.getRect(find.byElementPredicate((x) => x == e)).right;
        final edges = {
          for (final e in [...groups.evaluate(), ...singles.evaluate()])
            right(e).roundToDouble()
        };
        expect(edges, hasLength(1), reason: '$edges');
        // "Read 3 files" and "2 other steps" say how many; a file read three
        // times says 1 file, so it shows its 3.
        expect(find.byKey(const ValueKey('rail-group-count')), findsOneWidget);
        expect(find.descendant(
                of: find.byKey(const ValueKey('rail-group-count')),
                matching: find.text('3')).evaluate().isNotEmpty ||
            tester.widget<Text>(find.byKey(const ValueKey('rail-group-count'))).data == '3',
            isTrue);

        // An open group's rows end on the same edge.
        await tester.tap(find.text('Read 3 files'));
        await tester.pump(const Duration(milliseconds: 400));
        final open = {
          for (final e in singles.evaluate()) right(e).roundToDouble()
        };
        expect(open, edges);
        resetPlatform();
      });
    }
  });
}
