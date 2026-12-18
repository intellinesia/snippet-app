import 'package:flutter/material.dart';

import '../../glass.dart' show StatusInset;
import '../../theme.dart';
import '../../toast_avoid.dart';
import '../../mobile_kit.dart';
import '../new_menu.dart' show NewKind, phoneCreate, PhoneCreateButton;

/// Quiet mobile L1: a compact header (the 20 semibold title on the same
/// row as the right-side controls — over a list that starts ~112pt down.
/// Setting [searchBar] swaps the header for the search field and its pinned
/// filter context until it closes (instant with reduced motion).
class CollapsingRoot extends StatefulWidget {
  const CollapsingRoot(
      {super.key,
      required this.title,
      required this.child,
      this.actions = const [],
      this.leading,
      this.searchBar,
      this.searchContext,
      this.create});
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

  /// What this page can make: the shell's create button ends its bar and
  /// offers only these. Null leaves it out (pages with their own call to
  /// action, and pushed pages).
  final Set<NewKind>? create;
  final Widget child;

  @override
  State<CollapsingRoot> createState() => _CollapsingRootState();
}

class _CollapsingRootState extends State<CollapsingRoot>
    with SingleTickerProviderStateMixin {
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
  // Search swaps the list's parent; the key moves it instead of rebuilding it.
  final _listKey = GlobalKey(debugLabel: 'mk-collapsing-list');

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
    final a = kAndroidLook;
    // iPhone groups header actions in one glass capsule; Android joins two
    // or more into one connected tonal group, and leaves a lone icon bare.
    final group = widget.actions.isEmpty
        ? null
        : a
            ? widget.actions.length > 1
                ? MkConnectedIcons(children: widget.actions)
                : Row(mainAxisSize: MainAxisSize.min, children: widget.actions)
            : MkGlass(
                radius: 22,
                child: SizedBox(
                  height: 44,
                  child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: widget.actions),
                ),
              );
    Widget? trailingFor(VoidCallback? create) {
      if (group == null && create == null) return null;
      return Padding(
        padding: EdgeInsets.only(
            right: !a
                ? 8
                : create == null && widget.actions.length > 1
                    ? 12
                    : 0),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (group != null) group,
          if (create != null) ...[
            if (group != null)
              SizedBox(
                  width: !a
                      ? 8
                      : widget.actions.length > 1
                          ? 4
                          : 0),
            PhoneCreateButton(onTap: create),
          ],
        ]),
      );
    }

    final kinds = widget.create;
    final actions = kinds != null && kinds.isNotEmpty
        ? ValueListenableBuilder<void Function(Set<NewKind>)?>(
            valueListenable: phoneCreate,
            builder: (_, open, __) =>
                trailingFor(open == null ? null : () => open(kinds)) ??
                const SizedBox.shrink())
        : trailingFor(null);
    final bar = ToastAvoid(
      child: MkCompactHeader(
        title: widget.title,
        leading: widget.leading,
        trailing: actions,
      ),
    );
    final list = KeyedSubtree(
      key: _listKey,
      child: PrimaryScrollController(
        controller: _scroll,
        automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
        child: widget.child,
      ),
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
                border:
                    Border(bottom: BorderSide(width: 0.5, color: MK.hairline)),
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
      FadeTransition(opacity: _restFade, child: _rest(bar, list)),
      if (header != null)
        Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
                child: FadeTransition(opacity: _blockFade, child: header))),
    ]);
  }

  Widget _rest(Widget bar, Widget list) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [bar, Expanded(child: list)],
      );
}
