import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/model/classify_session.dart';
import 'package:snippet/chat/model/step.dart';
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
  test('steps keep their order and only neighbouring reads share a row', () {
    final r = rows([
      read('lib/a.dart'),
      read('lib/b.dart'),
      bash('make'),
      read('lib/c.dart'),
      read('lib/gone.dart', ok: false),
      read('lib/d.dart'),
    ]);
    expect(r.map((e) => '${e.verb} ${e.subject}'), [
      'Read a.dart, b.dart',
      'Ran make',
      'Read c.dart',
      'Read gone.dart',
      'Read d.dart',
    ]);
    expect(r.first.facts, ['2 files']);
    expect(r[3].state, WorkState.failed);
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
      (bash('make', code: 2), false, 'x', 'Ran', WorkState.failed),
      (cut, false, 'stop', 'Stopped', WorkState.stopped),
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
    expect(rows([bash('make', code: 2)]).single.facts, ['exit 2', '45s']);
  });

  test('an output shows its end and counts what is above', () {
    final long = [for (var i = 1; i <= 214; i++) 'line $i'].join('\n');
    var p = outputPreview(bash('t', out: long), failed: false);
    expect(p.lines, ['line 213', 'line 214']);
    expect(p.earlier, 212);
    p = outputPreview(bash('t', out: 'a\nb\nc'), failed: false);
    expect(p.lines, ['a', 'b', 'c']);
    expect(p.earlier, 0);
    final broken = '$long\nadds rows [E]\n  Expected: 2\n  Actual: 1\n1 failed';
    p = outputPreview(bash('t', code: 1, out: broken), failed: true);
    expect(p.lines.first, 'adds rows [E]');
    expect((p.lines.length, p.earlier), (4, 214));
    p = outputPreview(bash('t', code: 1, out: long), failed: true);
    expect((p.lines.length, p.earlier), (12, 202));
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

  desktop('a failure and a stop are plain without a click', (t) async {
    await pump(
        t,
        [
          bash('make', code: 1, out: 'boom'),
          const ToolStep(
              tool: 'bash', args: {'command': 'sleep 9'}, mark: StepMark.stopped)
        ],
        stopped: true);
    expect(find.text('exit 1'), findsOneWidget);
    expect(find.text('boom'), findsOneWidget);
    expect(find.text('Stopped'), findsOneWidget);
    expect(find.text('You stopped the run'), findsOneWidget);
  });

  desktop('words and proof share the left edge the design gives', (t) async {
    await pump(t, [read('a.dart'), bash('make', out: 'ok')],
        onOpenFile: (_) {});
    for (final text in ['Read', 'Ran', 'ok']) {
      expect(t.getTopLeft(find.text(text)).dx, 36, reason: text);
    }
    expect(t.getTopRight(find.text('45s')).dx, 800 - 12);
    expect(
        t.getTopLeft(find.text('Ran')).dy - t.getTopLeft(find.text('Read')).dy,
        28);
  });

  desktop('keys walk rows and files, open them and go back to the composer',
      (t) async {
    final opened = <String>[];
    var left = false;
    await pump(t, [read('lib/a.dart'), read('lib/b.dart'), bash('make', out: 'x')],
        onOpenFile: opened.add, onLeave: () => left = true);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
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

  desktop('a very long output builds a few lines in the chat and the page',
      (t) async {
    final step =
        bash('make', out: [for (var i = 0; i < 10000; i++) 'l$i'].join('\n'));
    await pump(t, [step]);
    expect(find.textContaining(RegExp(r'^l\d')), findsNWidgets(2));
    await t.tap(find.text('9998 earlier lines'));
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
}
