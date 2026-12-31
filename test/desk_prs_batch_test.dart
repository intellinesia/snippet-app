import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/prs/pr_checks_ring.dart';
import 'package:snippet/desk/prs/prs_model.dart';
import 'package:snippet/github_models.dart';
import 'package:snippet/models.dart';

/// A row as the new daemon sends it: the first checks by name, the rest
/// counted as unnamed entries.
Map<String, dynamic> _row(String repo, int n) => {
      'number': n,
      'title': 'PR $n in $repo',
      'author': {'login': 'me'},
      'state': 'OPEN',
      'statusCheckRollup': [
        {'__typename': 'CheckRun', 'name': 'build', 'conclusion': 'SUCCESS', 'status': 'COMPLETED'},
        {'__typename': 'CheckRun', 'name': 'test', 'conclusion': 'FAILURE', 'status': 'COMPLETED'},
        {'__typename': 'CheckRun', 'name': 'e2e', 'conclusion': null, 'status': 'IN_PROGRESS'},
        {'__typename': 'StatusContext', 'context': 'ci/legacy', 'state': 'SUCCESS'},
        {'state': 'SUCCESS'},
        {'state': 'SUCCESS'},
      ],
    };

class _Client extends DaemonClient {
  _Client({this.batch = true}) : super('https://daemon.invalid', 'test-token');
  final bool batch;
  final asked = <String>[];
  final failing = <String>{};

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [
        for (final (i, s) in ['a', 'b', 'b2', 'c'].indexed)
          SessionInfo.fromJson({'id': s, 'title': s, 'folder': '/w/$s', 'last_active': 99 - i}),
      ];

  String _repo(String s) => 'o/${s == 'b2' ? 'b' : s}';

  @override
  Future<List<PrBatchEntry>?> githubPrBatch(List<String> sessions, String filter) async {
    asked.add('batch $filter ${sessions.join(',')}');
    if (!batch) {
      hasPrBatch = false;
      return null;
    }
    hasPrBatch = true;
    final seen = <String>{};
    final body = {
      'repos': [
        for (final s in sessions)
          if (seen.add(_repo(s)))
            {
              'session': s,
              'status': {'available': true, 'repo': _repo(s), 'viewer': 'me'},
              'prs': failing.contains(s) ? null : [_row(_repo(s), 1), _row(_repo(s), 2)],
              'next_cursor': s == 'a' ? 'c2' : null,
              'error': failing.contains(s) ? 'Could not resolve to a Repository' : null,
            }
          else
            {'session': s, 'status': {'available': true, 'repo': _repo(s)}, 'same_repo': true}
      ]
    };
    // Through JSON, as the daemon's answer arrives.
    final j = jsonDecode(jsonEncode(body)) as Map<String, dynamic>;
    return [for (final e in j['repos'] as List) PrBatchEntry.fromJson(e as Map<String, dynamic>)];
  }

  @override
  Future<GithubStatus?> githubStatus(String session) async {
    asked.add('status $session');
    return GithubStatus(available: true, repo: _repo(session), viewer: 'me');
  }

  @override
  Future<({List<PrSummary> prs, String? next})> githubPrPage(String session, String filter,
      {String? cursor, int? limit}) async {
    asked.add('page $session $filter${cursor == null ? '' : ' $cursor'}');
    return (prs: [PrSummary.fromJson(_row(_repo(session), cursor == null ? 1 : 3))], next: null);
  }
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  unreachableTests();
  testWidgets('a daemon with the batch route lists every folder in one request', (t) async {
    final c = _Client();
    final m = PrsModel(client: c);
    await m.load();
    await _settle(t);
    expect(c.asked, ['batch review a,b,b2,c']);
    expect([for (final r in m.repos) r.key], ['o/a', 'o/b', 'o/c'],
        reason: 'a second folder of the same repo adds no section');
    expect(m.repos.every((r) => r.prs?.length == 2), isTrue);
    expect(m.repos.first.next, 'c2');
    expect(m.gathering, isFalse);
    // Show more and Retry still ask for the one repo.
    await m.more(m.repos.first);
    expect(c.asked.last, 'page a review c2');
    m.dispose();
  });

  testWidgets('a tab is one batch request too, with kept rows shown first', (t) async {
    final c = _Client();
    final m = PrsModel(client: c);
    await m.load();
    m.pick('open');
    await _settle(t);
    m.pick('review');
    expect(m.gathering, isFalse, reason: 'review rows were kept');
    await _settle(t);
    expect(c.asked.where((a) => a.startsWith('batch')),
        ['batch review a,b,b2,c', 'batch open a,b,c', 'batch review a,b,c']);
    expect(c.asked.where((a) => !a.startsWith('batch')), isEmpty);
    m.dispose();
  });

  testWidgets('one repo that fails in the batch gets its own Retry', (t) async {
    final c = _Client()..failing.add('b');
    final m = PrsModel(client: c);
    await m.load();
    await _settle(t);
    final b = m.repos.firstWhere((r) => r.key == 'o/b');
    expect(b.prs, isNull);
    expect(b.error, contains("Couldn't load pull requests"));
    expect(m.repos.where((r) => r.prs != null).length, 2);
    c.failing.clear();
    await m.retry(b);
    expect(b.prs, isNotNull);
    m.dispose();
  });

  testWidgets('an older daemon keeps the list on one call per folder', (t) async {
    final c = _Client(batch: false);
    final m = PrsModel(client: c);
    await m.load();
    await _settle(t);
    expect(c.asked.first, 'batch review a,b,b2,c');
    expect(c.asked.where((a) => a.startsWith('status')).length, 4);
    expect(c.asked.where((a) => a.startsWith('page')).length, 3);
    expect(m.repos.every((r) => r.prs != null), isTrue);
    c.asked.clear();
    m.pick('open');
    await _settle(t);
    expect(c.asked.where((a) => a.startsWith('batch')), isEmpty,
        reason: 'it is asked once, then not again');
    m.dispose();
  });

  test('rows name the failed check and count the rest', () {
    final pr = PrSummary.fromJson(_row('o/a', 1));
    expect(pr.checks.length, 6);
    expect(prChecksWords(pr.checks), 'test failed');
    expect(prChecksLabel(pr.checks), contains('1 of 6 checks failed'));
    final more = PrSummary.fromJson({
      ..._row('o/a', 1),
      'statusCheckRollup': [
        {'__typename': 'CheckRun', 'name': 'test', 'conclusion': 'FAILURE'},
        {'state': 'FAILURE'},
      ],
    });
    expect(prChecksWords(more.checks), '2 checks failed');
  });
}

class _Unreachable extends _Client {
  _Unreachable() : super(batch: false);
  int tries = 0;
  @override
  Future<GithubStatus?> githubStatus(String session) async {
    if (session == 'c') {
      tries++;
      return null;
    }
    return super.githubStatus(session);
  }
}

void unreachableTests() {
  testWidgets('a folder GitHub can\'t be reached for is asked twice, then says so on every tab',
      (t) async {
    final c = _Unreachable();
    final m = PrsModel(client: c);
    await m.load();
    await _settle(t);
    expect(c.tries, 2);
    final folder = m.repos.firstWhere((r) => r.status == null);
    expect(folder.error, "Couldn't reach GitHub");
    m.pick('open');
    await _settle(t);
    expect(folder.error, "Couldn't reach GitHub");
    m.dispose();
  });
}
