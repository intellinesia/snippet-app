import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_activity.dart';
import '../../desk_tokens.dart';
import '../../keyboard_moves.dart';
import '../../motion.dart' show TabShown;
import '../../platform.dart';
import '../../text_size.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_rail.dart' show deskFocusRing;
import '../desk_seam.dart';
import '../desk_tip.dart';
import 'reader_markdown.dart' show readerStrong;
import '../../fill_decoration.dart';

/// Marks the main reader, whose tabs are in the window's strip.
class ReaderInStrip extends InheritedWidget {
  const ReaderInStrip({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReaderInStrip>() != null;

  @override
  bool updateShouldNotify(ReaderInStrip old) => false;
}

/// The band at the top of the desktop reader: 56 high with a line under it.
/// At large text it grows instead of clipping. While the tab strip shows, its
/// buttons move into the strip and the band itself goes, so the tabs and the
/// header share one row; the tab already names the page.
class ReaderHeader extends StatefulWidget {
  const ReaderHeader({
    super.key,
    this.leading = const [],
    this.title,
    this.detail,
    this.status,
    this.actions = const [],
    this.child,
  });

  static const double height = 48;

  final List<Widget> leading;
  final String? title;

  /// Beside the title: a group's members, or what an agent is doing.
  final String? detail;
  final Widget? status;
  final List<Widget> actions;

  /// Replaces everything in the band, for the search field.
  final Widget? child;

  @override
  State<ReaderHeader> createState() => _ReaderHeaderState();
}

class _ReaderHeaderState extends State<ReaderHeader> {
  final _owner = Object();

  void _hand(List<Widget>? leading) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final seam = DeskSeam.instance;
      if (leading == null) {
        if (seam.header.value?.owner == _owner) seam.header.value = null;
        return;
      }
      if (!mounted) return;
      seam.header.value =
          (owner: _owner, leading: leading, actions: widget.actions);
    });
  }

  @override
  void dispose() {
    final seam = DeskSeam.instance;
    final owner = _owner;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (seam.header.value?.owner == owner) seam.header.value = null;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: DeskSeam.instance.stage,
      builder: (context, stage, _) {
        final leading = [
          // Outside the desktop shell there is no list to hide.
          if (stage != null && DeskSeam.instance.toggleList != null)
            ReaderIconButton(
              'panel-left',
              key: const ValueKey('reader-list-toggle'),
              tooltip: stage.listShown ? 'Hide list' : 'Show list',
              shortcut: kMacOS ? '⌘ B' : 'Ctrl+B',
              onTap: () => DeskSeam.instance.toggleList?.call(),
            ),
          ...widget.leading,
        ];
        return ValueListenableBuilder<bool>(
          valueListenable: DeskSeam.instance.stripOn,
          builder: (context, stripOn, _) {
            final merged = stripOn &&
                stage != null &&
                widget.child == null &&
                ReaderInStrip.of(context) &&
                TabShown.of(context);
            _hand(merged ? leading : null);
            if (merged) {
              return const SizedBox.shrink(key: ValueKey('reader-header'));
            }
            return _band(context, leading);
          },
        );
      });

  Widget _band(BuildContext context, List<Widget> leading) {
    final title = widget.title;
    final detail = widget.detail;
    final status = widget.status;
    final actions = widget.actions;
    final child = widget.child;
    Theme.of(context);
    return Container(
      key: const ValueKey('reader-header'),
      constraints: const BoxConstraints(minHeight: ReaderHeader.height),
      padding: EdgeInsets.only(left: leading.isEmpty ? 24 : 12, right: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: child ??
          Row(children: [
            for (final (i, w) in leading.indexed) ...[
              if (i > 0) const SizedBox(width: 2),
              w,
            ],
            if (leading.isNotEmpty) const SizedBox(width: 10),
            Expanded(
              child: Row(children: [
                if (title != null)
                  Flexible(
                    child: Semantics(
                      header: true,
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: readerStrong(15.5,
                              height: 20 / 15.5, spacing: -0.012 * 15.5)),
                    ),
                  ),
                if ((detail ?? '').isNotEmpty) ...[
                  if (title != null) const SizedBox(width: 10),
                  Flexible(
                    child: Text(detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13.5,
                            height: 20 / 13.5, color: Desk.readerHeaderText)),
                  ),
                ],
                if (status != null) ...[const SizedBox(width: 12), status],
              ]),
            ),
            for (final w in actions) ...[const SizedBox(width: 10), w],
          ]),
    );
  }
}

/// A 34px square button in the header or composer.
class ReaderIconButton extends StatefulWidget {
  const ReaderIconButton(
    this.icon, {
    super.key,
    required this.tooltip,
    this.shortcut,
    required this.onTap,
    this.selected = false,
    this.iconSize = 18,
    this.size = 34,
  });

  final String icon;
  final String tooltip;
  final String? shortcut;
  final VoidCallback? onTap;
  final bool selected;
  final double iconSize;
  final double size;

  @override
  State<ReaderIconButton> createState() => _ReaderIconButtonState();
}

class _ReaderIconButtonState extends State<ReaderIconButton> {
  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    final ink = widget.selected ? Desk.onSelected : Desk.readerIcon;
    return ReaderPressable(
      tooltip: widget.tooltip,
      shortcut: widget.shortcut,
      selected: widget.selected,
      onTap: widget.onTap,
      radius: 10,
      fill: widget.selected ? Desk.selectedFill : null,
      hoverFill: widget.selected ? Desk.selectedFill : Desk.raisedHover,
      child: SizedBox.square(
        dimension: scaledChrome(context, widget.size),
        child: Center(
          child: AppIcon(widget.icon,
              size: widget.iconSize,
              color: on ? ink : ink.withValues(alpha: 0.4)),
        ),
      ),
    );
  }
}

/// A 32px labelled button in the header.
class ReaderTextButton extends StatelessWidget {
  const ReaderTextButton(
    this.label, {
    super.key,
    required this.icon,
    required this.onTap,
    this.primary = false,
  });

  final String label;
  final String icon;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final ink = primary ? AppColors.accentFg : AppColors.fg1;
    final fill = primary ? AppColors.accent : Desk.raisedFill;
    return ReaderPressable(
      label: label,
      onTap: onTap,
      radius: Desk.buttonRadius(28),
      fill: fill,
      outlined: !primary,
      hoverFill:
          primary ? AppColors.accent.withValues(alpha: 0.88) : Desk.raisedHover,
      child: Stack(children: [
        if (primary)
          Positioned.fill(
              child: ReaderPrimaryEdge(radius: Desk.buttonRadius(28))),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label,
                  maxLines: 1,
                  softWrap: false,
                  style: sans(13.5,
                      height: 20 / 13.5, weight: FontWeight.w500, color: ink)),
              const SizedBox(width: 7),
              AppIcon(icon, size: 15, color: ink),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// The 1px light along the top edge of every primary button.
class ReaderPrimaryEdge extends StatelessWidget {
  const ReaderPrimaryEdge({super.key, this.radius = 10});
  final double radius;

  @override
  Widget build(BuildContext context) => ClipPath(
        clipper: _TopEdge(radius),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            color: Desk.primaryEdge,
          ),
        ),
      );
}

/// What a 1px inset highlight leaves visible: the box less itself, 1px down.
class _TopEdge extends CustomClipper<Path> {
  const _TopEdge(this.radius);
  final double radius;

  @override
  Path getClip(Size size) {
    final box =
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    return Path.combine(PathOperation.difference, Path()..addRRect(box),
        Path()..addRRect(box.shift(const Offset(0, 1))));
  }

  @override
  bool shouldReclip(_TopEdge old) => old.radius != radius;
}

/// Hover fade, keyboard focus ring, Enter and Space, and a spoken label for
/// any reader button.
class ReaderPressable extends StatefulWidget {
  const ReaderPressable({
    super.key,
    required this.child,
    required this.onTap,
    required this.radius,
    this.tooltip,
    this.shortcut,
    this.label,
    this.fill,
    this.hoverFill,
    this.selected,
    this.outlined = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final String? tooltip;

  /// Shown under [tooltip].
  final String? shortcut;

  /// Spoken instead of [tooltip] when they differ.
  final String? label;
  final Color? fill;
  final Color? hoverFill;
  final bool? selected;

  /// A grey button, which shows its edge while it can be pressed.
  final bool outlined;

  @override
  State<ReaderPressable> createState() => _ReaderPressableState();
}

class _ReaderPressableState extends State<ReaderPressable>
    with KeyFocusMark, KeyFocusRing {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    // A grey button with no fill of its own gets a quiet one: buttons are
    // flat, so the fill is what sets it apart from the page.
    final quiet = widget.outlined && widget.fill == null
        ? AppColors.fg1.withValues(alpha: on ? 0.07 : 0.04)
        : null;
    final base = widget.fill ?? quiet ?? Colors.transparent;
    final shape = BorderRadius.circular(widget.radius);
    final w = FocusableActionDetector(
      enabled: on,
      mouseCursor: on ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onFocusChange: focusChanged,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap?.call();
          return null;
        }),
      },
      // Inside the detector, so a screen reader also hears that it has focus.
      child: Semantics(
        button: true,
        enabled: on,
        selected: widget.selected,
        label: widget.label ?? widget.tooltip,
        onTap: widget.onTap,
        excludeSemantics: widget.label != null || widget.tooltip != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: reduceMotion(context)
                ? Duration.zero
                : const Duration(milliseconds: 100),
            decoration: FillDecoration(
                color: on && _hover
                    ? widget.hoverFill ??
                        (quiet != null
                            ? AppColors.fg1.withValues(alpha: 0.11)
                            : base)
                    : base,
                borderRadius: shape),
            foregroundDecoration: deskFocusRing(keyRing, widget.radius,
                    // Too faint on the bright main fill.
                    outside: on && widget.fill == AppColors.accent) ??
                Desk.buttonOutline(widget.radius, on && widget.outlined),
            child: widget.child,
          ),
        ),
      ),
    );
    return widget.tooltip == null
        ? w
        : IconName(widget.tooltip!,
            shortcut: widget.shortcut, excludeFromSemantics: true, child: w);
  }
}

/// Shows or hides the shell's side panel, the same on every kind of chat.
class ReaderPanelButton extends StatelessWidget {
  const ReaderPanelButton({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: DeskSeam.instance.sidePanelOpen,
        builder: (_, open, __) => ReaderIconButton(
          'panel-right',
          key: const ValueKey('reader-side-panel'),
          tooltip: open ? 'Hide side panel' : 'Show side panel',
          selected: open,
          onTap: () => DeskSeam.instance.toggleSidePanel?.call(),
        ),
      );
}

/// The one amber thing in the header: something here waits for the user, and
/// for how long.
class ReaderNeedsYou extends StatefulWidget {
  const ReaderNeedsYou({super.key, this.label = 'Needs you', this.since});

  final String label;
  final DateTime? since;

  @override
  State<ReaderNeedsYou> createState() => _ReaderNeedsYouState();
}

class _ReaderNeedsYouState extends State<ReaderNeedsYou> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = ActivityPoll(const Duration(seconds: 30), (_) {
      if (mounted && widget.since != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final since = widget.since;
    final age =
        since == null ? '' : waitLabel(DateTime.now().difference(since));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      AppIcon('hand', size: 14, color: AppColors.run),
      const SizedBox(width: 6),
      Text(age.isEmpty ? widget.label : '${widget.label} $age',
          maxLines: 1,
          softWrap: false,
          style: sans(13.5,
              height: 20 / 13.5,
              weight: FontWeight.w500,
              color: AppColors.run)),
    ]);
  }
}

/// Daemon times are Unix seconds, 0 when unknown.
DateTime? sinceOf(int seconds) =>
    seconds <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(seconds * 1000);

/// "4m", "2h" or "3d"; nothing in the first minute.
String waitLabel(Duration d) => d.inMinutes < 1
    ? ''
    : d.inHours < 1
        ? '${d.inMinutes}m'
        : d.inDays < 1
            ? '${d.inHours}h'
            : '${d.inDays}d';

/// The reader's height, so the composer can stop growing at 40% of it.
class ReaderBox extends InheritedWidget {
  const ReaderBox({super.key, required this.height, required super.child});

  final double height;

  static Widget wrap(Widget child) => LayoutBuilder(
      builder: (_, box) => ReaderBox(height: box.maxHeight, child: child));

  static double heightOf(BuildContext context) {
    final h = context.dependOnInheritedWidgetOfExactType<ReaderBox>()?.height;
    return h != null && h.isFinite ? h : MediaQuery.sizeOf(context).height;
  }

  @override
  bool updateShouldNotify(ReaderBox old) => old.height != height;
}
