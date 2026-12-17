import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/chat/tool_call_row.dart';
import 'package:snippet/widgets.dart';
import 'package:snippet/tool_activity.dart';
import 'package:snippet/tool_views.dart';
import 'package:snippet/transcript.dart';

const _shown =
    'Skipped: this kind of command runs in a work session, not on the desk.';
const _steering =
    'Desk sessions cannot run shell commands; open a work session.';

Map<String, dynamic> _rejected({bool leak = false}) => {
      'status': 'error',
      'error': {'code': 'policy_rejected', 'message': _shown},
      if (leak) 'data': {'stdout': _steering},
    };

Map<String, dynamic> _failure() => {
      'status': 'error',
      'error': {'code': 'tool_execution_error', 'message': 'disk full'},
    };

Widget _host(Widget child) =>
    MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

void main() {
  final skipped = ToolStep(
      tool: 'bash', args: const {'command': 'ls'}, result: _rejected());

  test('policy_rejected is skipped, not failed', () {
    expect(skipped.skipped, isTrue);
    expect(skipped.failed, isFalse);
    expect(stepFailed(skipped), isFalse);
    expect(stepStatus(skipped), StepStatus.skipped);
    expect(isPolicySkip(skipped.result), isTrue);
    expect(skipped.skippedMessage, _shown);
    final chip = stepChip(skipped)!;
    expect(chip.text, 'skipped');
    expect(chip.tone, StepChipTone.neutral);
    expect(describeWork([skipped]).outcome, isNull);
  });

  test('ordinary tool errors still fail', () {
    final bash = ToolStep(
        tool: 'bash', args: const {'command': 'ls'}, result: _failure());
    expect(bash.skipped, isFalse);
    expect(bash.failed, isTrue);
    expect(stepFailed(bash), isTrue);
    expect(stepChip(bash)!.tone, StepChipTone.danger);
    final read = ToolStep(tool: 'read_file', result: _failure());
    expect(read.failed, isTrue);
    expect(stepChip(read)!.text, 'failed');
  });

  testWidgets('detail view shows error.message verbatim and nothing else',
      (tester) async {
    await tester.pumpWidget(_host(Builder(
        builder: (c) => toolDetailView(c,
            tool: 'bash',
            args: const {'command': 'ls'},
            result: _rejected(leak: true)))));
    expect(find.text(_shown), findsOneWidget);
    expect(find.textContaining('failed'), findsNothing);
    expect(find.textContaining(_steering), findsNothing);
  });

  testWidgets('ordinary bash error still renders as a failure', (tester) async {
    await tester.pumpWidget(_host(Builder(
        builder: (c) => toolDetailView(c,
            tool: 'bash', args: const {'command': 'ls'}, result: _failure()))));
    expect(find.textContaining('failed'), findsWidgets);
    expect(find.textContaining('disk full', findRichText: true), findsWidgets);
  });

  testWidgets('terminal block reads skipped with only the safe message',
      (tester) async {
    final step = ToolStep(
        tool: 'bash',
        args: const {'command': 'ls'},
        result: _rejected(leak: true));
    await tester.pumpWidget(_host(TerminalBlock(step: step)));
    expect(find.textContaining(_shown, findRichText: true), findsOneWidget);
    expect(find.textContaining(_steering, findRichText: true), findsNothing);
    expect(find.text('failed'), findsNothing);
    expect(find.textContaining('exit'), findsNothing);
  });

  Finder icon(String name) =>
      find.byWidgetPredicate((w) => w is AppIcon && w.name == name);

  for (final (label, build) in <(String, Widget Function(ToolStep))>[
    ('ToolCallRow', (s) => ToolCallRow(step: s)),
    ('DenseToolRow', (s) => DenseToolRow(s, open: false)),
  ]) {
    testWidgets('$label: a skip shows no success check', (tester) async {
      await tester.pumpWidget(_host(build(skipped)));
      expect(icon('check'), findsNothing);
      expect(icon('x'), findsNothing);
      expect(icon('minus'), findsOneWidget);
    });

    testWidgets('$label: an ordinary error still shows failure',
        (tester) async {
      final failed = ToolStep(
          tool: 'bash', args: const {'command': 'ls'}, result: _failure());
      await tester.pumpWidget(_host(build(failed)));
      expect(icon('x'), findsOneWidget);
      expect(icon('check'), findsNothing);
    });

    testWidgets('$label: a success still shows the check', (tester) async {
      final ok = ToolStep(tool: 'bash', args: const {
        'command': 'ls'
      }, result: const {
        'status': 'ok',
        'data': {'stdout': 'a'}
      });
      await tester.pumpWidget(_host(build(ok)));
      expect(icon('check'), findsOneWidget);
    });
  }
}
