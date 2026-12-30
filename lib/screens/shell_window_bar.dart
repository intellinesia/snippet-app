import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../desk/desk_faces.dart' show DeskFaces, DeskWorkingDot;
import '../desk/desk_rail.dart' show deskFocusRing;
import '../desk/desk_press.dart';
import '../desk/desk_tip.dart';
import '../desk_tokens.dart';
import '../keyboard_moves.dart';
import '../mochi.dart';

import '../platform.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';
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
  working('Working'),
  unread('Unread');

  const TabMark(this.words);
  final String? words;
}

TabMark tabMark(String? status, {bool unread = false, bool asks = false}) {
  if (asks || status == 'waiting_for_input' || status == 'in_review') {
    return TabMark.needsYou;
  }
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
        TabMark.working => DeskWorkingDot(color: Desk.badgeIcon),
        TabMark.unread => SizedBox.square(
            dimension: 8,
            child: DecoratedBox(
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Desk.badgeIcon, width: 1.5)))),
        // An agent's own chat still shows whose it is.
        TabMark.none => widget.tab.isSessionChat &&
                !(widget.tab.sessionId ?? '').startsWith('inbox-')
            ? null
            : _icon(),
      };

  @override
  Widget build(BuildContext context) {
    final t = widget.tab;
    final active = widget.isActive;
    final mark = tabMark(widget.status,
        unread: widget.unread,
        asks: widget.tab.isLead && widget.attentionCount > 0);
    final lead = _lead(mark);
    final group = tabGroupAgentIds(t);
    // A tab squeezed to its mark keeps no room for a close it doesn't show.
    final closable = widget.canClose &&
        widget.onClose != null &&
        (active || widget.width >= 96);
    final showClose = closable && (active || keyFocus);
    final folder = widget.folder?.trim();
    final tip = folder != null && folder.isNotEmpty && !t.isLead
        ? '$_label\n$folder'
        : _label;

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
              if (mark.words case final said?) said,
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
                        style: sans(13,
                            weight: active ? W.label : W.body,
                            color: active ? AppColors.fg1 : AppColors.fg2),
                      ),
                    ),
                  ),
                  if (closable)
                    Opacity(
                      opacity: showClose ? 1 : 0,
                      // Its own node, so the tab's name doesn't absorb it.
                      child: Semantics(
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
                              child:
                                  AppIcon('x', size: 12, color: AppColors.fg2),
                            ),
                          ),
                        ),
                      ),
                      ),
                    )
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
      message: tip,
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
    final pick = await showAppMenu<String>(context,
        point: point,
        items: [
          appMenuItem(value: 'open', icon: 'right', label: 'Show tab'),
          if (closable)
            appMenuItem(value: 'close', icon: 'x', label: 'Close tab'),
          if (widget.onCloseOthers != null)
            appMenuItem(
                value: 'others', icon: 'layers', label: 'Close other tabs'),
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

  /// The narrowest a tab gets beside others: its mark and enough of its name
  /// to read. Past that, tabs go under the arrow.
  static const _least = 112.0;

  /// Room the arrow takes for its count beside it.
  static const _countWidth = 22.0;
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _ready = true);
  }

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(MainTabsStrip old) {
    super.didUpdateWidget(old);
    final now = {for (final t in widget.tabs) t.key};
    final before = old.tabs;
    for (var i = 0; i < before.length; i++) {
      final t = before[i];
      if (!now.contains(t.key)) _leaving[t.key] = (t, i);
    }
    _leaving.removeWhere((k, _) => now.contains(k));
  }

  /// Every open tab by name, and the ways to close several.
  Future<void> _openAll(BuildContext anchor) async {
    final go = await showAppMenu<VoidCallback>(anchor,
        anchor: anchor,
        below: true,
        alignEnd: true,
        items: [
          for (final t in widget.tabs)
            appMenuItem(
                value: () => widget.onActivateTab(t),
                label: tabName(t),
                detail: _markOf(t).words,
                selected: t == widget.activeTab),
          if (widget.onCloseOthers != null || widget.onCloseAll != null)
            const PopupMenuDivider(height: 9),
          if (widget.onCloseOthers case final close?)
            appMenuItem(value: close, label: 'Close other tabs'),
          if (widget.onCloseAll case final close?)
            appMenuItem(value: close, label: 'Close all tabs'),
        ]);
    go?.call();
  }

  TabMark _markOf(ShellTab t) => tabMark(widget.statusForTab(t),
      unread: widget.unreadFor?.call(t) ?? false,
      asks: t.isLead && widget.mcAttentionCount > 0);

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
    final painter = TextPainter(
      text: TextSpan(text: tabName(t), style: sans(13, weight: W.label)),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final extra = tabGroupAgentIds(t) == null ? 0 : _groupFaceWidth - 16;
    // The chip's own room: 10 before, its mark and 6 after it, and the
    // close button, so a name that fits is never cut.
    final chrome = 10 + scaledChrome(context, 16) + 6 + scaledChrome(context, 28);
    return (painter.width + chrome + 2 + extra)
        .clamp(_least, 200.0)
        .toDouble();
  }

  /// Brings the tab in front into view when it or the room changes.
  void _reveal(double from, double to, double room) {
    final now = (widget.activeTab?.key, widget.tabs.length, room);
    if (now == _revealed) return;
    final first = _revealed == null;
    _revealed = now;
    void bring({required bool again}) {
      if (!mounted || !_scroll.hasClients) return;
      final at = _scroll.position;
      var x = at.pixels;
      if (to > x + at.viewportDimension) x = to - at.viewportDimension;
      if (from < x) x = from;
      x = x.clamp(at.minScrollExtent, at.maxScrollExtent);
      if (x != at.pixels) {
        first || again || reduceMotion(context)
            ? at.jumpTo(x)
            : at.animateTo(x, duration: Motion.quick, curve: Curves.easeOut);
      }
    }

    // A new tab grows in, so the row is short of its full length on the
    // first frame: keep it in view on each frame while it grows.
    void each(int left) {
      if (!mounted || _revealed != now) return;
      bring(again: left < 24);
      if (left > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) => each(left - 1));
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => each(24));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final all = widget.tabs;
        final natural = {for (final t in all) t.key: _tabWidth(context, t)};
        final ends = 2 * (scaledChrome(context, 28) + 2);
        final count = scaledChrome(context, _countWidth);
        final full = (box.maxWidth - ends).clamp(0.0, double.infinity);
        // The tab in front always shows in full. The others keep a width
        // their names can be read at; those that don't fit go under the
        // arrow at the right, which counts them, so the row never scrolls.
        final front = all.indexWhere((t) => t == widget.activeTab);
        final frontW = front < 0
            ? 0.0
            : math.min(natural[all[front].key]!, math.max(0.0, full - _gap));
        double least(ShellTab t) => math.min(natural[t.key]!, _least);
        final picked = <int>{if (front >= 0) front};
        var used = front < 0 ? 0.0 : frontW + _gap;
        for (var pass = 0; pass < 2; pass++) {
          picked.removeWhere((i) => i != front);
          used = front < 0 ? 0.0 : frontW + _gap;
          // A row with tabs left over gives the arrow room for its count.
          final room = pass == 0 ? full : full - count;
          for (final (i, t) in all.indexed) {
            if (i == front) continue;
            final w = least(t) + _gap;
            if (used + w > room + 0.5) break;
            picked.add(i);
            used += w;
          }
          if (picked.length == all.length) break;
        }
        final hidden = all.length - picked.length;
        final room = hidden > 0 ? full - count : full;
        final tabs = [
          for (final (i, t) in all.indexed)
            if (picked.contains(i)) t,
        ];
        // What room is left goes back to the shortened names, evenly, as far
        // as each one's full length.
        final widths = {
          for (final t in tabs)
            t.key: t == widget.activeTab ? frontW : least(t),
        };
        var spare = room - used;
        for (var pass = 0; pass < 4 && spare > 0.5; pass++) {
          final short = [
            for (final t in tabs)
              if (t != widget.activeTab && widths[t.key]! < natural[t.key]! - 0.5)
                t,
          ];
          if (short.isEmpty) break;
          final give = spare / short.length;
          for (final t in short) {
            final w = widths[t.key]!;
            final next = math.min(natural[t.key]!, w + give);
            spare -= next - w;
            widths[t.key] = next;
          }
        }
        var from = 0.0, to = 0.0, at = 0.0;
        for (final t in tabs) {
          final w = widths[t.key]!;
          if (t == widget.activeTab) (from, to) = (at, at + w);
          at += w + _gap;
        }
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
                        width: widths[t.key] ?? _least,
                        provider: widget.providerFor?.call(t),
                        agentId: widget.agentFor?.call(t),
                        folder: widget.folderFor?.call(t),
                        unread: widget.unreadFor?.call(t) ?? false,
                        isActive: t == widget.activeTab,
                        status: widget.statusForTab(t),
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

        return Row(children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room),
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              child: Row(children: shown),
            ),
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
          Center(
            child: Builder(
              builder: (anchor) => hidden == 0
                  ? IconBtn('chevron-down',
                      size: 28,
                      iconSize: 16,
                      tooltip: 'All tabs',
                      onTap: () => _openAll(anchor))
                  : _MoreTabs(
                      key: const ValueKey('tab-strip-more'),
                      count: hidden,
                      onTap: () => _openAll(anchor)),
            ),
          ),
        ]);
      });
}

/// The arrow at the right end when some tabs don't fit: how many are under
/// it, then the arrow. It opens the list of every tab.
class _MoreTabs extends StatelessWidget {
  const _MoreTabs({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DeskTip(
        title: count == 1 ? '1 more tab' : '$count more tabs',
        child: DeskPress(
          onTap: onTap,
          label: count == 1 ? '1 more tab' : '$count more tabs',
          builder: (context, state) => Container(
            height: scaledChrome(context, 28),
            padding: const EdgeInsets.only(left: 8, right: 6),
            decoration: BoxDecoration(
              color: state.lit
                  ? AppColors.fg1.withValues(alpha: 0.06)
                  : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('$count',
                  style: sans(12.5,
                      weight: W.label,
                      color: AppColors.fg2,
                      tabular: true)),
              const SizedBox(width: 3),
              AppIcon('chevron-down', size: 16, color: AppColors.fg2),
            ]),
          ),
        ),
      );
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
