import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../desk/desk_faces.dart' show DeskArc;
import '../desk/panels/panel_parts.dart';
import '../desk/reader/reader_markdown.dart' show readerStrong;
import '../desk_tokens.dart';
import '../models.dart';
import '../tool_activity.dart';
import 'file_changes.dart' show sessionChangeSteps;
import 'desk_memory.dart' show DeskMemoryView;
import 'file_tree_sidebar_panel.dart' show FileTreeSidebarPanel;
import 'git_diff_sidebar_panel.dart' show GitDiffSidebarPanel;
import 'lanes.dart' show openLaneView;
import '../mochi.dart' show AgentMochi;
import '../theme.dart';
import '../widgets.dart';
import 'pane_add_menu.dart' show showPaneAddMenu, PaneAddEntry;
import 'agent_wake_panel.dart' show AgentWakePanel;

part 'session_rail_pages.dart';

const String kSessionRailCollapsedPref = 'session_rail_collapsed';
const double kSessionRailWidth = 336;

/// Window-bar right padding plus the gap after its last tool, so the panel's
/// right edge lines up with the toggle button above it.
double get kSessionRailEdgeInset => S.of(10) + S.s2;

/// Chat must keep at least this much room beside the rail.
const double kSessionRailMinChat = 520;

/// Narrowest docked panel, gutters included.
const double kSessionRailMinOuter = 300;

/// Narrowest session column that still shows the rail.
const double kSessionRailMinColumn = kSessionRailMinChat + kSessionRailMinOuter;

const String kSessionRailFractionPref = 'session_rail_fraction';

/// The docked panel's share of the session column once the user has dragged
/// it; until then the panel is [kSessionRailWidth] wide.
final ValueNotifier<double?> sessionRailFraction = ValueNotifier<double?>(null);

/// Docked panel width (gutters included) for a session column; the panel
/// and the strip above both use this so their dividers meet.
/// The panel's expand: as wide as the chat's minimum allows, not saved.
final ValueNotifier<bool> sessionRailWide = ValueNotifier<bool>(false);

/// Everything that changes the docked panel's width.
final Listenable sessionRailGeometry =
    Listenable.merge([sessionRailFraction, sessionRailWide]);

double sessionRailOuterWidth(double column) {
  final max = column - kSessionRailMinChat;
  final fraction = sessionRailFraction.value;
  final w = sessionRailWide.value
      ? max
      : fraction == null
          ? kSessionRailWidth
          : column * fraction;
  return (max < kSessionRailMinOuter
          ? kSessionRailMinOuter
          : w.clamp(kSessionRailMinOuter, max))
      .floorToDouble();
}

Future<void> saveSessionRailFraction() async {
  final p = await SharedPreferences.getInstance();
  final fraction = sessionRailFraction.value;
  if (fraction == null) {
    await p.remove(kSessionRailFractionPref);
  } else {
    await p.setDouble(kSessionRailFractionPref, fraction);
  }
}

// Closed by default; the chat header (XO-03) opens it.
final ValueNotifier<bool> sessionRailCollapsed = ValueNotifier<bool>(true);

/// The panel as a floating card, for windows too narrow to dock it.
final ValueNotifier<bool> sessionRailFloating = ValueNotifier<bool>(false);

/// Asks the open panel to show a page ('usage'); cleared once taken.
final ValueNotifier<String?> sessionRailPageRequest =
    ValueNotifier<String?>(null);
bool _railPrefLoaded = false;

Future<void> loadSessionRailPref() async {
  if (_railPrefLoaded) return;
  _railPrefLoaded = true;
  final p = await SharedPreferences.getInstance();
  // Every launch starts closed; opening the rail is an explicit, bounded
  // on-demand action rather than restored persistent chrome.
  sessionRailCollapsed.value = true;
  sessionRailFraction.value = p.getDouble(kSessionRailFractionPref);
}

Future<void> setSessionRailCollapsed(bool v) async {
  sessionRailCollapsed.value = v;
  final p = await SharedPreferences.getInstance();
  await p.setBool(kSessionRailCollapsedPref, v);
}

/// The desktop session panel: what the session is doing and its pages.
/// Reads live state the session already holds and fetches the few counts it
/// does not.
class SessionRail extends StatefulWidget {
  const SessionRail({
    super.key,
    required this.client,
    required this.sessionId,
    required this.state,
    required this.isLead,
    required this.profileLabel,
    required this.resumeMode,
    required this.onModel,
    required this.onWakes,
    required this.onCycleResume,
    this.floating = false,
    this.columnWidth,
    this.agentId,
    this.managerName,
    this.github,
    this.onChanges,
    this.onFiles,
    this.onOpenDiff,
    this.onOpenFile,
    this.onGit,
    this.onPullRequests,
    this.onLanes,
    this.onProcesses,
    this.onShell,
    this.onAutonomy,
    this.onCheckpoints,
    this.handOffPanel,
    this.onForkNow,
    this.onRewindNow,
    this.onCompactNow,
    this.onDeleteNow,
    this.onMemory,
    this.onOpenTask,
    this.onHandOff,
    this.onFork,
    this.onCompact,
    this.onDeliverables,
    this.onOpenArtifact,
    this.onAllWakes,
    this.onDelete,
    this.onAnswer,
    this.providers = const {},
    this.ownProfile,
    this.ownAgent,
    this.headerActions,
    this.headerChips,
  });

  final DaemonClient client;
  final String sessionId;
  final HarnessState? state;
  final bool isLead;
  final String profileLabel;
  final String resumeMode;

  /// Shown as a floating card (narrow window) instead of docked beside the chat.
  final bool floating;

  /// The session column's width, which sizes the docked panel.
  final double? columnWidth;

  /// Whose mascot heads the quiet Overview.
  final String? agentId;

  /// The managing agent's display name, for Participants.
  final String? managerName;
  final bool? github;
  final VoidCallback onModel;
  final VoidCallback onWakes;
  final VoidCallback onCycleResume;
  final VoidCallback? onChanges;
  final VoidCallback? onFiles;

  /// Opening one diff or file from the panel's in-column pages.
  final void Function(GitFile file)? onOpenDiff;
  final void Function(String path, String name)? onOpenFile;
  final VoidCallback? onGit;
  final VoidCallback? onPullRequests;
  final VoidCallback? onLanes;
  final VoidCallback? onProcesses;
  final VoidCallback? onShell;
  final VoidCallback? onAutonomy;
  final VoidCallback? onCheckpoints;

  /// Inline bodies for the action strip: each opens under the strip instead
  /// of a dialog. A null one falls back to its plain callback above.
  final Widget Function(VoidCallback close)? handOffPanel;
  final VoidCallback? onForkNow;
  final Future<void> Function(Checkpoint c)? onRewindNow;
  final VoidCallback? onCompactNow;
  final VoidCallback? onDeleteNow;
  final VoidCallback? onMemory;
  final void Function(String taskId)? onOpenTask;
  final VoidCallback? onHandOff;
  final VoidCallback? onFork;
  final VoidCallback? onCompact;
  final VoidCallback? onDeliverables;
  final void Function(String artifactId)? onOpenArtifact;
  final VoidCallback? onAllWakes;
  final VoidCallback? onDelete;

  /// Sends the answer to Lead's pending question.
  final void Function(String answer)? onAnswer;

  /// Profile name to provider, for the lane rows' marks.
  final Map<String, String> providers;
  final String? ownProfile;
  final String? ownAgent;

  /// Session actions (goal, terminal, more) shown beside the panel's title.
  final Widget? headerActions;

  /// Files and git chips shown under the panel's title.
  final Widget? headerChips;

  @override
  State<SessionRail> createState() => _SessionRailState();
}

class _SessionRailState extends State<SessionRail> {
  bool _resizing = false;

  GitStatus? _git;

  /// +/- per changed file, counted from each file's patch (the status
  /// endpoint carries none). Only the few the inspector lists.
  final Map<String, (int, int)> _lineCounts = {};

  Future<void> _countLines() async {
    final git = _git;
    if (git == null || !git.ok) return;
    final sessionId = widget.sessionId;
    for (final f in git.files.take(6)) {
      final key = '${f.path}|${f.staged}|${f.unstaged}';
      if (_lineCounts.containsKey(key)) continue;
      try {
        final patch = await widget.client.gitDiff(sessionId,
            file: f.path,
            staged: f.staged && !f.unstaged,
            untracked: f.untracked);
        var a = 0, r = 0;
        for (final l in patch.split('\n')) {
          if (l.startsWith('+') && !l.startsWith('+++')) a++;
          if (l.startsWith('-') && !l.startsWith('---')) r++;
        }
        if (!mounted ||
            widget.sessionId != sessionId ||
            !identical(_git, git)) {
          return;
        }
        setState(() => _lineCounts[key] = (a, r));
      } catch (_) {}
    }
  }

  List<TaskItem> _tasks = const [];
  List<ArtifactInfo> _artifacts = const [];
  int _gen = 0;
  int _liveGen = 0;
  bool _loading = true;
  bool _loadFailed = false;

  /// Desktop drill-in page (lanes, jobs, checkpoints, wakes, usage); null is the root.
  String? _page;

  /// Panel tabs opened from its +, kept in order after Overview.
  final List<String> _openTabs = [];
  int _laneFilter = 0;
  List<Map<String, dynamic>> _procs = const [];

  void _set(VoidCallback f) {
    if (mounted) setState(f);
  }

  /// Checkpoint whose Rewind was tapped once and now asks to confirm.
  String? _armedRewind;

  @override
  void initState() {
    super.initState();
    loadSessionRailPref();
    _load();
    sessionRailPageRequest.addListener(_onPageRequest);
    _onPageRequest();
  }

  @override
  void dispose() {
    sessionRailPageRequest.removeListener(_onPageRequest);
    super.dispose();
  }

  void _onPageRequest() {
    final p = sessionRailPageRequest.value;
    if (p == null) return;
    sessionRailPageRequest.value = null;
    _go(p == 'overview' ? null : p);
  }

  @override
  void didUpdateWidget(SessionRail old) {
    super.didUpdateWidget(old);
    if (old.sessionId != widget.sessionId) {
      _lineCounts.clear();
      _git = null;
      _procs = const [];
      _artifacts = const [];
      _load();
    } else if (old.state?.status != widget.state?.status) {
      // A turn changes only the worktree and processes; the rest is per session.
      _loadLive();
    }
  }

  Future<Object?> _try(Future<Object?> f) async {
    try {
      return await f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadLive() async {
    final gen = ++_liveGen;
    final c = widget.client;
    final id = widget.sessionId;
    final git = await _try(c.gitStatus(id)) as GitStatus?;
    if (!mounted || gen != _liveGen) return;
    final procs = await _try(c.bgList(id)) as List<Map<String, dynamic>>?;
    if (!mounted || gen != _liveGen) return;
    setState(() {
      // Counts derive from patch contents, not just the porcelain row identity.
      if (git != null && !identical(git, _git)) _lineCounts.clear();
      _git = git ?? _git;
      _procs = procs ?? _procs;
    });
    _countLines();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    ++_liveGen;
    if (mounted) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    final c = widget.client;
    final id = widget.sessionId;
    final r = await Future.wait<Object?>([
      _try(c.gitStatus(id)),
      _try(c.tasks(status: 'in_progress')),
      _try(c.bgList(id)),
      _try(c.artifacts(id)),
    ]);
    if (!mounted || gen != _gen) return;
    setState(() {
      _loading = false;
      _loadFailed =
          widget.state == null && r[0] == null && r[1] == null && r[2] == null;
      final nextGit = r[0] as GitStatus?;
      if (nextGit != null && !identical(nextGit, _git)) _lineCounts.clear();
      _git = nextGit;
      _countLines();
      _tasks = r[1] as List<TaskItem>? ?? const [];
      _procs = r[2] as List<Map<String, dynamic>>? ?? _procs;
      _artifacts = r[3] as List<ArtifactInfo>? ?? _artifacts;
    });
  }

  Future<void> _stopLane(String lane) async {
    try {
      await widget.client.cancelLane(widget.sessionId, lane);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (widget.floating) return _floatingCard();
    return ListenableBuilder(
      listenable: Listenable.merge([sessionRailCollapsed, sessionRailGeometry]),
      builder: (_, __) {
        final collapsed = sessionRailCollapsed.value;
        // The panel's width eases out to nothing while it fades and slides.
        final column = widget.columnWidth;
        final outer = column == null ? null : sessionRailOuterWidth(column);
        final open = Container(
          width: outer,
          decoration: BoxDecoration(
              color: AppColors.surface1,
              border: Border(left: BorderSide(color: AppColors.border))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _railTabs(() => setSessionRailCollapsed(true)),
              Expanded(child: _pageBody()),
            ],
          ),
        );
        final body = outer == null
            ? open
            : Stack(children: [
                open,
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 8,
                  child: _RailResizeHandle(
                    onDrag: (dx) {
                      final w = (outer - dx).clamp(
                          kSessionRailMinOuter, column! - kSessionRailMinChat);
                      sessionRailWide.value = false;
                      sessionRailFraction.value = w / column;
                    },
                    onDragging: (v) => setState(() => _resizing = v),
                    onReset: () {
                      sessionRailFraction.value = null;
                      saveSessionRailFraction();
                    },
                  ),
                ),
              ]);
        return ClipRect(
          child: AnimatedSize(
            // Near-instant while dragging; a zero duration relayouts mid-layout.
            duration: _resizing ? const Duration(milliseconds: 1) : Motion.open,
            curve: Motion.enter,
            alignment: Alignment.centerLeft,
            child: AnimatedSlide(
              duration: Motion.open,
              curve: Motion.enter,
              offset: collapsed ? const Offset(0.08, 0) : Offset.zero,
              child: AnimatedOpacity(
                duration: Motion.fast,
                opacity: collapsed ? 0 : 1,
                child: collapsed
                    ? const SizedBox(width: 0, height: double.infinity)
                    : body,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _floatingCard() => Container(
        width: kSessionRailWidth,
        constraints: const BoxConstraints(maxHeight: 640),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
          boxShadow: overlayShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _railTabs(() => sessionRailFloating.value = false),
            Flexible(child: _pageBody()),
          ],
        ),
      );

  double? _contextPct(HarnessState? s) => s != null &&
          s.contextWindow > 0 &&
          s.lastPromptTokens > 0
      ? (s.lastPromptTokens / s.contextWindow * 100).clamp(0, 100).toDouble()
      : null;

  /// The lane's agent when it runs as another one, else its provider.
  Widget _laneMark(LaneInfo l) {
    final agent = (l.agent ?? '').trim();
    if (agent.isNotEmpty && agent != widget.ownAgent) {
      return AgentMochi(agent, size: 18);
    }
    final provider =
        widget.providers[l.profile] ?? widget.providers[widget.ownProfile];
    if (provider != null) return ProviderLogo(provider, size: 16);
    return AgentMochi(widget.ownAgent ?? 'snippet', size: 18);
  }
}

/// Drag strip on the docked panel's divider; double-click restores its width.
class _RailResizeHandle extends StatefulWidget {
  const _RailResizeHandle(
      {required this.onDrag, required this.onDragging, required this.onReset});
  final ValueChanged<double> onDrag;
  final ValueChanged<bool> onDragging;
  final VoidCallback onReset;

  @override
  State<_RailResizeHandle> createState() => _RailResizeHandleState();
}

class _RailResizeHandleState extends State<_RailResizeHandle> {
  bool _hover = false;
  bool _drag = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onReset,
        onHorizontalDragStart: (_) {
          setState(() => _drag = true);
          widget.onDragging(true);
        },
        onHorizontalDragUpdate: (d) => widget.onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) {
          setState(() => _drag = false);
          widget.onDragging(false);
          saveSessionRailFraction();
        },
        child: Align(
          alignment: Alignment.centerLeft,
          child: AnimatedContainer(
            duration: Motion.quick,
            width: 2,
            color: _hover || _drag ? AppColors.border2 : Colors.transparent,
          ),
        ),
      ),
    );
  }
}
