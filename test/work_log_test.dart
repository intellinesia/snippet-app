import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/chat/model/classify_session.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/desk/desk_search_field.dart';
import 'package:snippet/desk/reader/step_page.dart';
import 'package:snippet/desk/reader/work_log.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/transcript.dart';

ToolStep bash(String command, {int code = 0, String out = '', StepMark? mark}) =>
    ToolStep(
        tool: 'bash',
        args: {'command': command},
        result: {
          'status': 'ok',
          'data': {'exit_code': code, 'stdout': out}
        },
        startMs: 1000,
        endMs: 46000,
        mark: mark);

ToolStep read(String path, {bool ok = true}) => ToolStep(
        tool: 'read_file',
        args: {'path': path},
        result: {
          'status': ok ? 'ok' : 'error',
          if (!ok) 'error': {'message': 'No such file'}
        });

ToolStep edit(String path, String find, String to) => ToolStep(
        tool: 'change_files',
        args: {
          'changes': [
            {'action': 'replace', 'path': path, 'find': find, 'with': to}
          ]
        },
        result: {'status': 'ok'});

List<WorkRow> rows(List<ToolStep> steps, {bool live = false}) =>
    workRows([for (final (i, s) in steps.indexed) ('$i', s)], live: live);

Future<void> pump(WidgetTester t, List<ToolStep> steps,
    {bool live = false,
    bool stopped = false,
    void Function(String)? onOpenFile,
    VoidCallback? onLeave}) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: SingleChildScrollView(
        child: WorkLogScope(
          onOpenFile: onOpenFile,
          onLeave: onLeave,
          child: WorkLog(live: live, stopped: stopped, rows: [
            for (final (i, s) in steps.indexed)
              DenseToolRow(s, key: ValueKey('s$i')),
          ]),
        ),
      ),
    ),
  ));
}

void desktop(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await body(t);
        await t.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

void main() {
  test('every call keeps its own row, in order', () {
    final r = rows([
      read('lib/a.dart'),
      read('lib/b.dart'),
      bash('make'),
      read('lib/c.dart'),
      read('lib/gone.dart', ok: false),
      read('lib/d.dart'),
    ]);
    expect(r.map((e) => '${e.verb} ${e.subject}'), [
      'Read a.dart',
      'Read b.dart',
      'Ran make',
      'Read c.dart',
      'Read gone.dart',
      'Read d.dart',
    ]);
    expect(r[4].state, WorkState.failed);
  });

  test('each outcome has its own words, and only a failure is a failure', () {
    const cut = ToolStep(tool: 'bash', args: {
      'command': 'make'
    }, result: {
      'status': 'error',
      'error': {'code': 'interrupted'}
    });
    const open = ToolStep(tool: 'bash', args: {'command': 'make'});
    for (final (step, live, icon, verb, state) in [
      (bash('make'), false, 'terminal', 'Ran', WorkState.done),
      // A failure and a cut-off step keep their own icon and words; the end
      // of the row says what happened.
      (bash('make', code: 2), false, 'terminal', 'Ran', WorkState.failed),
      (cut, false, 'terminal', 'Ran', WorkState.stopped),
      (open, true, 'terminal', 'Running', WorkState.running),
      (open, false, 'minus', 'No result received', WorkState.unknown),
      (open.marked(StepMark.waiting), true, 'hand', 'Waiting for your approval',
          WorkState.waiting),
      (bash('make', code: 1, mark: StepMark.denied), false, 'x', 'Denied',
          WorkState.denied),
    ]) {
      final r = rows([step], live: live).single;
      expect((r.icon, r.verb, r.state), (icon, verb, state));
    }
    expect(rows([bash('make', code: 2)]).single.facts, ['exit 2', 'Failed']);
    expect(rows([cut]).single.facts, ['Cut off']);
  });

  test('a command is shown as it was written', () {
    expect(rows([bash(r'printf "a\nb"')]).single.object, r'printf "a\nb"');
  });

  Map<String, dynamic> call(String id, String command) => {
        'kind': 'tool_call',
        'tool_name': 'bash',
        'call_id': id,
        'arguments': {'command': command},
      };
  Map<String, dynamic> ask(String command) => {
        'kind': 'approval_request',
        'tool_name': 'bash',
        'request_id': 'r1',
        'summary': command,
      };

  test('a stop marks the open step on desktop and leaves the phone alone', () {
    final events = [
      {'kind': 'user_input', 'text': 'go'},
      call('1', 'make'),
      {'kind': 'system_decision', 'step': 'interrupted'},
    ];
    final desk =
        classifySession(events, const SessionCtx(sessionId: 's', phone: false));
    expect(desk.finishedRuns.single.stopped, isTrue);
    expect(desk.finishedRuns.single.steps.single.mark, StepMark.stopped);
    final phone =
        classifySession(events, const SessionCtx(sessionId: 's', phone: true));
    expect(phone.items.whereType<ToolRunItem>().single.steps.single.mark, null);
  });

  test('only the call being asked about waits, and a denial stays on it', () {
    final request = ask('git push');
    final events = [
      {'kind': 'user_input', 'text': 'go'},
      call('1', 'git push'),
      call('2', 'make'),
      request,
    ];
    List<StepMark?> marks(SessionView v) =>
        [for (final s in (v.liveRun ?? v.finishedRuns.single).steps) s.mark];
    expect(
        marks(classifySession(
            events,
            SessionCtx(
                sessionId: 's',
                phone: false,
                sessionRunning: true,
                approval: request))),
        [StepMark.waiting, null]);
    expect(
        marks(classifySession([
          ...events,
          {
            'kind': 'decision',
            'request': 'approval',
            'request_id': 'r1',
            'outcome': 'denied',
          },
        ], const SessionCtx(sessionId: 's', phone: false, sessionRunning: true))),
        [StepMark.denied, null]);
  });

  desktop('focus landing on a row that was not the tab stop moves the stop',
      (t) async {
    await pump(t, [bash('one'), bash('two'), bash('three')]);
    FocusNode node(String command) => Focus.of(
        t.element(find.textContaining(command, findRichText: true).first));
    var heard = 0;
    void listen() => heard++;
    FocusManager.instance.addListener(listen);
    addTearDown(() => FocusManager.instance.removeListener(listen));

    // The last row is the tab stop, so this lands on another one.
    node('one').requestFocus();
    await t.pump();
    expect(t.takeException(), isNull);
    expect(heard, 1);
    expect(node('one').hasPrimaryFocus, isTrue);
    expect([for (final c in ['one', 'two', 'three']) node(c).skipTraversal],
        [false, true, true]);
  });

  desktop('a failure shows its output, and a stop marks the step cut off',
      (t) async {
    await pump(
        t,
        [
          bash('make', code: 1, out: 'boom'),
          const ToolStep(
              tool: 'bash', args: {'command': 'sleep 9'}, mark: StepMark.stopped)
        ],
        stopped: true);
    expect(find.text('exit 1  ·  Failed'), findsOneWidget);
    expect(find.text('boom'), findsOneWidget);
    expect(find.text('Cut off'), findsOneWidget);
    expect(find.text('You stopped the run'), findsOneWidget);
  });

  desktop('rows share the left edge the design gives', (t) async {
    await pump(t, [read('a.dart'), bash('make', out: 'ok')],
        onOpenFile: (_) {});
    // A step's icon starts on the text line and its words follow it.
    for (final text in ['Read', 'Ran']) {
      expect(t.getTopLeft(find.text(text)).dx, TranscriptGrid.faces.afterIcon,
          reason: text);
    }
    // Facts end on the transcript's right edge.
    expect(t.getTopRight(find.text('45s')).dx, 800);
    expect(
        t.getTopLeft(find.text('Ran')).dy - t.getTopLeft(find.text('Read')).dy,
        kCompactTools ? 20 : 28);
  });

  desktop('keys walk rows and files, open them and go back to the composer',
      (t) async {
    final opened = <String>[];
    var left = false;
    await pump(t, [read('lib/a.dart'), read('lib/b.dart'), bash('make', out: 'a\nb\nc\nd')],
        onOpenFile: opened.add, onLeave: () => left = true);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(opened, ['lib/b.dart']);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.byType(StepPage), findsOneWidget);
    Navigator.of(t.element(find.byType(StepPage))).pop();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(left, isTrue);
  });

  desktop('rows are closed, and only a complete short output opens in place',
      (t) async {
    await pump(t, [
      bash('git status', out: 'clean'),
      bash('t', code: 1, out: 'a\nb\nc\nd'),
      edit('lib/a.dart', 'x', 'y'),
    ]);
    expect(find.text('clean'), findsNothing);
    expect(find.textContaining('earlier'), findsNothing);
    expect(find.text('- x'), findsNothing);
    await t.tap(find.text('git status'));
    await t.pump();
    expect(find.text('clean'), findsOneWidget);
    expect(find.byType(StepPage), findsNothing);
    await t.tap(find.text('git status'));
    await t.pump();
    expect(find.text('clean'), findsNothing);
    await t.tap(find.text('t'));
    await t.pumpAndSettle();
    expect(find.byType(StepPage), findsOneWidget);
  });

  desktop('a very long output stays out of the chat and builds lazily',
      (t) async {
    final step =
        bash('make', out: [for (var i = 0; i < 10000; i++) 'l$i'].join('\n'));
    await pump(t, [step]);
    expect(find.textContaining(RegExp(r'^l\d')), findsNothing);
    await t.tap(find.text('make'));
    await t.pumpAndSettle();
    expect(find.text('l9999', skipOffstage: true), findsWidgets);
    expect(
        find
            .descendant(
                of: find.byType(StepPage),
                matching: find.textContaining(RegExp(r'^l\d')))
            .evaluate()
            .length,
        lessThan(120));
  });

  desktop('the panel names what is missing, and Escape returns to the row',
      (t) async {
    final step = ToolStep(tool: 'bash', args: const {
      'command': 'make'
    }, result: const {
      'status': 'ok',
      'data': {
        'exit_code': 2,
        'stdout': 'built\nran',
        'stderr': 'boom',
        'total_lines': 90,
      }
    });
    await pump(t, [step]);
    await t.tap(find.text('make'));
    await t.pumpAndSettle();
    for (final text in ['make', 'built', 'boom', 'Failed, exit 2']) {
      expect(
          find.descendant(
              of: find.byType(StepPage), matching: find.textContaining(text)),
          findsWidgets,
          reason: text);
    }
    // No headings over the parts: the error output is told apart by colour.
    for (final text in ['Command', 'Output', 'Error']) {
      expect(
          find.descendant(of: find.byType(StepPage), matching: find.text(text)),
          findsNothing,
          reason: text);
    }
    expect(find.textContaining('Showing 3 of 90 lines'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(StepPage), findsNothing);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'work log row');
  });

  desktop('an open panel follows its step to the result', (t) async {
    const open = ToolStep(tool: 'bash', args: {'command': 'make'});
    await pump(t, [open], live: true);
    await t.tap(find.text('make'));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Output appears when the command finishes'),
        findsOneWidget);
    await pump(t, [bash('make', out: 'all good')], live: true);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    final page = find.byType(StepPage);
    expect(find.descendant(of: page, matching: find.text('all good')),
        findsOneWidget);
    expect(find.descendant(of: page, matching: find.text('Done')),
        findsOneWidget);
  });

  desktop('the panel says what its row says about a call with no result',
      (t) async {
    const open = ToolStep(
        tool: 'bash', args: {'command': 'make'}, startMs: 1000);
    await pump(t, [open], live: true);
    await t.tap(find.text('make'));
    await t.pump(const Duration(seconds: 1));
    final page = find.byType(StepPage);
    Finder on(String text) =>
        find.descendant(of: page, matching: find.text(text));
    expect(on('Running'), findsOneWidget);

    // The session ends while the panel is open.
    await pump(t, [open]);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(on('Running'), findsNothing);
    expect(find.descendant(of: page, matching: find.byType(RunningClock)),
        findsNothing);
    expect(on('Output appears when the command finishes'), findsNothing);
    expect(on('No result received'), findsOneWidget);
  });

  desktop('long output lines stay whole, and Find starts at their beginning',
      (t) async {
    final long = ('word ' * 60).trim();
    final wide = ('\u6f22\u5b57 ' * 60).trim();
    final huge = ('x ' * 1500).trim();
    await pump(t, [
      ToolStep(tool: 'bash', args: const {'command': 'make'}, result: {
        'status': 'ok',
        'data': {
          'exit_code': 1,
          'stdout': [
            for (var i = 0; i < 70; i++) 'row $i',
            'Error: stop',
            'short',
            long,
            wide,
          ].join('\n'),
          'total_lines': 400,
        }
      })
    ]);
    await t.tap(find.text('make'));
    await t.pumpAndSettle();
    final page = find.byType(StepPage);
    // The failure also shows under its row; these lines are the panel's.
    Finder inPage(String text) =>
        find.descendant(of: page, matching: find.text(text));
    RenderParagraph line(String text) => t.renderObject<RenderParagraph>(
        find.descendant(
            of: find.descendant(of: page, matching: find.text(text)),
            matching: find.byType(RichText)));
    for (final text in [long, wide]) {
      final p = line(text);
      expect(p.size.height, line('short').size.height);
      expect(p.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(p.size.width));
    }

    // The first line shown keeps clear of the note above it.
    final note = find.textContaining('Showing 74 of 400 lines');
    expect(t.getTopLeft(inPage('Error: stop')).dy,
        greaterThanOrEqualTo(t.getBottomLeft(note).dy + 12));

    final left = t.getTopLeft(inPage('short')).dx;
    await t.sendEventToBinding(PointerScrollEvent(
        position: t.getTopLeft(inPage('short')) + const Offset(20, 5),
        scrollDelta: const Offset(300, 0)));
    await t.pumpAndSettle();
    expect(t.getTopLeft(inPage('short')).dx, lessThan(left));
    await t.enterText(find.byType(DeskSearchField), 'short');
    await t.pumpAndSettle();
    expect(t.getTopLeft(inPage('short').last).dx, left);

    // Too long for the panel to hold in one line: it wraps, nothing is cut.
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await pump(t, [bash('make', code: 1, out: 'a\nb\nc\n$huge')]);
    await t.pumpAndSettle();
    if (page.evaluate().isEmpty) {
      await t.tap(find.text('make'));
      await t.pumpAndSettle();
    }
    expect(line(huge).size.height, greaterThan(line('a').size.height));
  });
}
