import '../mobile_kit.dart';
import 'package:flutter/material.dart';
import '../attention_state.dart' show phoneNeedsYou;
import 'package:flutter/services.dart';

import '../gesture_physics.dart';
import '../motion_routes.dart'
    show AppPageRoute, TapOrigin, backSwipeStays, growFrame;
import '../page_stack.dart';
import '../glass.dart' show GlassTopFrame, StatusInset;
import '../quiet.dart';
import '../theme.dart';
import 'shell_models.dart';
import 'new_menu.dart' show NewKind, phoneCreate;
import 'sidebar_mode.dart' show homeFirstTab;

/// Full-screen mobile shell layout with sliding sidebar and platform back handling.
class MobileShell extends StatefulWidget {
  final Widget? activeTabBody;
  final Widget sidebar;
  final bool hasActiveTab;
  final bool chatsOpen;
  final bool drilledDown;
  final MobileHome mobileHome;
  final VoidCallback onClearDrillDown;
  final ValueChanged<MobileHome> onMobileHome;
  final VoidCallback onCloseChats;
  final VoidCallback? onOpenChats;
  final bool? canPopRoute;
  final VoidCallback? onPopRoute;
  final bool missionPair;
  final VoidCallback? onSwipeToSessions;

  /// Shows the floating tab bar on the top-level places when set.
  final VoidCallback? onNew;
  final VoidCallback? onNewLong;

  /// The bar's create button: opens New with just the page's choices.
  final void Function(Set<NewKind> only)? onNewFor;

  /// Opens the Artifacts list (a pushed page) from the Artifacts tab.
  final VoidCallback? onArtifacts;

  const MobileShell({
    super.key,
    required this.activeTabBody,
    required this.sidebar,
    required this.hasActiveTab,
    required this.chatsOpen,
    required this.drilledDown,
    required this.mobileHome,
    required this.onClearDrillDown,
    required this.onMobileHome,
    required this.onCloseChats,
    this.onOpenChats,
    this.canPopRoute,
    this.onPopRoute,
    this.missionPair = false,
    this.onSwipeToSessions,
    this.onNew,
    this.onNewLong,
    this.onNewFor,
    this.onArtifacts,
  });

  @override
  State<MobileShell> createState() => _MobileShellState();
}

const _tabPlaces = [
  QuietPlace.agents,
  QuietPlace.sessions,
  QuietPlace.artifacts,
  QuietPlace.tasks,
];

class _MobileShellState extends State<MobileShell>
    with SingleTickerProviderStateMixin {
  // 0 = sessions list in front, 1 = the tab body in front. Dragged 1:1.
  late final AnimationController _v =
      AnimationController.unbounded(vsync: this, value: _chatsVisible ? 0 : 1)
        ..addListener(_onV);
  (bool, bool, bool) _vEnds = (false, false, false);
  late final Animation<double> _vUnit = _v.drive(_Unit());

  // Only the discrete states (offstage, tickers) rebuild; transforms follow _v.
  static (bool, bool, bool) _endsOf(double v) => (v == 0.0, v == 1.0, v > 0);

  void _onV() {
    final e = _endsOf(_v.value);
    if (e == _vEnds) return;
    if (e.$1 || e.$2) GlassTopFrame.reflow();
    setState(() => _vEnds = e);
  }

  double _base = 0;
  double _raw = 0;
  double? _commitVelocity;
  bool _opening = true;

  /// The row or card tapped to open the chat: the chat grows out of it and
  /// shrinks back into it. Null slides it in from the side.
  Rect? _origin;

  bool get _android => PlatformPageMotion.android && !widget.missionPair;

  bool get _chatsVisible => widget.chatsOpen || !widget.hasActiveTab;
  double get _exitX => widget.missionPair ? 1.0 : -1.0;

  @override
  void initState() {
    super.initState();
    phoneCreate.value = widget.onNewFor;
  }

  @override
  void didUpdateWidget(MobileShell old) {
    super.didUpdateWidget(old);
    if (old.onNewFor != widget.onNewFor) phoneCreate.value = widget.onNewFor;
    final was = old.chatsOpen || !old.hasActiveTab;
    if (was == _chatsVisible) return;
    final to = _chatsVisible ? 0.0 : 1.0;
    final velocity = _commitVelocity;
    _commitVelocity = null;
    final reduced = reduceMotion(context);
    _opening = to > _v.value;
    if (to == 1.0) {
      _origin = widget.missionPair ? null : TapOrigin.card();
    }
    if (_android && !reduced && velocity == null) {
      _v.animateTo(to,
          duration: PlatformPageMotion.duration, curve: Curves.linear);
    } else if (reduced) {
      _v.animateTo(to,
          duration: Motion.quick, curve: Curves.linear);
    } else {
      springTo(_v, to, velocity ?? 0,
          spring: AppPageRoute.pageSpring, epsilon: 0.001);
    }
  }

  @override
  void dispose() {
    if (phoneCreate.value == widget.onNewFor) phoneCreate.value = null;
    _v.dispose();
    super.dispose();
  }

  void _dragStart() {
    _v.stop();
    _base = _v.value;
    _raw = 0;
  }

  void _dragUpdate(double dx, double width) {
    _raw += dx / width * _exitX;
    var v = _base + _raw;
    if (v < 0) v = -rubberBand(-v, .35);
    if (v > 1) v = 1 + rubberBand(v - 1, .35);
    _v.value = v;
  }

  // On Android gesture navigation an edge swipe is also a system back; let
  // whichever lands first win so one swipe never navigates twice.
  DateTime? _swipeNavAt;
  DateTime? _systemBackAt;
  static bool _recent(DateTime? t) =>
      t != null &&
      DateTime.now().difference(t) < const Duration(milliseconds: 600);

  /// [onCommit] runs when the drag carries far or fast enough to switch.
  void _dragEnd(double velocityPx, double width, VoidCallback onCommit,
      {double? distanceThreshold,
      double? velocityThreshold,
      bool projected = false}) {
    final here = _chatsVisible ? 0.0 : 1.0;
    final toward = _chatsVisible ? 1.0 : 0.0;
    final vel = velocityPx / width * _exitX;
    final dir = toward - here;
    final moved = (_v.value - here) * dir;
    final vThresh = velocityThreshold ?? 600;
    final vAlong = vel * dir * width;
    final commit = projected
        ? !backSwipeStays(1 - moved, vAlong / width, width)
        : vAlong > -vThresh &&
            dragDismisses(
                distance: moved * width,
                velocity: vAlong,
                distanceThreshold: distanceThreshold ?? 80,
                velocityThreshold: vThresh);
    if (commit) {
      if (_recent(_systemBackAt)) {
        springTo(_v, _chatsVisible ? 0.0 : 1.0, vel,
            spring: AppPageRoute.pageSpring, epsilon: 0.001);
        return;
      }
      _swipeNavAt = DateTime.now();
      HapticFeedback.selectionClick();
      _commitVelocity = vel;
      onCommit();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_commitVelocity == null || !mounted) return;
        _commitVelocity = null;
        springTo(_v, here, vel,
            spring: AppPageRoute.pageSpring, epsilon: 0.001);
      });
    } else {
      springTo(_v, here, vel, spring: AppPageRoute.pageSpring, epsilon: 0.001);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeTabBody = widget.activeTabBody;
    final sidebar = widget.sidebar;
    final drilledDown = widget.drilledDown;
    final mobileHome = widget.mobileHome;
    final onClearDrillDown = widget.onClearDrillDown;
    final onMobileHome = widget.onMobileHome;
    final onCloseChats = widget.onCloseChats;
    final onOpenChats = widget.onOpenChats;
    final onPopRoute = widget.onPopRoute;
    final missionPair = widget.missionPair;
    final onSwipeToSessions = widget.onSwipeToSessions;
    final chatsVisible = _chatsVisible;
    final canPopRoute = widget.canPopRoute;
    final canPop = canPopRoute ??
        (!chatsVisible || drilledDown || !mobileHome.isSessionsHome);

    void handleBack() {
      final route = ModalRoute.of(context);
      if (route?.willHandlePopInternally ?? false) {
        Navigator.of(context).pop();
        return;
      }
      if (onPopRoute != null) {
        onPopRoute();
        return;
      }
      if (!chatsVisible) {
        if (onOpenChats != null) {
          onOpenChats();
        } else {
          onCloseChats();
        }
      } else if (drilledDown) {
        onClearDrillDown();
      } else if (!mobileHome.isSessionsHome) {
        onMobileHome(homeFirstTab());
      }
    }

    _vEnds = _endsOf(_v.value);
    final reduced = reduceMotion(context);
    final width = MediaQuery.sizeOf(context).width;
    final canSwipeBack =
        !chatsVisible && (onOpenChats != null || onPopRoute != null);
    final chatLayer = activeTabBody == null
        ? null
        : Positioned.fill(
            child: Offstage(
              offstage: !missionPair && chatsVisible && _v.value == 0.0,
              child: IgnorePointer(
                ignoring: chatsVisible,
                child: AnimatedBuilder(
                  animation: _v,
                  child: PageBackSwipe(
                    enabled: !missionPair && canSwipeBack && !_android,
                    onStart: _dragStart,
                    onUpdate: (f) => _dragUpdate(f * width, width),
                    onEnd: (v, w) =>
                        _dragEnd(v * w, w, handleBack, projected: true),
                    child: RepaintBoundary(
                      child: Material(
                        color: AppColors.bg,
                        child: TickerMode(
                          enabled: _v.value > 0,
                          child: StatusInset(
                              top: MediaQuery.paddingOf(context).top,
                              child: SafeArea(
                                bottom: false,
                                child: activeTabBody,
                              ),
                            ),
                        ),
                      ),
                    ),
                  ),
                  builder: (context, child) {
                    final vc = _v.value.clamp(0.0, 1.0);
                    Widget c = child!;
                    final from = _origin;
                    final grow = from != null && !reduced && !missionPair;
                    // One shape whether the chat grows from its row or
                    // slides in, so it is never rebuilt mid-way.
                    c = LayoutBuilder(
                        builder: (context, box) => growFrame(
                            vc,
                            from ?? Offset.zero & box.biggest,
                            box.biggest,
                            child,
                            active: grow));
                    if (grow) {
                      return FractionalTranslation(
                          translation: Offset.zero, child: c);
                    }
                    if (_android && !reduced) {
                      return PlatformPageMotion.page(vc, _opening, width, c);
                    }
                    if (reduced || missionPair) {
                      c = FadeTransition(opacity: _vUnit, child: c);
                    }
                    return FractionalTranslation(
                      translation: reduced
                          ? Offset.zero
                          : missionPair
                              ? Offset(-0.25 * (1 - vc), 0)
                              : Offset(1 - vc, 0),
                      child: c,
                    );
                  },
                ),
              ),
            ),
          );
    final sidebarLayer = Positioned.fill(
      child: Offstage(
        offstage: !chatsVisible && _v.value == 1.0,
        child: IgnorePointer(
          ignoring: !chatsVisible,
          child: AnimatedBuilder(
            animation: _v,
            builder: (context, child) {
              final v = _v.value.clamp(0.0, 1.0);
              // Under a chat growing out of its row, the list stays put and
              // dims; otherwise it parallaxes. Same shape either way.
              final grow = _origin != null && !reduced && !missionPair;
              return FractionalTranslation(
                translation: reduced || grow
                    ? Offset.zero
                    : missionPair
                        ? Offset(_exitX * _v.value, 0)
                        : Offset(-PhonePageStack.parallax * v, 0),
                child: Stack(fit: StackFit.expand, children: [
                  child!,
                  IgnorePointer(
                    child: ColoredBox(
                        color: Colors.black
                            .withValues(alpha: grow ? 0.32 * v : 0)),
                  ),
                ]),
              );
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: Material(
                    color: AppColors.bg,
                    child: TickerMode(
                      enabled: chatsVisible || _v.value < 1.0,
                      // Pages opened over home float their header frost up here.
                      child: StatusInset(
                        top: MediaQuery.paddingOf(context).top,
                        bottom: MediaQuery.paddingOf(context).bottom,
                        // Lists scroll under the floating bar and FAB;
                        // their own bottom padding clears the last row.
                        child: SafeArea(
                          bottom: false,
                          child: sidebar,
                        ),
                      ),
                    ),
                  ),
                ),
                if (!missionPair && !reduced && !_android)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: _v,
                        builder: (context, _) {
                          final vc = _v.value.clamp(0.0, 1.0);
                          return vc > 0
                              ? ColoredBox(
                                  color: Colors.black.withValues(
                                      alpha: PhonePageStack.dim * vc))
                              : const SizedBox.expand();
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final showBar = widget.onNew != null && chatsVisible && !drilledDown;
    final shell = Scaffold(
      backgroundColor: AppColors.bg,
      // The tab bar is a docked band: the body ends above it.
      bottomNavigationBar: showBar
          ? ValueListenableBuilder<int>(
              valueListenable: phoneNeedsYou,
              builder: (_, needs, __) => MkTabBar(
                    badges: {0: needs},
                    // Agents is Home on the phone: faces first, then the lists.
                    tabs: [
                      for (final p in _tabPlaces) MkTab(p.label, p.icon),
                    ],
                    selected: switch (mobileHome) {
                      MobileHome.home => 0,
                      MobileHome.agents => 0,
                      MobileHome.chats => 1,
                      MobileHome.artifacts => 2,
                      MobileHome.tasks => 3,
                    },
                    onSelect: (i) {
                      final p = _tabPlaces[i];
                      onMobileHome(switch (p) {
                        QuietPlace.sessions => MobileHome.chats,
                        QuietPlace.artifacts => MobileHome.artifacts,
                        QuietPlace.tasks => MobileHome.tasks,
                        _ => MobileHome.home,
                      });
                    },
                    onCompose: widget.onNew!,
                    onComposeLong: widget.onNewLong,
                    // Each tab's composer replaces the FAB (index family).
                    fab: false,
                  ))
          : null,
      body: Stack(children: [
        if (missionPair) ...[
          if (chatLayer != null) chatLayer,
          sidebarLayer,
        ] else ...[
          sidebarLayer,
          if (chatLayer != null) chatLayer,
        ],
        if (missionPair && canSwipeBack)
          Positioned(
            top: 0,
            bottom: 0,
            left: 0,
            width: 20,
            child: _EdgeSwipeBack(
              onStart: _dragStart,
              onDelta: (dx, w) => _dragUpdate(-dx * _exitX, w),
              onEnd: (v, w) => _dragEnd(
                -v * _exitX,
                w,
                handleBack,
                distanceThreshold: w / 3,
                velocityThreshold: w,
              ),
            ),
          ),
      ]),
    );

    // Mission opens only from the bottom bar; swiping back to Sessions stays.
    final swipe = !chatsVisible && missionPair ? onSwipeToSessions : null;
    void start() => _dragStart();
    void delta(double dx, double w) => _dragUpdate(dx, w);
    void end(double v, double w) => _dragEnd(v, w, swipe!);

    final body = swipe != null
        ? _PairSwipe(onStart: start, onDelta: delta, onEnd: end, child: shell)
        : shell;

    if (canPop) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || _recent(_swipeNavAt)) return;
          _systemBackAt = DateTime.now();
          handleBack();
        },
        child: body,
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _recent(_swipeNavAt)) return;
        _systemBackAt = DateTime.now();
        if (ModalRoute.of(context)?.willHandlePopInternally ?? false) {
          Navigator.of(context).pop();
          return;
        }
        SystemNavigator.pop();
      },
      child: body,
    );
  }
}

class _Unit extends Animatable<double> {
  @override
  double transform(double t) => t.clamp(0.0, 1.0);
}

typedef _DragEnd = void Function(double velocityPx, double width);

class _PairSwipe extends StatelessWidget {
  final VoidCallback onStart;
  final void Function(double dx, double width) onDelta;
  final _DragEnd onEnd;
  final Widget child;
  const _PairSwipe(
      {required this.onStart,
      required this.onDelta,
      required this.onEnd,
      required this.child});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => onStart(),
      onHorizontalDragUpdate: (d) => onDelta(d.delta.dx, width),
      onHorizontalDragEnd: (d) => onEnd(d.primaryVelocity ?? 0, width),
      onHorizontalDragCancel: () => onEnd(0, width),
      child: child,
    );
  }
}

class _EdgeSwipeBack extends StatelessWidget {
  final VoidCallback onStart;
  final void Function(double dx, double width) onDelta;
  final _DragEnd onEnd;
  const _EdgeSwipeBack(
      {required this.onStart, required this.onDelta, required this.onEnd});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => onStart(),
      onHorizontalDragUpdate: (d) => onDelta(d.delta.dx, width),
      onHorizontalDragEnd: (d) => onEnd(d.primaryVelocity ?? 0, width),
      onHorizontalDragCancel: () => onEnd(0, width),
    );
  }
}
