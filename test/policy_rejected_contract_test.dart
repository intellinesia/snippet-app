import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/activity_sheet.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_thread_cards.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/tool_activity.dart';
import 'package:snippet/tool_sheet.dart';
import 'package:snippet/transcript.dart';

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

  tearDown(() => debugDefaultTargetPlatformOverride = null);
}
