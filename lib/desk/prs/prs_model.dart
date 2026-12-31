import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../api.dart';
import '../../github_models.dart';
import 'pr_checks_ring.dart' show prChecksWords;
import '../../models.dart';

const prFilters = [
  ('open', 'Open'),
  ('review', 'Needs review'),
  ('mine', 'Mine'),
  ('closed', 'Closed'),
];

/// Appends a page, leaving out pull requests already there.
List<PrSummary> appendPrs(List<PrSummary>? have, List<PrSummary> page) {
  final seen = {for (final p in have ?? const <PrSummary>[]) p.number};
  return [...?have, ...page.where((p) => seen.add(p.number))];
}

/// One session per project folder, its latest, most recent first. [origin]'s
/// folder leads, and it is the session that folder loads through.
List<SessionInfo> prSources(List<SessionInfo> sessions, {String? origin}) {
  final sorted = [
    for (final s in sessions)
      if (s.folder.trim().isNotEmpty) s
  ]..sort((a, b) {
      if ((a.id == origin) != (b.id == origin)) return a.id == origin ? -1 : 1;
      return b.lastActive.compareTo(a.lastActive);
    });
  final seen = <String>{};
  return [
    for (final s in sorted)
      if (seen.add(s.projectFolder.trim())) s
  ];
}

/// The row's second line after the number: only what needs attention, in
/// words. "Draft", "Changes requested, test failed". Checks that pass or
/// run say nothing here; the ring around the row's mark shows them.
String prRowState(PrSummary pr) {
  final parts = [
    if (pr.state == 'MERGED')
      'Merged'
    else if (pr.state == 'CLOSED')
      'Closed'
    else ...[
      if (pr.draft) 'Draft',
      if (pr.reviewDecision == 'APPROVED') 'Approved',
      if (pr.reviewDecision == 'CHANGES_REQUESTED') 'Changes requested',
    ],
  ];
  // A check keeps its own name as written, so it is never capitalised.
  final failed = pr.state == 'OPEN' ? prChecksWords(pr.checks) : null;
  if (parts.isEmpty && failed == null) {
    return pr.author.isEmpty ? '' : 'by ${pr.author}';
  }
  return [
    for (final (i, p) in parts.indexed) i == 0 ? p : p.toLowerCase(),
    if (failed != null) failed,
  ].join(', ');
}

/// The row's words need the danger colour: a check failed or changes were
/// asked for on a pull request that can still be acted on.
bool prRowWarn(PrSummary pr) =>
    prRowFailed(pr) ||
    (pr.state == 'OPEN' && pr.reviewDecision == 'CHANGES_REQUESTED');

/// Checks failed on a pull request that can still be acted on.
bool prRowFailed(PrSummary pr) =>
    pr.state == 'OPEN' && rollup(pr.checks) == ChecksState.failing;

bool prMatches(PrSummary p, String query) {
  final q = query.trim().toLowerCase();
  return q.isEmpty ||
      p.title.toLowerCase().contains(q) ||
      '#${p.number}'.contains(q) ||
      p.author.toLowerCase().contains(q) ||
      p.head.toLowerCase().contains(q);
}

const prCheckAgain = 'Check the connection and try again.';

/// A repo's section: loaded through one session, failing on its own.
class PrRepo {
  PrRepo({required this.key, required this.session, this.status, this.error});

  /// "owner/name", or the folder when the machine could not say.
  final String key;
  final String session;
  GithubStatus? status;
  List<PrSummary>? prs;
  String? next;
  String? error;
  bool loadingMore = false;

  /// How many are open, kept while another filter is on.
  int? open;

  String get label =>
      key.split('/').where((s) => s.isNotEmpty).lastOrNull ?? key;
}

@immutable
class PrRef {
  const PrRef(this.repo, this.number);
  final String repo;
  final int number;

  @override
  bool operator ==(Object other) =>
      other is PrRef && other.repo == repo && other.number == number;
  @override
  int get hashCode => Object.hash(repo, number);
}

/// The pull requests of every repo the recent sessions work in.
class PrsModel extends ChangeNotifier {
  PrsModel({required this.client, this.origin, this.originStatus, int? number})
      : _wanted = number,
        _choosing = origin == null && number == null,
        filter = origin == null && number == null ? 'review' : 'open';

  final DaemonClient client;

  /// The session the screen was opened from, if any.
  String? origin;
  GithubStatus? originStatus;

  /// A pull request to select in the origin's repo once that is known.
  int? _wanted;

  List<PrRepo> repos = const [];
  bool loading = true;
  bool failed = false;
  String filter;

  /// One loading state for the whole list: true while the repos' rows are
  /// still being asked for and none were kept from before. Rows come in
  /// together when every repo has answered, or at [prSlowCut].
  bool gathering = false;

  /// The list waits for every repo, but not for long on a slow one: its
  /// rows show 1.5 seconds after half the repos have answered, and at most
  /// 4 seconds after asking. A repo still out keeps a quiet Loading beside
  /// its name, and its rows come in when it answers.
  static const prSlowCut = Duration(seconds: 4);
  static const prSlowAfterHalf = Duration(milliseconds: 1500);

  /// Each session's GitHub status, which rarely changes, and the rows by
  /// repo and filter: kept per daemon for the run of the app, so a reopened
  /// list or a tab shows them at once and refreshes them quietly in place.
  static final _kept = Expando<_PrsKept>('prs');
  _PrsKept get _cache => _kept[client] ??= _PrsKept();
  Map<String, GithubStatus> get _statuses => _cache.statuses;
  Map<String, ({List<PrSummary> prs, String? next})> get _pages => _cache.pages;

  /// How many calls this model made to the daemon, for the list's timing
  /// checks.
  int calls = 0;


  /// Whether the first filter is still to be settled: Needs review when there
  /// are any, else Mine.
  bool _choosing;
  bool _picked = false;
  String query = '';
  PrRef? selected;
  int _gen = 0;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  PrRepo? repoOf(PrRef ref) =>
      repos.where((r) => r.key == ref.repo).firstOrNull;

  List<PrSummary> visible(PrRepo repo) =>
      [...?repo.prs?.where((p) => prMatches(p, query))];

  /// Every row as shown, top to bottom.
  List<PrRef> get order => [
        for (final r in repos)
          for (final p in visible(r)) PrRef(r.key, p.number)
      ];

  PrRef? neighbour(int by) {
    final all = order;
    final at = selected == null ? -1 : all.indexOf(selected!);
    final to = at + by;
    return at < 0 || to < 0 || to >= all.length ? null : all[to];
  }

  /// How many are open so far; null until a repo has said.
  int? get openCount {
    int? of(PrRepo r) => r.open ?? _pages['${r.key}/open']?.prs.length;
    final counted = repos.where((r) => of(r) != null);
    return counted.isEmpty ? null : counted.fold<int>(0, (a, r) => a + of(r)!);
  }

  bool get choosing => _choosing && settling;

  bool get settling =>
      loading || repos.any((r) => r.prs == null && r.error == null);

  void select(PrRef ref) {
    if (ref == selected) return;
    selected = ref;
    _changed();
  }

  /// The screen was opened again, from another session or pull request.
  void reopen(String? session, GithubStatus? status, int? number) {
    origin = session;
    originStatus = status;
    _wanted = number;
    if (session != null) {
      selected = null;
      // The pull request it came from is in Open, not always in the others.
      if (!_picked) _show('open');
    }
    unawaited(load());
  }

  Future<void> load() async {
    final gen = ++_gen;
    loading = true;
    failed = false;
    final from = origin;
    final known = originStatus;
    // The repo it was opened from needs no lookup, so it shows first.
    if (repos.isEmpty && from != null && known != null && known.available) {
      final first = PrRepo(key: known.repo, session: from, status: known);
      repos = [first];
      _wanted ??= knownSessions[from]?.pr?.number;
      _selectWanted(first);
      unawaited(_loadRepo(first));
    }
    _changed();
    List<SessionInfo> sessions;
    try {
      sessions = await client.sessions(limit: 60);
    } catch (_) {
      if (gen != _gen || _disposed) return;
      loading = false;
      failed = repos.isEmpty;
      _changed();
      return;
    }
    if (gen != _gen || _disposed) return;
    final sources = prSources(sessions, origin: from);
    // Each session's status, from the run's cache when it has one; a page
    // is asked for as soon as its session's status says which repo it is,
    // without waiting for the others.
    final early = <String, Future<({List<PrSummary> prs, String? next})>>{};
    final asking = filter;
    // A daemon that can answers for every folder in one request: each
    // folder's status and its repo's rows together.
    final batched = await _batch([for (final s in sources) s.id], asking);
    if (gen != _gen || _disposed) return;
    final List<GithubStatus?> states;
    if (batched != null) {
      states = [
        for (final s in sources)
          s.id == from && known != null ? known : batched[s.id]?.status
      ];
      for (final e in batched.values) {
        final st = e.status;
        if (st == null || !st.available || st.repo.isEmpty || e.sameRepo) {
          continue;
        }
        early[st.repo] = _fromBatch(e);
      }
    } else {
      states = await _statusesOneByOne(sources, from, known, early, asking);
    }
    if (gen != _gen || _disposed) return;
    final before = {for (final r in repos) r.key: r};
    final next = <String, PrRepo>{};
    final fresh = <PrRepo>[];
    void add(String session, String folder, GithubStatus? status) {
      if (status != null && !status.available) return;
      final key = status == null || status.repo.isEmpty ? folder : status.repo;
      if (next.containsKey(key)) return;
      final old = before[key];
      if (old != null && old.session == session && old.status != null) {
        next[key] = old..status = status ?? old.status;
      } else {
        next[key] = PrRepo(
            key: key,
            session: session,
            status: status,
            error: status == null ? _unreachable : null)
          ..prs = old?.prs
          ..open = old?.open;
      }
      fresh.add(next[key]!);
    }

    // Older than the recent sessions, but still what the user asked for.
    if (from != null && known != null && !sources.any((s) => s.id == from)) {
      add(from, known.repo, known);
    }
    for (final (i, s) in sources.indexed) {
      add(s.id, s.projectFolder, states[i]);
    }
    repos = next.values.toList();
    loading = false;
    if (from != null && repos.isNotEmpty && repos.first.session == from) {
      _wanted ??= selected == null
          ? sessions.where((s) => s.id == from).firstOrNull?.pr?.number
          : null;
      _selectWanted(repos.first);
    }
    await _gather(gen, [for (final r in repos) if (r.status != null) r],
        early: early, wanted: asking);
    if (gen == _gen) _choose();
  }

  /// Each session's status asked for on its own, as an older daemon needs;
  /// a page is asked for as soon as its session's status says which repo.
  Future<List<GithubStatus?>> _statusesOneByOne(
      List<SessionInfo> sources,
      String? from,
      GithubStatus? known,
      Map<String, Future<({List<PrSummary> prs, String? next})>> early,
      String asking) {
    return Future.wait([
      for (final s in sources)
        (s.id == from && known != null
                ? Future.value(known)
                : _statuses[s.id] != null
                    ? Future.value(_statuses[s.id])
                    : (() {
                        calls++;
                        // Asked once more when it fails: the first request
                        // after an older daemon turned down the batch route
                        // can land on a connection it has closed.
                        return client.githubStatus(s.id).then<GithubStatus?>((st) {
                          if (st != null) return st;
                          calls++;
                          return client.githubStatus(s.id);
                        });
                      })())
            .then((st) {
          if (st != null && st.available) {
            _statuses[s.id] = st;
            final key = st.repo;
            if (key.isNotEmpty && !early.containsKey(key)) {
              early[key] = _page(s.id, asking)..ignore();
            }
          }
          return st;
        })
    ]);
  }

  /// Every session's part of one batch request, by session; null when the
  /// daemon has no batch route or the request failed, so the caller asks
  /// one folder at a time.
  Future<Map<String, PrBatchEntry>?> _batch(
      List<String> sessions, String wanted) async {
    if (sessions.isEmpty || client.hasPrBatch == false) return null;
    calls++;
    try {
      final entries = await client.githubPrBatch(sessions, wanted);
      if (entries == null) return null;
      final out = <String, PrBatchEntry>{};
      for (final e in entries) {
        out[e.session] = e;
        final st = e.status;
        if (st != null && st.available) _statuses[e.session] = st;
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<({List<PrSummary> prs, String? next})> _fromBatch(PrBatchEntry e) {
    final prs = e.prs;
    if (prs == null) {
      return Future<({List<PrSummary> prs, String? next})>.error(
          e.error ?? 'no rows')
        ..ignore();
    }
    return Future.value((prs: prs, next: e.next));
  }

  Future<({List<PrSummary> prs, String? next})> _page(String session, String wanted,
      {String? cursor}) {
    calls++;
    return client.githubPrPage(session, wanted, cursor: cursor);
  }

  /// Asks every repo for its rows at once and shows them together. Kept rows
  /// show at once and are replaced in place when the new ones are all in;
  /// with none kept, the list is one loading state until then, or until
  /// [prSlowCut], after which a slow repo's rows come in on their own.
  Future<void> _gather(int gen, List<PrRepo> asked,
      {Map<String, Future<({List<PrSummary> prs, String? next})>> early = const {},
      String? wanted}) async {
    final want = wanted ?? filter;
    for (final r in asked) {
      final kept = _pages['${r.key}/$want'];
      if (kept != null && r.prs == null) {
        r
          ..prs = appendPrs(null, kept.prs)
          ..next = kept.next;
      }
    }
    // With kept rows the list shows at once and each repo refreshes in
    // place; with none, it is one loading state until the cut.
    gathering = asked.isNotEmpty && asked.every((r) => r.prs == null);
    _changed();
    var cut = !gathering;
    final waiting = <PrRepo>{...asked};
    void apply(PrRepo r, ({List<PrSummary> prs, String? next})? page) {
      if (page == null) {
        r.error = "Couldn't load pull requests. $prCheckAgain";
      } else {
        _pages['${r.key}/$want'] = page;
        r
          ..prs = appendPrs(null, page.prs)
          ..next = page.next
          ..error = null;
        if (want == 'open') r.open = r.prs!.length;
      }
    }

    final results = <PrRepo, ({List<PrSummary> prs, String? next})?>{};
    bool stale() => _disposed || gen != _gen || want != filter;
    Timer? soon;
    void cutNow() {
      if (cut || stale() || waiting.isEmpty) return;
      cut = true;
      // Show what came; the slow ones keep their quiet Loading.
      results.forEach(apply);
      results.clear();
      gathering = false;
      _choose();
      _selectFirst();
      _changed();
    }

    final timer = Timer(prSlowCut, cutNow);
    // A tab or a refresh: one batch request when the daemon has it.
    Future<Map<String, PrBatchEntry>?>? whole;
    if (early.isEmpty && asked.isNotEmpty && client.hasPrBatch != false) {
      whole = _batch([for (final r in asked) r.session], want);
    }
    Future<({List<PrSummary> prs, String? next})> pageOf(PrRepo r) {
      final known = early[r.key];
      if (known != null) return known;
      final all = whole;
      if (all == null) return _page(r.session, want);
      return all.then((m) {
        final e = m?[r.session];
        return e == null ? _page(r.session, want) : _fromBatch(e);
      });
    }

    await Future.wait([
      for (final r in asked)
        pageOf(r)
            .then<({List<PrSummary> prs, String? next})?>((p) => p)
            .catchError((Object _) => null)
            .then((page) {
          if (stale()) return;
          waiting.remove(r);
          if (cut) {
            apply(r, page);
            _choose();
            _selectFirst();
            _changed();
          } else {
            results[r] = page;
            if (soon == null && results.length * 2 >= asked.length) {
              soon = Timer(prSlowAfterHalf, cutNow);
            }
          }
        })
    ]);
    timer.cancel();
    soon?.cancel();
    if (stale() || cut) return;
    results.forEach(apply);
    gathering = false;
    _choose();
    _selectFirst();
    _changed();
  }

  static const _unreachable = "Couldn't reach GitHub";

  void _selectWanted(PrRepo repo) {
    final n = _wanted;
    if (n == null || n <= 0) return;
    _wanted = null;
    selected = PrRef(repo.key, n);
  }

  Future<void> _loadRepo(PrRepo repo) async {
    final wanted = filter;
    try {
      final page = await _page(repo.session, wanted);
      if (_disposed || wanted != filter) return;
      _pages['${repo.key}/$wanted'] = page;
      repo
        ..prs = appendPrs(null, page.prs)
        ..next = page.next
        ..error = null;
      if (wanted == 'open') repo.open = repo.prs!.length;
    } catch (_) {
      if (_disposed || wanted != filter) return;
      repo.error = "Couldn't load pull requests. $prCheckAgain";
    }
    _choose();
    _selectFirst();
    _changed();
  }

  void _choose() {
    if (!_choosing || loading || _disposed) return;
    if (repos.any((r) => r.prs?.isNotEmpty ?? false)) {
      _choosing = false;
    } else if (!settling && repos.any((r) => r.prs != null)) {
      _show('mine');
    }
  }

  /// With nothing picked, the first row opens once it is certain to be first.
  void _selectFirst() {
    if (selected != null || loading) return;
    for (final r in repos) {
      if (r.prs == null && r.error == null) return;
      final first = r.prs?.firstOrNull;
      if (first != null) {
        selected = PrRef(r.key, first.number);
        return;
      }
    }
  }

  Future<void> retry(PrRepo repo) async {
    repo.error = null;
    _changed();
    if (repo.status != null) return _loadRepo(repo);
    final status = await client.githubStatus(repo.session);
    if (_disposed) return;
    if (status == null) {
      repo.error = _unreachable;
      _changed();
      return;
    }
    // Its real name may match another section, so the list is worked out again.
    await load();
  }

  Future<void> more(PrRepo repo) async {
    final cursor = repo.next;
    if (cursor == null || repo.loadingMore) return;
    final wanted = filter;
    repo.loadingMore = true;
    _changed();
    try {
      final page = await _page(repo.session, wanted, cursor: cursor);
      if (!_disposed && wanted == filter) {
        repo
          ..prs = appendPrs(repo.prs, page.prs)
          ..next = page.next;
        _pages['${repo.key}/$wanted'] = (prs: repo.prs!, next: repo.next);
        if (wanted == 'open') repo.open = repo.prs!.length;
      }
    } catch (_) {
      // The button stays, to try again.
    } finally {
      repo.loadingMore = false;
      _changed();
    }
  }

  void pick(String key) {
    _picked = true;
    _show(key);
  }

  void _show(String key) {
    _choosing = false;
    if (key == filter) return _changed();
    filter = key;
    for (final r in repos) {
      r
        ..prs = null
        ..next = null;
      // A repo GitHub couldn't be reached for keeps saying so.
      if (r.status != null) r.error = null;
    }
    unawaited(_gather(_gen, [for (final r in repos) if (r.status != null) r]));
  }

  void search(String q) {
    query = q;
    _changed();
  }
}

class _PrsKept {
  final statuses = <String, GithubStatus>{};
  final pages = <String, ({List<PrSummary> prs, String? next})>{};
}
