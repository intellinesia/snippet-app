// Dart models mirroring the snippet `serve` daemon wire shapes. Fields the daemon
// omits when empty/None are treated as optional here.

import 'package:flutter/foundation.dart';
import 'envelope.dart';
import 'markdown_preview.dart';
import 'tool_surface.dart';
import 'clock.dart';
import 'platform.dart' show kMobile;
import 'chat/message_items.dart' show hasAttachedItem;

/// A saved daemon connection (one `snippet serve` instance).
class Instance {
  final String name;
  final String url;
  final String token;
  const Instance({required this.name, required this.url, required this.token});

  factory Instance.fromJson(Map<String, dynamic> j) => Instance(
        name: j['name'] as String? ?? '',
        url: j['url'] as String? ?? '',
        token: j['token'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'token': token};

  String get label => name.isEmpty ? hostOf(url) : name;
}

String hostOf(String url) {
  try {
    final h = Uri.parse(url).host;
    return h.isEmpty ? url : h;
  } catch (_) {
    return url;
  }
}

/// A configured model profile (from GET /config). Keys are never sent back — only
/// [hasKey] tells whether one is set.
class InferenceProfile {
  final String name;
  final String provider;
  final String baseUrl;
  final String model;
  final bool hasKey;
  final bool active;
  final int contextWindow;
  final int compactAtPct;
  final String reasoningEffort; // '' = provider default
  final bool stream; // force the streaming wire protocol (stream-only models)
  final bool? supportsImages; // null on daemons that don't report it yet
  final bool xSearch; // xAI server-side X search

  InferenceProfile withActive(bool value) => InferenceProfile.fromJson({
        'name': name,
        'provider': provider,
        'base_url': baseUrl,
        'model': model,
        'has_key': hasKey,
        'active': value,
        'context_window': contextWindow,
        'compact_at_pct': compactAtPct,
        'reasoning_effort': reasoningEffort,
        'stream': stream,
        'supports_images': supportsImages,
        'x_search': xSearch,
      });

  InferenceProfile.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String? ?? '',
        provider = j['provider'] as String? ?? '',
        baseUrl = j['base_url'] as String? ?? '',
        model = j['model'] as String? ?? '',
        hasKey = j['has_key'] == true,
        active = j['active'] == true,
        contextWindow = (j['context_window'] as num?)?.toInt() ?? 0,
        compactAtPct = (j['compact_at_pct'] as num?)?.toInt() ?? 90,
        reasoningEffort = j['reasoning_effort'] as String? ?? '',
        stream = j['stream'] == true,
        supportsImages =
            j['supports_images'] is bool ? j['supports_images'] as bool : null,
        xSearch = j['x_search'] == true;

  /// Whether this profile is ready to use. Most providers need an API key, but
  /// the subscription providers sign in instead — ChatGPT via OAuth, Grok via a
  /// device code, and Claude Code / Antigravity use their CLI's own sign-in —
  /// so a keyless one is still usable; don't gate it on [hasKey].
  bool get usable =>
      hasKey ||
      const {'chatgpt', 'xai', 'grok', 'claude-code', 'antigravity', 'devin'}
          .contains(provider);
}

class ServerConfig {
  final List<InferenceProfile> profiles;
  final String? active;

  final bool manualApproval;
  final bool keepTaskProfile;
  final String hostname;
  final Map<String, List<String>> routing;
  final Map<String, int> limited;
  final VoiceSettings voice;
  final bool webSearchKeySet;

  ServerConfig.fromJson(Map<String, dynamic> j)
      : profiles = ((j['profiles'] as List?) ?? const [])
            .map((e) => InferenceProfile.fromJson(e as Map<String, dynamic>))
            .toList(),
        active = j['active'] as String?,
        manualApproval = j['manual_approval'] == true,
        keepTaskProfile = j['keep_task_profile'] != false,
        hostname = j['hostname'] as String? ?? '',
        routing = {
          for (final e in ((j['routing'] as Map?) ?? const {}).entries)
            e.key as String: [
              for (final p in (e.value as List? ?? const [])) p as String
            ],
        },
        limited = {
          for (final e in ((j['limited'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toInt(),
        },
        voice = VoiceSettings.fromJson(
            (j['voice'] as Map?)?.cast<String, dynamic>() ?? const {}),
        webSearchKeySet = (j['web_search'] as Map?)?['key_set'] == true;
}

class VoiceSettings {
  final bool enabled;
  final int maxSeconds;
  final int minSeconds;
  final int maxSecondsLimit;

  VoiceSettings.fromJson(Map<String, dynamic> j)
      : enabled = j['enabled'] != false,
        maxSeconds = (j['max_seconds'] as num?)?.toInt() ?? 180,
        minSeconds = (j['min_seconds'] as num?)?.toInt() ?? 30,
        maxSecondsLimit = (j['max_seconds_limit'] as num?)?.toInt() ?? 600;
}

/// One entry from a provider's live model catalog (POST /provider/models).
/// Capability fields are null when the provider doesn't report them — only
/// Anthropic reports effort tiers; OpenRouter reports reasoning support.
class CatalogModel {
  final String id;
  final String? displayName;
  final int? contextWindow;
  final List<String>? efforts;
  final bool? reasoning;

  CatalogModel.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        displayName = j['display_name'] as String?,
        contextWindow = (j['context_window'] as num?)?.toInt(),
        efforts = (j['efforts'] as List?)?.cast<String>(),
        reasoning = j['reasoning'] as bool?;
}

class SessionLaneItem {
  final String id;
  final String title;
  final String? agent;
  final String? activity;

  const SessionLaneItem({
    required this.id,
    required this.title,
    this.agent,
    this.activity,
  });

  factory SessionLaneItem.fromJson(Map<String, dynamic> j) => SessionLaneItem(
        id: j['id'] as String? ?? '',
        title: j['title'] as String? ?? '',
        agent: _optText(j['agent']),
        activity: _optText(j['activity']),
      );
}

class SessionLanes {
  final int running;
  final List<SessionLaneItem> items;

  const SessionLanes({required this.running, required this.items});

  factory SessionLanes.fromJson(Map<String, dynamic> j) => SessionLanes(
        running: (j['running'] as num?)?.toInt() ?? 0,
        items: ((j['items'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => SessionLaneItem.fromJson(e.cast<String, dynamic>()))
            .toList(),
      );
}

class SessionPr {
  final int number;
  final String title;
  final String state;
  final String checks;
  final bool? mergeable;
  final String url;

  const SessionPr({
    required this.number,
    required this.title,
    required this.state,
    required this.checks,
    this.mergeable,
    required this.url,
  });

  factory SessionPr.fromJson(Map<String, dynamic> j) => SessionPr(
        number: (j['number'] as num?)?.toInt() ?? 0,
        title: j['title'] as String? ?? '',
        state: (j['state'] as String? ?? '').toLowerCase(),
        checks: (j['checks'] as String? ?? 'none').toLowerCase(),
        mergeable: j['mergeable'] is bool ? j['mergeable'] as bool : null,
        url: j['url'] as String? ?? '',
      );
}

/// Agent desk sessions are named deterministically (`inbox-<agent>`). Older
/// daemons may omit the owner fields from the session payload, or a tab may be
/// restored before the session list knows the desk at all; the id is still
/// authoritative enough to choose the right agent avatar.
String? agentIdFromInboxSessionId(String? sessionId) {
  final normalized = (sessionId ?? '').replaceAll(r'\', '/').trim();
  if (normalized.isEmpty) return null;
  var rest = '';
  if (normalized.startsWith('inbox-')) {
    rest = normalized.substring('inbox-'.length);
  } else if (normalized.startsWith('inbox/')) {
    rest = normalized.substring('inbox/'.length);
  } else {
    final slash = normalized.lastIndexOf('/');
    final leaf = slash >= 0 ? normalized.substring(slash + 1) : normalized;
    if (leaf.startsWith('inbox-')) rest = leaf.substring('inbox-'.length);
  }
  rest = rest.trim();
  return rest.isEmpty ? null : rest;
}

/// The agent a message's sender names, for its face and name: `agent:acra`,
/// `acra`, or the agent's desk session, `session:inbox-acra/...`. Null for a
/// person, or a sender that names no agent, so no other agent's face is
/// shown in its place.
String? senderAgentId(String raw) {
  var t = raw.trim();
  if (t.startsWith('agent:')) t = t.substring(6).trim();
  if (t.isEmpty || const {'you', 'local', 'human', 'user'}.contains(t)) {
    return null;
  }
  if (t.startsWith('session:')) {
    // `inbox-acra/conversations/x`: the desk is the part before the path.
    final desk = t.substring(8).split('/').first;
    return desk.startsWith('inbox-') ? agentIdFromInboxSessionId(desk) : null;
  }
  if (t.contains(':') || t.contains('/') || t.contains(' ')) return null;
  return t;
}

/// Resolve a session id against the session list, falling back to the
/// deterministic owner encoded by an `inbox-<agent>` desk id when that row is
/// absent. List metadata stays authoritative for normal sessions.
String? displayAgentIdForSessionId(
    String sessionId, Iterable<SessionInfo> sessions) {
  for (final s in sessions) {
    if (s.id == sessionId) return s.displayAgentId;
  }
  return agentIdFromInboxSessionId(sessionId);
}

/// A session stopped at a usage limit; [resetsAt] is Unix seconds, null when
/// the service did not say.
typedef LimitStop = ({int? resetsAt});

LimitStop limitStop(Object? resetsAt) {
  final at = resetsAt is num ? resetsAt.toInt() : 0;
  return (resetsAt: at > 0 ? at : null);
}

/// The limit in a status reason, as the service sends it in `why`.
LimitStop? limitWhy(Object? why) =>
    why is Map && why['kind'] == 'limit' ? limitStop(why['resets_at']) : null;

class SessionInfo {
  final String id;
  final String folder;
  final String conversation;
  final String title;
  final String status;
  final int lastActive;
  final bool running;
  final String? profile;

  /// Parked to cut cache cost; the daemon deletes it 15 days after [settledAt].
  final bool settled;

  /// Opts the session out of automatic settling.
  final bool keepAwake;

  /// How a cold session resumes its history: 'ask', 'lean' or 'full'.
  final String resumeMode;
  final int? settledAt;
  final int idleSecs;
  final String cache;

  /// Uncommitted size of the workspace, when the daemon reports it.
  final ({int files, int added, int removed})? changes;

  /// Sum of every turn's changes since the session started.
  final ({int files, int added, int removed})? totalChanges;

  /// Unix seconds when the current run began.
  final int? runningSince;

  /// The agent this session IS, if any — an inbox belongs to an agent, and a
  /// specialized session runs as one. A durable property of the session.
  final String? agentId;

  /// The agent dispatched to work here right now, from the task board's roster.
  ///
  /// A different question from [agentId]: a plain project session is nobody's,
  /// yet Lead can dispatch an agent into it, and that is exactly the
  /// case the session list needs to show. [agentId] alone could never answer it,
  /// because dispatch writes the roster, not the session's identity.
  final String? workerAgentId;

  /// The agent that owns this session ('snippet' when nobody claimed it).
  /// Additive: older daemons omit it and rows fall back to [displayAgentId].
  final String? ownerAgentId;

  /// 'agent' when an agent drives this session, else 'human'.
  final String managedBy;
  bool get agentManaged => managedBy == 'agent';

  /// The turn finished while the user was away and they have not opened the
  /// session since — the "Came back" list section. Computed by the daemon.
  final bool cameBack;

  /// Unix seconds when the last turn finished with a result.
  final int? finishedAt;

  /// Unix seconds when the user last opened or answered this session.
  final int? userSeenAt;

  /// First line of the finishing turn's result, at most ~200 chars.
  final String? resultSummary;

  /// What the session is waiting on the user for (`type`, `text`), sent only
  /// while it is waiting. Null for an approval the daemon could not describe.
  final Map<String, dynamic>? attention;

  /// The usage limit it stopped at. The session list does not carry this, so
  /// null means unknown, not "no limit".
  final LimitStop? limit;

  bool get needsInput => status == 'waiting_for_input';

  /// Active execution in the session itself or one of its lanes.
  bool get isWorking =>
      running || status == 'running' || (lanes?.running ?? 0) > 0;

  /// Who to name on a session row: whoever is working here, else whoever the
  /// session belongs to, else the session's owner — 'snippet' when the daemon
  /// reports no owner either, so every row names an agent. Precedence lives
  /// here so every row agrees, and so the rule is stated once rather than
  /// repeated at each call site.
  String? get displayAgentId =>
      workerAgentId ??
      agentId ??
      ownerAgentId ??
      agentIdFromInboxSessionId(id) ??
      'snippet';

  /// For a session in a git worktree: the folder in the main checkout it was
  /// made from, and the worktree's branch.
  final String? originFolder;
  final String? branch;
  final SessionLanes? lanes;
  final int? nextWakeAt;
  final SessionPr? pr;

  /// The folder a person knows this session by: the project, not the
  /// generated worktree directory.
  String get projectFolder => originFolder ?? folder;

  bool get isGit => (branch ?? '').trim().isNotEmpty || inWorktree;

  /// Git repos report everything changed since the session began; plain
  /// folders only the last turn.
  ({int files, int added, int removed})? get shownChanges =>
      isGit ? (totalChanges ?? changes) : changes;

  bool get inWorktree => originFolder != null;

  SessionInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        folder = j['folder'] as String? ?? '',
        conversation = j['conversation'] as String? ?? '',
        title = describeAttachments(j['title'] as String? ?? '', labels: false),
        status = j['status'] as String? ?? '',
        lastActive = (j['last_active'] as num?)?.toInt() ?? 0,
        running = j['running'] == true,
        profile = j['profile'] as String?,
        settled = j['settled'] == true,
        keepAwake = j['keep_awake'] == true,
        resumeMode = j['resume_mode'] as String? ?? 'ask',
        settledAt = (j['settled_at'] as num?)?.toInt(),
        idleSecs = (j['idle_secs'] as num?)?.toInt() ?? 0,
        cache = j['cache'] as String? ?? 'warm',
        changes = j['changes'] is Map
            ? (
                files: ((j['changes'] as Map)['files'] as num?)?.toInt() ?? 0,
                added: ((j['changes'] as Map)['added'] as num?)?.toInt() ?? 0,
                removed:
                    ((j['changes'] as Map)['removed'] as num?)?.toInt() ?? 0,
              )
            : null,
        totalChanges = j['total_changes'] is Map
            ? (
                files:
                    ((j['total_changes'] as Map)['files'] as num?)?.toInt() ??
                        0,
                added:
                    ((j['total_changes'] as Map)['added'] as num?)?.toInt() ??
                        0,
                removed:
                    ((j['total_changes'] as Map)['removed'] as num?)?.toInt() ??
                        0,
              )
            : null,
        runningSince = (j['running_since'] as num?)?.toInt(),
        agentId = j['agent_id'] as String?,
        workerAgentId = j['worker_agent_id'] as String?,
        ownerAgentId = j['owner_agent_id'] as String?,
        managedBy = j['managed_by'] == 'agent' ? 'agent' : 'human',
        cameBack = j['came_back'] == true,
        finishedAt = (j['finished_at'] as num?)?.toInt(),
        userSeenAt = (j['user_seen_at'] as num?)?.toInt(),
        resultSummary = switch (j['result_summary']) {
          final String s when s.trim().isNotEmpty => s.trim(),
          _ => null,
        },
        attention = j['attention'] is Map
            ? (j['attention'] as Map).cast<String, dynamic>()
            : null,
        originFolder = j['origin_folder'] as String?,
        branch = j['branch'] as String?,
        lanes = j['lanes'] is Map
            ? SessionLanes.fromJson((j['lanes'] as Map).cast<String, dynamic>())
            : null,
        nextWakeAt = (j['next_wake_at'] as num?)?.toInt(),
        pr = j['pr'] is Map
            ? SessionPr.fromJson((j['pr'] as Map).cast<String, dynamic>())
            : null,
        limit = null;

  SessionInfo _copy(
          {String? title,
          String? status,
          int? seenAt,
          LimitStop? Function()? limit}) =>
      SessionInfo._(
        id: id,
        folder: folder,
        conversation: conversation,
        title: title ?? this.title,
        status: status ?? this.status,
        lastActive: lastActive,
        running: status == null ? running : status == 'running',
        profile: profile,
        settled: settled,
        keepAwake: keepAwake,
        resumeMode: resumeMode,
        settledAt: settledAt,
        idleSecs: idleSecs,
        cache: cache,
        changes: changes,
        totalChanges: totalChanges,
        runningSince: runningSince,
        agentId: agentId,
        workerAgentId: workerAgentId,
        ownerAgentId: ownerAgentId,
        managedBy: managedBy,
        cameBack: seenAt == null ? cameBack : false,
        finishedAt: finishedAt,
        userSeenAt: seenAt ?? userSeenAt,
        resultSummary: resultSummary,
        attention:
            status == null || status == 'waiting_for_input' ? attention : null,
        originFolder: originFolder,
        branch: branch,
        lanes: lanes,
        nextWakeAt: nextWakeAt,
        pr: pr,
        limit: limit != null
            ? limit()
            : status == null || status == 'idle'
                ? this.limit
                : null,
      );

  SessionInfo withTitle(String title) => _copy(title: title);

  SessionInfo withStatus(String status) => _copy(status: status);

  SessionInfo withLimit(LimitStop? limit) => _copy(limit: () => limit);

  /// The user just opened this session: it leaves "Came back" at once,
  /// before the daemon's next sessions payload confirms it.
  SessionInfo markSeen() =>
      _copy(seenAt: DateTime.now().millisecondsSinceEpoch ~/ 1000);

  const SessionInfo._({
    required this.id,
    required this.folder,
    required this.conversation,
    required this.title,
    required this.status,
    required this.lastActive,
    required this.running,
    required this.profile,
    this.settled = false,
    this.keepAwake = false,
    this.resumeMode = 'ask',
    this.settledAt,
    this.idleSecs = 0,
    this.cache = 'warm',
    this.changes,
    this.totalChanges,
    this.runningSince,
    this.agentId,
    this.workerAgentId,
    this.ownerAgentId,
    this.managedBy = 'human',
    this.cameBack = false,
    this.finishedAt,
    this.userSeenAt,
    this.resultSummary,
    this.attention,
    this.originFolder,
    this.branch,
    this.lanes,
    this.nextWakeAt,
    this.pr,
    this.limit,
  });
}

/// Where a new session works: a new git worktree of the folder, or the folder.
enum WorkspaceMode {
  worktree('worktree'),
  folder('folder');

  const WorkspaceMode(this.wire);
  final String wire;
}

/// A repository's main checkout and its linked worktrees.
class RepoWorktrees {
  /// Null outside a git repository.
  final String? repo;
  final List<Worktree> worktrees;

  RepoWorktrees.fromJson(Map<String, dynamic> j)
      : repo = j['repo'] as String?,
        worktrees = [
          for (final w in (j['worktrees'] as List? ?? const []))
            Worktree.fromJson(w as Map<String, dynamic>),
        ];
}

class Worktree {
  final String path;
  final String? branch;

  Worktree.fromJson(Map<String, dynamic> j)
      : path = j['path'] as String? ?? '',
        branch = j['branch'] as String?;
}

class FsEntry {
  final String name;
  final String path;
  final bool isDir;
  final bool git;
  final int? size;
  final int? modified;
  final String? gitStatus;

  FsEntry.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String? ?? '',
        path = j['path'] as String? ?? '',
        isDir = j['is_dir'] == true,
        git = j['git'] == true,
        size = (j['size'] as num?)?.toInt(),
        modified = (j['modified'] as num?)?.toInt(),
        gitStatus = j['git_status'] as String?;
}

class FsListing {
  final String path;
  final String? parent;
  final List<FsEntry> entries;

  FsListing.fromJson(Map<String, dynamic> j)
      : path = j['path'] as String? ?? '',
        parent = j['parent'] as String?,
        entries = ((j['entries'] as List?) ?? const [])
            .map((e) => FsEntry.fromJson(e as Map<String, dynamic>))
            .toList();
}

class FileContent {
  final String path;
  final String content;
  final int size;
  final bool truncated;
  final bool binary;
  final String hash; // for optimistic-concurrency save (see /fs/write)

  FileContent.fromJson(Map<String, dynamic> j)
      : path = j['path'] as String? ?? '',
        content = j['content'] as String? ?? '',
        size = (j['size'] as num?)?.toInt() ?? 0,
        truncated = j['truncated'] == true,
        binary = j['binary'] == true,
        hash = j['hash'] as String? ?? '';

  bool get editable => !binary && !truncated;
}

class AccountUsage {
  final RateWindow? primary;
  final RateWindow? secondary;
  final String? label;

  AccountUsage.fromJson(Map<String, dynamic> j)
      : primary = j['primary'] is Map
            ? RateWindow.fromJson((j['primary'] as Map).cast<String, dynamic>())
            : null,
        secondary = j['secondary'] is Map
            ? RateWindow.fromJson(
                (j['secondary'] as Map).cast<String, dynamic>())
            : null,
        label = j['label'] as String?;
}

class Account {
  final String id;
  final String label;
  final bool active;
  final int? limitedUntil;
  final AccountUsage? usage;

  Account.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        label = j['label'] as String? ?? '',
        active = j['active'] == true,
        limitedUntil = (j['limited_until'] as num?)?.toInt(),
        usage = j['usage'] is Map
            ? AccountUsage.fromJson((j['usage'] as Map).cast<String, dynamic>())
            : null;
}

class RateWindow {
  final double usedPercent;
  final int windowMinutes;
  final int resetsAt;
  final String? label;
  RateWindow.fromJson(Map<String, dynamic> j, {this.label})
      : usedPercent = (j['used_percent'] as num?)?.toDouble() ?? 0,
        windowMinutes = (j['window_minutes'] as num?)?.toInt() ?? 0,
        resetsAt = (j['resets_at'] as num?)?.toInt() ?? 0;

  /// Empty/default snapshots are not provider-reported usage.
  bool get isReported =>
      windowMinutes > 0 ||
      resetsAt > 0 ||
      usedPercent.isFinite && usedPercent > 0;

  /// The window rolled over since this snapshot was taken.
  ///
  /// Rate limits are account-wide and only observed when a session runs, so a
  /// snapshot can outlive its own window. Once `resetsAt` is in the past,
  /// `usedPercent` describes the PREVIOUS window and the true current usage is
  /// near zero — so rendering "1% left" with a 99%-full bar asserts a figure we
  /// know to be wrong.
  bool get isExpired =>
      resetsAt > 0 &&
      DateTime.fromMillisecondsSinceEpoch(resetsAt * 1000)
          .isBefore(DateTime.now());

  double get leftPercent => (100 - usedPercent).clamp(0, 100).toDouble();
}

class UsageModel {
  final String model;
  final int calls;
  final int totalTokens;
  final int promptTokens;
  final int completionTokens;
  final int cacheReadTokens;

  UsageModel.fromJson(Map<String, dynamic> j)
      : model = j['model'] as String? ?? '',
        calls = (j['calls'] as num?)?.toInt() ?? 0,
        totalTokens = (j['total_tokens'] as num?)?.toInt() ?? 0,
        promptTokens = (j['prompt_tokens'] as num?)?.toInt() ?? 0,
        completionTokens = (j['completion_tokens'] as num?)?.toInt() ?? 0,
        cacheReadTokens = (j['cache_read_tokens'] as num?)?.toInt() ?? 0;
}

class UsageProvider {
  final String provider;
  final String? profile;
  final String model;
  final int calls;
  final List<UsageModel> models;
  final int sessions;
  final int totalTokens;
  final int promptTokens;
  final int completionTokens;
  final int cacheReadTokens;
  final List<RateWindow> rateLimits;

  /// Whether this provider can report rate limits at all.
  ///
  /// Only the ChatGPT/Codex subscription exposes them; every other provider
  /// hardcodes no snapshot, and opencode returns no such headers even in
  /// principle. So an empty [rateLimits] means one of two very different things,
  /// and the card must not blur them: a provider that CAN report just hasn't yet,
  /// whereas one that cannot will never show a number.
  ///
  /// Null means UNKNOWN — a daemon predating this field. Kept distinct from
  /// false so we never assert a provider *cannot* report when we simply haven't
  /// been told; the UI falls back to neutral wording in that case.
  final bool? rateLimitsSupported;

  UsageProvider.fromJson(Map<String, dynamic> j)
      : provider = j['provider'] as String? ?? '',
        profile = j['profile'] as String?,
        model = j['model'] as String? ?? '',
        calls = (j['calls'] as num?)?.toInt() ?? 0,
        models = ((j['models'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => UsageModel.fromJson(e.cast<String, dynamic>()))
            .toList(),
        sessions = (j['sessions'] as num?)?.toInt() ?? 0,
        totalTokens = (j['total_tokens'] as num?)?.toInt() ?? 0,
        promptTokens = (j['prompt_tokens'] as num?)?.toInt() ?? 0,
        completionTokens = (j['completion_tokens'] as num?)?.toInt() ?? 0,
        cacheReadTokens = (j['cache_read_tokens'] as num?)?.toInt() ?? 0,
        rateLimitsSupported = j['rate_limits_supported'] as bool?,
        rateLimits = _reportedRateWindows(j['rate_limits']);

  static List<RateWindow> _reportedRateWindows(dynamic raw) {
    if (raw is! List) return const [];
    final out = <RateWindow>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final snapshot = item.cast<String, dynamic>();
      final windows = <dynamic>[snapshot['primary'], snapshot['secondary']]
          .whereType<Map>();
      for (final value in windows) {
        final window = RateWindow.fromJson(value.cast<String, dynamic>(),
            label: snapshot['label'] as String?);
        if (window.isReported) out.add(window);
      }
    }
    return out;
  }
}

class UsageSummary {
  final List<UsageProvider> providers;
  UsageSummary.fromJson(Map<String, dynamic> j)
      : providers = ((j['providers'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => UsageProvider.fromJson(e.cast<String, dynamic>()))
            .toList();
}

class Checkpoint {
  final String id;
  final String label;
  final String createdAt;
  final int eventIndex;
  final int messageIndex;
  Checkpoint.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        label = j['label'] as String? ?? '',
        createdAt = j['created_at'] as String? ?? '',
        eventIndex = (j['event_index'] is num)
            ? (j['event_index'] as num).toInt()
            : int.tryParse('${j['event_index'] ?? ''}') ?? 0,
        messageIndex = (j['message_index'] is num)
            ? (j['message_index'] as num).toInt()
            : int.tryParse('${j['message_index'] ?? ''}') ?? 0;
}

class QueuedInput {
  final String id;
  final String text;

  /// Its items, and the id they open with. A message still on its way has no
  /// id yet, and shows its files from [attachments].
  final Object? meta;
  final String? messageId;
  final Object? attachments;
  const QueuedInput(
      {required this.id,
      required this.text,
      this.meta,
      this.messageId,
      this.attachments});

  factory QueuedInput.fromJson(dynamic raw) {
    final j = (raw as Map).cast<String, dynamic>();
    return QueuedInput(
        id: j['id'] as String? ?? '',
        text: j['text'] as String? ?? '',
        meta: j['meta'],
        messageId: j['message_id'] as String?);
  }

  Map<String, dynamic> toJson() => {'id': id, 'text': text};
}

class SessionCounts {
  final int changedFiles;
  final int openPrs;
  final int processes;

  const SessionCounts({
    this.changedFiles = 0,
    this.openPrs = 0,
    this.processes = 0,
  });

  factory SessionCounts.fromJson(Map<String, dynamic> j) => SessionCounts(
        changedFiles: (j['changed_files'] as num?)?.toInt() ?? 0,
        openPrs: (j['open_prs'] as num?)?.toInt() ?? 0,
        processes: (j['processes'] as num?)?.toInt() ?? 0,
      );
}

class HarnessState {
  final String status;

  /// Set while [status] is idle because of a usage limit.
  final LimitStop? limit;
  final String workspace;
  final String? title;
  final List<Map<String, dynamic>> events;
  final String? finalText;
  final String approvalMode;
  final Map<String, dynamic>? pendingQuestion;
  final int totalTokens;
  final int promptTokens;
  final int completionTokens;
  final int cacheReadTokens;
  final int lastPromptTokens;
  final int contextWindow;
  final RateWindow? ratePrimary;
  final RateWindow? rateSecondary;
  final List<Checkpoint> checkpoints;
  final bool compacting; // a history-compaction pass is running
  final String? turnStartedAt; // RFC3339 when the current running turn began
  final String?
      compactingStartedAt; // RFC3339 when the current compact pass began
  final int watchCount; // active file watches (monitor meta-tool)
  final List<LaneInfo> lanes; // delegated background lanes (live status)
  /// Messages typed while a run is in progress — held on the daemon until the
  /// turn ends, then submitted. Shared across TUI and app clients.
  final List<QueuedInput> queuedInputs;
  final SessionCounts counts;

  HarnessState({
    required this.status,
    this.limit,
    required this.workspace,
    required this.title,
    required this.events,
    required this.finalText,
    required this.approvalMode,
    required this.pendingQuestion,
    required this.totalTokens,
    required this.promptTokens,
    required this.completionTokens,
    required this.cacheReadTokens,
    required this.lastPromptTokens,
    required this.contextWindow,
    required this.ratePrimary,
    required this.rateSecondary,
    required this.checkpoints,
    this.compacting = false,
    this.turnStartedAt,
    this.compactingStartedAt,
    this.watchCount = 0,
    this.lanes = const [],
    this.queuedInputs = const [],
    this.counts = const SessionCounts(),
  });

  factory HarnessState.fromJson(Map<String, dynamic> j) {
    final rl = j['rate_limit'] is Map
        ? (j['rate_limit'] as Map).cast<String, dynamic>()
        : null;
    RateWindow? win(String k) {
      final m = rl?[k];
      return m is Map ? RateWindow.fromJson(m.cast<String, dynamic>()) : null;
    }

    int n(String k) {
      final v = j[k];
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v) ?? 0;
      return 0;
    }

    String? asString(dynamic v) {
      if (v == null) return null;
      if (v is String) return v;
      return v.toString();
    }

    List<Map<String, dynamic>> mapList(dynamic raw) {
      if (raw is! List) return const [];
      final out = <Map<String, dynamic>>[];
      for (final e in raw) {
        if (e is Map) out.add(e.cast<String, dynamic>());
      }
      return out;
    }

    final rawTitle = asString(j['title']);
    final title =
        (rawTitle != null && rawTitle.trim().isNotEmpty) ? rawTitle : null;
    return HarnessState(
      status: asString(j['status']) ?? 'idle',
      limit: limitWhy(j['why']),
      workspace: asString(j['workspace']) ?? '',
      title: title,
      events: lowerToolEvents(mapList(j['events'])),
      finalText: asString(j['final_text']),
      approvalMode: asString(j['approval_mode']) ?? 'auto',
      pendingQuestion: j['pending_question'] is Map
          ? (j['pending_question'] as Map).cast<String, dynamic>()
          : null,
      totalTokens: n('total_tokens'),
      promptTokens: n('prompt_tokens'),
      completionTokens: n('completion_tokens'),
      cacheReadTokens: n('cache_read_tokens'),
      lastPromptTokens: n('last_prompt_tokens'),
      contextWindow: n('context_window'),
      ratePrimary: win('primary'),
      rateSecondary: win('secondary'),
      checkpoints: mapList(j['checkpoints']).map(Checkpoint.fromJson).toList(),
      compacting: j['compacting'] == true,
      turnStartedAt: asString(j['turn_started_at']),
      compactingStartedAt: asString(j['compacting_started_at']),
      watchCount: (j['watches'] is List) ? (j['watches'] as List).length : 0,
      lanes: mapList(j['lanes']).map(LaneInfo.fromJson).toList(),
      queuedInputs: (j['queued_inputs'] is List)
          ? (j['queued_inputs'] as List)
              .map(QueuedInput.fromJson)
              // One that is only a note or something from Snippet has no words.
              .where((item) =>
                  item.id.isNotEmpty &&
                  (item.text.isNotEmpty || hasAttachedItem(item.meta)))
              .toList()
          : const [],
      counts: j['counts'] is Map
          ? SessionCounts.fromJson((j['counts'] as Map).cast<String, dynamic>())
          : const SessionCounts(),
    );
  }

  /// Merge a delta frame: scalars come from `d`; events are the existing log
  /// plus the appended `new_events`.
  HarnessState applyDelta(Map<String, dynamic> d) {
    final base =
        HarnessState.fromJson(d); // scalars; events empty (delta omits them)
    final added = <Map<String, dynamic>>[];
    final rawAdded = d['new_events'];
    if (rawAdded is List) {
      for (final e in rawAdded) {
        if (e is Map) added.add(Map<String, dynamic>.from(e));
      }
    }
    lowerToolEvents(added, prior: events);
    return HarnessState(
      status: base.status,
      limit: base.limit,
      workspace: base.workspace,
      title: d.containsKey('title') ? base.title : title,
      events: List<Map<String, dynamic>>.of(events, growable: true)
        ..addAll(added),
      finalText: base.finalText,
      approvalMode: base.approvalMode,
      pendingQuestion: base.pendingQuestion,
      totalTokens: base.totalTokens,
      promptTokens: base.promptTokens,
      completionTokens: base.completionTokens,
      cacheReadTokens: base.cacheReadTokens,
      lastPromptTokens: base.lastPromptTokens,
      contextWindow: base.contextWindow,
      ratePrimary: base.ratePrimary,
      rateSecondary: base.rateSecondary,
      // Only replace checkpoints when the delta explicitly includes them —
      // missing field deserializes to [] and would wipe history after rewind.
      checkpoints:
          d.containsKey('checkpoints') ? base.checkpoints : checkpoints,
      compacting: base.compacting,
      turnStartedAt: base.turnStartedAt,
      compactingStartedAt: base.compactingStartedAt,
      watchCount: base.watchCount,
      lanes: d.containsKey('lanes')
          ? base.lanes
          : (d['lane_ids'] is List ? _patchLanes(d) : lanes),
      queuedInputs:
          d.containsKey('queued_inputs') ? base.queuedInputs : queuedInputs,
      counts: d.containsKey('counts') ? base.counts : counts,
    );
  }

  List<LaneInfo> _patchLanes(Map<String, dynamic> d) {
    final byId = {for (final lane in lanes) lane.id: lane};
    final patch = d['lanes_patch'];
    if (patch is List) {
      for (final raw in patch.whereType<Map>()) {
        final lane = LaneInfo.fromJson(raw.cast<String, dynamic>());
        byId[lane.id] = lane;
      }
    }
    return [
      for (final id in d['lane_ids'] as List)
        if (byId[id] case final lane?) lane,
    ];
  }

  HarnessState replaceEvent(int index, Map<String, dynamic> event) =>
      _withEvents(List<Map<String, dynamic>>.of(events)..[index] = event);

  HarnessState prependEvents(List<Map<String, dynamic>> older) => older.isEmpty
      ? this
      : _withEvents([
          ...lowerToolEvents([...older]),
          ...events
        ]);

  HarnessState _withEvents(List<Map<String, dynamic>> next) => HarnessState(
        status: status,
        limit: limit,
        workspace: workspace,
        title: title,
        events: next,
        finalText: finalText,
        approvalMode: approvalMode,
        pendingQuestion: pendingQuestion,
        totalTokens: totalTokens,
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        cacheReadTokens: cacheReadTokens,
        lastPromptTokens: lastPromptTokens,
        contextWindow: contextWindow,
        ratePrimary: ratePrimary,
        rateSecondary: rateSecondary,
        checkpoints: checkpoints,
        compacting: compacting,
        turnStartedAt: turnStartedAt,
        compactingStartedAt: compactingStartedAt,
        watchCount: watchCount,
        lanes: lanes,
        queuedInputs: queuedInputs,
        counts: counts,
      );

  HarnessState withApprovalMode(String mode) => HarnessState(
        status: status,
        limit: limit,
        workspace: workspace,
        title: title,
        events: events,
        finalText: finalText,
        approvalMode: mode,
        pendingQuestion: pendingQuestion,
        totalTokens: totalTokens,
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        cacheReadTokens: cacheReadTokens,
        lastPromptTokens: lastPromptTokens,
        contextWindow: contextWindow,
        ratePrimary: ratePrimary,
        rateSecondary: rateSecondary,
        checkpoints: checkpoints,
        compacting: compacting,
        turnStartedAt: turnStartedAt,
        compactingStartedAt: compactingStartedAt,
        watchCount: watchCount,
        lanes: lanes,
        queuedInputs: queuedInputs,
        counts: counts,
      );
}

/// A delegated background lane's live status (mirror of the daemon's LaneRecord).
class LaneInfo {
  final String id;
  final String title;
  final String status; // running | completed | failed
  final String startedAt;
  final String? handoff;
  final String? summary;
  final String? report;
  final String? error;
  final String? activity;
  final String? activityKind;
  final String? activityAt;
  final List<LaneActivity> activityLog;
  final List<String> recent;
  final String? transcript;
  final String? agent;
  final bool readOnly;
  final String? profile;

  /// Set when the snapshot trimmed this lane; the full lane lives in this session.
  final String? trimmedIn;
  LaneInfo({
    required this.id,
    required this.title,
    required this.status,
    required this.startedAt,
    this.handoff,
    this.summary,
    this.report,
    this.error,
    this.activity,
    this.activityKind,
    this.activityAt,
    this.activityLog = const [],
    this.recent = const [],
    this.transcript,
    this.agent,
    this.readOnly = false,
    this.profile,
    this.trimmedIn,
  });
  factory LaneInfo.fromJson(Map<String, dynamic> j) {
    String s(dynamic v) {
      if (v == null) return '';
      if (v is String) return v;
      return v.toString();
    }

    String? opt(dynamic v) {
      if (v == null) return null;
      if (v is String) return v;
      return v.toString();
    }

    final log = <LaneActivity>[];
    final rawLog = j['activity_log'];
    if (rawLog is List) {
      for (final e in rawLog) {
        if (e is Map) {
          log.add(LaneActivity.fromJson(e.cast<String, dynamic>()));
        }
      }
    }
    final recent = <String>[];
    final rawRecent = j['recent'];
    if (rawRecent is List) {
      for (final e in rawRecent) {
        final line = e?.toString().trim() ?? '';
        if (line.isNotEmpty) recent.add(line);
      }
    }
    return LaneInfo(
      id: s(j['id']),
      title: s(j['title']),
      status: s(j['status']),
      startedAt: s(j['started_at']),
      handoff: opt(j['handoff']),
      summary: opt(j['summary']),
      report: opt(j['report']),
      error: opt(j['error']),
      activity: opt(j['activity']),
      activityKind: opt(j['activity_kind']),
      activityAt: opt(j['activity_at']),
      activityLog: log,
      recent: recent,
      transcript: opt(j['transcript']),
      agent: opt(j['agent']),
      readOnly: j['read_only'] == true,
      profile: opt(j['profile']),
      trimmedIn: j['trimmed'] == true ? opt(j['session']) : null,
    );
  }
  bool get running => status == 'running';
  bool get retryable => status == 'failed' || status == 'cancelled';
}

class LaneActivity {
  final String at;
  final String kind;
  final String text;
  const LaneActivity(
      {required this.at, required this.kind, required this.text});
  factory LaneActivity.fromJson(Map<String, dynamic> j) => LaneActivity(
        at: j['at'] as String? ?? '',
        kind: j['kind'] as String? ?? '',
        text: j['text'] as String? ?? '',
      );
}

/// Human label for a rate-limit window length (mirrors the TUI).
String rateWindowLabel(int minutes) {
  bool near(int t) => (minutes - t).abs() <= (t * 0.05).round();
  if (near(300)) return '5h';
  if (near(1440)) return 'daily';
  if (near(10080)) return 'wk';
  if (near(43200)) return 'mo';
  if (minutes >= 60) return '${minutes ~/ 60}h';
  return 'limit';
}

String limitWindowLabel(RateWindow r) {
  const buckets = [(300, '5h'), (10080, '7d'), (43200, '30d')];
  var i = 0;
  if (r.windowMinutes > 0) {
    i = buckets.indexWhere((b) => r.windowMinutes <= b.$1 * 1.05);
    if (i < 0) i = buckets.length - 1;
  }
  if (r.resetsAt > 0) {
    final left =
        (r.resetsAt - DateTime.now().millisecondsSinceEpoch ~/ 1000) / 60;
    while (i < buckets.length - 1 && left > buckets[i].$1 * 1.05) {
      i++;
    }
  }
  return buckets[i].$2;
}

/// "resets in 2h 14m · 15:45" from a Unix-epoch-seconds reset time. Durations
/// normalize up — minutes → hours → days (so a weekly window reads "6d 6h", not
/// "150h 54m"). The local clock time is appended only for near resets (< 1 day
/// out), where it's actually useful.
///
/// Returns null once the reset has passed: the window rolled over, so there is
/// no upcoming reset to name. Callers show [RateWindow.isExpired] instead.
String? rateResetLabel(int resetsAt) {
  if (resetsAt <= 0) return null;
  final reset = DateTime.fromMillisecondsSinceEpoch(resetsAt * 1000);
  final d = reset.difference(DateTime.now());
  if (d.isNegative) return null;
  final days = d.inDays, h = d.inHours % 24, m = d.inMinutes % 60;
  if (days > 0) return 'resets in ${h > 0 ? '${days}d ${h}h' : '${days}d'}';
  final rel = d.inHours > 0
      ? 'resets in ${m > 0 ? '${d.inHours}h ${m}m' : '${d.inHours}h'}'
      : 'resets in ${m}m';
  return '$rel · ${wallClock(reset)}';
}

/// Compact SI token formatting (mirrors the TUI's fmt_si: 1.2B / 91M / 425k / 512).
String fmtSi(int v) {
  if (v >= 1000000000) {
    return '${(v / 1000000000).toStringAsFixed(v >= 10000000000 ? 0 : 1)}B';
  }
  if (v >= 1000000) {
    return '${(v / 1000000).toStringAsFixed(v >= 10000000 ? 0 : 1)}M';
  }
  if (v >= 1000) return '${(v / 1000).toStringAsFixed(v >= 10000 ? 0 : 1)}k';
  return '$v';
}

// ---- git ----

class GitFile {
  final String path;
  final String? orig; // rename source
  final String x; // staged (index) status char
  final String y; // unstaged (worktree) status char
  final bool staged;
  final bool unstaged;
  final bool untracked;
  GitFile.fromJson(Map<String, dynamic> j)
      : path = j['path'] as String? ?? '',
        orig = j['orig'] as String?,
        x = j['x'] as String? ?? ' ',
        y = j['y'] as String? ?? ' ',
        staged = j['staged'] as bool? ?? false,
        unstaged = j['unstaged'] as bool? ?? false,
        untracked = j['untracked'] as bool? ?? false;
}

class GitCommit {
  final String hash;
  final String short;
  final String author;
  final String date;
  final String subject;
  GitCommit.fromJson(Map<String, dynamic> j)
      : hash = j['hash'] as String? ?? '',
        short = j['short'] as String? ?? '',
        author = j['author'] as String? ?? '',
        date = j['date'] as String? ?? '',
        subject = j['subject'] as String? ?? '';
}

class GitStatus {
  final bool ok;
  final String branch;
  final String? upstream;
  final int ahead;
  final int behind;
  final bool clean;
  final String? error;
  final List<GitFile> files;
  GitStatus.fromJson(Map<String, dynamic> j)
      : ok = j['ok'] as bool? ?? false,
        branch = j['branch'] as String? ?? '',
        upstream = j['upstream'] as String?,
        ahead = (j['ahead'] as num?)?.toInt() ?? 0,
        behind = (j['behind'] as num?)?.toInt() ?? 0,
        clean = j['clean'] as bool? ?? true,
        error = j['error'] as String?,
        files = ((j['files'] as List?) ?? const [])
            .map((e) => GitFile.fromJson(e as Map<String, dynamic>))
            .toList();

  /// The folder has no Git, as opposed to Git not answering.
  bool get notRepo =>
      !ok && (error ?? '').toLowerCase().contains('not a git repo');

  List<GitFile> get staged => files.where((f) => f.staged).toList();
  List<GitFile> get changed =>
      files.where((f) => f.unstaged && !f.untracked).toList();
  List<GitFile> get untracked => files.where((f) => f.untracked).toList();
}

// ---- Lead ----

/// Summary dashboard returned by GET /lead/overview.
class LeadOverview {
  final int activeTasks;
  final int completedTasks;
  final int totalTasks;
  final int activeSessions;
  final int totalSessions;
  final List<LeadTask> recentTasks;
  final List<ManagedSession> recentSessions;

  /// Daemon-side id of the active Lead session, if one is open.
  /// Resolved client-side from the settings sidecar; null when the user has
  /// never opened Lead on this device.
  final String? leadSessionId;

  LeadOverview.fromJson(Map<String, dynamic> j)
      : activeTasks = (j['active_tasks'] as num?)?.toInt() ?? 0,
        completedTasks = (j['completed_tasks'] as num?)?.toInt() ?? 0,
        totalTasks = (j['total_tasks'] as num?)?.toInt() ?? 0,
        activeSessions = (j['active_sessions'] as num?)?.toInt() ?? 0,
        totalSessions = (j['total_sessions'] as num?)?.toInt() ?? 0,
        recentTasks = ((j['recent_tasks'] as List?) ?? const [])
            .map((e) => LeadTask.fromJson(e as Map<String, dynamic>))
            .toList(),
        recentSessions = ((j['recent_sessions'] as List?) ?? const [])
            .map((e) => ManagedSession.fromJson(e as Map<String, dynamic>))
            .toList(),
        leadSessionId = j['lead_session_id'] as String?;
}

/// A notification marker attached to a task (e.g. "dispatch failed 3 times",
/// "waiting on dependency X"). The daemon emits these as part of the task
/// payload; the UI surfaces unresolved ones in the inbox.
class NotificationMarker {
  final String target;
  final String kind; // blocked | failed | info
  final String message;
  final bool delivered;

  const NotificationMarker({
    required this.target,
    required this.kind,
    required this.message,
    required this.delivered,
  });

  NotificationMarker.fromJson(Map<String, dynamic> j)
      : target = j['target'] as String? ?? '',
        kind = j['kind'] as String? ?? 'info',
        message = j['message'] as String? ?? '',
        delivered = j['delivered'] as bool? ?? false;
}

class AgentLastMessage {
  const AgentLastMessage(
      {required this.text,
      required this.fromUser,
      this.at,
      this.unread = false,
      this.reaction,
      this.reactedTo = '',
      this.voice = false});

  final String text;
  final bool fromUser;
  final DateTime? at;

  /// The emoji or reaction name when the newest message is a reaction.
  final String? reaction;

  /// The text of the message a [reaction] was on, when known.
  final String reactedTo;

  /// The newest message is a voice note; its transcript is not a preview.
  final bool voice;

  /// The user has not read the newest messages in this direct thread.
  final bool unread;

  static AgentLastMessage? tryParse(Object? j) {
    if (j is! Map) return null;
    final at = DateTime.tryParse('${j['at'] ?? ''}');
    final fromUser = j['from'] == 'user';
    // A reaction previews as what it is: who reacted with what.
    final reaction = '${j['reaction'] ?? ''}'.trim();
    if (reaction.isNotEmpty || j['kind'] == 'reaction') {
      final name = reaction.isNotEmpty ? reaction : '${j['text'] ?? ''}'.trim();
      if (name.isEmpty) return null;
      return AgentLastMessage(
        text: '',
        fromUser: fromUser,
        at: at,
        reaction: name,
        reactedTo: '${j['reacted_to'] ?? ''}'.trim(),
      );
    }
    final raw = '${j['text'] ?? ''}';
    final text = messageLine(raw, attachments: j['attachments'], meta: j['meta']);
    if (text.isEmpty) return null;
    return AgentLastMessage(
      text: text,
      fromUser: fromUser,
      at: at,
      voice: j['voice'] == true ||
          raw.contains('[Audio transcri') ||
          text.startsWith('Voice note'),
    );
  }
}

/// The daemon's rollup of an agent's live state across its sessions
/// (`GET /agents` `presence`). Optional: absent on older daemons.
class AgentPresence {
  const AgentPresence({
    required this.state,
    this.detail = '',
    this.since,
    this.session = '',
  });

  /// idle | thinking | typing | working | waiting | blocked | reviewing
  final String state;
  final String detail;
  final DateTime? since;
  final String session;

  static AgentPresence? tryParse(Object? j) {
    if (j is! Map) return null;
    final state = '${j['state'] ?? ''}'.trim();
    if (state.isEmpty) return null;
    return AgentPresence(
      state: state,
      detail: '${j['detail'] ?? ''}'.trim(),
      since: DateTime.tryParse('${j['since'] ?? ''}'),
      session: '${j['session'] ?? ''}',
    );
  }
}

/// The part of an agent name before any " | role" suffix.
String shortAgentName(String n) {
  final i = n.indexOf(' | ');
  return (i > 0 ? n.substring(0, i) : n).trim();
}

/// A person's name for a bare agent id when no display name is known:
/// `market-scout` reads as Market Scout, `lead` as Lead.
String agentIdTitle(String id) => id
    .split(RegExp(r'[-_\s]+'))
    .where((w) => w.isNotEmpty)
    .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');

int _looseCount(Object? m, String k) =>
    m is Map && m[k] is num ? (m[k] as num).toInt() : 0;

/// Server-owned evidence that a specific action needs the person.
class AgentAttentionItem {
  AgentAttentionItem.fromJson(Map data)
      : kind = _value(data['kind']) ?? '',
        sessionId = _value(data['session_id']),
        taskId = _value(data['task_id']),
        looseEndId = _value(data['loose_end_id']),
        eventId = _value(data['event_id']),
        threadId = _value(data['thread_id']);

  final String kind;
  final String? sessionId, taskId, looseEndId, eventId, threadId;

  static String? _value(Object? raw) =>
      raw is String && raw.trim().isNotEmpty ? raw.trim() : null;

  /// An ordinary desk question with an exact home in the conversation.
  bool get chatOnly =>
      kind == 'desk_question' && threadId != null && eventId != null;

  String get label => switch (kind) {
        'approval' => 'Waiting for your approval',
        'task_review' => 'Needs your review',
        'desk_question' || 'session_question' => 'Asked you a question',
        'loose_end' => 'Follow-up needs an answer',
        _ => 'Needs you',
      };
}

/// A specialized worker identity in the SQLite coordination directory.
class CoordinationAgent {
  final String id;
  final String fullName;
  final String? nickname;
  final String handle;
  final String kind;
  final String status;
  final List<String> capabilities;

  /// The newest message to or from this agent, across its direct thread and
  /// sessions. Null when there is none or the daemon predates it.
  final AgentLastMessage? lastMessage;

  /// Live state rolled up across the agent's sessions; null on older daemons.
  final AgentPresence? presence;

  /// Open questions plus tasks awaiting the user's verdict; 0 when absent.
  final int needsYou;

  /// Null on older daemons, empty when nothing is actually pending.
  final List<AgentAttentionItem>? needsYouItems;
  /// Attention shown outside chat. Non-chat asks and reviews still surface
  /// normally, and older daemons keep their aggregate-only fallback.
  Iterable<AgentAttentionItem>? get externalAttention =>
      needsYouItems?.where((item) => !item.chatOnly);
  int get needsYouCount => externalAttention?.length ?? needsYou;
  AgentAttentionItem? get nextAttention => externalAttention?.firstOrNull;

  Iterable<AgentAttentionItem> questionsIn(String threadId) =>
      (needsYouItems ?? const <AgentAttentionItem>[])
          .where((item) => item.chatOnly && item.threadId == threadId);

  /// Tracked open threads: waiting on the agent, and chased to the user.
  final int looseOpen;
  final int looseAsked;

  /// What the UI shows: the nickname when one is set, else the name.
  String get displayName => nickname ?? fullName;

  /// The name without the " | role" suffix, for narrow phone surfaces.
  String get shortName => shortAgentName(displayName);

  /// What every surface titles this agent by: never the raw id slug.
  String get humanName {
    final n = displayName.trim();
    return n.isEmpty ? agentIdTitle(id) : n;
  }

  String get humanShortName => shortAgentName(humanName);

  /// The " | role" suffix of the name, or empty.
  String get nameRole {
    final n = displayName, i = n.indexOf(' | ');
    return i > 0 ? n.substring(i + 3).trim() : '';
  }

  /// Tasks by status, as the daemon counts them: open work of any age, and
  /// finished work from the last 7 days. Null when the daemon predates it.
  final Map<String, int>? taskCounts;

  final String? character;

  /// The inference profile this agent works on in every session; null when it
  /// uses the session's own model.
  final String? profile;

  /// The profile its desk is running on right now, when the desk is live.
  final String? deskProfile;

  /// The profile its desk is kept on apart from its tasks; null when the desk
  /// shares [profile].
  final String? deskModel;

  /// Per-agent ceiling before compaction; null follows the model's window.
  final int? maxContextTokens;

  final Map<String, dynamic> _raw;

  /// The same agent with its preview replaced, e.g. by its direct thread's.
  CoordinationAgent withLastMessage(AgentLastMessage? m) =>
      CoordinationAgent.fromJson({
        ..._raw,
        'last_message': m == null
            ? null
            : {
                'text': m.text,
                'from': m.fromUser ? 'user' : 'agent',
                'at': m.at?.toUtc().toIso8601String(),
                if (m.reaction != null) 'reaction': m.reaction,
                if (m.reactedTo.isNotEmpty) 'reacted_to': m.reactedTo,
                if (m.voice) 'voice': true,
              },
      });

  CoordinationAgent.fromJson(Map<String, dynamic> j)
      : _raw = j,
        id = j['id'] as String? ?? '',
        character = (j['character'] as String?)?.trim().isEmpty ?? true
            ? null
            : (j['character'] as String).trim(),
        profile = (j['profile'] as String?)?.trim().isEmpty ?? true
            ? null
            : (j['profile'] as String).trim(),
        deskProfile = j['desk_profile'] as String?,
        deskModel = (j['desk_model'] as String?)?.trim().isEmpty ?? true
            ? null
            : (j['desk_model'] as String).trim(),
        maxContextTokens = switch (j['max_context_tokens']) {
          final num n when n > 0 => n.toInt(),
          _ => null,
        },
        fullName = j['display_name'] as String? ?? '',
        nickname = (j['nickname'] as String?)?.trim().isEmpty ?? true
            ? null
            : (j['nickname'] as String).trim(),
        handle = j['handle'] as String? ?? '',
        kind = j['kind'] as String? ?? 'worker',
        status = j['status'] as String? ?? 'active',
        capabilities = ((j['capabilities'] as List?) ?? const [])
            .whereType<String>()
            .toList(),
        lastMessage = AgentLastMessage.tryParse(j['last_message']),
        presence = AgentPresence.tryParse(j['presence']),
        needsYou = (j['needs_you'] as num?)?.toInt() ?? 0,
        needsYouItems = j['needs_you_items'] is List
            ? [
                for (final item in (j['needs_you_items'] as List).whereType<Map>())
                  AgentAttentionItem.fromJson(item),
              ]
            : null,
        looseOpen = _looseCount(j['loose_ends'], 'open'),
        looseAsked = _looseCount(j['loose_ends'], 'asked'),
        taskCounts = j['task_counts'] is Map
            ? {
                for (final e in (j['task_counts'] as Map).entries)
                  if (e.value is num) '${e.key}': (e.value as num).toInt()
              }
            : null;

  int tasksIn(Set<String> statuses) =>
      statuses.fold(0, (sum, s) => sum + (taskCounts?[s] ?? 0));

  bool get available => status == 'active';

  /// One line on what the agent is for; empty when none is set.
  String get role => (_raw['role'] as String?)?.trim() ?? '';

  /// True for Lead, the coordinator.
  ///
  /// It is not a peer agent: it has its own pinned chat, and it does not take
  /// work the way a worker does. Any list of agents a user picks FROM should
  /// exclude it; it is a destination reached by its own session, not an entry
  /// in a list of workers.
  bool get isLead => kind == 'lead' || id == 'lead';
}

/// One row of an agent's coordination memory: what it dispatched, what came
/// back, or what it concluded.
class BoardEntry {
  final int id;
  final String agentId;

  /// `dispatched`, `reported`, `noted` or `progress`.
  final String kind;
  final String? sessionId;

  /// The folder the row concerns, when it concerns one.
  final String? workspace;
  final String summary;

  /// Links a dispatch to its later report.
  final String? correlationId;
  final String createdAt;

  /// The project the row belongs to, the same across its worktrees.
  final String? folder;

  /// Set on a grouped read: how many rows this group holds, and its task.
  final int? groupCount;
  final String? taskTitle;
  final String? taskStatus;

  BoardEntry.fromJson(Map<String, dynamic> j)
      : id = (j['id'] as num?)?.toInt() ?? 0,
        agentId = j['agent_id'] as String? ?? '',
        kind = j['kind'] as String? ?? '',
        sessionId = (j['session_id'] as String?)?.trim().isEmpty ?? true
            ? null
            : (j['session_id'] as String).trim(),
        workspace = (j['workspace'] as String?)?.trim().isEmpty ?? true
            ? null
            : (j['workspace'] as String).trim(),
        summary = j['summary'] as String? ?? '',
        correlationId = (j['correlation_id'] as String?)?.trim().isEmpty ?? true
            ? null
            : (j['correlation_id'] as String).trim(),
        createdAt = j['created_at'] as String? ?? '',
        folder = (j['folder'] as String?)?.trim().isEmpty ?? true
            ? null
            : (j['folder'] as String).trim(),
        groupCount = (j['group_count'] as num?)?.toInt(),
        taskTitle = j['task_title'] as String?,
        taskStatus = j['task_status'] as String?;
}

/// A page of an agent's board, and the dispatches still waiting for a report.
class BoardPage {
  final List<BoardEntry> entries;
  final List<String> awaiting;
  const BoardPage(this.entries, this.awaiting);
}

/// Something that reached an agent: a task offer, a direct message, or a task
/// room post that names it.
class InboxEntry {
  final int id;
  final String eventId;

  /// `offer`, `message` or `room`.
  final String source;
  final String threadId;
  final String fromKind;
  final String fromId;

  /// Who it was addressed to, when the agent got a copy of its own session's
  /// message this is someone else.
  final String? toId;
  final String? envelope;
  final String? postKind;
  final String? taskId;
  final String? title;
  final String text;
  final String createdAt;

  InboxEntry.fromJson(Map<String, dynamic> j)
      : id = (j['id'] as num?)?.toInt() ?? 0,
        eventId = j['event_id'] as String? ?? '',
        source = j['source'] as String? ?? 'message',
        threadId = j['thread_id'] as String? ?? '',
        fromKind = j['from_kind'] as String? ?? '',
        fromId = j['from_id'] as String? ?? '',
        toId = j['to_id'] as String?,
        envelope = j['envelope'] as String?,
        postKind = j['post_kind'] as String?,
        taskId = j['task_id'] as String?,
        title = j['title'] as String?,
        text = j['text'] as String? ?? '',
        createdAt = j['created_at'] as String? ?? '';
}

/// A direct conversation as listed for a participant, with its unread count.
class DirectThreadSummary {
  final String threadId;
  final String title;

  /// The other participant: `human` or `agent`.
  final String peerKind;
  final String peerId;
  final int unread;
  final int lastSequence;
  final String createdAt;

  DirectThreadSummary.fromJson(Map<String, dynamic> j)
      : threadId = j['thread_id'] as String? ?? '',
        title = j['title'] as String? ?? '',
        peerKind = j['peer_kind'] as String? ?? '',
        peerId = j['peer_id'] as String? ?? '',
        unread = (j['unread'] as num?)?.toInt() ?? 0,
        lastSequence = (j['last_sequence'] as num?)?.toInt() ?? 0,
        createdAt = j['created_at'] as String? ?? '';

  bool get hasUnread => unread > 0;
}

/// One participant in a group chat: an agent, or the local human.
class GroupMember {
  /// `agent` or `human`.
  final String kind;
  final String id;

  GroupMember.fromJson(Map<String, dynamic> j)
      : kind = j['kind'] as String? ?? '',
        id = j['id'] as String? ?? '';

  bool get isAgent => kind == 'agent';
  bool get isHuman => kind == 'human';
}

/// A group chat: agents plus the local human, with a shared event thread.
class GroupSummary {
  final String id;
  final String title;
  final List<GroupMember> members;

  /// The agent that speaks for the group; null when unset.
  final String? lead;
  final String? lastEventAt;
  final int unread;
  final String createdAt;
  final String status;
  final String? archivedAt;

  /// The newest post, as "You: …" or "agent: …"; null when the group is empty.
  final String? preview;

  /// The agent who wrote the newest post, if an agent did.
  final String? lastAgent;

  /// Agents woken for this thread whose reply is still in flight.
  final List<String> replying;

  /// The task room's turn holder and when it took the turn (unix seconds).
  /// Groups have no turn holder, so both stay null there.
  final String? turnAgent;
  final int? turnSince;

  GroupSummary.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        title = j['title'] as String? ?? '',
        members = ((j['members'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => GroupMember.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        lead = (j['lead'] as String?)?.isEmpty ?? true
            ? null
            : (j['lead'] as String),
        lastEventAt = j['last_event_at'] as String?,
        unread = (j['unread'] as num?)?.toInt() ?? 0,
        createdAt = j['created_at'] as String? ?? '',
        status = j['status'] as String? ?? 'active',
        archivedAt = j['archived_at'] as String?,
        preview = _groupPreview(j['last_message']),
        lastAgent = switch (j['last_message']) {
          final Map m
              when m['from_kind'] == 'agent' &&
                  '${m['from_id'] ?? ''}'.isNotEmpty =>
            '${m['from_id']}',
          _ => null,
        },
        replying =
            ((j['replying'] as List?) ?? const []).whereType<String>().toList(),
        turnAgent = switch (j['turn']) {
          final Map t => t['agent'] as String?,
          _ => null,
        },
        turnSince = switch (j['turn']) {
          final Map t => (t['since'] as num?)?.toInt(),
          _ => null,
        };

  static String? _groupPreview(Object? m) {
    if (m is! Map) return null;
    final body = flattenMarkdown(
        messageLine('${m['body'] ?? ''}',
            attachments: m['attachments'], meta: m['meta']));
    if (body.isEmpty) return null;
    final from = m['from_kind'] == 'human' ? 'You' : '${m['from_id'] ?? ''}';
    return from.isEmpty ? body : '$from: $body';
  }

  bool get isArchived => status == 'archived' || archivedAt != null;

  List<String> get agentIds => [
        for (final m in members)
          if (m.isAgent) m.id
      ];

  /// Faces for the group mark: its agents, or, once they have all left, the
  /// last agent who spoke, so the row never loses its face.
  List<String> get faceIds =>
      agentIds.isNotEmpty ? agentIds : [if (lastAgent != null) lastAgent!];

  bool get hasUnread => unread > 0;
}

/// Groups that belong in normal chat/group lists. Archived rooms remain
/// reachable only through explicit deep links or reopen paths.
List<GroupSummary> visibleGroups(Iterable<GroupSummary> groups) => [
      for (final g in groups)
        if (!g.isArchived) g,
    ];

/// Per-recipient state for one group post. The receipt contract is optional:
/// older daemons omit it entirely, and timestamps may arrive as ISO strings or
/// unix seconds while the deployment rolls out.
class GroupAgentReceipt {
  final String agentId;
  final String state;
  final DateTime? queuedAt;
  final DateTime? deliveredAt;
  final DateTime? seenAt;
  final DateTime? repliedAt;

  GroupAgentReceipt.fromJson(Map<String, dynamic> j)
      : agentId = j['agent_id'] as String? ?? '',
        state = j['state'] as String? ?? '',
        queuedAt = _receiptTime(j['queued_at']),
        deliveredAt = _receiptTime(j['delivered_at']),
        seenAt = _receiptTime(j['seen_at']),
        repliedAt = _receiptTime(j['replied_at']);

  String get bestState {
    if (repliedAt != null || state == 'replied') return 'replied';
    if (seenAt != null || state == 'seen') return 'seen';
    if (deliveredAt != null || state == 'delivered') return 'delivered';
    if (state == 'skipped') return 'skipped';
    if (queuedAt != null || state == 'queued') return 'queued';
    return state;
  }
}

class GroupHumanReceipt {
  final DateTime? deliveredAt;
  final DateTime? readAt;

  GroupHumanReceipt.fromJson(Map<String, dynamic> j)
      : deliveredAt = _receiptTime(j['delivered_at']),
        readAt = _receiptTime(j['read_at']);
}

class GroupReceipts {
  final List<GroupAgentReceipt> agents;
  final GroupHumanReceipt? human;

  GroupReceipts.fromJson(Map<String, dynamic> j)
      : agents = [
          for (final item in (j['agents'] as List?) ?? const [])
            if (item is Map)
              GroupAgentReceipt.fromJson(item.cast<String, dynamic>()),
        ],
        human = j['human'] is Map
            ? GroupHumanReceipt.fromJson(
                (j['human'] as Map).cast<String, dynamic>())
            : null;

  static GroupReceipts? parse(Object? raw) {
    if (raw is! Map) return null;
    final parsed = GroupReceipts.fromJson(raw.cast<String, dynamic>());
    if (parsed.agents.isEmpty && parsed.human == null) return null;
    return parsed;
  }
}

DateTime? _receiptTime(Object? value) {
  if (value is String) return DateTime.tryParse(value);
  if (value is num) {
    final ms = value > 100000000000 ? value.toInt() : (value * 1000).round();
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }
  return null;
}

/// One live receipt frame from the daemon. All fields are optional in the
/// client so older or partially rolled-out daemons cannot break parsing.
class GroupReceiptFrame {
  final String kind;
  final String eventId;
  final String threadId;
  final String agentId;
  final DateTime? at;

  GroupReceiptFrame.fromJson(Map<String, dynamic> j)
      : kind = j['kind'] as String? ?? '',
        eventId = j['event_id'] as String? ?? '',
        threadId = j['thread_id'] as String? ?? '',
        agentId = j['agent_id'] as String? ?? '',
        at = _receiptTime(j['at']);

  static GroupReceiptFrame? parse(Object? raw) {
    if (raw is! Map) return null;
    final frame = GroupReceiptFrame.fromJson(raw.cast<String, dynamic>());
    if (frame.kind != 'group_message.delivered' &&
        frame.kind != 'group_message.seen') {
      return null;
    }
    return frame;
  }
}

class CoordinationEvent {
  final String eventId;
  final String threadId;
  final String partitionKey;
  final int sequence;
  final String eventType;
  final String actorKind;
  final String actorId;
  final int payloadVersion;
  final Map<String, dynamic> payload;
  final String? causationId;
  final String? correlationId;
  final String idempotencyKey;
  final String createdAt;
  final GroupReceipts? receipts;

  CoordinationEvent.fromJson(Map<String, dynamic> j)
      : eventId = j['event_id'] as String? ?? '',
        threadId = j['thread_id'] as String? ?? '',
        partitionKey = j['partition_key'] as String? ?? '',
        sequence = (j['sequence'] as num?)?.toInt() ?? 0,
        eventType = j['event_type'] as String? ?? '',
        actorKind = j['actor_kind'] as String? ?? '',
        actorId = j['actor_id'] as String? ?? '',
        payloadVersion = (j['payload_version'] as num?)?.toInt() ?? 1,
        payload = (j['payload'] as Map?)?.cast<String, dynamic>() ?? const {},
        causationId = j['causation_id'] as String?,
        correlationId = j['correlation_id'] as String?,
        idempotencyKey = j['idempotency_key'] as String? ?? '',
        createdAt = j['created_at'] as String? ?? '',
        receipts = GroupReceipts.parse(j['receipts'] ??
            (j['payload'] is Map ? (j['payload'] as Map)['receipts'] : null));

  String get body {
    final own = stripHarnessEnvelopes(
        payload['body'] is String ? payload['body'] as String : '');
    final f = payload['forwarded_from'];
    final text = f is Map
        ? stripHarnessEnvelopes(f['text'] as String? ?? '').trim()
        : '';
    if (text.isEmpty) return own;
    final kind = (f as Map)['actor_kind'] as String? ?? '';
    final from = kind == 'human' ? 'you' : (f['actor_id'] as String? ?? '');
    final where = f['thread_id'] as String? ?? '';
    final place = where.startsWith('group:')
        ? ' in a group'
        : (where.startsWith('task:') ? ' in a task room' : '');
    final quoted = [
      for (final line in text.split('\n')) line.isEmpty ? '>' : '> $line',
    ].join('\n');
    return '*Forwarded from $from$place*\n\n$quoted\n\n$own'.trimRight();
  }

  String? get replyTo => switch (payload['reply_to']) {
        final String s when s.isNotEmpty => s,
        _ => null,
      };

  String? get reaction => switch (payload['reaction']) {
        final String s when s.isNotEmpty => s,
        _ => null,
      };

  List<String> get addressedTo =>
      (payload['to'] as List?)?.whereType<String>().toList() ?? const [];
}

class MessageDelivery {
  final DateTime? deliveredAt;
  final DateTime? readAt;

  const MessageDelivery({this.deliveredAt, this.readAt});

  factory MessageDelivery.fromJson(Map<String, dynamic> j) => MessageDelivery(
        deliveredAt: _deliveryTime(j['delivered_at']),
        readAt: _deliveryTime(j['read_at']),
      );
}

DateTime? _deliveryTime(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

class DirectThreadPage {
  final List<CoordinationEvent> events;
  final Map<String, MessageDelivery> deliveries;
  final bool readThroughSupported;

  const DirectThreadPage({
    required this.events, this.deliveries = const {},
    this.readThroughSupported = false,
  });

  factory DirectThreadPage.fromJson(Map<String, dynamic> j) {
    final deliveries = <String, MessageDelivery>{};
    final raw = j['deliveries'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is Map) {
          deliveries[key] =
              MessageDelivery.fromJson(value.cast<String, dynamic>());
        }
      }
    }
    return DirectThreadPage(
      events: ((j['events'] as List?) ?? const [])
          .map((e) => CoordinationEvent.fromJson(e as Map<String, dynamic>))
          .toList(),
      deliveries: deliveries,
      readThroughSupported: j['read_through_supported'] == true,
    );
  }
}

/// A task tracked by Lead.
class LeadTask {
  final String id;
  final String title;
  final String description;
  final String
      status; // pending | in_progress | blocked | done | failed | cancelled
  final int createdAt;
  final int updatedAt;
  final String? sessionId; // link to a managed session
  final bool archived;
  final List<NotificationMarker> notifications;
  final bool summary;
  final String? statusReason;
  final List<String> waitingOn;
  final String? currentStep;
  final String? supersededBy;

  LeadTask.preview(LeadTask o)
      : id = o.id,
        title = o.title,
        description = o.description,
        status = o.status,
        createdAt = o.createdAt,
        updatedAt = o.updatedAt,
        sessionId = o.sessionId,
        archived = o.archived,
        notifications = o.notifications,
        statusReason = o.statusReason,
        waitingOn = o.waitingOn,
        currentStep = o.currentStep,
        supersededBy = o.supersededBy,
        summary = false;

  LeadTask.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        summary = j['summary'] == true,
        title = j['title'] as String? ?? '',
        description = j['description'] as String? ?? '',
        status = j['status'] as String? ?? 'pending',
        createdAt = _epochSeconds(j['created_at']),
        updatedAt = _epochSeconds(j['updated_at']),
        sessionId = j['session_id'] as String?,
        archived = j['archived'] as bool? ?? false,
        notifications = ((j['notifications'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => NotificationMarker.fromJson(e.cast<String, dynamic>()))
            .toList(),
        statusReason = _optText(j['status_reason']),
        waitingOn = _textList(j['waiting_on']),
        currentStep = _optText(j['current_step']),
        supersededBy = _optText(j['superseded_by']);

  bool get isActive =>
      !archived && (status == 'pending' || status == 'in_progress');
}

int _epochSeconds(dynamic raw) {
  if (raw is num) return raw.toInt();
  if (raw is String) {
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed.millisecondsSinceEpoch ~/ 1000;
  }
  return 0;
}

/// A managed session registered in Lead.
class ManagedSession {
  final String id;
  final String sessionId; // links to the actual snippet session
  final String folder;
  final String title;
  final String status; // active | archived
  final int createdAt;
  final int lastActiveAt;
  final int taskCount;
  final bool archived;

  ManagedSession.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        sessionId = j['session_id'] as String? ?? '',
        folder = j['folder'] as String? ?? '',
        title = j['title'] as String? ?? '',
        status = j['status'] as String? ?? 'active',
        createdAt = (j['created_at'] as num?)?.toInt() ?? 0,
        lastActiveAt = (j['last_active_at'] as num?)?.toInt() ?? 0,
        taskCount = (j['task_count'] as num?)?.toInt() ?? 0,
        archived = j['archived'] as bool? ?? false;

  bool get isActive => !archived && status == 'active';
}

/// A recurring wake for Lead or any conversation, read from /wakes?kind=every.
class RecurringJob {
  final String id;
  final String title;
  final String sessionId;
  final String prompt;
  final String scheduleKind; // interval | daily | once
  final String scheduleLabel;
  final bool enabled;
  final bool queued;
  final int nextRunAt;
  final int? lastRunAt;
  final String? lastError;
  final int createdAt;
  final int updatedAt;

  RecurringJob.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        title = j['title'] as String? ?? '',
        sessionId = j['session_id'] as String? ?? '',
        prompt = j['prompt'] as String? ?? j['brief'] as String? ?? '',
        scheduleKind = (j['schedule'] is Map
                ? (j['schedule'] as Map)['kind'] as String?
                : null) ??
            '',
        scheduleLabel = _scheduleLabel(j['schedule']),
        enabled = j['enabled'] as bool? ?? true,
        queued = j['queued'] as bool? ?? false,
        nextRunAt = (j['next_run_at'] as num?)?.toInt() ?? 0,
        lastRunAt = (j['last_run_at'] as num?)?.toInt(),
        lastError = j['last_error'] as String?,
        createdAt = (j['created_at'] as num?)?.toInt() ?? 0,
        updatedAt = (j['updated_at'] as num?)?.toInt() ?? 0;

  static String _scheduleLabel(dynamic raw) {
    if (raw is! Map) return '';
    final kind = raw['kind'] as String? ?? '';
    if (kind == 'interval') {
      final secs = (raw['every_secs'] as num?)?.toInt() ?? 0;
      if (secs % 86400 == 0 && secs > 0) return 'every ${secs ~/ 86400}d';
      if (secs % 3600 == 0 && secs > 0) return 'every ${secs ~/ 3600}h';
      if (secs % 60 == 0 && secs > 0) return 'every ${secs ~/ 60}m';
      return 'every ${secs}s';
    }
    if (kind == 'daily') {
      final h = (raw['hour'] as num?)?.toInt() ?? 0;
      final m = (raw['minute'] as num?)?.toInt() ?? 0;
      return 'daily ${wallClock(DateTime(2000, 1, 1, h, m))}';
    }
    if (kind == 'weekly') {
      const names = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
      final mask = (raw['days'] as num?)?.toInt() ?? 0;
      final days = [
        for (var i = 0; i < 7; i++)
          if (mask & (1 << i) != 0) names[i]
      ];
      final h = (raw['hour'] as num?)?.toInt() ?? 0;
      final m = (raw['minute'] as num?)?.toInt() ?? 0;
      final at = wallClock(DateTime(2000, 1, 1, h, m));
      if (days.length == 5 && mask == 31) return 'weekdays $at';
      return days.isEmpty ? 'weekly $at' : '${days.join(',')} $at';
    }
    if (kind == 'once') {
      final at = (raw['at'] as num?)?.toInt() ?? 0;
      if (at <= 0) return 'once';
      final dt = DateTime.fromMillisecondsSinceEpoch(at * 1000);
      final hm = wallClock(dt);
      final now = DateTime.now();
      final day = DateTime(dt.year, dt.month, dt.day);
      final today = DateTime(now.year, now.month, now.day);
      final tomorrow = today.add(const Duration(days: 1));
      if (day == today) return 'once today $hm';
      if (day == tomorrow) return 'once tomorrow $hm';
      return 'once ${dt.month}/${dt.day} $hm';
    }
    return kind;
  }
}

/// Global notifier bumped whenever model profiles are added, updated, or deleted
/// so open session views, composers, and settings can refresh their pickers live.
final ValueNotifier<int> modelsRevision = ValueNotifier<int>(0);

/// Lifecycle of a task on the board.
///
/// Deliberately smaller than the assignment states: a task is what a HUMAN
/// filed, so it carries the columns a person works in and nothing about
/// dispatch, which is Lead's concern.
enum TaskStatus {
  todo('todo', 'To do'),
  inProgress('in_progress', 'In progress'),
  inReview('in_review', 'In review'),
  blocked('blocked', 'Blocked'),
  done('done', 'Done'),
  failed('failed', 'Failed'),
  cancelled('cancelled', 'Cancelled');

  const TaskStatus(this.wire, this._label);
  final String wire;
  final String _label;

  /// Desktop calls all work under way Working.
  String get label => !kMobile && this == inProgress ? 'Working' : _label;

  bool get isTerminal => this == done || this == failed || this == cancelled;

  static TaskStatus parse(String? value) => TaskStatus.values.firstWhere(
        (s) => s.wire == value,
        // An unknown status from a newer daemon must not crash the board; Todo
        // is the safe column because it is the one that still needs action.
        orElse: () => TaskStatus.todo,
      );
}

/// How two tasks relate. `blocks` is an ordering constraint, `relatesTo` is
/// context — one field with a discriminator so the board draws both without
/// guessing intent.
enum TaskLinkKind {
  blocks('blocks'),
  relatesTo('relates_to');

  const TaskLinkKind(this.wire);
  final String wire;

  static TaskLinkKind parse(String? value) => TaskLinkKind.values.firstWhere(
        (k) => k.wire == value,
        orElse: () => TaskLinkKind.relatesTo,
      );
}

class TaskLink {
  final String fromTaskId;
  final String toTaskId;
  final TaskLinkKind kind;
  final String createdAt;

  TaskLink.fromJson(Map<String, dynamic> j)
      : fromTaskId = j['from_task_id'] as String? ?? '',
        toTaskId = j['to_task_id'] as String? ?? '',
        kind = TaskLinkKind.parse(j['kind'] as String?),
        createdAt = j['created_at'] as String? ?? '';
}

class TaskAgent {
  final String taskId;
  final String agentId;
  final String role;
  final String? workSessionId;
  final String scope;
  final String status;
  final String addedAt;
  final String? removedAt;

  bool get active => removedAt == null;
  bool get hasSessionLease => status == 'active';

  TaskAgent.fromJson(Map<String, dynamic> j)
      : taskId = j['task_id'] as String? ?? '',
        agentId = j['agent_id'] as String? ?? '',
        role = j['role'] as String? ?? '',
        workSessionId = j['work_session_id'] as String?,
        scope = j['scope'] as String? ?? '',
        status = j['status'] as String? ?? 'pending',
        addedAt = j['added_at'] as String? ?? '',
        removedAt = j['removed_at'] as String?;
}

/// One agent's stretch holding a task's turn, with what it measurably changed.
class TaskTurn {
  final int id;
  final String agentId;
  final String sessionId;
  final String startedAt;
  final String? endedAt;
  final List<String> files;
  final List<String> commits;

  bool get open => endedAt == null;

  TaskTurn.fromJson(Map<String, dynamic> j)
      : id = (j['id'] as num?)?.toInt() ?? 0,
        agentId = j['agent_id'] as String? ?? '',
        sessionId = j['session_id'] as String? ?? '',
        startedAt = j['started_at'] as String? ?? '',
        endedAt = j['ended_at'] as String?,
        files = (j['files'] as List?)?.whereType<String>().toList() ?? const [],
        commits =
            (j['commits'] as List?)?.whereType<String>().toList() ?? const [];
}

/// The desk defines the checklist; only the assigned session reports progress.
enum ChecklistStatus {
  pending('Not started'),
  inProgress('In progress'),
  blocked('Blocked'),
  done('Done'),
  unknown('Status unavailable');

  const ChecklistStatus(this._label);
  final String _label;
  String get label => !kMobile && this == inProgress ? 'Working' : _label;

  static ChecklistStatus parse(Object? value) => switch (value) {
        'pending' => pending,
        'in_progress' => inProgress,
        'blocked' => blocked,
        'done' => done,
        _ => unknown,
      };
}

class TaskChecklistItem {
  const TaskChecklistItem(this.id, this.text, this.status,
      {this.note, this.updatedAt, this.removed = false});

  final String id;
  final String text;
  final ChecklistStatus status;
  final String? note;
  final String? updatedAt;
  final bool removed;
}

class TaskChecklist {
  const TaskChecklist({this.revision = 0, this.items = const []});
  final int revision;
  final List<TaskChecklistItem> items;

  Iterable<TaskChecklistItem> get current => items.where((i) => !i.removed);
  int get doneCount => current.where((i) => i.status == ChecklistStatus.done).length;

  static TaskChecklist parse(Object? raw) {
    // Summary projections and older daemons omit the checklist altogether.
    if (raw is! Map || raw['items'] is! List) return const TaskChecklist();
    final items = <TaskChecklistItem>[];
    for (final row in (raw['items'] as List).whereType<Map>()) {
      final id = _optText(row['id']), text = _optText(row['text']);
      if (id == null || text == null) continue;
      items.add(TaskChecklistItem(id, text, ChecklistStatus.parse(row['status']),
          note: _optText(row['note']), updatedAt: _optText(row['updated_at']),
          removed: row['removed'] == true));
    }
    return TaskChecklist(
        revision: raw['revision'] is int ? raw['revision'] as int : 0,
        items: List.unmodifiable(items));
  }
}

class TaskItem {
  final String id;
  final String title;
  final String description;
  final String plan;

  final TaskStatus status;
  final int priority;
  final String createdByKind;
  final String createdById;
  final String createdAt;
  final String updatedAt;
  final String? completedAt;
  final String threadId;

  /// The session the task is routed to.
  final String sessionId;

  final String? statusReason;
  final List<String> waitingOn;
  final String? currentStep;
  final String? supersededBy;

  final TaskChecklist checklist;
  final int? _summaryDone, _summaryTotal;

  bool get hasChecklist => checklist.items.isNotEmpty ||
      checklist.revision > 0 || _summaryTotal != null;
  int get checklistDone => _summaryDone ?? checklist.doneCount;
  int get checklistTotal => _summaryTotal ?? checklist.current.length;
  String? get checklistCompletionHold {
    if (!hasChecklist || status.isTerminal) return null;
    final open = checklistTotal - checklistDone;
    if (open > 0) {
      return open == 1 ? '1 checklist item still open' : '$open checklist items still open';
    }
    return status == TaskStatus.inReview ? null : 'Waiting for the session’s report';
  }

  TaskItem.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        title = j['title'] as String? ?? '',
        description = j['description'] as String? ?? '',
        plan = j['plan'] as String? ?? '',
        status = TaskStatus.parse(j['status'] as String?),
        priority = (j['priority'] as num?)?.toInt() ?? 0,
        createdByKind = j['created_by_kind'] as String? ?? '',
        createdById = j['created_by_id'] as String? ?? '',
        createdAt = j['created_at'] as String? ?? '',
        updatedAt = j['updated_at'] as String? ?? '',
        completedAt = j['completed_at'] as String?,
        threadId = j['thread_id'] as String? ?? '',
        sessionId = j['session_id'] as String? ?? '',
        statusReason = _optText(j['status_reason']),
        waitingOn = _textList(j['waiting_on']),
        currentStep = _optText(j['current_step']),
        supersededBy = _optText(j['superseded_by']),
        checklist = TaskChecklist.parse(j['checklist']),
        _summaryDone = _checklistCount(j, 'done'),
        _summaryTotal = _checklistCount(j, 'total');

  /// This task in another column, for showing a move before the daemon
  /// confirms it.
  TaskItem movedTo(TaskStatus to) => TaskItem._moved(this, to);

  TaskItem._moved(TaskItem t, TaskStatus to)
      : id = t.id,
        title = t.title,
        description = t.description,
        plan = t.plan,
        status = to,
        priority = t.priority,
        createdByKind = t.createdByKind,
        createdById = t.createdById,
        createdAt = t.createdAt,
        updatedAt = t.updatedAt,
        completedAt = t.completedAt,
        threadId = t.threadId,
        sessionId = t.sessionId,
        statusReason = t.statusReason,
        waitingOn = t.waitingOn,
        currentStep = t.currentStep,
        supersededBy = t.supersededBy,
        checklist = t.checklist,
        _summaryDone = t._summaryDone,
        _summaryTotal = t._summaryTotal;

  static int? _checklistCount(Map<String, dynamic> task, String key) {
    // A detail response is authoritative if it contains both shapes.
    if (task['checklist'] is Map) return null;
    final summary = task['checklist_summary'];
    return summary is Map && summary[key] is int ? summary[key] as int : null;
  }
}

String? _optText(dynamic v) {
  final s = v is String ? v.trim() : '';
  return s.isEmpty ? null : s;
}

List<String> _textList(dynamic v) => v is List
    ? v.whereType<String>().where((e) => e.isNotEmpty).toList()
    : const [];

/// A task's links plus its resolved blockers.
///
/// `blockedBy` is separate from `links` because it is the REVERSE of the stored
/// edge: "a blocks b" is read from b as "b is blocked by a", and a board that
/// only drew outgoing edges would render a blocked task as unblocked.
class TaskLinks {
  final List<TaskLink> links;
  final List<String> blockedBy;

  const TaskLinks({this.links = const [], this.blockedBy = const []});

  TaskLinks.fromJson(Map<String, dynamic> j)
      : links = ((j['links'] as List?) ?? const [])
            .map((e) => TaskLink.fromJson(e as Map<String, dynamic>))
            .toList(),
        blockedBy = ((j['blocked_by'] as List?) ?? const [])
            .whereType<String>()
            .toList();
}

/// One memory repo: global, a project, an agent, or a session.
class MemoryScope {
  final String key;
  final String kind;
  final String label;
  final String path;
  final int entries;
  final int files;
  final int? lastCommitAt;
  final String lastCommit;
  final int? lastConsolidated;
  final int pending;
  final bool consolidating;

  MemoryScope.fromJson(Map<String, dynamic> j)
      : key = j['key'] as String? ?? '',
        kind = j['kind'] as String? ?? '',
        label = j['label'] as String? ?? '',
        path = j['path'] as String? ?? '',
        entries = (j['entries'] as num?)?.toInt() ?? 0,
        files = (j['files'] as num?)?.toInt() ?? 0,
        lastCommitAt = ((j['last_commit'] as Map?)?['date'] as num?)?.toInt(),
        lastCommit = (j['last_commit'] as Map?)?['subject'] as String? ?? '',
        lastConsolidated = (j['last_consolidated'] as num?)?.toInt(),
        pending = (j['pending'] as num?)?.toInt() ?? 0,
        consolidating = j['consolidating'] == true;
}

class MemoryCommit {
  final String hash;
  final int date;
  final String subject;

  MemoryCommit.fromJson(Map<String, dynamic> j)
      : hash = j['hash'] as String? ?? '',
        date = (j['date'] as num?)?.toInt() ?? 0,
        subject = j['subject'] as String? ?? '';

  bool get isConsolidation => subject.startsWith('Consolidate:');
}

/// One version of an artifact, with a signed link to its page.
class ArtifactVersion {
  final int n;
  final int createdAt;
  final String entry;
  final String source;
  final String url;

  /// A picture of a web page's top, once the server has taken it.
  final String? stillUrl;

  /// The server takes stills of web pages (an older one doesn't), so a page
  /// with none yet may have one shortly.
  final bool stillsOffered;
  const ArtifactVersion({
    required this.n,
    required this.createdAt,
    required this.entry,
    required this.source,
    required this.url,
    this.stillUrl,
    this.stillsOffered = false,
  });
  factory ArtifactVersion.fromJson(Map<String, dynamic> j) => ArtifactVersion(
        n: (j['n'] as num?)?.toInt() ?? 0,
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
        entry: j['entry'] as String? ?? '',
        source: j['source'] as String? ?? '',
        url: j['url'] as String? ?? '',
        stillUrl: (j['still_url'] as String?)?.trim().isEmpty ?? true
            ? null
            : j['still_url'] as String,
        stillsOffered: j.containsKey('still_url'),
      );
}

/// A deliverable the agent iterates on: html, markdown, image, svg, csv,
/// pdf, code, collection or file.
class ArtifactInfo {
  final String id;
  final String title;
  final String kind;
  final String caption;
  final List<ArtifactVersion> versions;
  const ArtifactInfo({
    required this.id,
    required this.title,
    required this.kind,
    required this.caption,
    required this.versions,
  });
  ArtifactVersion? get latest => versions.isEmpty ? null : versions.last;
  ArtifactVersion? version(int n) {
    for (final v in versions) {
      if (v.n == n) return v;
    }
    return latest;
  }

  factory ArtifactInfo.fromJson(Map<String, dynamic> j) => ArtifactInfo(
        id: j['id'] as String? ?? '',
        title: j['title'] as String? ?? '',
        kind: j['kind'] as String? ?? 'file',
        caption: j['caption'] as String? ?? '',
        versions: ((j['versions'] as List?) ?? const [])
            .map((v) => ArtifactVersion.fromJson(v as Map<String, dynamic>))
            .toList(),
      );
}

class AmbientEvent {
  final String id;
  final String device;
  final DateTime startedAt;
  final int durationMs;
  final String status;
  final String text;
  final String? error;
  final String? verdict;
  final bool kept;

  AmbientEvent.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        device = j['device'] as String? ?? '',
        startedAt =
            DateTime.tryParse(j['started_at'] as String? ?? '')?.toLocal() ??
                DateTime.fromMillisecondsSinceEpoch(0),
        durationMs = (j['duration_ms'] as num?)?.toInt() ?? 0,
        status = j['status'] as String? ?? '',
        text = j['text'] as String? ?? '',
        error = j['error'] as String?,
        verdict = j['verdict'] as String?,
        kept = j['kept'] as bool? ?? true;
}

class RecordingRule {
  final String id, label, mode, basis;
  final List<String> keywords;
  final List<int>? weekdays;
  final String? fromHhmm, toHhmm;
  RecordingRule.fromJson(Map<String, dynamic> j)
      : id = '${j['id'] ?? ''}',
        label = '${j['label'] ?? ''}',
        mode = '${j['mode'] ?? 'ask'}',
        basis = '${j['basis'] ?? ''}',
        keywords = [
          for (final k in ((j['when'] as Map?)?['keywords'] as List?) ?? [])
            '$k'
        ],
        weekdays = (((j['when'] as Map?)?['weekdays']) as List?)
            ?.map((e) => (e as num).toInt())
            .toList(),
        fromHhmm = (j['when'] as Map?)?['from_hhmm'] as String?,
        toHhmm = (j['when'] as Map?)?['to_hhmm'] as String?;
}

class RecordingWindow {
  final String id, label, mode, basis;
  final int fromMs, toMs;
  RecordingWindow.fromJson(Map<String, dynamic> j)
      : id = '${j['id'] ?? ''}',
        label = '${j['label'] ?? ''}',
        mode = '${j['mode'] ?? 'never'}',
        basis = '${j['basis'] ?? ''}',
        fromMs = (j['from_ms'] as num?)?.toInt() ?? 0,
        toMs = (j['to_ms'] as num?)?.toInt() ?? 0;
}

/// The service sends recording times as ISO text; older data used numbers.
int _epochMs(Object? v) => switch (v) {
      num n => n.toInt(),
      String s => DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0,
      _ => 0,
    };

class RecordingEntry {
  final String id, path;
  final int started, ended, lines;
  RecordingEntry.fromJson(Map<String, dynamic> j)
      : id = '${j['id'] ?? ''}',
        path = '${j['path'] ?? ''}',
        started = _epochMs(j['started']),
        ended = _epochMs(j['ended']),
        lines = (j['lines'] as num?)?.toInt() ?? 0;
}

class RecordingPolicy {
  final int retentionDays;
  final int? snoozeUntil;
  final List<RecordingRule> rules;
  final List<RecordingWindow> windows;
  final List<RecordingEntry> recordings;
  RecordingPolicy.fromJson(Map<String, dynamic> j)
      : retentionDays = (j['retention_days'] as num?)?.toInt() ?? 0,
        snoozeUntil = (j['snooze_until'] as num?)?.toInt(),
        rules = [
          for (final r in (j['rules'] as List?) ?? [])
            RecordingRule.fromJson((r as Map).cast<String, dynamic>())
        ],
        windows = [
          for (final r in (j['windows'] as List?) ?? [])
            RecordingWindow.fromJson((r as Map).cast<String, dynamic>())
        ],
        recordings = [
          for (final r in (j['recordings'] as List?) ?? [])
            RecordingEntry.fromJson((r as Map).cast<String, dynamic>())
        ];
}

class AmbientDevice {
  final String device;
  final DateTime lastSeen;
  AmbientDevice.fromJson(Map<String, dynamic> j)
      : device = j['device'] as String? ?? '',
        lastSeen = DateTime.fromMillisecondsSinceEpoch(
            ((j['last_seen'] as num?)?.toInt() ?? 0) * 1000);
}

class TtsVoice {
  final String model;
  final String accent;
  final String gender;

  TtsVoice.fromJson(Map<String, dynamic> j)
      : model = j['model'] as String? ?? '',
        accent = j['accent'] as String? ?? '',
        gender = j['gender'] as String? ?? '';

  String get name {
    final parts = model.split('-');
    final n = parts.length > 1 ? parts[1] : model;
    return n.isEmpty ? n : n[0].toUpperCase() + n.substring(1);
  }
}

class VoiceprintInfo {
  final String id;
  final String label;
  final DateTime createdAt;
  final bool current;

  VoiceprintInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        label = j['label'] as String? ?? 'Voice sample',
        current = j['current'] != false,
        createdAt = DateTime.fromMillisecondsSinceEpoch(
            ((j['created_at'] as num?)?.toInt() ?? 0) * 1000);
}

class AmbientSettings {
  final bool enabled;
  final String mode;
  final bool keySet;
  final List<AmbientDevice> devices;
  final String? listeningId;
  final String? listeningDevice;
  final bool conversationOpen;
  final String effectiveMode;
  final bool watcherChatContext;

  /// Null when the daemon predates explicit per-Voice Jev consent.
  final bool? watcherJevEnabled;
  final String watcher;
  final bool watcherKeySet;
  final int conversationTimeoutSecs;
  final List<String> wakePhrases;
  final bool assemblyaiKeySet;
  final bool deepgramKeySet;
  final bool rimeKeySet;
  final String ttsProvider;
  final String rimeModel;
  final String rimeVoice;
  final String deepgramHost;
  final List<(String, String)> deepgramHosts;
  final String ttsVoice;
  final int ttsSpeed;
  final List<TtsVoice> ttsVoices;
  final String stt;
  final List<VoiceprintInfo> voiceprints;
  final bool voiceprintReenrol;
  final int voiceprintAdaptive;

  const AmbientSettings(
      {this.enabled = false,
      this.mode = 'passive',
      this.keySet = true,
      this.devices = const [],
      this.listeningId,
      this.listeningDevice,
      this.conversationOpen = false,
      this.effectiveMode = '',
      this.watcherChatContext = false,
      this.watcherJevEnabled,
      this.watcher = 'classifier',
      this.watcherKeySet = false,
      this.conversationTimeoutSecs = 90,
      this.wakePhrases = const [],
      this.assemblyaiKeySet = false,
      this.deepgramKeySet = false,
      this.rimeKeySet = false,
      this.ttsProvider = 'deepgram',
      this.rimeModel = 'mistv3',
      this.rimeVoice = 'cove',
      this.deepgramHost = 'api.deepgram.com',
      this.deepgramHosts = const [],
      this.ttsVoice = '',
      this.ttsSpeed = 115,
      this.ttsVoices = const [],
      this.stt = 'assemblyai',
      this.voiceprints = const [],
      this.voiceprintReenrol = false,
      this.voiceprintAdaptive = 0});

  String get shownMode =>
      (enabled && effectiveMode.isNotEmpty) ? effectiveMode : mode;

  AmbientSettings withMode(String next) => AmbientSettings(
      enabled: enabled,
      mode: next,
      keySet: keySet,
      devices: devices,
      listeningId: listeningId,
      listeningDevice: listeningDevice,
      conversationOpen: next == 'active' ? conversationOpen : false,
      effectiveMode: next,
      watcherChatContext: watcherChatContext,
      watcherJevEnabled: watcherJevEnabled,
      watcher: watcher,
      watcherKeySet: watcherKeySet,
      conversationTimeoutSecs: conversationTimeoutSecs,
      wakePhrases: wakePhrases,
      assemblyaiKeySet: assemblyaiKeySet,
      deepgramKeySet: deepgramKeySet,
      rimeKeySet: rimeKeySet,
      ttsProvider: ttsProvider,
      rimeModel: rimeModel,
      rimeVoice: rimeVoice,
      deepgramHost: deepgramHost,
      deepgramHosts: deepgramHosts,
      ttsVoice: ttsVoice,
      ttsSpeed: ttsSpeed,
      ttsVoices: ttsVoices,
      stt: stt,
      voiceprints: voiceprints,
      voiceprintReenrol: voiceprintReenrol,
      voiceprintAdaptive: voiceprintAdaptive);

  AmbientSettings.fromJson(Map<String, dynamic> j)
      : enabled = j['enabled'] == true,
        mode = j['mode'] as String? ?? 'passive',
        keySet = j['key_set'] != false,
        listeningId = j['listening_id'] as String?,
        listeningDevice = j['listening_device'] as String?,
        conversationOpen = j['conversation'] != null,
        effectiveMode = j['effective_mode'] as String? ?? '',
        watcherChatContext = j['watcher_chat_context'] == true,
        watcherJevEnabled = j['watcher_jev_enabled'] as bool?,
        watcher = (j['watcher'] as String? ?? 'classifier') == 'jev'
            ? 'classifier'
            : (j['watcher'] as String? ?? 'classifier'),
        watcherKeySet = j['watcher_key_set'] == true,
        conversationTimeoutSecs =
            (j['conversation_timeout_secs'] as num?)?.toInt() ?? 90,
        wakePhrases = [
          for (final p in (j['wake_phrases'] as List? ?? const [])) p as String
        ],
        assemblyaiKeySet = j['assemblyai_key_set'] == true,
        deepgramKeySet = j['deepgram_key_set'] == true,
        rimeKeySet = j['rime_key_set'] == true,
        ttsProvider = j['tts_provider'] as String? ?? 'deepgram',
        rimeModel = j['rime_model'] as String? ?? 'mistv3',
        rimeVoice = j['rime_voice'] as String? ?? 'cove',
        deepgramHost = j['deepgram_host'] as String? ?? 'api.deepgram.com',
        deepgramHosts = [
          for (final h in (j['deepgram_hosts'] as List? ?? const []))
            ((h as Map)['host'] as String? ?? '', h['label'] as String? ?? '')
        ],
        ttsVoice = j['tts_voice'] as String? ?? '',
        ttsSpeed = (j['tts_speed'] as num?)?.toInt() ?? 115,
        stt = j['stt'] as String? ?? 'assemblyai',
        voiceprintReenrol = j['voiceprint_reenrol'] == true,
        voiceprintAdaptive = (j['voiceprint_adaptive'] as num?)?.toInt() ?? 0,
        ttsVoices = [
          for (final v in (j['tts_voices'] as List? ?? const []))
            TtsVoice.fromJson((v as Map).cast<String, dynamic>())
        ],
        devices = [
          for (final d in (j['devices'] as List? ?? const []))
            AmbientDevice.fromJson((d as Map).cast<String, dynamic>())
        ],
        voiceprints = [
          for (final vp in (j['voiceprints'] as List? ?? const []))
            VoiceprintInfo.fromJson((vp as Map).cast<String, dynamic>())
        ];
}

int? _optEpochSeconds(dynamic raw) {
  if (raw == null) return null;
  if (raw is num) {
    final v = raw.toInt();
    return v > 0 ? v : null;
  }
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return asInt > 0 ? asInt : null;
    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) return parsed.millisecondsSinceEpoch ~/ 1000;
  }
  return null;
}

class AgentWatch {
  final String id;
  final String owner;
  final String name;
  final String mode;
  final int intervalMinutes;
  final String? filter;
  final int maxWakesPerDay;
  final String? quietStart;
  final String? quietEnd;
  final bool enabled;
  final String status;
  final String? lastError;
  final int? lastRunAt;
  final int? lastFiredAt;

  /// Next poll, as GET /wakes reports it; null for stream watches.
  final int? nextRunAt;
  final int firesLastDay;
  final String scriptPath;
  final int? createdAt;
  final int? updatedAt;

  AgentWatch.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        owner = j['owner'] as String? ?? '',
        name = j['name'] as String? ?? '',
        mode = _optText(j['mode']) ?? 'poll',
        intervalMinutes = (j['interval_minutes'] as num?)?.toInt() ?? 5,
        filter = _optText(j['filter']),
        maxWakesPerDay = (j['max_wakes_per_day'] as num?)?.toInt() ?? 48,
        quietStart = _optText(j['quiet_start']),
        quietEnd = _optText(j['quiet_end']),
        enabled = j['enabled'] is bool
            ? j['enabled'] as bool
            : (j['enabled'] is num ? j['enabled'] != 0 : true),
        status = _optText(j['status']) ?? 'idle',
        lastError = _optText(j['last_error']),
        lastRunAt = _optEpochSeconds(j['last_run_at']),
        lastFiredAt = _optEpochSeconds(j['last_fired_at']),
        nextRunAt = _optEpochSeconds(j['next_run_at']),
        firesLastDay = (j['fires_last_day'] as num?)?.toInt() ?? 0,
        scriptPath = j['script_path'] as String? ?? '',
        createdAt = _optEpochSeconds(j['created_at']),
        updatedAt = _optEpochSeconds(j['updated_at']);

  String get modeLabel => mode == 'stream'
      ? 'Listens all the time'
      : switch (intervalMinutes) {
          1 => 'Checks every minute',
          60 => 'Checks every hour',
          final m when m > 0 && m % 60 == 0 => 'Checks every ${m ~/ 60} hours',
          final m => 'Checks every $m minutes',
        };

  String get effectiveStatus => enabled ? status : 'paused';
}

class AgentWatchEvent {
  final String kind;
  final int? at;
  final String? excerpt;

  AgentWatchEvent.fromJson(Map<String, dynamic> j)
      : kind = j['kind'] as String? ?? '',
        at = _optEpochSeconds(j['at']),
        excerpt = _optText(j['excerpt']);
}
