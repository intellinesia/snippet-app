import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../motion_column.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../toast_avoid.dart';
import '../widgets.dart';
import 'tokens.dart';

/// Height of the pinned search row that replaces a tab root's header.
const double kMkSearchBarHeight = 64;

/// How far search mode has opened, 0 to 1, for [MkSearchBar] to follow:
/// [motion] is eased for size and position, [progress] stays linear for
/// opacity. [CollapsingRoot] provides it; without one the bar shows open.
class MkSearchReveal extends InheritedWidget {
  const MkSearchReveal(
      {super.key,
      required this.motion,
      required this.progress,
      required super.child});
  final Animation<double> motion;
  final Animation<double> progress;

  static MkSearchReveal? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MkSearchReveal>();

  static Animation<double> motionOf(BuildContext context) =>
      _of(context)?.motion ?? kAlwaysCompleteAnimation;

  static Animation<double> progressOf(BuildContext context) =>
      _of(context)?.progress ?? kAlwaysCompleteAnimation;

  @override
  bool updateShouldNotify(MkSearchReveal old) =>
      old.motion != motion || old.progress != progress;
}

/// The active-search header for a phone list: it takes the place of the
/// actions bar and the large title together, so the keyboard leaves the
/// results most of the screen. Android leads with back; iPhone ends with
/// Cancel. It focuses itself on open, shows clear once there is text, and
/// system back closes it before leaving the page.
class MkSearchBar extends StatefulWidget {
  const MkSearchBar({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onClose,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  State<MkSearchBar> createState() => _MkSearchBarState();
}

class _MkSearchBarState extends State<MkSearchBar> {
  final _focus = FocusNode(debugLabel: 'mk-search');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  Animation<double>? _reveal;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = MkSearchReveal.progressOf(context);
    if (r == _reveal) return;
    _reveal?.removeStatusListener(_onReveal);
    _reveal = r..addStatusListener(_onReveal);
  }

  // Reopened mid-close: the same state comes back, so focus it again.
  void _onReveal(AnimationStatus s) {
    if (s == AnimationStatus.forward && mounted) _focus.requestFocus();
  }

  @override
  void dispose() {
    _reveal?.removeStatusListener(_onReveal);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    final field = MkSearchInput(
      controller: widget.controller,
      hint: widget.hint,
      onChanged: widget.onChanged,
      focusNode: _focus,
    );
    final close = a
        ? Semantics(
            button: true,
            label: 'Close search',
            excludeSemantics: true,
            child: TapDetector(
              key: const ValueKey('mk-search-close'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onClose,
              child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                      child: AppIcon('arrow-left',
                          size: 20, color: AppColors.fg1))),
            ),
          )
        : Semantics(
            button: true,
            label: 'Close search',
            excludeSemantics: true,
            child: TapDetector(
              key: const ValueKey('mk-search-close'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onClose,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    widthFactor: 1,
                    child: Text('Cancel',
                        style: sans(16, weight: W.label, color: AppColors.fg1)),
                  ),
                ),
              ),
            ),
          );
    // Grows out of the trailing Search action; reduced motion only fades.
    final reduce = reduceMotion(context);
    final fade = MkSearchReveal.progressOf(context)
        .drive(CurveTween(curve: const Interval(0, 0.6)));
    final pill = reduce
        ? field
        : Align(
            alignment: AlignmentDirectional.centerEnd,
            child: SizeTransition(
              sizeFactor: MkSearchReveal.motionOf(context)
                  .drive(Tween(begin: 0.3, end: 1.0)),
              axis: Axis.horizontal,
              alignment: AlignmentDirectional.centerEnd,
              child: field,
            ),
          );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onClose();
      },
      child: ToastAvoid(
        child: SizedBox(
          height: kMkSearchBarHeight,
          child: Padding(
            // Clear of the status bar above and the context row below.
            padding: a
                ? const EdgeInsets.fromLTRB(4, 8, 16, 8)
                : const EdgeInsets.fromLTRB(16, 10, 4, 10),
            child: Row(children: [
              if (a) ...[
                FadeTransition(opacity: fade, child: close),
                const SizedBox(width: 4)
              ],
              Expanded(child: FadeTransition(opacity: fade, child: pill)),
              if (!a) ...[
                const SizedBox(width: 4),
                FadeTransition(opacity: fade, child: close)
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// The one phone search field: 44 high, r12 with a leading glyph on iPhone;
/// a 48 pill on Android. Clear shows whenever there is text. [autofocus] is
/// for surfaces opened on purpose (a sheet, a search screen), never for a
/// field that is simply on the page when it loads.
class MkSearchInput extends StatefulWidget {
  const MkSearchInput({
    super.key,
    required this.controller,
    required this.hint,
    this.onChanged,
    this.focusNode,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<MkSearchInput> createState() => _MkSearchInputState();
}

class _MkSearchInputState extends State<MkSearchInput> {
  FocusNode? _own;
  FocusNode get _focus => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  void _clear() {
    widget.controller.clear();
    widget.onChanged?.call('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    final h = a ? 48.0 : 44.0;
    return Container(
      height: h,
      padding: EdgeInsets.only(left: a ? 20 : 12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(a ? h / 2 : 12),
      ),
      child: Row(children: [
        if (!a) ...[
          AppIcon('search', size: 16, color: AppColors.fg3),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Semantics(
            textField: true,
            label: widget.hint,
            child: TextField(
              key: const ValueKey('mk-search-input'),
              controller: widget.controller,
              focusNode: _focus,
              autofocus: widget.autofocus,
              onChanged: widget.onChanged,
              textInputAction: TextInputAction.search,
              style: sans(a ? 16 : 15, color: AppColors.fg1),
              cursorColor: AppColors.fg1,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: widget.hint,
                hintStyle: sans(a ? 16 : 15, color: AppColors.fg3),
              ),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: widget.controller,
          builder: (_, __) => widget.controller.text.isEmpty
              ? SizedBox(width: a ? 16 : 8)
              : Semantics(
                  button: true,
                  label: 'Clear search',
                  excludeSemantics: true,
                  child: TapDetector(
                    key: const ValueKey('mk-search-clear'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _clear,
                    child: SizedBox(
                      width: h,
                      height: h,
                      child: Center(
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                              color: AppColors.fg3, shape: BoxShape.circle),
                          child: Center(
                              child: AppIcon('x',
                                  size: 12, color: AppColors.surface2)),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ]),
    );
  }
}

/// The quiet no-result line for inline and sheet search: one line of fg3
/// copy, no illustration.
class MkSearchNoResults extends StatelessWidget {
  const MkSearchNoResults(this.query,
      {super.key,
      this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 14)});
  final String query;

  /// Lines the copy up with the rows; hosts that already inset pass less.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
        key: const ValueKey('mk-search-no-results'),
        padding: padding,
        child: Text('No results for \u201c${query.trim()}\u201d',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(15, color: AppColors.fg3)),
      );
}

/// A phone list as slivers: [children] scroll as one list, then [empty]
/// (when given) fills what is left of the viewport. Dragging the list puts
/// the keyboard away.
/// Past this many rows a list is built lazily and does not ease.
const _easeLimit = 120;

class MkScrollList extends StatelessWidget {
  const MkScrollList({
    super.key,
    required this.children,
    this.empty,
    this.bottom,
  });

  final List<Widget> children;
  final Widget? empty;

  /// Space under the last row; defaults to the floating bar's clearance.
  final double? bottom;

  @override
  Widget build(BuildContext context) {
    final clear = bottom ?? MK.bottomClearance(context);
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        // Rows that arrive, change section or go ease in and out and the
        // rows under them slide. A very long list stays lazy instead.
        if (children.length <= _easeLimit)
          SliverToBoxAdapter(child: MotionColumn(children: children))
        else
          SliverList(delegate: SliverChildListDelegate(children)),
        if (empty != null)
          MkFillEmpty(child: empty!)
        else
          SliverToBoxAdapter(child: SizedBox(height: clear)),
      ],
    );
  }
}

/// The empty block of a list: it takes the viewport left under the header,
/// less the bottom bar (or keyboard), so the state centres in what the user
/// can actually see. Never shorter than [minHeight], so a tall header or an
/// open keyboard cannot squeeze it away; it scrolls instead.
class MkFillEmpty extends StatelessWidget {
  const MkFillEmpty({super.key, required this.child, this.minHeight = 240});
  final Widget child;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // With the keyboard up the host has already shrunk the viewport.
    final bottom = mq.viewInsets.bottom > 0 ? 8.0 : MK.bottomClearance(context);
    return SliverLayoutBuilder(builder: (context, c) {
      final left = c.viewportMainAxisExtent - c.precedingScrollExtent - bottom;
      return SliverToBoxAdapter(
        child: SizedBox(
          height: math.max(left, minHeight),
          child: child,
        ),
      );
    });
  }
}

/// The house "search found nothing" state. [scope] names the filter in
/// force (Working, Canvases) so the user knows why nothing showed.
class MkSearchEmpty extends StatelessWidget {
  const MkSearchEmpty(
      {super.key, required this.query, this.scope, required this.onClear});
  final String query;
  final String? scope;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => EmptyState(
        key: const ValueKey('mk-search-empty'),
        mood: EmptyMood.search,
        title: 'No results for “${query.trim()}”',
        body: scope == null
            ? 'Check the spelling or try another word.'
            : 'Nothing in $scope matches. Try another word, or All.',
        action: StateButton('Clear search', onTap: onClear),
      );
}
