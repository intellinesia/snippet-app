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
    final counted = repos.where((r) => r.open != null);
    return counted.isEmpty ? null : counted.fold<int>(0, (a, r) => a + r.open!);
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
    final states = await Future.wait([
      for (final s in sources)
        s.id == from && known != null
            ? Future.value(known)
            : client.githubStatus(s.id)
    ]);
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
    _changed();
    await Future.wait([
      for (final r in fresh)
        if (r.status != null) _loadRepo(r)
    ]);
    if (gen == _gen) _choose();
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
      final page = await client.githubPrPage(repo.session, wanted);
      if (_disposed || wanted != filter) return;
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
      final page =
          await client.githubPrPage(repo.session, wanted, cursor: cursor);
      if (!_disposed && wanted == filter) {
        repo
          ..prs = appendPrs(repo.prs, page.prs)
          ..next = page.next;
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
      if (r.status != null) {
        r.error = null;
        unawaited(_loadRepo(r));
      }
    }
    _changed();
  }

  void search(String q) {
    query = q;
    _changed();
  }
}
