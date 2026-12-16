import 'package:flutter/material.dart';

import '../../glass.dart' show StatusInset;
import '../../theme.dart';
import '../../toast_avoid.dart';
import '../../mobile_kit.dart';

/// Scroll distance after which the large title hands over to the inline one.
const double kTitleCollapseAt = 24;

/// SH-10 D and E: a pinned bar over a list whose first row is [LargeTitle].
/// Past 24 px of scroll the bar gains surface1 and a hairline and its inline
/// 16/500 title fades in (instant with reduced motion).
class CollapsingRoot extends StatefulWidget {
  const CollapsingRoot(
      {super.key,
      required this.title,
      required this.child,
      this.actions = const [],
      this.leading,
      this.searchBar,
      this.searchContext});
  final String title;

  /// While set, the list is in search mode: this bar (an [MkSearchBar])
  /// replaces the actions bar, and the screen leaves its large title out.
  final Widget? searchBar;

  /// Pinned under [searchBar] so the filter in force stays in view (the
  /// screen's chip row).
  final Widget? searchContext;

  /// Optional back target before the bar title (pushed tab roots).
  final Widget? leading;
  final List<Widget> actions;
  final Widget child;

  @override
  State<CollapsingRoot> createState() => _CollapsingRootState();
}

class _CollapsingRootState extends State<CollapsingRoot>
    with SingleTickerProviderStateMixin {
  bool _collapsed = false;
  // The list's position, so closing search returns where the user was.
  final _scroll = ScrollController();
  double _beforeSearch = 0;

  // The last bar and context outlive the close so the header can animate out.
  late final AnimationController _reveal;
  late final CurvedAnimation _curve;
  // Close fades through, barely overlapping, so the list never blinks out.
  late final Animation<double> _blockFade =
      CurveTween(curve: const Interval(0.4, 1)).animate(_reveal);
  late final Animation<double> _restFade = ReverseAnimation(_reveal)
      .drive(CurveTween(curve: const Interval(0.4, 1)))
      .drive(Tween(begin: 0.3, end: 1.0));
  Widget? _bar;
  Widget? _context;
  // Reparents the header into the closing overlay so it does not refocus.
  final _headerKey = GlobalKey(debugLabel: 'mk-search-header');

  @override
  void initState() {
    super.initState();
    // Reduced motion still fades at Motion.quick, not at 5% duration.
    _reveal = AnimationController(
        vsync: this,
        value: widget.searchBar != null ? 1 : 0,
        animationBehavior: AnimationBehavior.preserve)
      ..addStatusListener(_onReveal);
    _curve = CurvedAnimation(
        parent: _reveal, curve: Motion.enter, reverseCurve: Motion.reverse);
    _bar = widget.searchBar;
    _context = widget.searchContext;
  }

  @override
  void didUpdateWidget(CollapsingRoot old) {
    super.didUpdateWidget(old);
    final open = widget.searchBar != null;
    if (open) _context = widget.searchContext;
    if (open == (old.searchBar != null)) {
      if (open) _bar = widget.searchBar;
      return;
    }
    final reduce = reduceMotion(context);
    _reveal
      ..duration = reduce ? Motion.quick : Motion.open
      ..reverseDuration = reduce ? Motion.quick : Motion.close;
    if (open) {
      if (_bar == null) {
        _beforeSearch = _scroll.hasClients ? _scroll.offset : 0;
        _collapsed = false;
        _jumpAfterFrame(0);
      }
      _bar = widget.searchBar;
      _reveal.forward();
    } else {
      // The keyboard leaves with the field, not after it.
      FocusManager.instance.primaryFocus?.unfocus();
      _jumpAfterFrame(_beforeSearch);
      _reveal.reverse();
    }
  }

  void _onReveal(AnimationStatus s) {
    if (s != AnimationStatus.dismissed || widget.searchBar != null) return;
    setState(() {
      _bar = null;
      _context = null;
    });
  }

  void _jumpAfterFrame(double to) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final p = _scroll.position;
      _scroll.jumpTo(to.clamp(p.minScrollExtent, p.maxScrollExtent));
    });
  }

  @override
  void dispose() {
    _curve.dispose();
    _reveal.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final c = n.metrics.pixels >= kTitleCollapseAt;
    if (c != _collapsed) setState(() => _collapsed = c);
    return false;
  }

  // Chips settle just behind the field; reduced motion keeps only the fade.
  Widget _chips(BuildContext context, Widget chips) {
    final faded = FadeTransition(
        opacity: _reveal.drive(CurveTween(curve: const Interval(0.15, 0.75))),
        child: chips);
    if (reduceMotion(context)) return faded;
    return SlideTransition(
        position: _curve
            .drive(CurveTween(curve: const Interval(0.15, 1)))
            .drive(Tween(begin: const Offset(0, 0.2), end: Offset.zero)),
        child: faded);
  }

  @override
  Widget build(BuildContext context) {
    final d = reduceMotion(context)
        ? Duration.zero
        : Motion.quick;
    final a = kAndroidLook;
    // iPhone groups header actions in one glass capsule; Android keeps bare
    // 48 icon buttons on the app bar.
    final actions = widget.actions.isEmpty
        ? const <Widget>[]
        : a
            ? widget.actions
            : [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: MkGlass(
                    radius: 22,
                    child: SizedBox(
                      height: 44,
                      child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: widget.actions),
                    ),
                  ),
                ),
              ];
    final bar = ToastAvoid(
      child: AnimatedContainer(
        duration: d,
        constraints: const BoxConstraints(minHeight: 56),
        decoration: BoxDecoration(
          color: _collapsed
              ? (a ? AppColors.surface2 : AppColors.bg)
              : (a ? AppColors.bg : Colors.transparent),
          border: Border(
              bottom: BorderSide(
                  width: 0.5,
                  color: _collapsed && !a
                      ? AppColors.fg1.withValues(alpha: 0.10)
                      : Colors.transparent)),
        ),
        padding: EdgeInsets.only(
            left: widget.leading == null ? (a ? 16 : 20) : 4, right: 4),
        child: Stack(alignment: Alignment.center, children: [
          Row(children: [
            if (widget.leading != null) widget.leading!,
            const Spacer(),
            ...actions,
          ]),
          Positioned.fill(
            left: a ? (widget.leading == null ? 0 : 52) : 96,
            right: a ? 104 : 96,
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: d,
                opacity: _collapsed ? 1 : 0,
                child: ExcludeSemantics(
                  excluding: !_collapsed,
                  child: Align(
                    alignment: a ? Alignment.centerLeft : Alignment.center,
                    child: Text(widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: a
                            ? sans(22, weight: W.label, color: AppColors.fg1)
                            : sans(16.5,
                                weight: FontWeight.w600, color: AppColors.fg1)),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
    final list = PrimaryScrollController(
      controller: _scroll,
      automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
      child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll, child: widget.child),
    );
    // Search mode: one pinned block, search row then filter context, on the
    // page colour with a hairline; the list gets the rest.
    final inset = a ? StatusInset.of(context) : 0.0;
    final header = _bar == null
        ? null
        : Stack(key: _headerKey, clipBehavior: Clip.none, children: [
            if (inset > 0)
              Positioned(
                  top: -inset,
                  height: inset,
                  left: 0,
                  right: 0,
                  child: ColoredBox(color: AppColors.bg)),
            DecoratedBox(
              key: const ValueKey('mk-search-header'),
              decoration: BoxDecoration(
                color: AppColors.bg,
                border: Border(
                    bottom: BorderSide(width: 0.5, color: MK.hairline)),
              ),
              child: Padding(
                padding: EdgeInsets.only(bottom: _context == null ? 0 : 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MkSearchReveal(
                          motion: _curve, progress: _reveal, child: _bar!),
                      if (_context != null) _chips(context, _context!),
                    ]),
              ),
            ),
          ]);
    if (widget.searchBar != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header!,
        Expanded(child: list),
      ]);
    }
    // Closing: the resting layout sits underneath so nothing jumps.
    return Stack(fit: StackFit.expand, children: [
      FadeTransition(opacity: _restFade, child: _rest(context, a, bar, list, d)),
      if (header != null)
        Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
                child: FadeTransition(opacity: _blockFade, child: header))),
    ]);
  }

  Widget _rest(
      BuildContext context, bool a, Widget bar, Widget list, Duration d) {
    if (a) {
      // Board: the tonal fill runs up behind the status bar, which the host
      // SafeArea has already consumed, so paint that strip above the bar.
      final inset = StatusInset.of(context);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Stack(clipBehavior: Clip.none, children: [
          Positioned(
            top: -inset,
            height: inset,
            left: 0,
            right: 0,
            child: AnimatedContainer(
                duration: d,
                color: _collapsed ? AppColors.surface2 : AppColors.bg),
          ),
          bar,
        ]),
        Expanded(child: list),
      ]);
    }
    // iPhone at rest: no bar, the actions share the large title's row and the
    // list starts under the status bar. The bar only appears once collapsed.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: Stack(children: [
          Positioned.fill(child: list),
          Positioned(top: 0, left: 0, right: 0, child: bar),
        ]),
      ),
    ]);
  }
}

/// The large title that heads a tab-root list.
class LargeTitle extends StatelessWidget {
  const LargeTitle(this.title, {super.key, this.tagline});
  final String title;
  final String? tagline;

  @override
  Widget build(BuildContext context) => Padding(
        // Board: iPhone title row centres on the 56 action row; Android sits
        // 4 under the app bar. Room on the right for the iPhone actions.
        padding: kAndroidLook
            ? const EdgeInsets.fromLTRB(20, 10, 20, 4)
            : const EdgeInsets.fromLTRB(20, 4, 120, 5),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(
            header: true,
            child: _FittedTitle(title),
          ),
          if (tagline != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(tagline!, style: sans(13, color: AppColors.fg3)),
            ),
        ]),
      );
}

/// The large title on one line. At large text scales a single word can
/// outgrow the row and wrap mid-word ('Session' / 's'), so the title shrinks
/// to fit instead; titles too long for one line even scaled down keep the
/// normal word wrap.
class _FittedTitle extends StatelessWidget {
  const _FittedTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    final style = mkLargeTitle();
    return LayoutBuilder(builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final painter = TextPainter(
        text: TextSpan(text: title, style: style),
        maxLines: 1,
        textScaler: scaler,
        textDirection: Directionality.of(context),
      )..layout();
      final room = constraints.maxWidth;
      // Shrink only while the result stays readable; below that, wrap.
      if (painter.width <= room ||
          painter.width <= 0 ||
          room / painter.width < 0.55) {
        return Text(title, style: style);
      }
      final factor = room / painter.width;
      final base = style.fontSize ?? 16;
      return Text(
        title,
        maxLines: 1,
        softWrap: false,
        style: style,
        textScaler:
            TextScaler.linear(scaler.scale(base) / base * factor),
      );
    });
  }
}
