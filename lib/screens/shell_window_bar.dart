import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../desk/desk_faces.dart' show DeskFaces, DeskWorkingDot;
import '../desk/desk_rail.dart' show deskFocusRing;
import '../desk/desk_tip.dart';
import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../mochi.dart';

import '../platform.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';
import '../models.dart' show LimitStop;
import '../desk/desk_rows.dart' show deskLimitText;
import 'shell_models.dart';
import '../tap_detector.dart';

/// Top-level workspace tab chip that appears when dragging a tab.
class TabDragFeedback extends StatelessWidget {
  final ShellTab tab;

  const TabDragFeedback({super.key, required this.tab});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        height: 30,
        padding: EdgeInsets.symmetric(horizontal: S.of(10)),
        decoration: BoxDecoration(
          color: AppColors.surface3,
          borderRadius: BorderRadius.circular(R.md),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(tabIconKind(tab), size: 13, color: AppColors.accent),
          SizedBox(width: S.of(7)),
          Text(
            tab.title.isEmpty ? '(untitled)' : tab.title,
            style: sans(13, color: AppColors.fg1),
          ),
        ]),
      ),
    );
  }
}

/// What a tab is called.
String tabName(ShellTab t) => t.isLead
    ? 'Lead'
    : t.title.isEmpty
        ? '(untitled)'
        : t.title;

/// The one thing a tab says beside its name.
enum TabMark {
  none(null),
  needsYou('Needs you'),
  failed('Failed'),
  limited('Stopped at a usage limit'),
  working('Working'),
  unread('Unread');

  const TabMark(this.words);
  final String? words;
}

TabMark tabMark(String? status,
    {bool unread = false, bool asks = false, LimitStop? limit}) {
  if (asks || status == 'waiting_for_input' || status == 'in_review') {
    return TabMark.needsYou;
  }
  if (limit != null) return TabMark.limited;
  if (status == 'failed' || status == 'error') return TabMark.failed;
  if (status == 'running') return TabMark.working;
  return unread ? TabMark.unread : TabMark.none;
}

/// A group tab's faces stand side by side, wider than one face.
const _groupFaceWidth = 24.0;

/// A top-level workspace tab: one mark, its name, and Close while it is in
/// front or has the keyboard.
class TopWorkspaceTabChip extends StatefulWidget {
  final ShellTab tab;
  final bool isActive;
  final String? status;
  final LimitStop? limit;
  final bool canClose;
  final VoidCallback onTap;
  final VoidCallback? onClose;
  final GlobalKey? chipKey;
  final String? provider;
  final String? agentId;
  final String? folder;
  final bool unread;
  final int attentionCount;

  /// Desktop right-click: the menu opens at this screen point.
  final void Function(Offset point)? onContextMenu;

  /// Width of a regular tab; Lead is always its compact form.
  final double width;

  const TopWorkspaceTabChip({
    super.key,
    required this.tab,
    required this.isActive,
    required this.status,
    this.limit,
    required this.canClose,
    required this.onTap,
    this.onClose,
    this.chipKey,
    this.provider,
    this.agentId,
    this.folder,
    this.unread = false,
    this.attentionCount = 0,
    this.width = 168,
    this.onContextMenu,
  });

  @override
  State<TopWorkspaceTabChip> createState() => _TopWorkspaceTabChipState();
}

/// Whether a tab shows something before its name: a mark that says what is
/// happening, or else what kind of tab it is. A session with nothing to say
/// is its name alone.
bool tabShowsLead(ShellTab t, TabMark mark) =>
    mark != TabMark.none ||
    !(t.isSessionChat && !(t.sessionId ?? '').startsWith('inbox-'));

class _TopWorkspaceTabChipState extends State<TopWorkspaceTabChip>
    with KeyFocusMark, KeyFocusRing {
  bool _hover = false;

  String get _label => tabName(widget.tab);

  Widget _icon() {
    final t = widget.tab;
    final active = widget.isActive;
    final color = kMobile
        ? (active ? AppColors.fg1 : AppColors.fg3)
        : active
            ? PaneRow.labelOn
            : Color.lerp(AppColors.fg3, AppColors.fg3, 0.2)!;
    final groupIds = tabGroupAgentIds(t);
    final hasProvider =
        widget.provider != null && providerLogoAsset(widget.provider) != null;
    final glyphSize = kMobile ? 12.0 : PaneRow.icon;
    if (t.isLead) return AgentMochi('lead', size: 16);
    if (t.isPrs || t.isBoard) {
      return AppIcon(tabIconKind(t), size: glyphSize, color: color);
    }
    if (groupIds != null) {
      return DeskFaces(
          ids: groupIds,
          group: true,
          size: 16,
          groupFace: 12,
          groupSize: const Size(_groupFaceWidth, 22));
    }
    if (widget.agentId != null && widget.agentId!.isNotEmpty) {
      return ClipRRect(
          borderRadius: BorderRadius.circular(R.of(3)),
          child: AgentMochi(widget.agentId!, size: 14));
    }
    if (hasProvider) return ProviderLogo(widget.provider, size: glyphSize);
    return AppIcon(tabIconKind(t), size: glyphSize, color: color);
  }

  /// Its mark, or else what kind of tab it is. A session with nothing to say
  /// is its name alone.
  Widget? _lead(TabMark mark) => switch (mark) {
        TabMark.needsYou => AppIcon('hand', size: 14, color: AppColors.run),
        TabMark.failed =>
          AppIcon('alert-circle', size: 14, color: AppColors.danger),
        TabMark.limited => AppIcon('timer', size: 14, color: AppColors.run),
        TabMark.working => DeskWorkingDot(color: Desk.badgeIcon),
        TabMark.unread => SizedBox.square(
            dimension: 8,
            child: DecoratedBox(
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Desk.badgeIcon, width: 1.5)))),
        // An agent's own chat still shows whose it is.
        TabMark.none => tabShowsLead(widget.tab, mark) ? _icon() : null,
      };

  @override
  Widget build(BuildContext context) {
    final t = widget.tab;
    final active = widget.isActive;
    final mark = tabMark(widget.status,
        limit: widget.limit,
        unread: widget.unread,
        asks: widget.tab.isLead && widget.attentionCount > 0);
    final limitText =
        mark == TabMark.limited ? deskLimitText(widget.limit!) : null;
    final lead = _lead(mark);
    final group = tabGroupAgentIds(t);
    final closable = widget.canClose && widget.onClose != null;
    // Every tab keeps the same room after its name for its close, so the
    // gaps between names are even; the close shows there on the tab in
    // front, under the pointer and with the keyboard, and nothing moves.
    final showClose = closable && (active || _hover || keyFocus);
    final folder = widget.folder?.trim();
    final tip = folder != null && folder.isNotEmpty && !t.isLead
        ? '$_label\n$folder'
        : _label;

    Widget close() => Semantics(
          container: true,
          child: IconName(
            'Close $_label',
            child: TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: showClose ? widget.onClose : null,
              child: SizedBox(
                width: scaledChrome(context, 28),
                height: double.infinity,
                child: Center(
                  child: AppIcon('x', size: 12, color: AppColors.fg2),
                ),
              ),
            ),
          ),
        );

    final chip = FocusableActionDetector(
      onFocusChange: focusChanged,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap();
          return null;
        }),
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTapUp: widget.onContextMenu == null
              ? null
              : (d) => widget.onContextMenu!(d.globalPosition),
          child: Semantics(
            button: true,
            selected: active,
            label: [
              _label,
              if (group != null) 'Group, ${group.length + 1} members',
              if ((limitText ?? mark.words) case final said?) said,
            ].join(', '),
            child: SizedBox(
              key: widget.chipKey,
              height: scaledChrome(context, 30),
              width: widget.width,
              // Pill: the active tab is a filled plate, others are bare text.
              child: Center(
                child: Container(
                  height: scaledChrome(context, 28),
                  decoration: BoxDecoration(
                    color: active
                        ? PaneRow.tabPlate
                        : (_hover || keyFocus)
                            ? AppColors.hoverPlate
                            : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  foregroundDecoration: deskFocusRing(keyRing, 8),
                  padding: const EdgeInsets.only(left: 10),
                  child: Row(children: [
                    if (lead != null) ...[
                      SizedBox(
                          width: scaledChrome(
                              context, group == null ? 16 : _groupFaceWidth),
                          child: Center(child: lead)),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: ExcludeSemantics(
                        child: Text(
                          _label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          softWrap: false,
                          style: sans(13,
                              weight: active ? W.label : W.body,
                              color: active ? AppColors.fg1 : AppColors.fg2),
                        ),
                      ),
                    ),
                    if (closable)
                      Opacity(opacity: showClose ? 1 : 0, child: close())
                    else
                      const SizedBox(width: 10),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Tooltip(
      message: limitText == null ? tip : '$tip\n$limitText',
      waitDuration: const Duration(milliseconds: 600),
      child: closable
          ? Listener(
              onPointerDown: (e) {
                if ((e.buttons & kMiddleMouseButton) != 0) widget.onClose!();
              },
              child: chip,
            )
          : chip,
    );
  }
}

/// Strip of top-level workspace tabs. It scrolls once their names cannot get
/// shorter, keeps the active tab in view and lists every tab in a menu.
class MainTabsStrip extends StatefulWidget {
  final ScrollController? controller;
  final List<ShellTab> tabs;
  final ShellTab? activeTab;
  final String? Function(ShellTab) statusForTab;
  final LimitStop? Function(ShellTab)? limitForTab;
  final bool Function(ShellTab) canCloseTab;
  final void Function(ShellTab) onActivateTab;
  final void Function(ShellTab) onCloseTab;
  final VoidCallback onNewSession;
  final GlobalKey Function(String key) chipKeyFor;
  final String? Function(ShellTab)? providerFor;
  final String? Function(ShellTab)? agentFor;
  final String? Function(ShellTab)? folderFor;
  final bool Function(ShellTab)? unreadFor;
  final int mcAttentionCount;
  final VoidCallback? onCloseOthers;
  final VoidCallback? onCloseAll;

  /// Tabs that can be dragged to the other pane.
  final bool Function(ShellTab)? draggable;
  final VoidCallback? onDragStarted;
  final void Function(DraggableDetails)? onDragEnd;

  const MainTabsStrip({
    super.key,
    this.controller,
    required this.tabs,
    required this.activeTab,
    required this.statusForTab,
    this.limitForTab,
    required this.canCloseTab,
    required this.onActivateTab,
    required this.onCloseTab,
    required this.onNewSession,
    required this.chipKeyFor,
    this.providerFor,
    this.agentFor,
    this.unreadFor,
    this.folderFor,
    this.mcAttentionCount = 0,
    this.onCloseOthers,
    this.onCloseAll,
    this.draggable,
    this.onDragStarted,
    this.onDragEnd,
  });

  @override
  State<MainTabsStrip> createState() => _MainTabsStripState();
}

class _MainTabsStripState extends State<MainTabsStrip> {
  /// Right-click on a tab: the native actions for it, at the pointer.
  Future<void> _tabMenu(ShellTab t, Offset point) async {
    final closable = widget.canCloseTab(t);
    final pick = await showAppMenu<String>(context, point: point, items: [
      appMenuItem(value: 'open', icon: 'right', label: 'Show tab'),
      if (closable) appMenuItem(value: 'close', icon: 'x', label: 'Close tab'),
      if (widget.onCloseOthers != null)
        appMenuItem(value: 'others', icon: 'layers', label: 'Close other tabs'),
      if (widget.onCloseAll != null)
        appMenuItem(value: 'all', icon: 'x', label: 'Close all tabs'),
    ]);
    switch (pick) {
      case 'open':
        widget.onActivateTab(t);
      case 'close':
        widget.onCloseTab(t);
      case 'others':
        widget.onActivateTab(t);
        widget.onCloseOthers!();
      case 'all':
        widget.onCloseAll!();
    }
  }

  static const _gap = 4.0;

  /// The narrowest a tab gets: its mark and enough of its name to read.
  /// Past that, the row scrolls.
  static const _least = 52.0;

  /// Room kept clear at the row's end, so there is always somewhere to
  /// double-click for a new session and to drag the window by.
  static const _keepClear = 48.0;

  /// How far the soft fade at an edge with more tabs past it reaches.
  static const _fade = 28.0;

  /// While the pointer is over the row, closing tabs doesn't pull the plus
  /// in from under it: the row keeps its width until the pointer leaves.
  double? _held;
  bool _inside = false;
  double _length = 0;

  /// Whether there are tabs past each edge, for the fades.
  (bool, bool) _edges = (false, false);

  void _readEdges() {
    if (!mounted || !_scroll.hasClients) return;
    final at = _scroll.position;
    if (!at.hasContentDimensions) return;
    // A fade only where a tab is hidden past that edge: the last tab's own
    // trailing gap is no tab.
    final now = (
      at.pixels > at.minScrollExtent + _gap + 0.5,
      at.pixels < at.maxScrollExtent - _gap - 0.5
    );
    if (now != _edges) setState(() => _edges = now);
  }

  /// A mouse wheel turns up and down; over this row it moves the tabs
  /// sideways. A trackpad's sideways swipe the row takes as it is.
  void _wheel(PointerSignalEvent e) {
    // A sideways scroll the row takes itself; an up-and-down one it turns.
    if (e is! PointerScrollEvent || !_scroll.hasClients) return;
    if (e.scrollDelta.dx != 0 || e.scrollDelta.dy == 0) return;
    final at = _scroll.position;
    final x = (at.pixels + e.scrollDelta.dy)
        .clamp(at.minScrollExtent, at.maxScrollExtent);
    _byHand = true;
    if (x != at.pixels) at.jumpTo(x);
  }

  /// Set once the row is scrolled by hand, so bringing a tab into view
  /// stops pulling it back.
  bool _byHand = false;

  final _own = ScrollController();
  ScrollController get _scroll => widget.controller ?? _own;

  /// What was last brought into view, so scrolling by hand is left alone.
  (String?, int, double)? _revealed;

  // Tabs closed but still shrinking out, with the slot they held.
  final _leaving = <String, (ShellTab, int)>{};
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_readEdges);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ready = true);
  }

  @override
  void dispose() {
    _scroll.removeListener(_readEdges);
    _own.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(MainTabsStrip old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      (old.controller ?? _own).removeListener(_readEdges);
      _scroll.addListener(_readEdges);
    }
    final now = {for (final t in widget.tabs) t.key};
    final before = old.tabs;
    for (var i = 0; i < before.length; i++) {
      final t = before[i];
      if (!now.contains(t.key)) _leaving[t.key] = (t, i);
    }
    _leaving.removeWhere((k, _) => now.contains(k));
  }

  Widget _drag(ShellTab t, Widget chip) {
    if (!(widget.draggable?.call(t) ?? false)) return chip;
    return Draggable<ShellTab>(
      data: t,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: TabDragFeedback(tab: t),
      childWhenDragging: Opacity(opacity: 0.4, child: chip),
      onDragStarted: widget.onDragStarted,
      onDragEnd: widget.onDragEnd,
      child: chip,
    );
  }

  double _tabWidth(BuildContext context, ShellTab t) {
    final active = t == widget.activeTab;
    final painter = TextPainter(
      text: TextSpan(
          text: tabName(t), style: sans(13, weight: active ? W.label : W.body)),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final lead = tabShowsLead(t, _markOf(t));
    final face = tabGroupAgentIds(t) == null ? 16.0 : _groupFaceWidth;
    // Its own room only: 10 before, its mark and 6 after it where it has
    // one, and the room its close shows in after the name, so the gap
    // between any two names is the same.
    final closes = widget.canCloseTab(t) ? scaledChrome(context, 28) : 10.0;
    final chrome = 10 + (lead ? scaledChrome(context, face) + 6 : 0) + closes;
    // Never less than its mark, its close and a little of its name, at
    // any text size, so nothing in the tab runs past its edge.
    final least = math.max(_least, chrome + scaledChrome(context, 14));
    final most = math.max(220.0, least);
    return (painter.width + chrome + 1).clamp(least, most).toDouble();
  }

  /// Each tab's width as last laid out, so a closing tab shrinks from the
  /// width it had rather than from a fixed one.
  final _lastWidth = <String, double>{};

  TabMark _markOf(ShellTab t) => tabMark(widget.statusForTab(t),
      limit: widget.limitForTab?.call(t),
      unread: widget.unreadFor?.call(t) ?? false,
      asks: t.isLead && widget.mcAttentionCount > 0);

  /// Brings the tab in front into view when it or the room changes. Closing
  /// other tabs leaves the row where it is.
  void _reveal(double from, double to, double room) {
    final now = (widget.activeTab?.key, 0, room);
    if (now == _revealed) return;
    final first = _revealed == null;
    _revealed = now;
    _byHand = false;
    void bring({required bool again}) {
      if (!mounted || !_scroll.hasClients) return;
      final at = _scroll.position;
      // Clear of the fades at either edge, where there is room.
      var x = at.pixels;
      final end = to + _fade + _gap;
      if (end > x + at.viewportDimension) x = end - at.viewportDimension;
      if (from - _fade < x) x = from - _fade;
      x = x.clamp(at.minScrollExtent, at.maxScrollExtent);
      if (x != at.pixels) {
        first || again || reduceMotion(context)
            ? at.jumpTo(x)
            : at.animateTo(x, duration: Motion.quick, curve: Curves.easeOut);
      }
    }

    // A new tab grows in, so the row is short of its full length on the
    // first frame: keep it in view on each frame while it grows. Each
    // scroll runs at the start of the next frame, before its layout, so
    // a frame never ends with the row moved but not laid out (debug
    // builds stop on that when semantics are on).
    void each(int left) {
      if (!mounted || _revealed != now || _byHand) return;
      bring(again: left < 24);
      if (left > 0) {
        SchedulerBinding.instance.scheduleFrameCallback((_) => each(left - 1));
      }
    }

    SchedulerBinding.instance.scheduleFrameCallback((_) => each(24));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final tabs = widget.tabs;
        // Every open tab shows, each at its own width, and the row scrolls
        // sideways when they don't all fit.
        final widths = {for (final t in tabs) t.key: _tabWidth(context, t)};
        _lastWidth
          ..removeWhere(
              (k, _) => !widths.containsKey(k) && !_leaving.containsKey(k))
          ..addAll(widths);
        final plus = scaledChrome(context, 28) + 4;
        final room =
            (box.maxWidth - plus - _keepClear).clamp(0.0, double.infinity);
        var from = 0.0, to = 0.0, at = 0.0;
        for (final t in tabs) {
          final w = widths[t.key]!;
          if (t == widget.activeTab) (from, to) = (at, at + w);
          at += w + _gap;
        }
        final length = math.min(at, room);
        _length = length;
        if (_inside) _held = math.max(_held ?? 0, length);
        _reveal(from, to, room);

        Widget chip(ShellTab t, {bool leaving = false}) => _TabSlot(
              key: ValueKey('slot-${t.key}'),
              animate: _ready,
              leaving: leaving,
              onGone: () {
                if (mounted) setState(() => _leaving.remove(t.key));
              },
              child: Padding(
                padding: const EdgeInsets.only(right: _gap),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _drag(
                      t,
                      TopWorkspaceTabChip(
                        tab: t,
                        width: widths[t.key] ?? _lastWidth[t.key] ?? _tabWidth(context, t),
                        provider: widget.providerFor?.call(t),
                        agentId: widget.agentFor?.call(t),
                        folder: widget.folderFor?.call(t),
                        unread: widget.unreadFor?.call(t) ?? false,
                        isActive: t == widget.activeTab,
                        status: widget.statusForTab(t),
                        limit: widget.limitForTab?.call(t),
                        canClose: widget.canCloseTab(t),
                        onTap: () => widget.onActivateTab(t),
                        onClose: () => widget.onCloseTab(t),
                        chipKey: widget.chipKeyFor(t.key),
                        attentionCount: t.isLead ? widget.mcAttentionCount : 0,
                        onContextMenu: (p) => _tabMenu(t, p),
                      )),
                ),
              ),
            );
        final shown = [for (final t in tabs) chip(t)];
        final gone = _leaving.values.toList()
          ..sort((a, b) => a.$2.compareTo(b.$2));
        for (final (t, i) in gone) {
          shown.insert(i.clamp(0, shown.length), chip(t, leaving: true));
        }

        final (fadeLeft, fadeRight) = _edges;
        final strip = NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _readEdges());
            return false;
          },
          child: NotificationListener<ScrollStartNotification>(
            onNotification: (n) {
              // A swipe or drag by hand.
              if (n.dragDetails != null) _byHand = true;
              return false;
            },
            child: Listener(
              onPointerSignal: _wheel,
              child: ShaderMask(
                key: const ValueKey('tab-strip-fade'),
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) {
                  final f =
                      r.width <= 0 ? 0.0 : (_fade / r.width).clamp(0.0, .4);
                  const solid = Color(0xFFFFFFFF), clear = Color(0x00FFFFFF);
                  return LinearGradient(colors: [
                    fadeLeft ? clear : solid,
                    solid,
                    solid,
                    fadeRight ? clear : solid,
                  ], stops: [
                    0,
                    f,
                    1 - f,
                    1
                  ]).createShader(r);
                },
                child: SingleChildScrollView(
                  key: const ValueKey('tab-strip-scroll'),
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  child: Row(children: shown),
                ),
              ),
            ),
          ),
        );

        return MouseRegion(
          onEnter: (_) {
            _inside = true;
            _held = math.max(_held ?? 0, _length);
          },
          onExit: (_) {
            _inside = false;
            if (_held != null) setState(() => _held = null);
          },
          child: Row(children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                  minWidth: math.min(_held ?? 0, room), maxWidth: room),
              child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: 1,
                  child: strip),
            ),
            Center(
              child: IconBtn('plus',
                  size: 28,
                  iconSize: 16,
                  tooltip: 'New session',
                  onTap: widget.onNewSession),
            ),
            Expanded(
              child: GestureDetector(
                key: const ValueKey('tab-strip-empty-space'),
                behavior: HitTestBehavior.opaque,
                onDoubleTap: widget.onNewSession,
                child: const SizedBox.expand(),
              ),
            ),
          ]),
        );
      });
}

/// A tab's slot: grows in when opened, shrinks out when closed.
class _TabSlot extends StatefulWidget {
  const _TabSlot({
    super.key,
    required this.child,
    required this.animate,
    required this.leaving,
    required this.onGone,
  });

  final Widget child;
  final bool animate;
  final bool leaving;
  final VoidCallback onGone;

  @override
  State<_TabSlot> createState() => _TabSlotState();
}

class _TabSlotState extends State<_TabSlot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: Motion.fast, value: widget.animate ? 0 : 1);
  late final CurvedAnimation _curve = CurvedAnimation(
      parent: _c, curve: Motion.enter, reverseCurve: Motion.reverse);

  @override
  void initState() {
    super.initState();
    if (widget.leaving) {
      _leave();
    } else if (_c.value < 1) {
      _c.forward();
    }
  }

  @override
  void didUpdateWidget(_TabSlot old) {
    super.didUpdateWidget(old);
    if (widget.leaving && !old.leaving) _leave();
    if (!widget.leaving && old.leaving) _c.forward();
  }

  void _leave() {
    _c.value = _c.value == 0 ? 1 : _c.value;
    _c.reverseDuration = Motion.quick;
    _c.reverse().whenComplete(() {
      if (mounted && widget.leaving) widget.onGone();
    });
  }

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child =
        widget.leaving ? IgnorePointer(child: widget.child) : widget.child;
    return AnimatedBuilder(
      animation: _curve,
      builder: (_, c) => ClipRect(
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: _curve.value,
          child: Opacity(opacity: _curve.value.clamp(0.0, 1.0), child: c),
        ),
      ),
      child: child,
    );
  }
}
