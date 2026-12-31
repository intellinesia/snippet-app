import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../glass.dart';
import '../platform.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart';
import 'tokens.dart';
import '../fill_decoration.dart';

/// True where phone surfaces take the iPhone kit form (glass sheets and
/// menus); false on Android and on desktop.
bool get kIPhoneLook => kMobile && !kAndroidLook;

/// iPhone floating material for sheets and anchored menus: an opaque
/// surface1 (or [color]), clipped to [radius]. No blur sits behind it.
class MkSheetGlass extends StatelessWidget {
  const MkSheetGlass(
      {super.key, required this.radius, required this.child, this.color});
  final BorderRadius radius;
  final Widget child;

  /// Replaces the tint; an opaque colour opts the surface out of see-through.
  final Color? color;

  @override
  Widget build(BuildContext context) => ClipRRect(
      borderRadius: radius,
      child: ColoredBox(color: color ?? AppColors.surface1, child: child));
}

/// The control layer surface. iPhone: frosted glass with a soft lift.
/// Android: a flat tonal container. [radius] null means a circle.
class MkGlass extends StatelessWidget {
  const MkGlass({super.key, required this.child, this.radius, this.tonal});
  final Widget child;
  final double? radius;

  /// Android fill; defaults to surface2.
  final Color? tonal;

  @override
  Widget build(BuildContext context) {
    final shape = radius == null ? BoxShape.circle : BoxShape.rectangle;
    final br = radius == null ? null : BorderRadius.circular(radius!);
    if (kAndroidLook) {
      return DecoratedBox(
        decoration: BoxDecoration(
            color: tonal ?? AppColors.surface2, shape: shape, borderRadius: br),
        child: child,
      );
    }
    final glass = Glass(
      radius: br,
      tint: MK.glassFill,
      child: child,
    );
    // Light glass is see-through enough that a shadow painted under it
    // shows as a grey band across the control's lower half. Paint the lift
    // only outside the shape there, so the frosted face stays clean.
    if (MK.light) {
      return CustomPaint(
        painter: _OuterShadow(color: MK.glassShadow, radius: br),
        child: glass,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: shape,
        borderRadius: br,
        boxShadow: [
          BoxShadow(
              color: MK.glassShadow,
              blurRadius: 24,
              offset: const Offset(0, 8)),
        ],
      ),
      child: glass,
    );
  }
}

/// A soft drop shadow drawn only outside its shape (circle when [radius] is
/// null), for translucent surfaces that would otherwise show it through.
class _OuterShadow extends CustomPainter {
  const _OuterShadow({required this.color, this.radius});
  final Color color;
  final BorderRadius? radius;

  Path _shape(Rect r) => radius == null
      ? (Path()..addOval(r))
      : (Path()..addRRect(radius!.toRRect(r)));

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = _shape(rect);
    canvas.save();
    canvas.clipPath(Path.combine(PathOperation.difference,
        Path()..addRect(rect.inflate(48)), shape));
    canvas.drawPath(
        _shape(rect.shift(const Offset(0, 6))),
        Paint()
          ..color = color
          ..maskFilter =
              MaskFilter.blur(BlurStyle.normal, Shadow.convertRadiusToSigma(20)));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterShadow old) =>
      old.color != color || old.radius != radius;
}

/// A round header button: glass on iPhone, a bare 48 icon button on Android.
class MkIconButton extends StatelessWidget {
  const MkIconButton(
      {super.key,
      required this.icon,
      required this.label,
      this.onTap,
      this.size,
      this.color,
      this.bare = false});
  final String icon;
  final String label;
  final VoidCallback? onTap;
  final double? size;

  /// Icon ink when it carries state (a live call); defaults to fg1.
  final Color? color;

  /// No surface even on iPhone (inside a cluster or the composer).
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final minimum = kAndroidLook ? 48.0 : 44.0;
    final target = size ?? (kAndroidLook ? 48.0 : MK.glassButton);
    final hit = target < minimum ? minimum : target;
    final glass = !kAndroidLook && !bare;
    // The glass circle stays 8 inside the target, and never exceeds `size`.
    final faceD = glass ? math.min(target, hit - 8) : target;
    final glyph =
        math.min(kAndroidLook ? 20.0 : 19.0, (faceD * 0.55).roundToDouble());
    Widget face = SizedBox(
      width: faceD,
      height: faceD,
      child: Center(
          child: AppIcon(icon,
              size: glyph,
              color: onTap == null
                  ? AppColors.fgDisabled
                  : color ?? AppColors.fg1)),
    );
    if (glass) face = MkGlass(child: face);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(width: hit, height: hit, child: Center(child: face)),
        ),
      ),
    );
  }
}

/// One action in a header cluster.
class MkAction {
  const MkAction(this.icon, this.label, this.onTap);
  final String icon;
  final String label;
  final VoidCallback? onTap;
}

/// Two or three header actions in one glass capsule (iPhone) or a row of
/// 48 icon buttons (Android).
class MkActionCluster extends StatelessWidget {
  const MkActionCluster({super.key, required this.actions});
  final List<MkAction> actions;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      for (final a in actions)
        MkIconButton(icon: a.icon, label: a.label, onTap: a.onTap, bare: true)
    ];
    if (kAndroidLook || actions.length == 1) {
      return actions.length == 1 && !kAndroidLook
          ? MkIconButton(
              icon: actions.first.icon,
              label: actions.first.label,
              onTap: actions.first.onTap)
          : Row(mainAxisSize: MainAxisSize.min, children: buttons);
    }
    // The capsule is drawn as a lone glass button is: 8 smaller than the
    // 44 targets, so it sits on the same centre line, at the same height and
    // the same distance from the edge, while each button keeps its 44 target.
    const inset = (MK.glassButton - _face) / 2;
    return Stack(alignment: Alignment.center, children: [
      Positioned.fill(
        child: Padding(
          padding: const EdgeInsets.all(inset),
          child: MkGlass(
              key: const ValueKey('mk-cluster-glass'),
              radius: _face / 2,
              child: const SizedBox.expand()),
        ),
      ),
      Row(mainAxisSize: MainAxisSize.min, children: buttons),
    ]);
  }

  /// A lone glass button's face: its 44 target less 8.
  static const double _face = MK.glassButton - 8;
}

/// Android's connected button group for a bar's icon actions: tonal
/// segments 40 tall, full outer corners, small inner corners and a 2 gap,
/// like the Material 3 pair beside a title. Each child keeps its own tap.
class MkConnectedIcons extends StatelessWidget {
  const MkConnectedIcons({super.key, required this.children});
  final List<Widget> children;

  static const double height = 40;
  static const double width = 48;

  @override
  Widget build(BuildContext context) {
    const outer = Radius.circular(height / 2);
    const inner = Radius.circular(6);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const SizedBox(width: 2),
        ClipRRect(
          borderRadius: BorderRadius.horizontal(
            left: i == 0 ? outer : inner,
            right: i == children.length - 1 ? outer : inner,
          ),
          child: ColoredBox(
            color: AppColors.surface2,
            child: SizedBox(
              width: width,
              height: height,
              child: OverflowBox(
                  maxWidth: 48, maxHeight: 48, child: children[i]),
            ),
          ),
        ),
      ],
    ]);
  }
}

/// One option in a [MkFilterGroup].
class MkFilter<T> {
  const MkFilter(this.value, this.label, {this.count});
  final T value;
  final String label;
  final int? count;
}

/// Connected button group used for every list filter. Unselected segments
/// share 8 inner corners; the selected one becomes a full pill in the
/// primary ink. Android gaps the segments a little wider.
class MkFilterGroup<T> extends StatelessWidget {
  const MkFilterGroup(
      {super.key,
      required this.options,
      required this.selected,
      required this.onSelect,
      this.padding = const EdgeInsets.fromLTRB(20, 10, 20, 0)});
  final List<MkFilter<T>> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final gap = kAndroidLook ? 4.0 : 2.0;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          _segment(options[i], i),
        ]
      ]),
    );
  }

  Widget _segment(MkFilter<T> o, int i) {
    final on = o.value == selected;
    const outer = Radius.circular(MK.chipRadius);
    final inner = Radius.circular(kAndroidLook ? 6 : 8);
    final first = i == 0, last = i == options.length - 1;
    final radius = on
        ? const BorderRadius.all(outer)
        : BorderRadius.horizontal(
            left: first ? outer : inner, right: last ? outer : inner);
    return Semantics(
      button: true,
      selected: on,
      label: o.count == null ? o.label : '${o.label}, ${o.count}',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onSelect(o.value),
        // 32 face inside a 44 target (48 on Android).
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: MK.filterHitV),
          child: AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.enter,
            height: MK.chipH,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: FillDecoration(
                color: on ? AppColors.fg1 : AppColors.surface2,
                borderRadius: radius),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: o.label),
                if (o.count != null)
                  TextSpan(
                      text: '  ${o.count}',
                      style: sans(MK.chipLabel,
                          color: on
                              ? MK.onPrimary.withValues(alpha: 0.6)
                              : AppColors.fg3)),
              ]),
              maxLines: 1,
              style: sans(MK.chipLabel,
                  weight: W.label, color: on ? MK.onPrimary : AppColors.fg2),
            ),
          ),
        ),
      ),
    );
  }
}

/// The one small two- or three-way switch on the phone (Preview or Source,
/// Changes or All files, a few short choices): no track, just the words,
/// the chosen one on a soft grey plate. The plate is 28 high; each segment
/// still takes a full finger-sized height around it.
class MkSegments<T> extends StatelessWidget {
  const MkSegments({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    this.hit = true,
  });

  /// Value, label and an optional trailing count.
  final List<(T, String, String?)> items;
  final T selected;

  /// Null disables the row, as a locked field.
  final ValueChanged<T>? onSelect;

  /// False keeps the segments at the plate's own height, for a bar that
  /// already gives the row its finger-sized height.
  final bool hit;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 2),
          _segment(items[i]),
        ],
      ]),
    );
  }

  Widget _segment((T, String, String?) it) {
    final (val, label, count) = it;
    final on = val == selected;
    final plate = AnimatedContainer(
      duration: Motion.quick,
      constraints: const BoxConstraints(minHeight: 28, minWidth: 44),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      alignment: Alignment.center,
      decoration: FillDecoration(
        color: on ? AppColors.surface2 : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: label),
          if (count != null)
            TextSpan(
                text: '  $count', style: sans(13, color: AppColors.fg3)),
        ]),
        maxLines: 1,
        style: sans(13,
            weight: on ? W.label : W.body,
            color: on ? AppColors.fg1 : AppColors.fg3),
      ),
    );
    return Semantics(
      button: true,
      selected: on,
      enabled: onSelect != null,
      label: count == null ? label : '$label, $count',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onSelect == null || on
            ? null
            : () {
                pickHaptic();
                onSelect!(val);
              },
        child: hit
            ? ConstrainedBox(
                constraints: BoxConstraints(minHeight: kTapTarget),
                child: Center(widthFactor: 1, child: plate))
            : plate,
      ),
    );
  }
}

enum MkPillTone { primary, secondary, quiet }

/// 40 high answer and action pill.
class MkPill extends StatelessWidget {
  const MkPill(this.label,
      {super.key,
      this.onTap,
      this.tone = MkPillTone.secondary,
      this.icon,
      this.expand = false,
      this.busy = false});
  final String label;
  final VoidCallback? onTap;
  final MkPillTone tone;
  final String? icon;
  final bool expand;

  /// Working: the label stays and a spinner takes the icon's place.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      MkPillTone.primary => (AppColors.fg1, MK.onPrimary),
      MkPillTone.secondary => (AppColors.surface3, AppColors.fg1),
      MkPillTone.quiet => (Colors.transparent, AppColors.fg3),
    };
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        // 48 target around the 40 pill.
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            height: MK.pill,
            padding: EdgeInsets.symmetric(
                horizontal: tone == MkPillTone.quiet ? 10 : 20),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: onTap == null && !busy && tone != MkPillTone.quiet
                    ? bg.withValues(alpha: 0.5)
                    : bg,
                borderRadius: BorderRadius.circular(20)),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy) ...[
                  Spinner(size: 14, color: fg),
                  const SizedBox(width: 8),
                ] else if (icon != null) ...[
                  AppIcon(icon!, size: 17, color: fg),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(14.5, weight: W.label, color: fg)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-width primary or secondary button for a page's one main action
/// (50 on iPhone, 56 on Android).
class MkBigButton extends StatelessWidget {
  const MkBigButton(this.label,
      {super.key,
      this.onTap,
      this.icon,
      this.secondary = false,
      this.danger = false,
      this.busy = false});
  final String label;
  final VoidCallback? onTap;
  final String? icon;
  final bool secondary;

  /// Working: the label stays and a spinner takes the icon's place.
  final bool busy;

  /// A destructive choice that stays visually subordinate to the safe action.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final h = MK.bigButton;
    final fg = danger
        ? AppColors.danger
        : secondary
            ? AppColors.fg1
            : MK.onPrimary;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: Opacity(
          opacity: onTap == null && !busy ? 0.5 : 1,
          child: Container(
            height: h,
            decoration: BoxDecoration(
              color: secondary || danger ? AppColors.surface2 : AppColors.fg1,
              borderRadius: BorderRadius.circular(h / 2),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy) ...[
                  Spinner(size: 16, color: fg),
                  const SizedBox(width: 10),
                ] else if (icon != null) ...[
                  AppIcon(icon!, size: 18, color: fg),
                  const SizedBox(width: 8),
                ],
                Text(label,
                    style: sans(16,
                        weight: kAndroidLook ? W.label : FontWeight.w500,
                        color: fg)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Split primary button (New task plus a menu chevron).
class MkSplitButton extends StatelessWidget {
  const MkSplitButton(
      {super.key,
      required this.label,
      required this.icon,
      required this.onTap,
      this.onMenu,
      this.menuLabel = 'More options'});
  final String label;
  final String icon;
  final VoidCallback onTap;
  final VoidCallback? onMenu;
  final String menuLabel;

  @override
  Widget build(BuildContext context) {
    const outer = Radius.circular(20);
    final inner = Radius.circular(kAndroidLook ? 4 : 6);
    Widget part(Widget child, BorderRadius r, VoidCallback? tap, String sem,
            EdgeInsets pad) =>
        // container: alone it would otherwise merge into the title row.
        Semantics(
          container: true,
          button: true,
          label: sem,
          excludeSemantics: true,
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: tap,
            child: Container(
              height: kAndroidLook ? 48 : 40,
              padding: pad,
              decoration: BoxDecoration(color: AppColors.fg1, borderRadius: r),
              child: child,
            ),
          ),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      part(
          Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(icon, size: 14, color: MK.onPrimary),
            const SizedBox(width: 6),
            Text(label, style: sans(14, weight: W.label, color: MK.onPrimary)),
          ]),
          BorderRadius.horizontal(
              left: outer, right: onMenu == null ? outer : inner),
          onTap,
          label,
          EdgeInsets.fromLTRB(
              12, 0, onMenu == null || kAndroidLook ? 16 : 14, 0)),
      if (onMenu != null) ...[
        const SizedBox(width: 2),
        part(
            Center(
                child: AppIcon('chevron-down', size: 14, color: MK.onPrimary)),
            BorderRadius.horizontal(left: inner, right: outer),
            onMenu,
            menuLabel,
            EdgeInsets.symmetric(horizontal: kAndroidLook ? 12 : 10)),
      ],
    ]);
  }
}

/// iOS-style switch on iPhone (51x31), Material 3 switch on Android (52x32).
class MkToggle extends StatelessWidget {
  const MkToggle(
      {super.key, required this.value, required this.onChanged, this.label});
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    final w = a ? 52.0 : 51.0, h = a ? 32.0 : 31.0;
    final knob = a ? (value ? 24.0 : 16.0) : 27.0;
    return Semantics(
      toggled: value,
      label: label,
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        // 48 target on Android, 44 on iPhone.
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: a ? 8 : 6.5),
          child: AnimatedContainer(
            duration: Motion.fast,
            width: w,
            height: h,
            decoration: FillDecoration(
              color: value
                  ? AppColors.fg1
                  : (a ? Colors.transparent : AppColors.surface3),
              borderRadius: BorderRadius.circular(h / 2),
              border: a && !value
                  ? Border.all(color: AppColors.fg3, width: 2)
                  : null,
            ),
            child: AnimatedAlign(
              duration: Motion.fast,
              curve: Motion.enter,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Padding(
                // Android's off track spends 2 of its 6 on the border.
                padding: EdgeInsets.all(a ? 4 : 2),
                child: AnimatedContainer(
                  duration: Motion.fast,
                  width: knob,
                  height: knob,
                  decoration: FillDecoration(
                    shape: BoxShape.circle,
                    color: value
                        ? MK.onPrimary
                        : (AppColors.fg3),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A bare header icon in a 44 (Android 48) target, beside a large title.
class MkIconTap extends StatelessWidget {
  const MkIconTap(this.icon, this.label, this.onTap, {super.key});
  final String icon, label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
              width: kAndroidLook ? 48 : 44,
              height: kAndroidLook ? 48 : 44,
              child: Center(
                  child: AppIcon(icon,
                      size: kAndroidLook ? 22 : 19, color: AppColors.fg1))),
        ),
      );
}

/// The search field of a page in the Settings shell. It opens at the top of
/// the sheet when the header's search turns into a cross, and sits on the
/// sheet like one of its tiles: the same fill and side inset as the rows
/// below, so it reads as a box you can type in.
class MkSheetSearch extends StatelessWidget {
  const MkSheetSearch({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    this.fieldKey,
    this.onChanged,
    this.onSubmitted,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final Key? fieldKey;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Semantics(
          textField: true,
          label: hint,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: focusNode.requestFocus,
            child: Container(
              key: fieldKey,
              constraints: const BoxConstraints(minHeight: 52),
              decoration: BoxDecoration(
                color: mkTileFill(context),
                borderRadius: BorderRadius.circular(kAndroidLook ? 26 : 14),
              ),
              child: Row(children: [
                const SizedBox(width: 18),
                AppIcon('search', size: 20, color: AppColors.fg3),
                const SizedBox(width: 14),
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    autofocus: true,
                    style: sans(15.5, color: AppColors.fg1),
                    cursorColor: AppColors.accent,
                    cursorWidth: 2,
                    textInputAction: TextInputAction.search,
                    onChanged: onChanged,
                    onSubmitted: onSubmitted,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 15),
                      hintText: hint,
                      hintStyle: sans(15.5, color: AppColors.fg3),
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => controller.text.isNotEmpty
                      ? MkIconButton(
                          icon: 'x',
                          label: 'Clear search',
                          bare: true,
                          size: 44,
                          onTap: () {
                            controller.clear();
                            onChanged?.call('');
                          },
                        )
                      : const SizedBox(width: 16),
                ),
              ]),
            ),
          ),
        ),
      );
}
