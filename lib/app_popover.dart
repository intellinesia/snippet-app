import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'mobile_kit/controls.dart' show MkSheetGlass, kIPhoneLook;
import 'mobile_kit/tokens.dart' show MK;
import 'desk/desk_tip.dart' show DeskTip;
import 'desk_tokens.dart';
import 'name_value_line.dart';
import 'platform.dart';
import 'text_size.dart';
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
    style: kMobile
        ? sans(12.5, weight: FontWeight.w500, color: AppColors.fg3)
        : sans(12, height: 16 / 12, weight: W.label, color: AppColors.fg2),
  );
}

/// Desktop frosted glass: what is behind shows through blurred, under a tint
/// of the surface, with a faint edge and no shadow. Every desktop menu,
/// dropdown and popover sits on it, and so does the rail.
/// The narrowest a desktop menu gets; past it, each menu fits its rows.
const double kMenuMinWidth = 168;

class DeskGlass extends StatelessWidget {
  const DeskGlass(
      {super.key,
      required this.child,
      this.radius = 13,
      this.tint});
  final Widget child;
  final double radius;

  /// Replaces the surface tint, for glass over the window's own ground.
  final Color? tint;

  // See-through enough that the blurred page reads behind it. In dark it
  // is a deep, near-black smoke rather than a grey, so a menu stays dark
  // and readable even over a bright page.
  static Color get surfaceTint => Desk.light
      ? const Color(0x99F7F7F8)
      : const Color(0xD918191C);

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    // No shadow, in light or dark: the glass and a faint edge set it apart.
    return DecoratedBox(
      decoration: const BoxDecoration(),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Material(
            color: tint ?? surfaceTint,
            // A faint light along the top edge, as glass catches it.
            shape: RoundedRectangleBorder(
              borderRadius: r,
              side: BorderSide(
                  color: AppColors.fg1.withValues(alpha: Desk.light ? 0.09 : 0.08)),
            ),
            // A soft sheen from the top, as light catches glass.
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: Desk.light ? 0.28 : 0.05),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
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
    final radius = BorderRadius.circular(kMobile ? R.lg : 9);
    final body = Padding(
        padding: padding ?? EdgeInsets.all(kMobile ? S.s4 : 6), child: child);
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
    if (!kMobile) return DeskGlass(radius: 13, child: body);
    return DecoratedBox(
      decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: kMobile
              ? overlayShadow
              : const [
                  BoxShadow(
                      color: Color(0x22000000),
                      offset: Offset(0, 8),
                      blurRadius: 20)
                ]),
      child: Material(
        color: kMobile ? AppColors.surface2 : AppColors.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
              color: kMobile ? AppColors.panelOutline : AppColors.border2),
        ),
        clipBehavior: Clip.antiAlias,
        child: body,
      ),
    );
  }
}

/// Whether a desktop menu has icons, so a row without one keeps the text edge.
class _MenuIcons extends InheritedWidget {
  const _MenuIcons({required this.on, required super.child});
  final bool on;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MenuIcons>()?.on ?? false;

  @override
  bool updateShouldNotify(_MenuIcons old) => on != old.on;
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
    this.labelLines = 1,
    this.trailingStyle,
  });

  final String label;

  /// The value's style, where it isn't the usual quiet text (a path in mono).
  final TextStyle? trailingStyle;

  /// Lines the label may take, as a question's words in a list of them.
  final int labelLines;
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
    // Desktop rows show their icon, as the + menu does; in a menu with
    // icons a row without one keeps the same text edge.
    final lead = leading ??
        (icon == null
            ? (!kMobile && _MenuIcons.of(context)
                ? const SizedBox(width: 15)
                : null)
            : AppIcon(
                icon!,
                size: kMobile ? 16 : 15,
                color: danger
                    ? AppColors.danger
                    : kMobile
                        ? AppColors.fg3
                        : AppColors.fg2,
              ));
    return Padding(
      padding: EdgeInsets.symmetric(
          horizontal: kMobile ? S.s8 : 10,
          vertical: !kMobile && detail != null ? 2 : 0),
      child: Row(
        children: [
          if (lead != null) ...[
            lead,
            SizedBox(width: kMobile ? 8 : 10),
          ],
          Expanded(
            child: Builder(builder: (context) {
              final words = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: labelLines,
                      overflow: TextOverflow.ellipsis,
                      style: sans(
                        13,
                        height: kMobile ? null : 20 / 13,
                        weight: selected && kMobile
                            ? FontWeight.w500
                            : FontWeight.w400,
                        color: color,
                      ),
                    ),
                    if (detail != null)
                      Text(
                        detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(
                          kMobile ? 11.5 : 12,
                          height: kMobile ? null : 16 / 12,
                          weight: FontWeight.w400,
                          color: AppColors.fg2,
                        ),
                      ),
                  ],
                );
              final value = trailing;
              if (value == null) return words;
              // The name always shows; the value after it gives way.
              final fit = FitText(value,
                  style: trailingStyle ??
                      sans(kMobile ? 12 : 12.5,
                          weight: FontWeight.w400,
                          color: kMobile ? AppColors.fg2 : AppColors.fg3));
              return NameValueLine(
                gap: S.s8,
                name: words,
                value: kMobile ? fit : DeskTip(title: value, child: fit),
              );
            }),
          ),
          if (trailingWidget != null) ...[
            SizedBox(width: S.s8),
            trailingWidget!,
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
    this.alignCentre = false,
  });

  /// Centred on the control, as a list opened from a centred label.
  final bool alignCentre;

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
  final x = anchor.alignCentre
      ? anchor.control.center.dx - child.width / 2
      : anchor.alignEnd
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
    // The roomier side bounds the menu, so a menu that does not fit on its
    // preferred side flips instead of being cut short there.
    final h = room.clamp(80.0, 560.0);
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
  double minWidth = kMenuMinWidth,
  double maxWidth = 340,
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
  double minWidth = kMenuMinWidth,
  double maxWidth = 340,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.transparent,
    transitionDuration: Motion.quick,
    pageBuilder: (ctx, _, __) {
      // Phones: lay out inside the safe area and above the keyboard.
      final media = MediaQuery.of(ctx);
      final inset = kMobile
          ? media.padding.copyWith(
              bottom: math.max(media.padding.bottom, media.viewInsets.bottom))
          : EdgeInsets.zero;
      return Padding(
        padding: inset,
        child: CustomSingleChildLayout(
          delegate: _PopoverLayout(
              AppPopoverAnchor(
                control: anchor.control.shift(-inset.topLeft),
                vertical: anchor.vertical.shift(-inset.topLeft),
                below: anchor.below,
                alignEnd: anchor.alignEnd,
                alignCentre: anchor.alignCentre,
              ),
              minWidth,
              maxWidth),
          child: IntrinsicWidth(child: child),
        ),
      );
    },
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
          alignment: anchor.alignCentre
              ? (anchor.below ? Alignment.topCenter : Alignment.bottomCenter)
              : anchor.below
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

  // Search would drop the headings a menu of several choices is read by.
  bool get _hasSearch =>
      widget.onStay == null &&
      _items.where(_selectable).length >= _searchFrom;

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
    // Opens at the current choice, which may be far down a long list.
    final now = kMobile ? -1 : _items.indexWhere(_chosen);
    if (now >= 0) _setActive(now);
    var query = '';
    _search.addListener(() {
      // Taking focus moves the caret, which is not a search.
      if (_search.text == query) return;
      query = _search.text;
      setState(() => _active = _rows.isEmpty ? -1 : _rows.first);
    });
  }

  static bool _chosen(PopupMenuEntry e) {
    if (e is! PopupMenuItem || !e.enabled) return false;
    final body = e.child;
    return body is AppPopoverRowBody && body.selected;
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
    if (i != _active) setState(() => _active = i);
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
    final children = <Widget>[];
    var firstGroup = true;
    for (var i = 0; i < shown.length; i++) {
      final e = shown[i];
      if (e is PopupMenuDivider) {
        children.add(
          Container(
            height: 1,
            margin: kMobile
                ? EdgeInsets.symmetric(vertical: S.s4)
                : const EdgeInsets.fromLTRB(10, 6, 10, 6),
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
              kMobile ? S.s8 : 10,
              firstGroup ? S.s4 : S.s8 + S.s2,
              kMobile ? S.s8 : 10,
              S.s4,
            ),
            child: e.child,
          ),
        );
        firstGroup = false;
        continue;
      }
      firstGroup = false;
      final floor = kMobile ? 30.0 : scaledChrome(context, 32);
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
            child: Semantics(
              button: true,
              selected: _chosen(e) ? true : null,
              child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _pick(i),
              child: Container(
                constraints: BoxConstraints(minHeight: height),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: !active
                      ? Colors.transparent
                      : kMobile
                          ? AppColors.fg1.withValues(alpha: 0.07)
                          : Desk.hoverFill,
                  borderRadius: BorderRadius.circular(kMobile ? R.md : 6),
                ),
                child: body,
              ),
            ),
            ),
          ),
        ),
      );
    }
    final icons = _items.any((e) =>
        e is PopupMenuItem<T> &&
        e.child is AppPopoverRowBody &&
        (e.child as AppPopoverRowBody).icon != null);
    return _MenuIcons(
      on: icons,
      child: AppPopoverSurface(
      child: Focus(
        focusNode: _hasSearch ? null : _focus,
        autofocus: !_hasSearch,
        onKeyEvent: _hasSearch ? _onKey : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_hasSearch && !kMobile)
              // A small filled field, no line under it.
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 2, 2, 6),
                child: Container(
                  height: scaledChrome(context, 30),
                  decoration: BoxDecoration(
                    color: AppColors.fg1.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: TextField(
                    controller: _search,
                    autofocus: true,
                    style: sans(13, color: AppColors.fg1),
                    cursorColor: AppColors.fg1,
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: 'Search',
                      hintStyle: sans(13, color: AppColors.fg3),
                      prefixIcon: Padding(
                        padding: const EdgeInsets.fromLTRB(9, 0, 7, 0),
                        child:
                            AppIcon('search', size: 14, color: AppColors.fg3),
                      ),
                      prefixIconConstraints: const BoxConstraints(),
                      contentPadding: const EdgeInsets.symmetric(vertical: 7),
                    ),
                  ),
                ),
              ),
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
    ));
  }
}
