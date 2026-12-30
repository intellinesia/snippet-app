import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/prs/prs_model.dart';
import 'package:snippet/github_models.dart';
import 'package:snippet/models.dart';

/// A daemon whose repos answer after set delays.
class _Client extends DaemonClient {
  _Client(this.pageMs, {this.broken = const {}})
      : super('https://daemon.invalid', 'test-token');
  final Map<String, int> pageMs;
  final Set<String> broken;
  final asked = <String>[];

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [
        for (final (i, s) in pageMs.keys.indexed)
          SessionInfo.fromJson(
              {'id': s, 'title': s, 'folder': '/w/$s', 'last_active': 99 - i}),
      ];

  @override
  Future<GithubStatus?> githubStatus(String session) async {
    asked.add('status $session');
    await Future.delayed(const Duration(milliseconds: 300));
    return GithubStatus(available: true, repo: 'o/$session', viewer: 'me');
  }

  @override
  Future<({List<PrSummary> prs, String? next})> githubPrPage(
      String session, String filter,
      {String? cursor, int? limit}) async {
    asked.add('page $session $filter');
    await Future.delayed(Duration(milliseconds: pageMs[session]!));
    if (broken.contains(session)) throw Exception('gh timed out');
    return (
      prs: [
        PrSummary.fromJson({
          'number': 1,
          'title': '$filter in $session',
          'author': {'login': 'me'},
          'state': 'OPEN',
        })
      ],
      next: null
    );
  }
}

Future<void> _wait(WidgetTester t, int ms) =>
    t.pump(Duration(milliseconds: ms));

List<String?> _titles(PrsModel m) =>
    [for (final r in m.repos) r.prs?.firstOrNull?.title];

void main() {
  testWidgets('every repo\'s rows come in together, after one loading state',
      (t) async {
    final c = _Client({'a': 400, 'b': 900, 'c': 1300});
    final m = PrsModel(client: c);
    final load = m.load();
    await _wait(t, 350);
    await _wait(t, 500); // a has answered, b and c have not
    expect(m.gathering, isTrue);
    expect(m.repos.where((r) => r.prs != null), isEmpty,
        reason: 'no repo shows on its own while the others are coming');
    await _wait(t, 900);
    await load;
    expect(m.gathering, isFalse);
    expect(_titles(m), ['review in a', 'review in b', 'review in c']);
    m.dispose();
  });

  testWidgets('a slow repo does not hold back the others for long',
      (t) async {
    final c = _Client({'a': 300, 'b': 500, 'slow': 9000});
    final m = PrsModel(client: c);
    final load = m.load();
    await _wait(t, 300); // statuses
    await _wait(t, 500); // a and b in: two of three
    expect(m.gathering, isTrue);
    await _wait(t, 1550); // 1.5s after half
    expect(m.gathering, isFalse);
    expect(_titles(m), ['review in a', 'review in b', null]);
    await _wait(t, 7000);
    await load;
    expect(_titles(m), ['review in a', 'review in b', 'review in slow']);
    m.dispose();
  });

  testWidgets('the cut-off is 4 seconds when most repos are slow', (t) async {
    final c = _Client({'a': 300, 'b': 8000, 'c': 8000});
    final m = PrsModel(client: c);
    final load = m.load();
    await _wait(t, 300);
    await _wait(t, 3900);
    expect(m.gathering, isTrue);
    await _wait(t, 200);
    expect(m.gathering, isFalse);
    expect(_titles(m), ['review in a', null, null]);
    await _wait(t, 4500);
    await load;
    m.dispose();
  });

  testWidgets('a repo that fails gets its own error and the rest still show',
      (t) async {
    final c = _Client({'a': 300, 'b': 600}, broken: {'b'});
    final m = PrsModel(client: c);
    final load = m.load();
    await _wait(t, 300);
    await _wait(t, 700);
    await load;
    expect(m.gathering, isFalse);
    expect(_titles(m), ['review in a', null]);
    expect(m.repos[1].error, contains("Couldn't load pull requests"));
    m.dispose();
  });

  testWidgets('a tab seen before shows at once and refreshes in place',
      (t) async {
    final c = _Client({'a': 300, 'b': 600});
    final m = PrsModel(client: c);
    final load = m.load();
    await _wait(t, 1000);
    await load;
    m.pick('open');
    await t.pump();
    expect(m.gathering, isTrue, reason: 'open has not been seen yet');
    await _wait(t, 700);
    expect(m.openCount, 2);
    c.asked.clear();
    m.pick('review');
    await t.pump();
    expect(m.gathering, isFalse);
    expect(_titles(m), ['review in a', 'review in b'],
        reason: 'kept rows, shown before the refresh answers');
    expect(m.openCount, 2, reason: 'the count stays from the kept rows');
    await _wait(t, 700);
    expect(c.asked, ['page a review', 'page b review'],
        reason: 'the refresh asks for pages only');
    m.dispose();
  });

  testWidgets('opening the list again asks only for pages', (t) async {
    final c = _Client({'a': 300, 'b': 600});
    final first = PrsModel(client: c);
    final load = first.load();
    await _wait(t, 1000);
    await load;
    first.dispose();
    c.asked.clear();
    final again = PrsModel(client: c);
    final second = again.load();
    await t.pump();
    await t.pump();
    expect(again.gathering, isFalse);
    expect(_titles(again), ['review in a', 'review in b']);
    await _wait(t, 700);
    await second;
    expect(c.asked.where((a) => a.startsWith('status')), isEmpty);
    again.dispose();
  });
}
