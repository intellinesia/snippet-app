import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/prs/pr_checks_ring.dart';
import 'package:snippet/github_models.dart';
import 'package:snippet/screens/pull_requests.dart';
import 'package:snippet/theme.dart';

PrSummary _sum({List<Map<String, dynamic>>? checks}) => PrSummary.fromJson({
      'number': 362,
      'title': 'Sidebar rows at 36px',
      'author': {'login': 'ann'},
      'headRefName': 'topic',
      'baseRefName': 'main',
      'state': 'OPEN',
      'additions': 3,
      'deletions': 1,
      'statusCheckRollup': checks ??
          [{'name': 'test', 'conclusion': 'SUCCESS', 'status': 'COMPLETED'}],
    });

class _Client extends DaemonClient {
  _Client(this.conflict) : super('https://daemon.invalid', 'test-token');
  final bool conflict;
  @override
  Future<({List<PrSummary> prs, String? next})> githubPrPage(
          String session, String filter,
          {String? cursor, int? limit}) async =>
      (
        prs: [
          _sum(checks: [
            {'name': 'test', 'conclusion': 'FAILURE', 'status': 'COMPLETED'}
          ])
        ],
        next: null
      );
  @override
  Future<PrDetail> githubPr(String session, int number) async => PrDetail(
        summary: _sum(),
        body: 'Rows are 36px tall.',
        mergeable: conflict ? 'CONFLICTING' : 'MERGEABLE',
        mergeState: conflict ? 'DIRTY' : 'BLOCKED',
        createdAt: '',
        files: const [
          PrFile(path: 'lib/a.dart', additions: 3, deletions: 1, changeType: 'MODIFIED')
        ],
        commits: [
          PrCommit.fromJson({
            'oid': 'abcdef123456',
            'messageHeadline': 'A long commit title that keeps going past the bar',
            'authors': [{'login': 'ann'}],
          })
        ],
        timeline: const [],
        threads: const [],
      );
  @override
  Future<String> githubPrDiff(String session, int number) async =>
      'diff --git a/lib/a.dart b/lib/a.dart\n--- a/lib/a.dart\n+++ b/lib/a.dart\n@@ -1,1 +1,3 @@ class A {\n keep\n+one\n+two\n';
  @override
  Future<String> githubCommitDiff(String session, String sha) async =>
      await githubPrDiff(session, 0);
}

// The diff is parsed off the main isolate, so let real time pass too.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _done(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 1));
  debugDefaultTargetPlatformOverride = null;
}

Future<void> _open(WidgetTester t, {bool conflict = false}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(393, 852);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final client = _Client(conflict);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Builder(
        builder: (c) => TextButton(
            onPressed: () => openPullRequests(c,
                client: client,
                session: 's',
                status: GithubStatus(available: true, repo: 'o/r', viewer: 'ann')),
            child: const Text('open'))),
  ));
  await t.tap(find.text('open'));
  await _settle(t);
}

void main() {

  testWidgets('a phone list row says its state on one line, failures in red',
      (t) async {
    await _open(t);
    // No boxed labels and no "Checks passed": a failed check is named, in red,
    // and the ring around the row's mark says the rest, read aloud too.
    expect(find.text('Checks failing'), findsNothing);
    expect(find.text('#362 · test failed'), findsOneWidget);
    final style = t.widget<Text>(find.text('#362 · test failed')).style!;
    expect(style.color, AppColors.danger);
    final ring = t.widget<PrChecksRing>(find.byType(PrChecksRing));
    expect(prChecksLabel(ring.checks), '1 of 1 check failed: test failed');
    await _done(t);
  });

  testWidgets('the phone page says where it stands once, with a sheet',
      (t) async {
    await _open(t, conflict: true);
    await t.tap(find.text('Sidebar rows at 36px'));
    await _settle(t);
    expect(find.byKey(const ValueKey('pr-status-line')), findsOneWidget);
    expect(find.textContaining('Conflicts with main', findRichText: true),
        findsOneWidget);
    expect(find.text('This branch has conflicts that must be resolved'),
        findsNothing);
    expect(find.text('Resolve on GitHub'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pr-status-line')));
    await _settle(t);
    expect(find.byKey(const ValueKey('pr-status-sheet')), findsOneWidget);
    // The status line names no passing checks in words.
    expect(find.textContaining('of 1 check', findRichText: true), findsNothing);
    await _done(t);
  });

  testWidgets('phone files keep the viewed count at the top, over nothing',
      (t) async {
    await _open(t);
    await t.tap(find.text('Sidebar rows at 36px'));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('pr-open-files')));
    await _settle(t);
    expect(find.byKey(const ValueKey('pr-files-summary')), findsOneWidget);
    expect(find.textContaining('0 of 1 viewed', findRichText: true),
        findsOneWidget);
    // The hunk reads as a line number, not a raw @@ header.
    expect(find.textContaining('@@'), findsNothing);
    expect(find.textContaining('Line 1', findRichText: true), findsOneWidget);
    await _done(t);
  });

  testWidgets('a phone commit opens its diff with its whole title', (t) async {
    await _open(t);
    await t.tap(find.text('Sidebar rows at 36px'));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('pr-open-commits')));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('pr-commit-abcdef1')));
    await _settle(t);
    final head = find.byKey(const ValueKey('pr-commit-head'));
    expect(head, findsOneWidget);
    final title = find.descendant(
        of: head,
        matching:
            find.text('A long commit title that keeps going past the bar'));
    expect(title, findsOneWidget);
    expect(t.widget<Text>(title).maxLines, isNull);
    await _done(t);
  });
}
