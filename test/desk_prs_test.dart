import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/desk/prs/pr_facts.dart';
import 'package:snippet/desk/prs/prs_model.dart';
import 'package:snippet/github_models.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/pull_requests.dart';
import 'package:snippet/theme.dart';

void main() {
  group('list', () {
    test('one session a folder, the latest, and the origin first', () {
      final sessions = [
        _session('old', '/w/app', 1),
        _session('new', '/w/app', 5),
        _session('web', '/w/web', 9),
        _session('none', '', 10),
      ];
      expect(prSources(sessions).map((s) => s.id), ['web', 'new']);
      expect(
          prSources(sessions, origin: 'old').map((s) => s.id), ['old', 'web']);
    });

    test('says where a pull request stands', () {
      // Passing checks say nothing in words; the ring shows them. A failed
      // check is named (here the check's name is its conclusion).
      expect(prRowState(_summary(checks: ['SUCCESS'])), 'by ann');
      expect(prRowState(_summary(draft: true, checks: ['FAILURE'])),
          'Draft, FAILURE failed');
      expect(prRowState(_summary(review: 'APPROVED')), 'Approved');
      expect(
          prRowState(_summary(state: 'MERGED', checks: ['FAILURE'])), 'Merged');
      expect(prRowState(_summary()), 'by ann');
    });

    test('groups by repo, and one failing leaves the others', () async {
      final client = _Client()..broken.add('web');
      final model = PrsModel(client: client);
      await model.load();
      expect(model.repos.map((r) => r.key), ['o/web', 'o/app']);
      expect(model.repos.first.error, isNotNull);
      expect(model.repos.last.prs, hasLength(2));
      expect(model.selected, const PrRef('o/app', 1));
      expect(model.neighbour(1), const PrRef('o/app', 2));
      expect(model.neighbour(-1), isNull);
      model.dispose();
    });

    test('opens on the session it came from and its pull request', () async {
      final model = PrsModel(
          client: _Client(),
          origin: 'app',
          originStatus: const GithubStatus(available: true, repo: 'o/app'));
      await model.load();
      expect(model.repos.map((r) => r.key), ['o/app', 'o/web']);
      expect(model.selected, const PrRef('o/app', 2));
      model.search('PR 1');
      expect(model.order, const [PrRef('o/app', 1), PrRef('o/web', 1)]);
      model.dispose();
    });
  });

  group('first filter', () {
    test('is Needs review when any repo has some', () async {
      final model = PrsModel(client: _Client()..empty.add('web/review'));
      await model.load();
      expect(model.filter, 'review');
      expect(model.selected, const PrRef('o/app', 1));
      model.dispose();
    });

    test('is Mine when there is nothing to review', () async {
      final client = _Client()..empty.addAll(['web/review', 'app/review']);
      final model = PrsModel(client: client);
      await model.load();
      await pumpEventQueue();
      expect(model.filter, 'mine');
      expect(model.order, hasLength(4));
      model.dispose();
    });

    test('waits for a repo that failed before settling on Mine', () async {
      final client = _Client()..broken.addAll(['web', 'app']);
      final model = PrsModel(client: client);
      await model.load();
      expect(model.filter, 'review');
      client.broken.clear();
      client.empty.addAll(['web/review', 'app/review']);
      await model.load();
      await pumpEventQueue();
      expect(model.filter, 'mine');
      model.dispose();
    });

    test('never overrides a choice', () async {
      final client = _Client()..empty.addAll(['web/review', 'app/review']);
      final model = PrsModel(client: client);
      final loading = model.load();
      model.pick('review');
      await loading;
      await pumpEventQueue();
      expect(model.filter, 'review');
      model.reopen('app', null, 2);
      await pumpEventQueue();
      expect(model.filter, 'review');
      model.dispose();
    });

    test('is Open when it came from a session', () async {
      final model = PrsModel(client: _Client());
      await model.load();
      model.reopen('app', null, 2);
      await pumpEventQueue();
      expect(model.filter, 'open');
      expect(model.selected, const PrRef('o/app', 2));
      model.dispose();
    });
  });

  group('state', () {
    PrVerdict of(String merge,
            {bool draft = false,
            String state = 'OPEN',
            String review = '',
            List<String> checks = const [],
            String mergeable = 'MERGEABLE'}) =>
        prVerdict(_detail(
            _summary(
                draft: draft, state: state, review: review, checks: checks),
            merge: merge,
            mergeable: mergeable));

    test('a draft is never ready to merge', () {
      final v = of('CLEAN', draft: true, checks: ['SUCCESS']);
      expect(v.act, PrAct.ready);
      expect(v.title, isNot(contains('Ready')));
    });

    test('what blocks a merge comes with the way past it', () {
      expect(of('CLEAN').title, 'Ready to merge');
      expect(of('DIRTY').act, PrAct.resolve);
      expect(of('UNKNOWN', mergeable: 'CONFLICTING').act, PrAct.resolve);
      expect(of('BEHIND').act, PrAct.update);
      expect(of('CLEAN', state: 'CLOSED').act, PrAct.reopen);
      expect(of('CLEAN', state: 'MERGED').act, PrAct.none);
      expect(of('BLOCKED').title, 'Waiting for a review');
      final failed = of('UNSTABLE', checks: ['FAILURE', 'SUCCESS']);
      expect((failed.title, failed.warn, failed.act),
          ('1 check failed', true, PrAct.merge));
    });
  });

  test('merging is the main step only when nothing is in the way', () {
    bool next(String merge, [List<String> checks = const []]) =>
        prMergeIsNext(_detail(_summary(checks: checks), merge: merge));
    expect(next('CLEAN', ['SUCCESS']), isTrue);
    expect(next('UNSTABLE', ['FAILURE']), isFalse);
    expect(next('BLOCKED'), isFalse);
    expect(next('BEHIND'), isFalse);
  });

  test('a row stands out only while its failure can be acted on', () {
    expect(prRowFailed(_summary(checks: ['SUCCESS', 'FAILURE'])), isTrue);
    expect(prRowFailed(_summary(checks: ['SUCCESS'])), isFalse);
    expect(prRowFailed(_summary(state: 'MERGED', checks: ['FAILURE'])), isFalse);
  });

  group('files', () {
    test('sit under their folders in the order they come up', () {
      PrFile f(String p) =>
          PrFile(path: p, additions: 1, deletions: 0, changeType: 'MODIFIED');
      final groups = prFileGroups([
        f('lib/a.dart'),
        f('README.md'),
        f('lib/b.dart'),
        f('lib/x/c.dart')
      ]);
      expect(groups.map((g) => g.folder), ['lib', '', 'lib/x']);
      expect(
          groups.first.files.map((f) => f.path), ['lib/a.dart', 'lib/b.dart']);
    });

    test('skipped lines open only from the file the diff was made from', () {
      final lines = parseUnifiedDiff('''diff --git a/a b/a
--- a/a
+++ b/a
@@ -1,2 +1,2 @@
 one
-two
+TWO
@@ -5,1 +5,2 @@
 five
+six
''').values.single;
      final gap = diffGaps(lines).single;
      expect((gap.from, gap.count), (3, 2));
      expect(gapLines(lines, gap, 'one\nTWO\nthree\nfour\nfive\nsix\n'),
          ['three', 'four']);
      expect(
          gapLines(lines, gap, 'one\ntwo\nthree\nfour\nfive\nsix\n'), isNull);
      expect(gapLines(lines, gap, 'one\nTWO\n'), isNull);
    });
  });

  testWidgets('opens with no session, and files take the list\'s place',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(944, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seam = DeskSeam.instance;
    try {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: PullRequestsScreen(
          client: _Client(),
          session: '',
          status: const GithubStatus(available: true),
        ),
      ));
      await tester.pumpAndSettle();
      expect(seam.toolList.value?.place, 'prs');
      expect(find.text('PR 1 in web'), findsOneWidget);
      expect(seam.fullWidth.value, isNull);
      await tester.tap(find.text('Files 1'));
      await tester.pumpAndSettle();
      expect(seam.fullWidth.value, 'prs');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(seam.fullWidth.value, isNull);
      expect(seam.toolList.value, isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a failed load says so once, in plain words, with Retry',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(1300, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    try {
      final client = _Client()..down = true;
      DeskSeam.instance.stage.value =
          (reader: Rect.zero, listShown: true, toolOpen: true);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Material(
          child: Row(children: [
            SizedBox(
              width: 340,
              child: ValueListenableBuilder(
                valueListenable: DeskSeam.instance.toolList,
                builder: (context, tool, _) =>
                    tool?.list(context) ?? const SizedBox(),
              ),
            ),
            Expanded(
              child: PullRequestsScreen(
                client: client,
                session: '',
                status: const GithubStatus(available: true),
              ),
            ),
          ]),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't load pull requests"), findsOneWidget);
      expect(find.text(prCheckAgain), findsOneWidget);
      expect(find.text('No pull requests'), findsNothing);
      expect(find.textContaining('HTTP'), findsNothing);

      client.down = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('PR 1 in web'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    } finally {
      DeskSeam.instance.stage.value = null;
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

SessionInfo _session(String id, String folder, int at, {int? pr}) =>
    SessionInfo.fromJson({
      'id': id,
      'title': id,
      'folder': folder,
      'last_active': at,
      if (pr != null) 'pr': {'number': pr, 'url': 'https://github.com/o/$id'},
    });

PrSummary _summary({
  int number = 1,
  String title = 'PR',
  bool draft = false,
  String state = 'OPEN',
  String review = '',
  List<String> checks = const [],
}) =>
    PrSummary.fromJson({
      'number': number,
      'title': title,
      'author': {'login': 'ann'},
      'headRefName': 'topic',
      'baseRefName': 'main',
      'isDraft': draft,
      'state': state,
      'reviewDecision': review,
      'statusCheckRollup': [
        for (final c in checks)
          {'name': c, 'conclusion': c, 'status': 'COMPLETED'},
      ],
    });

PrDetail _detail(PrSummary s,
        {String merge = 'CLEAN', String mergeable = 'MERGEABLE'}) =>
    PrDetail(
      summary: s,
      body: '',
      mergeable: mergeable,
      mergeState: merge,
      createdAt: '',
      files: const [
        PrFile(path: 'a', additions: 1, deletions: 0, changeType: 'MODIFIED')
      ],
      commits: const [],
      timeline: const [],
      threads: const [],
    );

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test-token');

  final broken = <String>{};

  /// "session/filter" pairs with nothing in them.
  final empty = <String>{};
  bool down = false;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      down
          ? throw 'Failed to list sessions (HTTP 404): {}'
          : [
              _session('app', '/w/app', 5, pr: 2),
              _session('web', '/w/web', 9),
            ];

  @override
  Future<GithubStatus?> githubStatus(String session) async =>
      GithubStatus(available: true, repo: 'o/$session');

  @override
  Future<({List<PrSummary> prs, String? next})> githubPrPage(
      String session, String filter,
      {String? cursor, int? limit}) async {
    if (broken.contains(session)) throw Exception('offline');
    return (
      prs: [
        if (!empty.contains('$session/$filter'))
          for (final n in [1, 2]) _summary(number: n, title: 'PR $n in $session')
      ],
      next: null
    );
  }

  @override
  Future<PrDetail> githubPr(String session, int number) async =>
      _detail(_summary(number: number, title: 'PR $number in $session'));

  @override
  Future<String> githubPrDiff(String session, int number) async =>
      'diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -1,1 +1,2 @@\n keep\n+new\n';
}
