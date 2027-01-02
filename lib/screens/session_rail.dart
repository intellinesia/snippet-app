import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../desk/desk_frame.dart' show DeskReaderSurface;
import '../desk/desk_lines.dart';
import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../desk/desk_tip.dart' show DeskTip;
import '../menu_widgets.dart' show appMenuNote, appMenuRow, showAppMenu;
import '../desk/desk_seam.dart';
import '../motion.dart' show TabShown;
import '../desk/desk_regions.dart';
import '../desk/panels/panel_parts.dart';
import '../desk/resize_band.dart';
import '../platform.dart' show kMobile;
import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../diff_counts.dart' show compactCount;
import '../models.dart';
import '../tool_activity.dart';
import 'artifact_viewer.dart' show artifactIcon;
import 'changes_panel.dart';
import 'file_changes.dart' show sessionChangeSteps;
import 'desk_memory.dart' show DeskMemoryView;
import 'file_tree_sidebar_panel.dart' show FileTreeSidebarPanel;
import 'lanes.dart' show openLaneView;
import '../mochi.dart' show AgentMochi;
import '../theme.dart';
import '../widgets.dart';
import 'processes.dart' show JobStops, confirmStopLane;
import 'pane_add_menu.dart' show showPaneAddMenu, PaneAddEntry;
import 'agent_wake_panel.dart' show AgentWakePanel;
import 'git.dart' show GitFileDiffView;
import 'turn_changes_page.dart';

part 'session_rail_pages.dart';

const String kSessionRailCollapsedPref = 'session_rail_collapsed';
const double kSessionRailWidth = 416;

/// Chat must keep at least this much room beside the rail.
const double kSessionRailMinChat = 480;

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

/// The panel in the chat's place, for windows too narrow to dock it.
final ValueNotifier<bool> sessionRailFloating = ValueNotifier<bool>(false);

/// What the panel's Files changed page shows: one turn's changes, and the
/// file opened from them, a level deeper.
final ValueNotifier<({Map<String, dynamic> event, TurnFileChange? file})?>
    sessionRailTurn = ValueNotifier(null);

/// Asks the open panel to show a page ('usage'); cleared once taken.
final ValueNotifier<String?> sessionRailPageRequest =
    ValueNotifier<String?>(null);

/// Gets focus back when Escape or Back closes a page opened by keyboard.
FocusNode? sessionRailOpener;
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
    this.onResumeMode,
    this.autoSettle,
    this.onAutoSettle,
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
    this.session,
    this.onOpenPullRequest,
  });

  /// The session as the list has it: its pull request and the lines it
  /// changed over its whole life, which Git's current status can't show.
  final SessionInfo? session;

  /// Opens the session's own pull request.
  final void Function(int number)? onOpenPullRequest;

  final DaemonClient client;
  final String sessionId;
  final HarnessState? state;
  final bool isLead;
  final String profileLabel;
  final String resumeMode;

  /// Shown in the chat's place (narrow window) instead of docked beside it.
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

  /// Sets how a cold session picks up its history: ask, lean or full.
  final ValueChanged<String>? onResumeMode;

  /// Null until the service has said.
  final bool? autoSettle;

  /// Completes false when it did not save.
  final Future<bool> Function(bool on)? onAutoSettle;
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

  /// The page was opened from Overview, so it lies one level under it.
  bool _under = false;

  /// The changed file open one level under Changes.
  ChangedFile? _file;

  /// Holds focus for the page, which says what its keys do.
  final _keys = FocusNode(debugLabel: 'session panel');
  bool _keysOn = false;
  final _changes = GlobalKey<ChangesPanelState>();
  int _laneFilter = 0;

  /// The last list of jobs the service gave, or null before the first one.
  List<Map<String, dynamic>>? _procs;
  bool _procsFailed = false;
  bool _gitFailed = false;

  void _set(VoidCallback f) {
    if (mounted) setState(f);
  }

  /// Checkpoint whose Rewind was tapped once and now asks to confirm.
  String? _armedRewind;

  /// The Auto-settle choice that did not save.
  bool? _settleFailed;

  @override
  void initState() {
    super.initState();
    loadSessionRailPref();
    _load();
    _keys.addListener(_onFocus);
    JobStops.instance.addListener(_onStops);
    sessionRailPageRequest.addListener(_onPageRequest);
    sessionRailTurn.addListener(_onTurn);
    _onPageRequest();
  }

  void _onTurn() => _set(() {});

  @override
  void dispose() {
    sessionRailPageRequest.removeListener(_onPageRequest);
    sessionRailTurn.removeListener(_onTurn);
    JobStops.instance.removeListener(_onStops);
    _keys.dispose();
    super.dispose();
  }

  void _onStops() => _set(() {});

  void _onFocus() {
    final on = _keys.hasPrimaryFocus;
    if (on != _keysOn) _set(() => _keysOn = on);
  }

  void _onPageRequest() {
    final p = sessionRailPageRequest.value;
    if (p == null) return;
    sessionRailPageRequest.value = null;
    _go(p == 'overview' ? null : p);
    _takeFocus();
  }

  @override
  void didUpdateWidget(SessionRail old) {
    super.didUpdateWidget(old);
    if (old.sessionId != widget.sessionId) {
      _lineCounts.clear();
      _git = null;
      _gitFailed = false;
      _procs = null;
      _procsFailed = false;
      _tasks = const [];
      _artifacts = const [];
      _file = null;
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
      _gitFailed = git == null;
      _procs = procs ?? _procs;
      _procsFailed = procs == null;
    });
    _countLines();
  }

  void _retryLive() {
    setState(() => _gitFailed = _procsFailed = false);
    _loadLive();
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
      _git = nextGit ?? _git;
      _gitFailed = nextGit == null;
      _countLines();
      _tasks = r[1] as List<TaskItem>? ?? _tasks;
      _procs = r[2] as List<Map<String, dynamic>>? ?? _procs;
      _procsFailed = r[2] == null;
      _artifacts = r[3] as List<ArtifactInfo>? ?? _artifacts;
    });
  }

  Future<void> _stopLane(LaneInfo lane) => confirmStopLane(
      context, widget.client,
      session: widget.sessionId, id: lane.id, name: lane.title);

  @override
  Widget build(BuildContext context) {
    if (widget.floating) return _inPlace();
    return ListenableBuilder(
      listenable: Listenable.merge([sessionRailCollapsed, sessionRailGeometry]),
      builder: (_, __) {
        final collapsed = sessionRailCollapsed.value;
        // The panel's width eases out to nothing while it fades and slides.
        final column = widget.columnWidth;
        final outer = column == null ? null : sessionRailOuterWidth(column);
        final pane = DeskRegion(DeskPlace.panel, child: _pane());
        final inner = outer == null
            ? pane
            : Stack(children: [
                Positioned.fill(child: pane),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: ResizeBand(
                    edge: Alignment.centerLeft,
                    color: Desk.focusRing,
                    onDrag: (dx) {
                      final w = (outer - dx).clamp(
                          kSessionRailMinOuter, column! - kSessionRailMinChat);
                      sessionRailWide.value = false;
                      sessionRailFraction.value = w / column;
                    },
                    onStart: () => setState(() => _resizing = true),
                    onEnd: () {
                      setState(() => _resizing = false);
                      saveSessionRailFraction();
                    },
                    onReset: () {
                      sessionRailFraction.value = null;
                      saveSessionRailFraction();
                    },
                  ),
                ),
              ]);
        // Its own card, the full height of the reader beside the chat's.
        final body = SizedBox(
          width: outer,
          child: _PanelSpot(child: SessionPanelCard(child: inner)),
        );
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

  Widget _inPlace() => BlockSemantics(
        child: DecoratedBox(
            decoration: BoxDecoration(
                color: AppColors.surface1,
                border: kMobile
                    ? null
                    : Border(left: BorderSide(color: Desk.panelEdge))),
            child: DeskRegion(DeskPlace.panel, child: _pane())),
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

/// Tells the reader where the open panel is, so it can cut a gap before it.
class _PanelSpot extends StatefulWidget {
  const _PanelSpot({required this.child});
  final Widget child;

  @override
  State<_PanelSpot> createState() => _PanelSpotState();
}

class _PanelSpotState extends State<_PanelSpot> {
  Rect? _told;

  void _tell() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return;
    final at = box.localToGlobal(Offset.zero) & box.size;
    if (at == _told) return;
    _told = at;
    DeskSeam.instance.panel.value = at;
    // It may still be sliding in: look again until it stops moving.
    WidgetsBinding.instance.addPostFrameCallback((_) => _tell());
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    final told = _told;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (told != null && DeskSeam.instance.panel.value == told) {
        DeskSeam.instance.panel.value = null;
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _tell());
    return widget.child;
  }
}

/// The side panel as a card of its own, from the reader's top to its bottom,
/// so the tab row stays over the chat's card. It floats in the overlay over
/// the room the chat leaves for it; a tab that is not on show keeps it hidden.
/// The side panel's own card, floating beside the chat's, drawn in the
/// window's overlay while its tab is on show.
@visibleForTesting
class SessionPanelCard extends StatefulWidget {
  const SessionPanelCard({super.key, required this.child});
  final Widget child;

  @override
  State<SessionPanelCard> createState() => _PanelCardState();
}

class _PanelCardState extends State<SessionPanelCard> {
  final _portal = OverlayPortalController();

  bool _shown = false;
  bool _shownNow() => _shown;

  @override
  Widget build(BuildContext context) {
    final seam = DeskSeam.instance;
    final shown = _shown = TabShown.of(context) &&
        TickerMode.valuesOf(context).enabled &&
        seam.stage.value != null &&
        Overlay.maybeOf(context) != null;
    if (!shown) {
      // Never hide the overlay in the middle of a build: Flutter refuses it.
      // It goes once the frame is done, if it still should.
      if (_portal.isShowing) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_portal.isShowing || _shownNow()) return;
          _portal.hide();
        });
      }
      return Padding(
          padding: const EdgeInsets.only(left: DeskReaderSurface.gap),
          child: widget.child);
    }
    if (!_portal.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _shown && !_portal.isShowing) _portal.show();
      });
    }
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => ListenableBuilder(
        listenable: Listenable.merge([seam.panel, seam.stage]),
        builder: (context, _) {
          final spot = seam.panel.value;
          final reader = seam.stage.value?.reader;
          if (spot == null || reader == null) return const SizedBox.shrink();
          return Positioned(
            left: spot.left + DeskReaderSurface.gap,
            top: reader.top,
            width: math.max(0, spot.width - DeskReaderSurface.gap),
            height: reader.height,
            child: DecoratedBox(
              key: const ValueKey('session-panel-card'),
              decoration: BoxDecoration(
                color: Desk.paneFill,
                borderRadius: BorderRadius.circular(DeskReaderSurface.radius),
                border: Border.all(color: Desk.readerRing),
              ),
              child: ClipRRect(
                borderRadius:
                    BorderRadius.circular(DeskReaderSurface.radius - 1),
                child: Material(
                    type: MaterialType.transparency, child: widget.child),
              ),
            ),
          );
        },
      ),
      child: const SizedBox.expand(),
    );
  }
}
