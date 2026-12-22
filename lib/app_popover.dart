import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'mobile_kit/controls.dart' show MkSheetGlass, kIPhoneLook;
import 'mobile_kit/tokens.dart' show MK;
import 'platform.dart';
import 'theme.dart';
import 'widgets.dart';

/// A menu entry that also carries the text the popover search matches.
class AppMenuItem<T> extends PopupMenuItem<T> {
  const AppMenuItem({
    super.key,
    super.value,
    super.enabled,
    super.height,
    super.padding,
    required super.child,
    required this.searchText,
  });

  final String searchText;
}

/// Section label inside a desktop popover.
class AppMenuHeading extends StatelessWidget {
  const AppMenuHeading(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: sans(12.5, weight: FontWeight.w500, color: AppColors.fg3),
  );
}

/// The one popover surface: flat solid fill, hairline, 4pt padding. On
/// iPhone it takes the kit sheet instead (solid surface1), the material of
/// the floating sheet and tab bar; Android and desktop take the flat fill.
class AppPopoverSurface extends StatelessWidget {
  const AppPopoverSurface({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    // The desktop menus are nearly square: 8 pt corners.
    final radius = BorderRadius.circular(kMobile ? R.lg : R.of(8));
    final body =
        Padding(padding: padding ?? EdgeInsets.all(S.s4), child: child);
    if (kIPhoneLook) {
      return DecoratedBox(
        decoration:
            BoxDecoration(borderRadius: radius, boxShadow: overlayShadow),
        child: MkSheetGlass(
          radius: radius,
          child: Material(
            type: MaterialType.transparency,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: MK.hairline),
            ),
            child: body,
          ),
        ),
      );
    }
    // Flat on desktop: the thin edge alone sets the menu off, no shadow.
    return DecoratedBox(
      decoration: BoxDecoration(
          borderRadius: radius, boxShadow: kMobile ? overlayShadow : null),
      child: Material(
        // The menu fill is its #15 plate, one step below surface2.
        color: kMobile ? AppColors.surface2 : PaneRow.menuPlate,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
              color: kMobile ? AppColors.panelOutline : AppColors.lineStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: body,
      ),
    );
  }
}

/// Row body used by the desktop builders: icon, title, optional detail,
/// trailing meta and a check when selected.
class AppPopoverRowBody extends StatelessWidget {
  const AppPopoverRowBody({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.detail,
    this.trailing,
    this.trailingWidget,
    this.danger = false,
    this.selected = false,
    this.disabled = false,
  });

  final String label;
  final String? icon;
  final Widget? leading;
  final String? detail;
  final String? trailing;
  final Widget? trailingWidget;
  final bool danger, selected, disabled;

  @override
  Widget build(BuildContext context) {
    final color = disabled
        ? AppColors.fg3
        : danger
        ? AppColors.danger
        : AppColors.fg1;
    final lead =
        leading ??
        (icon == null
            ? null
            : AppIcon(
                icon!,
                size: 16,
                color: danger ? AppColors.danger : AppColors.fg3,
              ));
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: S.s8),
      child: Row(
        children: [
          if (lead != null) ...[
            SizedBox(width: 16, child: Center(child: lead)),
            SizedBox(width: S.of(10)),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(
                    13,
                    weight: selected ? FontWeight.w500 : FontWeight.w400,
                    color: color,
                  ),
                ),
                if (detail != null)
                  Text(
                    detail!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(
                      11.5,
                      weight: FontWeight.w400,
                      color: AppColors.fg2,
                    ),
                  ),
              ],
            ),
          ),
          if (trailingWidget != null) ...[
            SizedBox(width: S.s8),
            trailingWidget!,
          ],
          if (trailing != null) ...[
            SizedBox(width: S.s8),
            Text(
              trailing!,
              maxLines: 1,
              style: sans(12, weight: FontWeight.w400, color: AppColors.fg2),
            ),
          ],
          if (selected) ...[
            SizedBox(width: S.s8),
            AppIcon('check', size: 14, color: AppColors.fg1),
          ],
        ],
      ),
    );
  }
}

/// Where a popover sits relative to what opened it.
class AppPopoverAnchor {
  const AppPopoverAnchor({
    required this.control,
    required this.vertical,
    this.below = false,
    this.alignEnd = false,
  });

  /// Horizontal reference, in overlay coordinates.
  final Rect control;

  /// Vertical reference (the control, or the composer card above it).
  final Rect vertical;
  final bool below;
  final bool alignEnd;
}

/// Where a popover of [child] size goes in a [size] overlay: under (or above)
/// The anchor, flipping when the preferred side lacks room, clamped on screen.
/// [topReserve] is window chrome an upward menu must not cover (the title strip).
Offset popoverPosition(AppPopoverAnchor anchor, Size size, Size child,
    {double topReserve = 0}) {
  const gap = 6.0, edge = 8.0;
  final spaceBelow = size.height - anchor.vertical.bottom - gap - edge;
  final spaceAbove = anchor.vertical.top - gap - edge - topReserve;
  final below = anchor.below
      ? (spaceBelow >= child.height || spaceBelow >= spaceAbove)
      : !(spaceAbove >= child.height || spaceAbove >= spaceBelow);
  final y = below
      ? anchor.vertical.bottom + gap
      : anchor.vertical.top - gap - child.height;
  final x = anchor.alignEnd
      ? anchor.control.right - child.width
      : anchor.control.left;
  return Offset(
    x.clamp(edge, size.width - child.width - edge),
    y.clamp(edge, size.height - child.height - edge),
  );
}

class _PopoverLayout extends SingleChildLayoutDelegate {
  const _PopoverLayout(this.anchor, this.minWidth, this.maxWidth);
  final AppPopoverAnchor anchor;
  final double minWidth, maxWidth;

  static const _gap = 6.0;
  static const _edge = 8.0;

  // Desktop: the 40 pt window title strip is chrome, never room for a menu.
  static double get _topReserve => kMobile ? 0 : 40;

  double _spaceBelow(Size s) =>
      s.height - anchor.vertical.bottom - _gap - _edge;
  double _spaceAbove(Size s) =>
      anchor.vertical.top - _gap - _edge - _topReserve;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) {
    final room = _spaceBelow(c.biggest) > _spaceAbove(c.biggest)
        ? _spaceBelow(c.biggest)
        : _spaceAbove(c.biggest);
    final preferred = anchor.below
        ? _spaceBelow(c.biggest)
        : _spaceAbove(c.biggest);
    final h = (preferred >= 160 ? preferred : room).clamp(80.0, 560.0);
    return BoxConstraints(
      minWidth: minWidth.clamp(0, c.maxWidth - 2 * _edge),
      maxWidth: maxWidth.clamp(0, c.maxWidth - 2 * _edge),
      maxHeight: h,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) =>
      popoverPosition(anchor, size, child, topReserve: _topReserve);

  @override
  bool shouldRelayout(_PopoverLayout old) =>
      anchor != old.anchor || minWidth != old.minWidth;
}

Future<T?> showAppPopoverMenu<T>(
  BuildContext context, {
  required List<PopupMenuEntry<T>> items,
  required AppPopoverAnchor anchor,
  double minWidth = 280,
  double maxWidth = 360,
  List<PopupMenuEntry<T>> Function(T value)? onStay,
}) {
  return showAnchoredPopover<T>(
    context,
    anchor: anchor,
    minWidth: minWidth,
    maxWidth: maxWidth,
    child: _PopoverMenu<T>(items: items, onStay: onStay),
  );
}

/// The anchored popover shell without the desktop menu chrome: positions
/// [child] beside [anchor] with the same flip-and-clamp rules as
/// [showAppPopoverMenu]. Phone menus (the Quiet overflow) build their own
/// grouped rows on top of this.
Future<T?> showAnchoredPopover<T>(
  BuildContext context, {
  required AppPopoverAnchor anchor,
  required Widget child,
  double minWidth = 200,
  double maxWidth = 320,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.transparent,
    transitionDuration: Motion.quick,
    pageBuilder: (ctx, _, __) => CustomSingleChildLayout(
      delegate: _PopoverLayout(anchor, minWidth, maxWidth),
      child: IntrinsicWidth(child: child),
    ),
    transitionBuilder: (_, animation, __, child) {
      final curve = CurvedAnimation(
        parent: animation,
        curve: Motion.enter,
        reverseCurve: Motion.reverse,
      );
      return FadeTransition(
        opacity: curve,
        child: ScaleTransition(
          scale: Tween(begin: 0.97, end: 1.0).animate(curve),
          alignment: anchor.below
              ? (anchor.alignEnd ? Alignment.topRight : Alignment.topLeft)
              : (anchor.alignEnd
                    ? Alignment.bottomRight
                    : Alignment.bottomLeft),
          child: child,
        ),
      );
    },
  );
}

/// Rows the search and keyboard navigation operate on.
bool _selectable(PopupMenuEntry e) => e is PopupMenuItem && e.enabled;

String _searchText(PopupMenuItem e) =>
    e is AppMenuItem ? e.searchText.toLowerCase() : '';

class _PopoverMenu<T> extends StatefulWidget {
  const _PopoverMenu({required this.items, this.onStay});
  final List<PopupMenuEntry<T>> items;

  /// Takes a pick without closing the menu and returns the rows to show next.
  final List<PopupMenuEntry<T>> Function(T value)? onStay;

  @override
  State<_PopoverMenu<T>> createState() => _PopoverMenuState<T>();
}

class _PopoverMenuState<T> extends State<_PopoverMenu<T>> {
  static const _searchFrom = 8;

  late List<PopupMenuEntry<T>> _items = widget.items;

  late final FocusNode _focus = FocusNode(onKeyEvent: _onKey);
  final _search = TextEditingController();
  final _keys = <int, GlobalKey>{};
  int _active = -1;

  bool get _hasSearch => _items.where(_selectable).length >= _searchFrom;

  List<PopupMenuEntry<T>> get _shown {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return [
      for (final e in _items)
        if (e is PopupMenuItem<T> && e.enabled && _searchText(e).contains(q)) e,
    ];
  }

  List<int> get _rows {
    final shown = _shown;
    return [
      for (var i = 0; i < shown.length; i++)
        if (_selectable(shown[i])) i,
    ];
  }

  @override
  void initState() {
    super.initState();
    _search.addListener(
      () => setState(() => _active = _rows.isEmpty ? -1 : _rows.first),
    );
  }

  @override
  void dispose() {
    _focus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _move(int delta) {
    final rows = _rows;
    if (rows.isEmpty) return;
    final at = rows.indexOf(_active);
    final next = at < 0
        ? (delta > 0 ? 0 : rows.length - 1)
        : (at + delta) % rows.length;
    _setActive(rows[next < 0 ? next + rows.length : next]);
  }

  void _setActive(int i) {
    setState(() => _active = i);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[i]?.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.5);
    });
  }

  void _pick(int i) {
    final e = _shown[i] as PopupMenuItem<T>;
    e.onTap?.call();
    final stay = widget.onStay, value = e.value;
    if (stay != null && value != null) {
      final next = stay(value);
      setState(() => _items = next);
      return;
    }
    Navigator.pop(context, value);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown) {
      _move(1);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _move(-1);
    } else if (k == LogicalKeyboardKey.home) {
      final r = _rows;
      if (r.isNotEmpty) _setActive(r.first);
    } else if (k == LogicalKeyboardKey.end) {
      final r = _rows;
      if (r.isNotEmpty) _setActive(r.last);
    } else if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter) {
      if (_active >= 0 && _active < _shown.length) _pick(_active);
    } else if (k == LogicalKeyboardKey.escape) {
      if (_search.text.isNotEmpty) {
        _search.clear();
      } else {
        Navigator.pop(context);
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    if (_items.any(
      (e) => e is! PopupMenuItem<T> && e is! PopupMenuDivider,
    )) {
      // Custom entries (reaction strip) draw their own surface.
      return Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [for (final e in _items) e],
        ),
      );
    }
    PopupMenuItem<T>? leadingHeading;
    if (!kMobile && _hasSearch && _items.isNotEmpty) {
      final first = _items.first;
      if (first is PopupMenuItem<T> &&
          !first.enabled &&
          (first.child is AppMenuHeading || first.child is Text)) {
        leadingHeading = first;
      }
    }
    final children = <Widget>[];
    var firstGroup = true;
    for (var i = 0; i < shown.length; i++) {
      final e = shown[i];
      if (leadingHeading != null && identical(e, leadingHeading)) continue;
      if (e is PopupMenuDivider) {
        children.add(
          Container(
            height: 1,
            margin: EdgeInsets.symmetric(vertical: kMobile ? S.s4 : 3),
            color: kMobile
                ? AppColors.line
                : Color.lerp(AppColors.line, AppColors.lineStrong, 0.5),
          ),
        );
        continue;
      }
      if (e is! PopupMenuItem<T>) continue;
      if (!e.enabled && e.child is AppMenuHeading) {
        children.add(
          Padding(
            padding: EdgeInsets.fromLTRB(
              S.s8,
              firstGroup ? S.s4 : S.s8 + S.s2,
              S.s8,
              S.s4,
            ),
            child: e.child,
          ),
        );
        firstGroup = false;
        continue;
      }
      firstGroup = false;
      final floor = kMobile ? 30.0 : 28.0;
      final height = e.height < floor ? floor : e.height;
      // Items that bring their own inset (pane menus, rail tools) keep it.
      final pad = e.padding;
      final bare = e.child is AppPopoverRowBody;
      final body = pad != null && pad != EdgeInsets.zero
          ? Padding(padding: pad, child: e.child)
          : (!e.enabled && !bare
                ? Padding(
                    padding: EdgeInsets.symmetric(horizontal: S.s8),
                    child: e.child,
                  )
                : e.child);
      if (!e.enabled) {
        children.add(
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Align(alignment: Alignment.centerLeft, child: body),
          ),
        );
        continue;
      }
      final active = i == _active;
      children.add(
        KeyedSubtree(
          key: _keys.putIfAbsent(i, GlobalKey.new),
          child: MouseRegion(
            onEnter: (_) => setState(() => _active = i),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _pick(i),
              child: Container(
                constraints: BoxConstraints(minHeight: height),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: active
                      ? AppColors.fg1.withValues(alpha: 0.07)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(R.md),
                ),
                child: body,
              ),
            ),
          ),
        ),
      );
    }
    return AppPopoverSurface(
      child: Focus(
        focusNode: _hasSearch ? null : _focus,
        autofocus: !_hasSearch,
        onKeyEvent: _hasSearch ? _onKey : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_hasSearch && !kMobile) ...[
              if (leadingHeading != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(S.s8, S.s4, S.s8, 0),
                  child: leadingHeading.child,
                ),
              // A bare query line over a full-width hairline.
              SizedBox(
                height: 30,
                child: TextField(
                  controller: _search,
                  autofocus: true,
                  style: sans(12.5, color: AppColors.fg1),
                  cursorColor: AppColors.fg1,
                  textAlignVertical: TextAlignVertical.center,
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Search',
                    hintStyle: sans(12.5, color: AppColors.fg3),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              Container(
                height: 1,
                margin: EdgeInsets.only(bottom: S.s4),
                color: Color.lerp(AppColors.line, AppColors.lineStrong, 0.5),
              ),
            ],
            if (_hasSearch && kMobile)
              Padding(
                padding: EdgeInsets.fromLTRB(S.s4, S.s4, S.s4, S.s6),
                child: SizedBox(
                  height: 32,
                  child: TextField(
                    controller: _search,
                    autofocus: true,
                    style: sans(
                      13,
                      weight: FontWeight.w400,
                      color: AppColors.fg1,
                    ),
                    cursorColor: AppColors.fg1,
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.surface1,
                      hintText: 'Search',
                      hintStyle: sans(
                        13,
                        weight: FontWeight.w400,
                        color: AppColors.fg3,
                      ),
                      prefixIcon: Padding(
                        padding: EdgeInsets.only(left: S.s8, right: S.s8),
                        child: AppIcon(
                          'search',
                          size: 14,
                          color: AppColors.fg3,
                        ),
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 0,
                        minHeight: 0,
                      ),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: S.s8,
                        vertical: 8,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(R.md),
                        borderSide: BorderSide(color: AppColors.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(R.md),
                        borderSide: BorderSide(color: AppColors.lineStrong),
                      ),
                    ),
                  ),
                ),
              ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
