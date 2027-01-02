import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../desk/desk_regions.dart';
import '../desk/escape_closes.dart';
import '../desk/reader/reader_header.dart';
import '../platform.dart';
import '../desk_tokens.dart';
import '../memory_budget.dart' show scheduleMemoryRelief;
import '../theme.dart';
import '../widgets.dart' show SidePaneHead;
import '../models.dart' show LimitStop;
import 'shell_models.dart';
import 'shell_nav.dart' show kPaneSplitHandleWidth;
import 'shell_pane_view.dart';
import '../motion.dart';
import 'session_rail.dart'
    show
        kSessionRailMinOuter,
        sessionRailCollapsed,
        sessionRailGeometry;

/// The chat's least width beside a tab opened next to it.
const double _minChat = 520;

/// How long a desktop tab can sit unseen before it lets go of its body.
const Duration kTabIdleUnload = Duration(minutes: 10);

/// Inside the reader: the tab strip over the chat and its side pane, with
/// drag-and-drop between the two.
class ShellSplitView extends StatefulWidget {
  const ShellSplitView({
    super.key,
    this.strip,
    required this.paneWidth,
    required this.leftCollapsed,
    required this.rightCollapsed,
    required this.leftTabs,
    required this.rightTabs,
    required this.readouts,
    required this.activeKey,
    required this.focusedPane,
    required this.statusForTab,
    this.limitForTab,
    required this.canCloseTab,
    required this.tabBodyBuilder,
    required this.readoutBodyBuilder,
    required this.fallbackBuilder,
    this.rightPanel,
    this.panelHostsReadouts = false,
    this.hideRight = false,
    required this.onPaneResize,
    required this.onExpandPane,
    required this.onMoveTab,
    required this.onMoveReadout,
    required this.onActivateTab,
    required this.onActivateReadout,
    required this.onDismissTab,
    required this.onCloseReadout,
    this.onHidePanel,
    this.onFocusPane,
    this.hostFor,
    this.hostInset,
  });

  /// The window tabs, over both panes, given the drag callbacks.
  final Widget Function(
      VoidCallback onDragStarted, void Function(DraggableDetails) onDragEnd)? strip;
  final double paneWidth;
  final bool leftCollapsed;
  final bool rightCollapsed;
  final List<ShellTab> leftTabs;
  final List<ShellTab> rightTabs;
  final List<RightTab> readouts;
  final Map<ShellPane, String> activeKey;
  final ShellPane focusedPane;
  final String? Function(ShellTab tab) statusForTab;
  final LimitStop? Function(ShellTab)? limitForTab;
  final bool Function(ShellTab tab) canCloseTab;
  final Widget Function(ShellTab tab, bool primary, bool visible)
      tabBodyBuilder;
  final Widget Function(RightTab readout) readoutBodyBuilder;
  final Widget Function(ShellPane pane) fallbackBuilder;
  final Widget? rightPanel;
  final bool panelHostsReadouts;
  final bool hideRight;
  final ValueChanged<double> onPaneResize;
  final ValueChanged<ShellPane> onExpandPane;
  final void Function(ShellPane pane, ShellTab tab) onMoveTab;
  final void Function(ShellPane pane, RightTab readout) onMoveReadout;
  final void Function(ShellPane pane, ShellTab tab) onActivateTab;
  final void Function(ShellPane pane, RightTab readout) onActivateReadout;
  final void Function(ShellPane pane, ShellTab tab) onDismissTab;
  final ValueChanged<RightTab> onCloseReadout;

  /// Hides [rightPanel].
  final VoidCallback? onHidePanel;
  final ValueChanged<ShellPane>? onFocusPane;

  /// Desktop: the session tab kept showing under an inner tab, so its panel stays.
  final ShellTab? Function(ShellTab tab)? hostFor;

  /// Width of the host's panel at a pane width; the inner tab stops at its edge.
  final double Function(ShellTab host, double width)? hostInset;

  @override
  State<ShellSplitView> createState() => _ShellSplitViewState();
}

class _ShellSplitViewState extends State<ShellSplitView>
    with SingleTickerProviderStateMixin {
  // Reveals the right pane; it stays mounted while sliding shut.
  late final AnimationController _reveal =
      AnimationController(vsync: this, duration: Motion.base);
  late final CurvedAnimation _revealCurve = CurvedAnimation(
      parent: _reveal, curve: Motion.enter, reverseCurve: Motion.reverse);
  bool _revealInit = false;
  Widget? _lastRight;

  @override
  void didUpdateWidget(ShellSplitView old) {
    super.didUpdateWidget(old);
    final open = {
      for (final t in widget.leftTabs) t.key,
      for (final t in widget.rightTabs) t.key,
    };
    _shownTabs.retainWhere(open.contains);
    _lastSeen.removeWhere((k, _) => !open.contains(k));
    _builtTabs.removeWhere((k, _) => !open.contains(k));
  }

  @override
  void dispose() {
    _unloadTimer?.cancel();
    _revealCurve.dispose();
    _reveal.dispose();
    super.dispose();
  }

  Widget _rightReveal(bool show, Widget Function() build) {
    if (!_revealInit) {
      _revealInit = true;
      _reveal.value = show ? 1 : 0;
    }
    if (show) {
      _lastRight = build();
      if (_reveal.status != AnimationStatus.completed &&
          _reveal.status != AnimationStatus.forward) {
        _reveal.duration = Motion.base;
        _reveal.forward();
      }
    } else if (_reveal.value > 0 && _reveal.status != AnimationStatus.reverse) {
      _reveal.reverseDuration = Motion.close;
      _reveal.reverse().whenComplete(() {
        if (mounted && _reveal.value == 0) setState(() => _lastRight = null);
      });
    }
    final child = _lastRight;
    if (child == null || (!show && _reveal.value == 0)) {
      return const SizedBox.shrink();
    }
    if (reduceMotion(context)) return show ? child : const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _revealCurve,
      builder: (_, c) => ClipRect(
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: _revealCurve.value,
          child: Opacity(opacity: _revealCurve.value.clamp(0.0, 1.0), child: c),
        ),
      ),
      child: child,
    );
  }

  final _filesTab = RightTab.panel(RightPanel.files);

  /// Tabs whose body is built. A tab restored at startup builds its body only
  /// when first shown, so a long strip of saved tabs does not load every
  /// transcript into memory before anyone looks at it.
  final Set<String> _shownTabs = {};

  /// When each built tab was last on screen. A tab left unseen for
  /// [kTabIdleUnload] gives up its body and builds it again when shown; the
  /// Lead, terminals and unsent new-session drafts always stay.
  final Map<String, DateTime> _lastSeen = {};
  final Map<String, ShellTab> _builtTabs = {};
  final Map<ShellPane, Set<String>> _paneVisible = {};
  Timer? _unloadTimer;

  static bool _keepsBody(ShellTab t) => t.isLead || t.isTerminal || t.isDraft;

  void _unloadIdleTabs() {
    if (!mounted) return;
    final now = clock.now();
    final visible = {for (final keys in _paneVisible.values) ...keys};
    final idle = [
      for (final key in _shownTabs)
        if (!visible.contains(key) &&
            !(_builtTabs[key] != null && _keepsBody(_builtTabs[key]!)) &&
            now.difference(_lastSeen[key] ?? now) >= kTabIdleUnload)
          key
    ];
    if (idle.isEmpty) return;
    setState(() {
      _shownTabs.removeAll(idle);
      for (final key in idle) {
        _lastSeen.remove(key);
        _builtTabs.remove(key);
      }
    });
    scheduleMemoryRelief();
  }

  @override
  void initState() {
    super.initState();
    _unloadTimer =
        Timer.periodic(const Duration(minutes: 1), (_) => _unloadIdleTabs());
  }

  ShellPane? _dragOverPane;
  bool _dragActive = false;

  void _endDrag(DraggableDetails _) {
    if (!_dragActive && _dragOverPane == null) return;
    setState(() {
      _dragActive = false;
      _dragOverPane = null;
    });
  }

  ShellPane? _dragOriginOf(Object? data) {
    if (data is ShellTab) return data.pane;
    if (data is RightTab) return data.pane;
    return null;
  }

  Widget _dropOn(ShellPane p, Widget child) => DragTarget<Object>(
        onWillAcceptWithDetails: (d) => _dragOriginOf(d.data) != p,
        onAcceptWithDetails: (d) {
          setState(() => _dragOverPane = null);
          final data = d.data;
          if (data is ShellTab) {
            widget.onMoveTab(p, data);
          } else if (data is RightTab) {
            widget.onMoveReadout(p, data);
          }
        },
        onLeave: (_) {
          if (_dragOverPane == p) setState(() => _dragOverPane = null);
        },
        onMove: (d) {
          if (_dragOriginOf(d.data) != p && _dragOverPane != p) {
            setState(() => _dragOverPane = p);
          }
        },
        builder: (_, __, ___) => child,
      );

  Widget _paneView(ShellPane p, {bool roundRight = false}) {
    final list = p == ShellPane.left ? widget.leftTabs : widget.rightTabs;
    final pinned = p == ShellPane.right && widget.rightPanel != null;
    final hosted = pinned && widget.panelHostsReadouts;
    final readouts = [
      if (pinned) _filesTab,
      if (!hosted)
        for (final r in widget.readouts)
          if (r.pane == p) r
    ];
    var key = widget.activeKey[p];
    if (hosted && !list.any((t) => t.key == key)) key = _filesTab.key;

    final selectedTab = list.where((t) => t.key == key).firstOrNull;
    RightTab? selectedReadout;
    for (final r in readouts) {
      if (r.key == key) selectedReadout = r;
    }
    final shownTab = selectedTab ??
        (selectedReadout == null && list.isNotEmpty ? list.first : null);
    final shownReadout = selectedReadout ??
        (shownTab == null && readouts.isNotEmpty ? readouts.first : null);

    Widget content;
    _paneVisible[p] = {if (shownTab != null) shownTab.key};
    if (list.isEmpty && readouts.isEmpty) {
      content = widget.fallbackBuilder(p);
    } else {
      final host = shownTab == null ? null : widget.hostFor?.call(shownTab);
      if (host != null) _paneVisible[p]!.add(host.key);
      Widget body(ShellTab t) {
        final hosted = host != null && t == shownTab;
        final visible = t == shownTab || t == host;
        if (visible) {
          _shownTabs.add(t.key);
          _lastSeen[t.key] = clock.now();
        }
        if (_shownTabs.contains(t.key)) _builtTabs[t.key] = t;
        final b = Offstage(
          offstage: !visible,
          child: TabEnter(
            active: visible,
            child: _shownTabs.contains(t.key)
                ? widget.tabBodyBuilder(
                    t,
                    t == shownTab && widget.focusedPane == p,
                    visible,
                  )
                : const SizedBox.shrink(),
          ),
        );
        // Same tree shape hosted or not, so a tab keeps its state.
        return ListenableBuilder(
          key: ValueKey('tab-${t.key}'),
          listenable:
              Listenable.merge([sessionRailCollapsed, sessionRailGeometry]),
          builder: (_, __) => LayoutBuilder(
            builder: (_, box) => Padding(
              padding: EdgeInsets.only(
                  right: hosted
                      ? widget.hostInset?.call(host, box.maxWidth) ?? 0
                      : 0),
              child: ColoredBox(
                  color: hosted ? AppColors.panelBg : Colors.transparent,
                  child: b),
            ),
          ),
        );
      }

      content = Stack(children: [
        // The host paints first so the inner tab sits over its chat column.
        if (host != null && list.contains(host)) body(host),
        for (final t in list)
          if (t != host) body(t),
        for (final readout in readouts)
          Offstage(
            key: ValueKey(readout.key),
            offstage: readout != shownReadout,
            child: TabEnter(
              active: readout == shownReadout,
              child: readout == _filesTab
                  ? widget.rightPanel!
                  : widget.readoutBodyBuilder(readout),
            ),
          ),
      ]);
    }

    // A panel alone in the side pane has no strip, so it gets a header.
    final alone = !kMobile &&
        p == ShellPane.right &&
        list.length + readouts.length == 1 &&
        shownReadout != _filesTab;
    final head = !alone
        ? ''
        : (shownReadout?.label ?? shownTab?.readout?.label ?? shownTab!.title);
    void dismiss() => shownTab != null
        ? widget.onDismissTab(p, shownTab)
        : widget.onCloseReadout(shownReadout!);
    if (!kMobile && p == ShellPane.right) {
      content = SidePaneHead(title: head, child: content);
    }
    // The left pane's tabs are in the window strip, so its header can join it.
    if (!kMobile && p == ShellPane.left) content = ReaderInStrip(child: content);

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => widget.onFocusPane?.call(p),
      child: PaneSurface(
        pane: p,
        roundRight: roundRight,
        droppable: _dragOverPane == p,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The left pane's tabs are in the window strip.
            if (p == ShellPane.right &&
                list.length + readouts.length > 1 &&
                (list.isNotEmpty || readouts.any((r) => r != _filesTab)))
              PaneStrip(
                pane: p,
                tabs: list,
                readouts: readouts,
                activeKey: shownTab?.key ?? shownReadout?.key,
                statusForTab: widget.statusForTab,
                limitForTab: widget.limitForTab,
                canDismissTab: (t) => widget.canCloseTab(t) || t.isTerminal,
                onActivateTab: (t) => widget.onActivateTab(p, t),
                onDismissTab: (t) => widget.onDismissTab(p, t),
                onActivateReadout: (r) => widget.onActivateReadout(p, r),
                onCloseReadout: widget.onCloseReadout,
                onDragStarted: () => setState(() => _dragActive = true),
                onDragEnd: _endDrag,
              ),
            if (alone)
              ReaderHeader(title: head, actions: [
                ReaderIconButton('x', tooltip: 'Close', onTap: dismiss),
              ]),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  void _closeRight() {
    if (widget.rightPanel != null) return widget.onHidePanel?.call();
    for (final t in [...widget.rightTabs]) {
      if (widget.canCloseTab(t)) widget.onDismissTab(ShellPane.right, t);
    }
    for (final r in [...widget.readouts]) {
      if (r.pane == ShellPane.right) widget.onCloseReadout(r);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final showRight = !widget.hideRight &&
        (_dragActive ||
            widget.rightPanel != null ||
            (!widget.rightCollapsed &&
                (widget.rightTabs.isNotEmpty ||
                    (!widget.panelHostsReadouts &&
                        widget.readouts
                            .any((r) => r.pane == ShellPane.right)))));
    final showLeft = !(widget.leftCollapsed && widget.leftTabs.isNotEmpty);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.strip != null)
        widget.strip!(() => setState(() => _dragActive = true), _endDrag),
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          final floating = box.maxWidth < _minChat + kSessionRailMinOuter;
          final maxPane = math.max(
              kSessionRailMinOuter,
              floating
                  ? box.maxWidth - 48
                  : box.maxWidth - _minChat - kPaneSplitHandleWidth);
          final right = _rightReveal(
              showRight,
              () => PaneResizeHandle(
                    onResize: widget.onPaneResize,
                    child: SizedBox(
                      width: widget.paneWidth
                          .clamp(kSessionRailMinOuter, maxPane)
                          .toDouble(),
                      child: CallbackShortcuts(
                        bindings: {
                          if (!kMobile)
                            const SingleActivator(LogicalKeyboardKey.escape):
                                _closeRight,
                        },
                        // Without this the panel reads out as one button.
                        child: Semantics(
                          container: true,
                          explicitChildNodes: true,
                          child: DeskRegion(DeskPlace.panel,
                              child: _dropOn(
                                  ShellPane.right,
                                  _paneView(ShellPane.right,
                                      roundRight: true))),
                        ),
                      ),
                    ),
                  ));
          final left = showLeft
              ? _dropOn(ShellPane.left,
                  _paneView(ShellPane.left, roundRight: !showRight))
              : CollapsedPaneStub(
                  pane: ShellPane.left,
                  onExpand: () => widget.onExpandPane(ShellPane.left));
          // One tree for both, so the chat keeps its state across widths.
          return EscapeCloses(
            active: () => !kMobile && floating && showRight,
            onClose: _closeRight,
            child: Stack(children: [
              Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: left),
                if (!floating) right,
              ]),
              if (floating)
                Positioned(
                  top: 0,
                  right: 0,
                  bottom: 0,
                  child: DecoratedBox(
                    key: const ValueKey('shell-floating-panel'),
                    decoration: BoxDecoration(
                        color: AppColors.panelFill,
                        boxShadow: showRight ? Desk.readerShadow : const []),
                    child: right,
                  ),
                ),
            ]),
          );
        }),
      ),
    ]);
  }
}
