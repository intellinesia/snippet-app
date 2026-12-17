import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/activity_sheet.dart';
import 'package:snippet/chat/ledger_line.dart';
import 'package:snippet/chat/model/classify_session.dart';
import 'package:snippet/chat/tool_call_row.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_thread_cards.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/tool_activity.dart';
import 'package:snippet/tool_sheet.dart';
import 'package:snippet/transcript.dart';
import 'package:snippet/widgets.dart' show AppIcon;

// The detail meta line, not the safe message that also starts "Skipped:".
final _skipMeta = find.byWidgetPredicate(
    (w) => w is Text && RegExp(r'^Skipped( \u00b7|$)').hasMatch(w.data ?? ''));

const _shown =
    'Skipped: this kind of command runs in a work session, not on the desk.';
const _leak = 'internal-steering-payload';

Map<String, dynamic> _rejected([Map<String, dynamic> data = const {}]) => {
      'status': 'error',
      'error': {'code': 'policy_rejected', 'message': _shown},
      if (data.isNotEmpty) 'data': data,
    };

final _ls = ToolStep(tool: 'bash', args: const {
  'command': 'make build'
}, result: const {
  'status': 'ok',
  'data': {'exit_code': 0, 'stdout': 'a'}
});

final _client = DaemonClient('https://daemon.invalid', 'tok');

Widget _wrap(Widget child) => DaemonScope(
      client: _client,
      child: MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body:
                Center(child: SizedBox(width: 393, height: 600, child: child))),
      ),
    );

CoordinationEvent _ev(List<Map<String, dynamic>> tools) =>
    CoordinationEvent.fromJson({
      'event_id': 'e1',
      'sequence': 1,
      'actor_kind': 'agent',
      'idempotency_key': 'k1',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'payload': {'body': 'Tools ran', 'tool_activity': tools},
    });

void main() {
  group('skips carry no result data', () {
    test('a skip exposes no data, exit code or output', () {
      final s = ToolStep(
          tool: 'bash',
          result:
              _rejected({'command': _leak, 'exit_code': 1, 'stdout': _leak}));
      expect(s.data, isNull);
      expect(s.exitCode, isNull);
      expect(s.stdout, isEmpty);
    });

    testWidgets('terminal block never shows data.command on a skip',
        (tester) async {
      final s = ToolStep(
          tool: 'bash',
          args: const {},
          result: _rejected({'command': _leak, 'exit_code': 1}));
      await tester.pumpWidget(
          _wrap(SingleChildScrollView(child: TerminalBlock(step: s))));
      expect(find.textContaining(_leak, findRichText: true), findsNothing);
      expect(find.textContaining(_shown, findRichText: true), findsOneWidget);
    });
  });

  group('skipped images show no preview', () {
    final image = ToolStep(
        tool: 'view_image',
        args: const {'path': '/tmp/secret.png'},
        result: _rejected({'path': '/tmp/secret.png'}));
    final dataOnly = ToolStep(
        tool: 'view_image',
        args: const {},
        result: _rejected({'path': '/tmp/secret.png'}));

    for (final s in [image, dataOnly]) {
      testWidgets('tool sheet (${s.args})', (tester) async {
        final batch = ValueNotifier(ToolBatch([s, s]));
        addTearDown(batch.dispose);
        await tester
            .pumpWidget(_wrap(ToolBatchView(batch: batch, onClose: () {})));
        await tester.pump();
        expect(find.byType(ImageThumb), findsNothing);
        expect(find.text('skipped'), findsWidgets);
      });

      testWidgets('activity sheet (${s.args})', (tester) async {
        final batch = ValueNotifier(ToolBatch([s, _ls]));
        addTearDown(batch.dispose);
        await tester.pumpWidget(
            _wrap(ActivitySheet(batch: batch, scroll: ScrollController())));
        await tester.pump();
        expect(find.byType(ImageThumb), findsNothing);
      });
    }

    testWidgets('a successful image still previews', (tester) async {
      final ok = ToolStep(
          tool: 'view_image',
          args: const {'path': '/tmp/ok.png'},
          result: const {'status': 'ok'});
      final batch = ValueNotifier(ToolBatch([ok, _ls]));
      addTearDown(batch.dispose);
      await tester.pumpWidget(
          _wrap(ActivitySheet(batch: batch, scroll: ScrollController())));
      await tester.pump();
      expect(find.byType(ImageThumb), findsWidgets);
    });
  });

  group('tool sheet labels a skip before specialised results', () {
    Future<void> pumpSheet(WidgetTester tester, ToolStep s) async {
      final batch = ValueNotifier(ToolBatch([s, s]));
      addTearDown(batch.dispose);
      await tester
          .pumpWidget(_wrap(ToolBatchView(batch: batch, onClose: () {})));
      await tester.pump();
    }

    testWidgets('rejected change_files reads skipped, no diff stat',
        (tester) async {
      await pumpSheet(
          tester,
          ToolStep(
              tool: 'change_files',
              args: const {
                'changes': [
                  {'action': 'create', 'path': 'a.txt', 'content': 'x\ny\n'}
                ]
              },
              result: _rejected()));
      expect(find.text('skipped'), findsNWidgets(2));
      expect(find.textContaining('+2', findRichText: true), findsNothing);
    });

    testWidgets('rejected bash with exit_code 1 reads skipped, not red exit',
        (tester) async {
      await pumpSheet(
          tester,
          ToolStep(
              tool: 'bash',
              args: const {'command': 'ls'},
              result: _rejected({'exit_code': 1})));
      expect(find.text('skipped'), findsNWidgets(2));
      expect(find.text('exit 1'), findsNothing);
    });

    testWidgets('rejected search with results reads skipped', (tester) async {
      await pumpSheet(
          tester,
          ToolStep(
              tool: 'web_search',
              args: const {'query': 'q'},
              result: _rejected({
                'results': [
                  {'title': _leak}
                ]
              })));
      expect(find.text('skipped'), findsNWidgets(2));
      expect(find.text('1 results'), findsNothing);
    });

    testWidgets('ordinary bash failure still shows red exit', (tester) async {
      await pumpSheet(
          tester,
          ToolStep(tool: 'bash', args: const {
            'command': 'ls'
          }, result: const {
            'status': 'error',
            'data': {'exit_code': 1}
          }));
      expect(find.text('exit 1'), findsNWidgets(2));
      expect(find.text('skipped'), findsNothing);
    });
  });

  group('work summaries ignore skips', () {
    final skippedTest = ToolStep(
        tool: 'bash',
        args: const {'command': 'flutter test'},
        result: _rejected());
    final passedTest = ToolStep(tool: 'bash', args: const {
      'command': 'flutter test'
    }, result: const {
      'status': 'ok',
      'data': {'exit_code': 0, 'stdout': 'All tests passed!'}
    });
    final read = ToolStep(
        tool: 'read_file',
        args: const {'path': 'lib/a.dart'},
        result: const {'status': 'ok'});

    test('a lone skipped verification is not ran or passed', () {
      final w = describeWork([skippedTest]);
      expect(w.outcome, isNull);
      expect(w.failed, isFalse);
      expect(w.text.toLowerCase(), isNot(contains('ran')));
    });

    test('a skipped verification among others is not counted', () {
      final w = describeWork([read, skippedTest]);
      expect(w.outcome, isNull);
      expect(w.text.toLowerCase(), isNot(contains('ran')));
      expect(w.text, contains('a.dart'));
    });

    test('a skipped edit is not counted as tried', () {
      final edit = ToolStep(
          tool: 'change_files',
          args: const {
            'changes': [
              {'action': 'replace', 'path': 'b.dart', 'find': 'x', 'with': 'y'}
            ]
          },
          result: _rejected());
      final w = describeWork([read, edit]);
      expect(w.text, isNot(contains('b.dart')));
      expect(w.text, isNot(contains('tried')));
    });

    test('real verification still passes', () {
      expect(describeWork([passedTest]).outcome, 'passed');
      expect(describeWork([read, passedTest]).outcome, 'passed');
    });
  });

  group('agent summary card keeps error.code', () {
    Future<void> pumpCard(
        WidgetTester tester, List<Map<String, dynamic>> tools) async {
      final card =
          agentThreadEventCard(_ev(tools), client: _client, agentId: 'growth');
      await tester.pumpWidget(_wrap(SingleChildScrollView(child: card!)));
    }

    for (final (label, item) in <(String, Map<String, dynamic>)>[
      (
        'nested error',
        {
          'name': 'bash',
          'summary': 'flutter test',
          'status': 'error',
          'error': {'code': 'policy_rejected', 'message': _shown},
        }
      ),
      (
        'flat error_code',
        {
          'name': 'bash',
          'summary': 'flutter test',
          'status': 'error',
          'error_code': 'policy_rejected',
        }
      ),
    ]) {
      testWidgets('$label is not a failure', (tester) async {
        await pumpCard(tester, [item]);
        expect(find.textContaining('failed', findRichText: true), findsNothing);
        expect(find.textContaining('ran 1', findRichText: true), findsNothing);
      });
    }

    testWidgets('an ordinary error still counts as failed', (tester) async {
      await pumpCard(tester, [
        {
          'name': 'bash',
          'summary': 'flutter test',
          'status': 'error',
          'error': {'code': 'tool_execution_error', 'message': 'boom'},
        }
      ]);
      expect(
          find.textContaining('1 failed', findRichText: true), findsOneWidget);
    });
  });

  group('round 3: no saved paths, file totals or grouped work from skips', () {
    final savedRead = ToolStep(tool: 'read_file', args: const {
      'path': 'lib/a.dart'
    }, result: const {
      'status': 'error',
      'message': 'Full output written to: /tmp/secret-out.txt',
      'error': {'code': 'policy_rejected', 'message': _shown},
    });
    final deletion = ToolStep(
        tool: 'change_files',
        args: const {
          'changes': [
            {'action': 'delete', 'path': 'lib/gone.dart'}
          ]
        },
        result: _rejected());
    final replace = ToolStep(
        tool: 'change_files',
        args: const {
          'changes': [
            {
              'action': 'replace',
              'path': 'lib/b.dart',
              'find': 'a\nb\nc',
              'with': 'x'
            }
          ]
        },
        result: _rejected());

    test('a skip reports no saved output', () {
      expect(isOutputSavedNotice(savedRead), isFalse);
      expect(outputSavedPath(savedRead), isNull);
    });

    testWidgets('activity sheet shows no saved path for a skip',
        (tester) async {
      final batch = ValueNotifier(ToolBatch([savedRead, _ls]));
      addTearDown(batch.dispose);
      await tester.pumpWidget(
          _wrap(ActivitySheet(batch: batch, scroll: ScrollController())));
      await tester.pump();
      expect(
          find.textContaining('secret-out', findRichText: true), findsNothing);
      expect(find.textContaining('Output saved', findRichText: true),
          findsNothing);
    });

    test('skipped edits are not file changes', () {
      expect(fileChanges([deletion]), isEmpty);
      expect(fileChanges([replace]), isEmpty);
    });

    testWidgets('tool sheet totals ignore a single rejected deletion',
        (tester) async {
      final batch = ValueNotifier(ToolBatch([deletion, replace]));
      addTearDown(batch.dispose);
      await tester
          .pumpWidget(_wrap(ToolBatchView(batch: batch, onClose: () {})));
      await tester.pump();
      expect(find.textContaining('file', findRichText: true), findsNothing);
      expect(find.textContaining('\u2212', findRichText: true), findsNothing);
    });

    testWidgets('tool sheet does not count skipped commands or searches',
        (tester) async {
      final cmd = ToolStep(
          tool: 'bash',
          args: const {'command': 'make build'},
          result: _rejected());
      final web = ToolStep(
          tool: 'web_search', args: const {'query': 'q'}, result: _rejected());
      final batch = ValueNotifier(ToolBatch([cmd, web]));
      addTearDown(batch.dispose);
      await tester
          .pumpWidget(_wrap(ToolBatchView(batch: batch, onClose: () {})));
      await tester.pump();
      expect(find.text('1 command'), findsNothing);
      expect(find.text('1 search'), findsNothing);
    });

    testWidgets('mobile detail offers no file or diff for a rejected deletion',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final batch = ValueNotifier(ToolBatch([replace, _ls]));
      addTearDown(batch.dispose);
      String? opened;
      await tester.pumpWidget(_wrap(ActivitySheet(
          batch: batch,
          scroll: ScrollController(),
          initial: 0,
          onOpenFile: (p) => opened = p)));
      await tester.pump();
      expect(
          find.byWidgetPredicate((w) => w is AppIcon && w.name == 'file-text'),
          findsNothing);
      expect(find.textContaining('\u22123', findRichText: true), findsNothing);
      expect(_skipMeta, findsOneWidget);
      expect(opened, isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    test('ledger groups skips in a neutral phrase and keeps indices', () {
      final testRun = ToolStep(
          tool: 'bash',
          args: const {'command': 'flutter test'},
          result: _rejected());
      final okEdit = ToolStep(tool: 'change_files', args: const {
        'changes': [
          {'action': 'replace', 'path': 'lib/c.dart', 'find': 'x', 'with': 'y'}
        ]
      }, result: const {
        'status': 'ok'
      });
      final p = ledgerPhrases([okEdit, deletion, testRun, _ls]);
      final texts = p.map((e) => e.text).toList();
      expect(texts,
          ['Edited c.dart +1 \u22121', 'skipped 2 steps', 'ran a command']);
      expect(p[0].indices, [0]);
      expect(p[1].indices, [1, 2]);
      expect(p[1].failNote, isNull);
      expect(p[2].indices, [3]);
    });

    testWidgets('a timed skip shows skipped, not its duration, on mobile',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final now = DateTime.now().millisecondsSinceEpoch;
      final timed = ToolStep(
          tool: 'bash',
          args: const {'command': 'make build'},
          result: _rejected({'duration_ms': 7000}),
          startMs: now - 7000,
          endMs: now);
      final dur = formatWorkDuration(const Duration(seconds: 7));
      final batch = ValueNotifier(ToolBatch([timed, _ls]));
      addTearDown(batch.dispose);
      await tester.pumpWidget(
          _wrap(ActivitySheet(batch: batch, scroll: ScrollController())));
      await tester.pump();
      expect(find.text('skipped'), findsOneWidget);
      expect(find.text(dur), findsNothing);
      batch.value = ToolBatch([timed, _ls]);
      await tester.pumpWidget(_wrap(ActivitySheet(
          key: const ValueKey('detail'),
          batch: batch,
          scroll: ScrollController(),
          initial: 0)));
      await tester.pump();
      expect(_skipMeta, findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('round 4: no args-derived subject or false verb on a skip', () {
    const sentinel = 'SENTINEL';
    final bash = ToolStep(
        tool: 'bash',
        args: const {
          'command': 'SENTINEL_CMD --flag',
          'label': 'SENTINEL_LABEL',
        },
        result: _rejected());
    final bareBash = ToolStep(
        tool: 'bash',
        args: const {'command': 'flutter test SENTINEL_T'},
        result: _rejected());
    final delete = ToolStep(
        tool: 'change_files',
        args: const {
          'changes': [
            {'action': 'delete', 'path': 'lib/SENTINEL_FILE.dart'}
          ]
        },
        result: _rejected());
    final read = ToolStep(
        tool: 'read_file',
        args: const {'path': '/repo/SENTINEL_READ.dart'},
        result: _rejected());
    final image = ToolStep(
        tool: 'view_image',
        args: const {'path': '/tmp/SENTINEL_IMG.png'},
        result: _rejected());
    final search = ToolStep(
        tool: 'web_search',
        args: const {'query': 'SENTINEL_QUERY'},
        result: _rejected());
    final all = [bash, bareBash, delete, read, image, search];
    final falseVerb = RegExp(
        r'\b(Ran|ran|Running|Deleted|Edited|Created|Moved|Changed|Read|read|Viewed|Searched|searched|Explored|Used)\b');

    test('args are withheld on a skip, kept otherwise', () {
      expect(bash.args, isNull);
      expect(delete.changes, isEmpty);
      expect(stepCommand(bareBash), isNull);
      final ok = ToolStep(
          tool: 'bash',
          args: const {'command': 'ls'},
          result: const {'status': 'ok'});
      expect((ok.args as Map)['command'], 'ls');
    });

    test('every title producer is neutral', () {
      for (final s in all) {
        for (final t in [
          toolSentence(s),
          stepTitle(s),
          stepTarget(s),
          toolCallSubject(s),
          toolCallResultLine(s),
          describeWork([s]).text,
          workSummary([s]),
          activitySummary([s]),
          toolGroupSummary([s], running: false),
        ]) {
          expect(t, isNot(contains(sentinel)), reason: '${s.tool}: $t');
          expect(falseVerb.hasMatch(t), isFalse, reason: '${s.tool}: $t');
        }
      }
      expect(toolSentence(delete), 'Skipped an edit');
      expect(toolSentence(bash), 'Skipped a command');
      expect(workSummary(all), 'Skipped 6 steps');
    });

    test('mixed summaries count only real work', () {
      final ok = ToolStep(tool: 'bash', args: const {
        'command': 'make build'
      }, result: const {
        'status': 'ok',
        'data': {'exit_code': 0}
      });
      expect(toolGroupSummary([ok, bash, delete], running: false),
          'Ran 1 command');
      expect(workSummary([ok, bash, delete]), isNot(contains('2')));
      expect(workSummary([ok, bash]), isNot(contains(sentinel)));
    });

    Future<void> noSentinel(WidgetTester tester, Widget w) async {
      await tester.pumpWidget(_wrap(w));
      await tester.pump();
      expect(find.textContaining(sentinel, findRichText: true), findsNothing);
      expect(find.textContaining(falseVerb, findRichText: true), findsNothing);
    }

    for (final s in all) {
      final t = toolBaseName(s.tool);
      testWidgets('$t: terminal, rows and sub-rows', (tester) async {
        await noSentinel(
            tester,
            SingleChildScrollView(
                child: Column(children: [
              if (t == 'bash') TerminalBlock(step: s),
              ToolCallRow(step: s, open: true),
              ToolCallSubRow(step: s),
              DenseToolRow(s, open: true),
              ToolCallGroup(steps: [s, s], initiallyOpen: true),
            ])));
      });

      testWidgets('$t: tool sheet', (tester) async {
        final batch = ValueNotifier(ToolBatch([s, s]));
        addTearDown(batch.dispose);
        await noSentinel(tester, ToolBatchView(batch: batch, onClose: () {}));
      });

      for (final phone in [false, true]) {
        testWidgets('$t: activity sheet list and detail (phone: $phone)',
            (tester) async {
          if (phone) debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
          final batch = ValueNotifier(ToolBatch([s, s]));
          addTearDown(batch.dispose);
          await noSentinel(
              tester, ActivitySheet(batch: batch, scroll: ScrollController()));
          await noSentinel(
              tester,
              ActivitySheet(
                  key: const ValueKey('detail'),
                  batch: batch,
                  scroll: ScrollController(),
                  initial: 0));
          debugDefaultTargetPlatformOverride = null;
        });
      }
    }

    testWidgets('phone fold: quiet line and semantics stay neutral',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final handle = tester.ensureSemantics();
      await noSentinel(
          tester,
          ActivityFold(
              rows: [DenseToolRow(bareBash)],
              running: false,
              open: false,
              onTap: () {}));
      expect(find.bySemanticsLabel(falseVerb), findsNothing);
      expect(find.bySemanticsLabel(RegExp(sentinel)), findsNothing);
      expect(find.bySemanticsLabel('Skipped a command'), findsOneWidget);
      handle.dispose();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('ordinary failure and success keep their subjects',
        (tester) async {
      final failed = ToolStep(tool: 'bash', args: const {
        'command': 'make VISIBLE_FAIL'
      }, result: const {
        'status': 'error',
        'data': {'exit_code': 2}
      });
      final ok = ToolStep(tool: 'change_files', args: const {
        'changes': [
          {'action': 'delete', 'path': 'lib/VISIBLE_DEL.dart'}
        ]
      }, result: const {
        'status': 'ok'
      });
      expect(toolSentence(ok), 'Deleted VISIBLE_DEL.dart');
      expect(toolCallSubject(failed), 'make VISIBLE_FAIL');
      await tester.pumpWidget(_wrap(SingleChildScrollView(
          child: Column(children: [
        TerminalBlock(step: failed),
        DenseToolRow(ok, open: true),
      ]))));
      expect(find.textContaining('VISIBLE_FAIL', findRichText: true),
          findsWidgets);
      expect(find.textContaining('Deleted', findRichText: true), findsWidgets);
    });
    for (final (label, between) in [
      ('adjacent result', <Map<String, dynamic>>[]),
      (
        'paired later',
        [
          {
            'kind': 'tool_call',
            'tool_name': 'bash',
            'arguments': {'command': 'make'}
          },
        ]
      ),
    ]) {
      test('a skipped speak is never shown as said ($label)', () {
        List<String> spoken(Map<String, dynamic> result) => [
              for (final i in classifySession([
                {'kind': 'user_input', 'text': 'go'},
                {
                  'kind': 'tool_call',
                  'tool_name': 'speak',
                  'arguments': {'text': 'SENTINEL_SPOKEN'}
                },
                ...between,
                {'kind': 'tool_result', 'tool_name': 'speak', 'result': result},
              ], const SessionCtx(sessionId: 's', phone: false))
                  .items)
                if (i is SpeakItem) i.text,
            ];
        expect(spoken(_rejected()), isEmpty);
        expect(spoken(const {'status': 'ok'}), ['SENTINEL_SPOKEN']);
      });
    }
  });

  group('round 5: tool event pairing', () {
    Map<String, dynamic> c(String t, [String? id]) =>
        {'kind': 'tool_call', 'tool_name': t, if (id != null) 'call_id': id};
    Map<String, dynamic> r(String t, [String? id]) =>
        {'kind': 'tool_result', 'tool_name': t, if (id != null) 'call_id': id};

    test('call id wins over order', () {
      expect(pairToolEvents([c('bash', 'a'), c('bash', 'b'), r('bash', 'b')]),
          {1: 2});
    });
    test('an adjacent result pairs with the call before it', () {
      expect(pairToolEvents([c('bash'), c('read_file'), c('bash'), r('bash')]),
          {2: 3});
    });
    test('otherwise first in, first out by tool name', () {
      expect(
          pairToolEvents(
              [c('bash'), c('bash'), c('read_file'), r('bash'), r('bash')]),
          {0: 3, 1: 4});
    });
    test('a result with no open call pairs with nothing', () {
      expect(pairToolEvents([r('bash'), c('bash')]), isEmpty);
    });
    test('acra: an unmatched id never takes an adjacent call', () {
      expect(
          pairToolEvents(
              [c('bash'), c('bash', 'B'), r('bash', 'A'), r('bash', 'B')]),
          {1: 3});
    });
    test('an orphan id result pairs with nothing', () {
      expect(pairToolEvents([c('bash'), r('bash', 'X')]), isEmpty);
      expect(pairToolEvents([c('bash', 'A'), r('bash', 'B')]), isEmpty);
    });
    test('an id-less result never takes a call its id result claims', () {
      expect(
          pairToolEvents([c('bash', 'A'), r('bash'), r('bash', 'A')]), {0: 2});
    });
    test('an id-less result takes an unclaimed id call', () {
      expect(pairToolEvents([c('bash', 'A'), r('bash')]), {0: 1});
    });
    test('an id-less result skips reserved calls for an open id-less one', () {
      expect(
          pairToolEvents([
            c('bash'),
            c('bash', 'A'),
            r('bash'),
            r('bash', 'A'),
          ]),
          {0: 2, 1: 3});
    });
    test('an id result never pairs with a later call', () {
      expect(pairToolEvents([r('bash', 'A'), c('bash', 'A')]), isEmpty);
    });
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);
}
