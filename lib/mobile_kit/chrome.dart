import 'dart:math' show max;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform.dart' show kMobile;
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart';
import 'controls.dart';
import 'index.dart' show MkIndexSheet, MkSubPageSheet;
import 'tokens.dart';

/// Compact tab header (quiet mobile L1): the 20 semibold title on the same
/// row as the right-side controls, vertically centred. List content starts
/// ~112pt below the top of the screen. [trailing] is pre-composed by the
/// caller (an action cluster or capsule).
class MkCompactHeader extends StatelessWidget {
  const MkCompactHeader({
    super.key,
    required this.title,
    this.leading,
    this.trailing,
  });
  final String title;
  final Widget? leading;
  final Widget? trailing;

  /// Row height under the status bar: 52 on iPhone, 56 on Android.
  static double height(BuildContext context) => kAndroidLook ? 56 : 52;

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    // Grows with large text rather than clipping the title.
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height(context)),
      child: Padding(
        padding: EdgeInsets.only(
            left: leading == null ? (a ? 16 : 20) : 4,
            right: trailing == null ? (a ? 16 : 20) : (a ? 4 : 8)),
        child: Row(children: [
          if (leading != null) ...[leading!, const SizedBox(width: 8)],
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mkCompactTitle()),
            ),
          ),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}

/// A top-level phone page: large title with header actions, an optional
/// filter row, then content. Scrolling folds the title into a compact bar
/// (solid with a hairline on iPhone, a tonal app bar on Android). With
/// [compact] the page pins the quiet compact header instead: no large
/// title, no fold.
class MkPage extends StatefulWidget {
  const MkPage({
    super.key,
    required this.title,
    required this.slivers,
    this.actions = const [],
    this.headerTrailing,
    this.filters,
    this.onBack,
    this.controller,
    this.onRefresh,
    this.bottomClearance = true,
    this.compact = false,
    this.sheet = false,
  });
  final String title;
  final List<Widget> slivers;
  final List<MkAction> actions;

  /// Replaces [actions] (a split button on Tasks).
  final Widget? headerTrailing;
  final Widget? filters;

  /// Pushed pages get a back button and keep the large title.
  final VoidCallback? onBack;
  final ScrollController? controller;
  final Future<void> Function()? onRefresh;

  /// Leave room for the floating tab bar under the last row.
  final bool bottomClearance;

  /// Quiet compact header (spec L1): 20 semibold title beside the controls,
  /// content starting ~112pt down. Used by the Settings index.
  final bool compact;

  /// With [compact]: the content sits on the one rounded sheet the tab
  /// roots use ([MkIndexSheet]), so Settings and its pages read like Agents,
  /// Tasks and Artifacts.
  final bool sheet;

  @override
  State<MkPage> createState() => _MkPageState();
}

class _MkPageState extends State<MkPage> {
  bool _folded = false;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final f = n.metrics.pixels > 44;
    if (f != _folded) setState(() => _folded = f);
    return false;
  }

  // A page carries its own Material, so its rows' ink works wherever it
  // is shown, a drawer or sheet included, not only under a Scaffold.
  @override
  Widget build(BuildContext context) => Material(
      type: MaterialType.transparency, child: _page(context));

  Widget _page(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final a = kAndroidLook;
    final barH = a ? 64.0 : 50.0;
    final trailing =
        widget.headerTrailing ??
        (widget.actions.isEmpty
            ? null
            : MkActionCluster(actions: widget.actions));
    final back = widget.onBack == null ? null : mkBackButton(widget.onBack);
    // A pushed phone page (it has a back) wears the same header as Settings:
    // the title beside the back arrow, actions at the top right, content on
    // the rounded sheet. The large folding title is for roots only.
    final pushed = kMobile && widget.onBack != null;
    if (widget.compact || pushed) {
      return _compact(context, top, trailing, back,
          sheet: widget.sheet || pushed);
    }
    Widget scroll = CustomScrollView(
      controller: widget.controller,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverToBoxAdapter(child: SizedBox(height: top + barH)),
        SliverToBoxAdapter(
          child: Semantics(
            header: true,
            child: Padding(
              padding: EdgeInsets.fromLTRB(a ? 16 : 20, 0, 20, 8),
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mkLargeTitle(),
              ),
            ),
          ),
        ),
        if (widget.filters != null) SliverToBoxAdapter(child: widget.filters!),
        ...widget.slivers,
        if (widget.bottomClearance)
          SliverToBoxAdapter(
            child: SizedBox(height: MK.bottomClearance(context)),
          ),
      ],
    );
    if (widget.onRefresh != null) {
      scroll = RefreshIndicator(
        onRefresh: widget.onRefresh!,
        color: AppColors.fg1,
        backgroundColor: AppColors.surface2,
        edgeOffset: top + barH,
        child: scroll,
      );
    }
    // MkPage already reserves the status-bar height in its first spacer. Keep
    // that inset out of embedded screens so a host-level page and a pushed
    // page measure their content from the same large-title baseline.
    scroll = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: scroll,
    );
    final bar = SizedBox(
      height: top + barH,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedOpacity(
              opacity: _folded ? 1 : 0,
              duration: Motion.fast,
              child: a
                  ? ColoredBox(color: AppColors.surface1)
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.bg.withValues(alpha: 0.96),
                        border: Border(
                          bottom: BorderSide(
                            color: AppColors.fg1.withValues(alpha: 0.10),
                            width: 0.5,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: top,
            height: barH,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: a ? 4 : 12),
              child: Row(
                children: [
                  if (back != null) back else SizedBox(width: a ? 12 : 4),
                  Expanded(
                    child: AnimatedOpacity(
                      opacity: _folded ? 1 : 0,
                      duration: Motion.fast,
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: a ? TextAlign.start : TextAlign.center,
                        style: a
                            ? sans(22, weight: W.label, color: AppColors.fg1)
                            : sans(
                                16.5,
                                weight: FontWeight.w500,
                                color: AppColors.fg1,
                              ),
                      ),
                    ),
                  ),
                  if (trailing != null) trailing else const SizedBox(width: 44),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return ColoredBox(
      color: AppColors.bg,
      child: Stack(
        children: [
          Positioned.fill(
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: scroll,
            ),
          ),
          Positioned(left: 0, right: 0, top: 0, child: bar),
        ],
      ),
    );
  }

  /// The quiet compact header (spec L1): status strip, then the 20 semibold
  /// title beside the controls, then content starting ~112pt down.
  Widget _compact(
      BuildContext context, double top, Widget? trailing, Widget? back,
      {required bool sheet}) {
    final a = kAndroidLook;
    Widget scroll = CustomScrollView(
      controller: widget.controller,
      physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics()),
      slivers: [
        SliverToBoxAdapter(child: SizedBox(height: a ? 10 : 8)),
        if (widget.filters != null) SliverToBoxAdapter(child: widget.filters!),
        ...widget.slivers,
        if (widget.bottomClearance)
          SliverToBoxAdapter(
              child: SizedBox(height: MK.bottomClearance(context))),
      ],
    );
    if (widget.onRefresh != null) {
      scroll = RefreshIndicator(
        onRefresh: widget.onRefresh!,
        color: AppColors.fg1,
        backgroundColor: AppColors.surface2,
        edgeOffset: top + MkCompactHeader.height(context),
        child: scroll,
      );
    }
    scroll = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: scroll,
    );
    return MkSheetPage(
        title: widget.title,
        leading: back,
        trailing: trailing,
        sheet: sheet,
        child: scroll);
  }
}

/// The back arrow of a pushed phone page, as Settings has it.
Widget mkBackButton(VoidCallback? onBack) => MkIconButton(
      icon: kAndroidLook ? 'arrow-left' : 'chevron-left',
      label: 'Back',
      onTap: onBack,
    );

/// The Settings shell: the compact header (back arrow, title, actions at the
/// right) over the body on the rounded sheet, which scrolls under its top
/// edge. [MkPage] draws its compact and pushed pages with it; a page whose
/// body is not a list of slivers, such as a diff, uses it directly.
class MkSheetPage extends StatelessWidget {
  const MkSheetPage({
    super.key,
    required this.title,
    this.leading,
    this.trailing,
    this.sheet = true,
    required this.child,
  });
  final String title;
  final Widget? leading;
  final Widget? trailing;
  final bool sheet;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final body =
        MediaQuery.removePadding(context: context, removeTop: true, child: child);
    return ColoredBox(
      color: AppColors.bg,
      child: Column(children: [
        SizedBox(height: top),
        MkCompactHeader(title: title, leading: leading, trailing: trailing),
        Expanded(child: sheet ? MkSubPageSheet(child: body) : body),
      ]),
    );
  }
}

/// One tab in [MkTabBar].
class MkTab {
  const MkTab(this.label, this.icon);
  final String label;
  final String icon;
}

/// Docked tab bar: a solid band in the screen fill, set as the Scaffold's
/// bottomNavigationBar (no extendBody). The active tab is an inverted
/// plate; the compose circle sits at the band's end only when [fab] is on.
class MkTabBar extends StatefulWidget {
  const MkTabBar({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelect,
    required this.onCompose,
    this.onComposeLong,
    this.attention = const {},
    this.badges = const {},
    this.composeIcon = 'edit',
    this.composeLabel = 'New',
    this.fab = true,
  });
  final List<MkTab> tabs;
  final int? selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onCompose;
  final VoidCallback? onComposeLong;

  /// Tab indexes with something waiting: an amber dot on the icon.
  final Set<int> attention;

  /// Tab index to an amber count (the needs-you total on Agents).
  final Map<int, int> badges;
  final String composeIcon;
  final String composeLabel;

  /// The compose button; off where the page carries its own primary action
  /// (the phone shell's per-tab index composers).
  final bool fab;

  @override
  State<MkTabBar> createState() => _MkTabBarState();
}

/// One selection indicator slides between tabs; dragging across the bar
/// carries it under the finger and selects the tab it is released on.
class _MkTabBarState extends State<MkTabBar> {
  // Finger position along the tab row while dragging; null when idle.
  double? _dragX;
  int? _hover;

  List<MkTab> get tabs => widget.tabs;
  int? get _shown => _hover ?? widget.selected;

  @override
  Widget build(BuildContext context) =>
      kAndroidLook ? _android(context) : _ios(context);

  int _indexAt(double x, double width) =>
      (x / (width / tabs.length)).floor().clamp(0, tabs.length - 1);

  void _dragTo(double x, double width) {
    final i = _indexAt(x, width);
    if (i != _hover) HapticFeedback.selectionClick();
    setState(() {
      _dragX = x.clamp(0.0, width);
      _hover = i;
    });
  }

  void _release() {
    final i = _hover;
    setState(() {
      _dragX = null;
      _hover = null;
    });
    if (i != null && i != widget.selected) widget.onSelect(i);
  }

  /// The tab row with its sliding indicator. [pill] is the indicator's size
  /// inside a cell; it centres on the cell, or on the finger while dragging.
  ///
  /// The icons are drawn twice: muted on the band, and inverted inside the
  /// plate, clipped to it. So a glyph turns dark exactly where the plate
  /// covers it, as the plate travels, instead of switching colour the moment
  /// the tab is picked (which hid the picked icon until the plate arrived
  /// and left the plate blank as it passed over the tabs between).
  Widget _track({
    required Size pill,
    required double radius,
    required Color color,
    required Widget Function(int i, bool on, bool ink) cell,
  }) => LayoutBuilder(
    builder: (context, c) {
      final w = c.maxWidth;
      final cw = w / tabs.length;
      final reduced = reduceMotion(context);
      final shown = _shown;
      final dragging = _dragX != null;
      final centre = dragging
          ? _dragX!.clamp(cw / 2, w - cw / 2)
          : shown == null
          ? null
          : cw * shown + cw / 2;
      // The plate centres vertically inside the track.
      final top = (c.maxHeight - pill.height) / 2;
      Widget row(bool ink) => Row(
        children: [
          for (var i = 0; i < tabs.length; i++)
            Expanded(child: cell(i, i == shown, ink)),
        ],
      );
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (d) => _dragTo(d.localPosition.dx, w),
        onHorizontalDragUpdate: (d) => _dragTo(d.localPosition.dx, w),
        onHorizontalDragEnd: (_) => _release(),
        onHorizontalDragCancel: _release,
        child: TweenAnimationBuilder<double>(
          // The indicator lifts a touch while it is being carried.
          tween: Tween(end: dragging && !reduced ? 1.08 : 1.0),
          duration: Motion.fast,
          curve: Motion.enter,
          builder: (context, lift, _) => TweenAnimationBuilder<double>(
            tween: Tween(end: centre ?? -pill.width),
            duration: dragging || reduced
                ? Duration.zero
                : (kAndroidLook ? Motion.base : Motion.open),
            curve: kAndroidLook ? Easing.emphasizedDecelerate : Motion.enter,
            builder: (context, x, _) {
              final plate = Rect.fromCenter(
                center: Offset(x, top + pill.height / 2),
                width: pill.width * lift,
                height: pill.height * lift,
              );
              final shape = RRect.fromRectAndRadius(
                  plate, Radius.circular(radius * lift));
              return Stack(
                children: [
                  if (centre != null)
                    Positioned.fromRect(
                      rect: plate,
                      child: SizedBox.expand(
                        key: const ValueKey('tab-indicator'),
                        child: Container(
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius:
                                BorderRadius.circular(radius * lift),
                          ),
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        Expanded(
                          child: _tabSemantics(
                            i,
                            ClipPath(
                              clipper: _PlateClip(shape, inside: false,
                                  cellLeft: cw * i),
                              child: cell(i, i == shown, false),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (centre != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ExcludeSemantics(
                          child: ClipPath(
                            clipper: _PlateClip(shape, inside: true),
                            child: row(true),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      );
    },
  );

  Widget _fab(double d, BorderRadius r, List<BoxShadow> shadow) => Semantics(
    button: true,
    label: widget.composeLabel,
    hint: 'Session, agent, group, shell or task',
    excludeSemantics: true,
    child: TapDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onCompose,
      onLongPress: widget.onComposeLong,
      child: Container(
        width: d,
        height: d,
        decoration: BoxDecoration(
          color: AppColors.fg1,
          borderRadius: r,
          boxShadow: shadow,
        ),
        child: Center(
          child: AppIcon(widget.composeIcon, size: 24, color: MK.onPrimary),
        ),
      ),
    ),
  );

  Widget _icon(int i, bool on, double size, {bool ink = false}) {
    final badges = widget.badges;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        AnimatedScale(
          scale: on ? 1.0 : 0.94,
          duration: Motion.fast,
          curve: Motion.enter,
          // Quiet v4 is outline-only: the active state is the inverted
          // plate behind the glyph, never a glyph fill. [ink] is the copy
          // drawn inside the plate.
          child: AppIcon(
            tabs[i].icon,
            size: size,
            color: ink ? AppColors.bg : AppColors.fg2,
          ),
        ),
        // The badge belongs to the band copy only, so it is not drawn twice.
        if (ink)
          const SizedBox.shrink()
        else if ((badges[i] ?? 0) > 0)
          Positioned(
            right: -9,
            top: -6,
            child: Container(
              key: ValueKey('tab-badge-$i'),
              constraints: const BoxConstraints(minWidth: 17),
              height: 17,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: MK.amber,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                badges[i]! > 99 ? '99+' : '${badges[i]}',
                style: sans(12, height: 1, color: MK.onPrimary, tabular: true),
              ),
            ),
          )
        else if (widget.attention.contains(i))
          Positioned(
            right: -3,
            top: -1,
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: MK.amber,
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    );
  }

  Widget _tabSemantics(int i, Widget child) => Semantics(
    button: true,
    selected: i == widget.selected,
    label: '${tabs[i].label} tab, ${i + 1} of ${tabs.length}',
    excludeSemantics: true,
    child: TapDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onSelect(i),
      child: child,
    ),
  );

  /// The docked band: a solid row in the screen's own fill, no plate,
  /// capsule or blur (boss reference: Claude). Icons sit evenly spaced; the
  /// active tab keeps its inverted plate. The band pads itself over the
  /// gesture inset so the Scaffold hands the body the space above it.
  Widget _band(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final showFab = widget.fab;
    return ColoredBox(
      key: const ValueKey('tab-band'),
      color: AppColors.bg,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: SizedBox(
          height: MK.tabBand,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: _track(
                    pill: const Size(64, 40),
                    radius: 20,
                    color: AppColors.fg1,
                    cell: (i, on, ink) => Center(child: _icon(i, on, 24, ink: ink)),
                  ),
                ),
                if (showFab) ...[
                  const SizedBox(width: 8),
                  _fab(44, BorderRadius.circular(22), const []),
                  const SizedBox(width: 4),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _ios(BuildContext context) => _band(context);

  Widget _android(BuildContext context) => _band(context);
}

/// Clips to the tab plate ([inside]) or to everything but it. A cell's copy
/// passes [cellLeft] so the plate is placed in the cell's own coordinates.
class _PlateClip extends CustomClipper<Path> {
  const _PlateClip(this.plate, {required this.inside, this.cellLeft = 0});
  final RRect plate;
  final bool inside;
  final double cellLeft;

  @override
  Path getClip(Size size) {
    final shape = Path()..addRRect(plate.shift(Offset(-cellLeft, 0)));
    if (inside) return shape;
    // Generous bounds so a badge that hangs past the cell is kept.
    final all = Path()
      ..addRect(Rect.fromLTRB(-40, -40, size.width + 40, size.height + 40));
    return Path.combine(PathOperation.difference, all, shape);
  }

  @override
  bool shouldReclip(_PlateClip old) =>
      old.plate != plate || old.inside != inside || old.cellLeft != cellLeft;
}

/// Conversation header: back, a title pill with the character, trailing
/// action. Glass circles and pill on iPhone; a Material app bar on Android.
class MkChatHeader extends StatelessWidget {
  const MkChatHeader({
    super.key,
    required this.title,
    this.avatar,
    this.subtitle,
    this.onBack,
    this.onTitle,
    this.actions = const [],
  });
  final String title;
  final Widget? avatar;
  final String? subtitle;
  final VoidCallback? onBack;
  final VoidCallback? onTitle;
  final List<MkAction> actions;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final a = kAndroidLook;
    final back = MkIconButton(
      icon: a ? 'arrow-left' : 'chevron-left',
      label: 'Back',
      size: a ? 48 : 44,
      onTap: onBack ?? () => Navigator.maybePop(context),
    );
    final titleText = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: a
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: a
              ? sans(18, weight: W.label, color: AppColors.fg1)
              : sans(15, weight: FontWeight.w500, color: AppColors.fg1),
        ),
        if (subtitle != null && subtitle!.isNotEmpty)
          Text(
            subtitle!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(12, color: AppColors.fg3),
          ),
      ],
    );
    final Widget middle;
    if (a) {
      middle = Row(
        children: [
          if (avatar != null) ...[
            SizedBox.square(dimension: 36, child: avatar),
            const SizedBox(width: 10),
          ],
          Flexible(child: titleText),
        ],
      );
    } else {
      middle = Center(
        child: MkGlass(
          radius: 22,
          child: Container(
            height: 44,
            padding: EdgeInsets.fromLTRB(avatar == null ? 16 : 6, 0, 16, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (avatar != null) ...[
                  SizedBox.square(dimension: 32, child: avatar),
                  const SizedBox(width: 8),
                ],
                Flexible(child: titleText),
              ],
            ),
          ),
        ),
      );
    }
    final trailing = [
      for (final x in actions)
        MkIconButton(
          icon: x.icon,
          label: x.label,
          onTap: x.onTap,
          size: a ? 48 : 44,
        ),
    ];
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: SizedBox(
        height: a ? 64 : 56,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: a ? 4 : 14),
          child: Row(
            children: [
              back,
              SizedBox(width: a ? 4 : 8),
              Expanded(
                child: Semantics(
                  button: onTitle != null,
                  label: title,
                  child: TapDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTitle,
                    child: middle,
                  ),
                ),
              ),
              SizedBox(width: a ? 4 : 8),
              if (trailing.isEmpty)
                SizedBox(width: a ? 48 : 44)
              else
                ...trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// The rounded surface a conversation thread sits in, under the header.
class MkThreadSurface extends StatelessWidget {
  const MkThreadSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
    child: ColoredBox(color: AppColors.surface1, child: child),
  );
}

/// Height of the phone chat header under the status bar (board: 56 / 64).
double get mkChatHeaderHeight => kAndroidLook ? 64 : 56;

/// Board: the chat header starts 5 above the status inset (iPhone controls
/// centre at 82, the thread begins at 116; Android 108).
const double mkChatHeaderLift = 5;

/// Thread top below the unlifted header box: board gap 6 / 4, less the lift.
double get _threadGap => (kAndroidLook ? 4 : 6) - mkChatHeaderLift;

/// Lifts a phone chat header by [mkChatHeaderLift].
Widget mkLiftHeader(Widget header) => Transform.translate(
  offset: const Offset(0, -mkChatHeaderLift),
  child: header,
);

/// The rounded thread surface behind a phone chat: page ground above, a
/// surface1 sheet with 28 top corners starting just under the header.
class MkThreadBackdrop extends StatelessWidget {
  const MkThreadBackdrop({
    super.key,
    required this.child,
    this.enabled = true,
    this.statusTop,
  });
  final Widget child;
  final bool enabled;

  /// Status bar height when the host has already consumed the padding.
  final double? statusTop;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final top =
        (statusTop ?? MediaQuery.paddingOf(context).top) +
        mkChatHeaderHeight +
        _threadGap;
    final status = statusTop ?? MediaQuery.paddingOf(context).top;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: AppColors.bg),
        Positioned(
          top: top,
          left: 0,
          right: 0,
          bottom: 0,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: ColoredBox(color: AppColors.surface1),
          ),
        ),
        child,
        // Nothing scrolls into the status bar either.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: status,
          child: IgnorePointer(child: ColoredBox(color: AppColors.bg)),
        ),
      ],
    );
  }
}

/// The phone chat header layer: solid ground down to the thread, then the
/// thread's 28 top corners cut out of it.
abstract final class MkThreadCap {
  /// How far below the header the layer reaches.
  static double get reach => _threadGap + 28;

  static Widget paint(Color bg) => CustomPaint(painter: _CapPainter(bg));
}

class _CapPainter extends CustomPainter {
  _CapPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = size.height - 28;
    final band = Path()..addRect(Rect.fromLTWH(0, 0, size.width, edge));
    final corners = Path.combine(
      PathOperation.difference,
      Path()..addRect(Rect.fromLTWH(0, edge, size.width, 28)),
      Path()..addRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(0, edge, size.width, 56),
          topLeft: const Radius.circular(28),
          topRight: const Radius.circular(28),
        ),
      ),
    );
    canvas.drawPath(band, Paint()..color = color);
    canvas.drawPath(corners, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_CapPainter old) => old.color != color;
}

/// Modal sheet. iPhone: a floating glass card inset 8 from the edges with
/// 38 corners. Android: a bottom sheet with 28 top corners and a handle.
Future<T?> showMkSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  bool scrollable = true,
  ValueListenable<bool>? dragLocked,
}) {
  final a = kAndroidLook;
  // While locked, an inner drag catcher wins the arena so the sheet's own
  // swipe-down (which pops directly, ignoring PopScope) cannot fire.
  Widget lockable(Widget sheet) => dragLocked == null
      ? sheet
      : ValueListenableBuilder<bool>(
          valueListenable: dragLocked,
          child: sheet,
          // Same widget either way, so the sheet below keeps its state.
          builder: (_, locked, child) => GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragStart: locked ? (_) {} : null,
            onVerticalDragUpdate: locked ? (_) {} : null,
            onVerticalDragEnd: locked ? (_) {} : null,
            child: child,
          ),
        );
  return showModalBottomSheet<T>(
    sheetAnimationStyle: sheetMotion,
    context: context,
    isScrollControlled: scrollable,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: alreadyDimmed(context)
        ? Colors.transparent
        : Colors.black.withValues(alpha: a ? 0.32 : 0.45),
    elevation: 0,
    builder: (ctx) {
      final bottom = MediaQuery.paddingOf(ctx).bottom;
      final inset = MediaQuery.viewInsetsOf(ctx).bottom;
      final body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: a ? 32 : 36,
              height: a ? 4 : 5,
              margin: EdgeInsets.only(bottom: a ? 20 : 14),
              decoration: BoxDecoration(
                color: a
                    ? AppColors.fg3
                    : AppColors.fg1.withValues(alpha: MK.light ? 0.2 : 0.3),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          // The same header as every other sheet; the body already pads 16,
          // so the title lands on the shared 24 edge.
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SheetHeader(title: title, edge: kSheetEdge - 16),
            ),
          Flexible(child: builder(ctx)),
        ],
      );
      if (a) {
        // The fill runs under the keyboard inset too, so nothing behind the
        // sheet (the tab strip) shows through while the keyboard moves.
        return lockable(
          Container(
            decoration: BoxDecoration(
              color: Color.lerp(AppColors.surface1, AppColors.surface2, 0.5),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
            ),
            padding: EdgeInsets.fromLTRB(16, 14, 16, max(inset, bottom) + 20),
            child: body,
          ),
        );
      }
      // The card floats 8 off the screen edge and carries the home-indicator
      // inset inside it, so it fully covers the floating composer beneath.
      return lockable(
        Padding(
          padding: EdgeInsets.fromLTRB(8, 0, 8, inset > 0 ? inset + 8 : 8),
          child: MkSheetGlass(
            radius: BorderRadius.circular(38),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                10,
                16,
                inset > 0 ? 22 : max(22.0, bottom),
              ),
              child: body,
            ),
          ),
        ),
      );
    },
  );
}

/// Sheet tiles two to a row, 8 apart (board "+" sheet).
class MkTileGrid extends StatelessWidget {
  const MkTileGrid({super.key, required this.tiles});
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < tiles.length; i += 2) ...[
        if (i > 0) const SizedBox(height: 8),
        // Both tiles in a row take the taller one's height, so a wrapped
        // or stacked label never stretches past its neighbour.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tiles[i]),
              const SizedBox(width: 8),
              Expanded(
                child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox(),
              ),
            ],
          ),
        ),
      ],
    ],
  );
}

/// A grid pill inside a sheet (Photos, Files, Camera): 56 high, 28 corners.
class MkSheetTile extends StatelessWidget {
  const MkSheetTile({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.wrap = false,
    this.stacked = false,
  });
  final String icon;
  final String label;
  final VoidCallback? onTap;

  /// Grows past 56 and wraps the label instead of cutting it short.
  final bool wrap;

  /// Icon above a centred label, for large text in a narrow tile.
  final bool stacked;

  /// Horizontal chrome around an inline label: padding, icon and gap.
  static const double inlineChrome = 18 * 2 + 21 + 12;

  /// Horizontal chrome around a stacked label.
  static const double stackedChrome = 12 * 2;

  static TextStyle get labelStyle =>
      sans(15, weight: W.label, color: AppColors.fg1);

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      maxLines: wrap ? null : 1,
      softWrap: wrap,
      overflow: wrap ? TextOverflow.visible : TextOverflow.ellipsis,
      textAlign: stacked ? TextAlign.center : TextAlign.start,
      style: labelStyle,
    );
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: wrap ? null : 56,
          constraints: wrap ? const BoxConstraints(minHeight: 56) : null,
          padding: stacked
              ? const EdgeInsets.symmetric(horizontal: 12, vertical: 12)
              : EdgeInsets.symmetric(horizontal: 18, vertical: wrap ? 10 : 0),
          decoration: BoxDecoration(
            color: kAndroidLook
                ? AppColors.surface3
                : AppColors.fg1.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(28),
          ),
          child: stacked
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIcon(icon, size: 21, color: AppColors.fg2),
                    const SizedBox(height: 6),
                    text,
                  ],
                )
              : Row(
                  children: [
                    AppIcon(icon, size: 21, color: AppColors.fg2),
                    const SizedBox(width: 12),
                    Expanded(child: text),
                  ],
                ),
        ),
      ),
    );
  }
}

/// A quiet row in a vertical sheet menu (agent More): 40 icon rail, label,
/// no fill until pressed. [MkSheetTile] stays for two-up creation grids.
class MkSheetAction extends StatelessWidget {
  const MkSheetAction({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.destructive = false,
  });
  final String icon;
  final String label;
  final VoidCallback? onTap;

  /// Danger ink; callers set it apart with [MkSheetActions].
  final bool destructive;

  static double get height => kAndroidLook ? 56 : 52;

  @override
  Widget build(BuildContext context) {
    final ink = destructive ? AppColors.danger : AppColors.fg1;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          splashFactory: kAndroidLook
              ? InkRipple.splashFactory
              : NoSplash.splashFactory,
          highlightColor: AppColors.fg1.withValues(alpha: 0.06),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Row(
              children: [
                SizedBox(
                  width: MK.rowAvatar,
                  child: Center(
                    child: AppIcon(
                      icon,
                      size: 22,
                      color: destructive ? ink : AppColors.fg2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      label,
                      style: sans(16, weight: W.label, color: ink),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A vertical sheet menu: optional context header, neutral actions, then
/// destructive actions set apart by a hairline.
class MkSheetActions extends StatelessWidget {
  const MkSheetActions({
    super.key,
    required this.actions,
    this.danger = const [],
    this.header,
  });
  final List<MkSheetAction> actions;
  final List<MkSheetAction> danger;

  /// Who or what the actions apply to, e.g. an agent's face and name.
  final Widget? header;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (header != null) ...[header!, const SizedBox(height: 8)],
      ...actions,
      if (danger.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Container(height: 1, color: MK.hairline),
        ),
        ...danger,
      ],
    ],
  );
}

/// The context line atop an action sheet: a 40 mark, a title and an
/// optional subtitle.
class MkSheetHeader extends StatelessWidget {
  const MkSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
  });
  final String title;
  final String? subtitle;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        if (leading != null) ...[
          SizedBox(
            width: MK.rowAvatar,
            height: MK.rowAvatar,
            child: Center(child: leading),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(17, weight: FontWeight.w500, color: AppColors.fg1),
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mkRowSub(color: AppColors.fg2),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
