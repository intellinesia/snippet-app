import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';

import 'desk/desk_press.dart';
import 'desk/desk_rail.dart' show deskFocusRing;
import 'desk/desk_tip.dart';
import 'desk/reader/reader_header.dart' show ReaderPressable;
import 'desk_tokens.dart';
import 'desktop_layout.dart' show SettingsChromeScope, SettingsFit;
import 'plain_error.dart';
import 'settings_landing.dart';
import 'platform.dart';
import 'theme.dart';
import 'widgets.dart';
import 'tap_detector.dart';
import 'mobile_kit/tokens.dart'
    show MK, kAndroidLook, mkSectionHead, mkTileFill;

// ---------------------------------------------------------------------------
// Grouped rows, design language v7 (option A).
//
// A page is a column of [SettingsGroup]s on the page colour. Each group is an
// optional [SettingsSectionLabel], a stack of row tiles ([GroupedTiles]: every
// row on its own surface, 2px apart, radius 20 at the group's ends and 4
// inside) and an optional [SettingsFootnote]. Rows are [SettingsRow]; a row
// whose job is to pick a value is a [SettingsPickerRow], which shows the
// choice under the title on phones so it is never truncated.
// ---------------------------------------------------------------------------

/// Design language v7 tokens for grouped pages; phone values, then desktop.
abstract final class Grouped {
  static bool get _phone => kMobile;

  /// One step smaller rows and type on the phone.
  static bool compact = true;

  // Geometry.
  static const double gutter = 12;
  static double get rowMin => _phone ? 56 : 50;
  static double get rowMinTwoLine => _phone ? 64 : 60;
  static double get padX => _phone ? 16 : 14;
  static double get padY => _phone ? (kAndroidLook ? 12 : 10) : 11;
  static double get icon => _phone ? (kAndroidLook ? 19 : 17) : 16;
  static double get iconGap => _phone ? (kAndroidLook ? 14 : 12) : 12;

  /// The kit's tonal icon well: a 40 circle on Android, a 30 tile on iPhone.
  static double get well => kAndroidLook ? 40 : 30;
  static const double chevron = 16;
  static double get radiusEnd => _phone ? 20 : 10;
  static const double radiusInner = 4;
  static const double gap = 2;
  static double get sectionGap => _phone ? 28 : 28;
  static double get labelGap => _phone ? 8 : 8;
  static const double footGap = 8;
  static const double headerHeight = 56;
  static const double circle = 40;
  static const double pillHeight = 40;
  static const double avatar = 112;
  static const double avatarCharacter = 84;
  static const double leadCharacter = 32;
  static const double contentMaxWidth = 680;
  static const double sidebarWidth = 224;
  static const double navRowHeight = 30;

  // Type: whole-pixel sizes with their line heights.
  static const double pageTitleSize = 17;
  static double get heroSize => _phone ? 24 : 20;
  static double get titleSize => _phone ? 15.5 : 13.5;
  static double get titleLine => _phone ? 21.5 : 19;
  static double get subSize => _phone ? (kAndroidLook ? 13.5 : 13) : 12.5;
  static double get subLine => _phone ? 19 : 17;
  static double get valueSize => _phone ? (kAndroidLook ? 13.5 : 14.5) : 12.5;
  static double get labelSize => _phone ? 14 : 12;
  static double get footSize => _phone ? 14 : 12;
  static double get footLine => _phone ? 20 : 16;

  // Colours, derived from the active theme so every palette keeps working.
  static Color _over(double a) =>
      Color.alphaBlend(AppColors.fg1.withValues(alpha: a), AppColors.bg);

  /// Row surface: the page plus about 9% of the text colour. Translucent on
  /// desktop, where the settings pane sits over the window's own tint.
  static Color get row =>
      _phone ? _over(0.09) : AppColors.fg1.withValues(alpha: 0.075);

  /// Avatar plate and pill fill: between the page and a row.
  static Color get plate =>
      _phone ? _over(0.07) : AppColors.fg1.withValues(alpha: 0.06);
  static Color get pillBorder => AppColors.fg1.withValues(alpha: 0.16);
  static Color get label => Color.lerp(AppColors.fg2, AppColors.fg3, 0.5)!;
  static Color get muted => AppColors.fg3;
  static Color get faint => AppColors.fg3;
  static Color get iconColor => AppColors.fg2;
  static Color get toggleOn => _phone
      ? Color.lerp(AppColors.fg1, AppColors.fg2, 0.4)!
      // Desktop Quiet carries no accent: an on toggle is an fg1 knob on s3.
      : AppColors.quietDesk
          ? AppColors.surface3
          : AppColors.accent;
  static Color get toggleOff => _over(0.17);

  /// Corner radii of tile [index] of [count]: round at the group's ends.
  static BorderRadius tileRadius(int index, int count) {
    final end = Radius.circular(R.of(radiusEnd));
    final inner = Radius.circular(R.of(radiusInner));
    final first = index == 0;
    final last = index == count - 1;
    return BorderRadius.only(
      topLeft: first ? end : inner,
      topRight: first ? end : inner,
      bottomLeft: last ? end : inner,
      bottomRight: last ? end : inner,
    );
  }

  static TextStyle titleStyle([Color? color]) => sans(titleSize,
      weight: _phone && !kAndroidLook ? null : W.label,
      height: titleLine / titleSize,
      color: color ?? AppColors.fg1);
  static TextStyle subStyle([Color? color]) =>
      sans(subSize, height: subLine / subSize, color: color ?? muted);
  static TextStyle valueStyle([Color? color]) =>
      sans(valueSize, color: color ?? muted);
  // Phone: the Quiet section head on both platforms, one scale.
  static TextStyle labelStyle() => _phone
      ? mkSectionHead()
      : sans(13.5, weight: W.label, height: 19 / 13.5, color: AppColors.fg1);

  /// Desktop group card: one bordered surface, rows split by hairlines.
  static Color get card => AppColors.fg1.withValues(alpha: 0.028);
  static Color get cardBorder =>
      AppColors.fg1.withValues(alpha: kMobile ? 0.075 : 0.035);
  static Color get hairline => AppColors.fg1.withValues(alpha: 0.06);
  static TextStyle footStyle() =>
      sans(footSize, height: footLine / footSize, color: muted);
  static TextStyle pageTitleStyle() =>
      sans(pageTitleSize, weight: FontWeight.w500, color: AppColors.fg1);
  static TextStyle heroStyle() =>
      sans(heroSize, weight: FontWeight.w500, color: AppColors.fg1);
}

/// A bare leading icon in the row's icon column: no tile, 22 on phones.
class SettingsIcon extends StatelessWidget {
  const SettingsIcon(this.name, {super.key, this.iconData, this.color})
      : assert(name != null || iconData != null);

  final String? name;
  final IconData? iconData;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final size = Grouped.icon;
    final c = color ?? Grouped.iconColor;
    final data = iconData;
    if (SettingsChromeScope.flat(context)) {
      final ink = color ?? Desk.readerIcon;
      return data != null
          ? Icon(data, size: 18, color: ink)
          : AppIcon(name!, size: 18, color: ink);
    }
    if (!kMobile) {
      // Snippet Desk: a 28px tonal tile, the same well the agent panel uses.
      return Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(R.of(7)),
        ),
        child: Center(
          child: data != null
              ? Icon(data, size: 15, color: c)
              : AppIcon(name!, size: 15, color: c),
        ),
      );
    }
    final a = kAndroidLook;
    return Container(
      width: Grouped.well,
      height: Grouped.well,
      decoration: BoxDecoration(
        color: AppColors.surface3,
        shape: a ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: a ? null : BorderRadius.circular(9),
      ),
      child: Center(
        child: data != null
            ? Icon(data, size: size, color: c)
            : AppIcon(name!, size: size, color: c),
      ),
    );
  }
}

/// Centres any leading widget (a character, an avatar) in the icon column so
/// row titles line up with icon rows; a larger child spills into the gap.
class SettingsLeading extends StatelessWidget {
  const SettingsLeading({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final box = kMobile ? Grouped.well : 28.0;
    return SizedBox(
      width: box,
      height: box,
      child: OverflowBox(
        maxWidth: box + 24,
        maxHeight: box + 24,
        child: Center(child: child),
      ),
    );
  }
}

/// A group caption: 15 on phones, inset to the row text, 8 above its rows.
class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => SettingsChromeScope.flat(context)
      ? Semantics(
          header: true,
          child: Text(text,
              style: sans(13,
                  height: 18 / 13,
                  weight: FontWeight.w500,
                  color: AppColors.fg1)),
        )
      : Padding(
          // Desktop captions sit on the card edge, in line with page text and tables.
          padding: EdgeInsets.fromLTRB(kMobile ? (kAndroidLook ? 12 : 16) : 0,
              0, kMobile ? (kAndroidLook ? 12 : 16) : 0, Grouped.labelGap),
          child: Semantics(
            header: true,
            child: Text(text, style: Grouped.labelStyle()),
          ),
        );
}

/// A standalone caption with the section gap above it, for a page that lays
/// out its own tiles instead of using [SettingsGroup].
class SettingsGroupLabel extends StatelessWidget {
  const SettingsGroupLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: SettingsChromeScope.flat(context)
            ? const EdgeInsets.only(top: 32, bottom: 8)
            : EdgeInsets.only(top: Grouped.sectionGap),
        child: SettingsSectionLabel(text),
      );
}

/// Muted text under a group, inset to the row text.
class SettingsFootnote extends StatelessWidget {
  const SettingsFootnote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => SettingsChromeScope.flat(context)
      ? Padding(
          padding: const EdgeInsets.only(top: 20),
          child: Text(text,
              style: sans(13, height: 18 / 13, color: AppColors.fg3)),
        )
      : Padding(
          padding: EdgeInsets.fromLTRB(kMobile ? Grouped.padX : 0,
              Grouped.footGap, kMobile ? Grouped.padX : 0, 0),
          child: Text(text, style: Grouped.footStyle()),
        );
}

/// One tile of a group: the row surface, clipped so ink stays inside.
class GroupedTile extends StatelessWidget {
  const GroupedTile(
      {super.key, required this.radius, required this.child, this.color});
  final BorderRadius radius;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: radius,
        child: Material(color: color ?? Grouped.row, child: child),
      );
}

/// The rows of a group, each on its own tile, [Grouped.gap] apart.
class GroupedTiles extends StatelessWidget {
  const GroupedTiles({super.key, required this.children, this.color});
  final List<Widget> children;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final n = children.length;
    if (SettingsChromeScope.flat(context)) {
      return Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, row) in children.indexed)
              Container(
                foregroundDecoration: i == n - 1
                    ? null
                    : BoxDecoration(
                        border: Border(
                            bottom: BorderSide(color: AppColors.border))),
                child: row,
              ),
          ],
        ),
      );
    }
    if (!kMobile) {
      // Snippet Desk: one tonal surface1 card with no outline, rows split
      // by a hairline gap of the page showing through.
      final radius = BorderRadius.circular(R.lg);
      return DecoratedBox(
        decoration: BoxDecoration(
          color: color ?? mkTileFill(context),
          borderRadius: radius,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < n; i++) ...[
                  if (i > 0) Container(height: 1, color: AppColors.cardGap),
                  children[i],
                ],
              ],
            ),
          ),
        ),
      );
    }
    if (kAndroidLook) {
      return Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < n; i++) ...[
              if (i > 0) const SizedBox(height: 2),
              ClipRRect(
                borderRadius: Grouped.tileRadius(i, n),
                child: Material(
                    color: color ?? mkTileFill(context), child: children[i]),
              ),
            ],
          ],
        ),
      );
    }
    final radius = BorderRadius.circular(MK.groupRadius);
    return Container(
      decoration: BoxDecoration(
        color: color ?? mkTileFill(context),
        borderRadius: radius,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < n; i++) ...[
                if (i > 0) Container(height: 1, color: Grouped.hairline),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A group: optional caption, the row tiles, optional footnote, then the gap
/// to the next group.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup(
      {super.key, this.header, this.footer, required this.children});
  final String? header;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: SettingsChromeScope.flat(context)
            ? EdgeInsets.only(top: (header ?? '').isEmpty ? 0 : 32)
            : EdgeInsets.only(bottom: Grouped.sectionGap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (header != null && header!.isNotEmpty) ...[
              SettingsSectionLabel(header!),
              if (SettingsChromeScope.flat(context)) const SizedBox(height: 8),
            ],
            if (children.isNotEmpty) GroupedTiles(children: children),
            if (footer != null && footer!.isNotEmpty) SettingsFootnote(footer!),
          ],
        ),
      );
}

/// A settings page that could not load: what to do, the technical text to copy,
/// and Retry.
class SettingsFailed extends StatelessWidget {
  const SettingsFailed(this.label,
      {super.key, required this.error, required this.onRetry});
  final String label;
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final raw = redactToken(thrownText(error ?? ''));
    final plain = plainError(raw);
    return SettingsRow(
      label: label,
      sub: plain?.next ?? raw,
      danger: true,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (plain != null) ...[
          Btn('Copy details',
              small: true,
              variant: BtnVariant.ghost,
              onTap: () =>
                  Clipboard.setData(ClipboardData(text: raw))),
          const SizedBox(width: 8),
        ],
        Btn('Retry',
            small: true, variant: BtnVariant.secondary, onTap: onRetry),
      ]),
    );
  }
}

/// Marks the row inside it as being saved.
class SettingsRowSaving extends InheritedWidget {
  const SettingsRowSaving(
      {super.key, required this.saving, required super.child});
  final bool saving;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsRowSaving>()?.saving ??
      false;

  static Widget mark() => Semantics(
        label: 'Saving',
        child: const DelayedSpinner(
            size: 14, inline: true, delay: Duration(milliseconds: 200)),
      );

  @override
  bool updateShouldNotify(SettingsRowSaving old) => old.saving != saving;
}

/// A grouped row: bare icon or [leading], 17px title over an optional muted
/// line, an optional value on the right, then [trailing] or a chevron.
/// Min height 64 single-line and 76 two-line on phones (52/60 on desktop).
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.label,
    this.sub,
    this.subWidget,
    this.subMaxLines,
    this.icon,
    this.iconData,
    this.iconColor,
    this.leading,
    this.value,
    this.valueColor,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.chevron = false,
    this.pick = false,
    this.danger = false,
    this.accent = false,
    this.labelWidget,
  });

  final String label;

  /// The muted line under the title; wraps unless [subMaxLines] is set.
  final String? sub;
  final Widget? subWidget;
  final int? subMaxLines;

  /// Leading glyph by [AppIcon] name or [IconData]; [leading] wins over both.
  final String? icon;
  final IconData? iconData;
  final Color? iconColor;
  final Widget? leading;

  /// Right-hand value, muted, never wider than about 45% of the row.
  final String? value;
  final Color? valueColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool chevron;

  /// Phone: the row opens a choice sheet, so it ends in a down indicator.
  final bool pick;

  /// Danger and accent tint the title and icon; one accent row per screen.
  final bool danger;
  final bool accent;
  final Widget? labelWidget;

  @override
  Widget build(BuildContext context) => SettingsLanding.of(context) == null
      ? _row(context)
      : SettingsLandingRow(label: label, child: Builder(builder: _row));

  /// Phone: a menu row is one target, with its choice under the name.
  Widget _picker(SettingsPopup popup) => Builder(builder: (anchor) {
        final s = sub;
        final choice = Row(key: popup.key, children: [
          if (popup.leading != null) ...[
            popup.leading!,
            const SizedBox(width: 7),
          ],
          Flexible(
              child: Text(popup.label, style: Grouped.subStyle(popup.color))),
        ]);
        return SettingsRow(
          label: label,
          labelWidget: labelWidget,
          icon: icon,
          iconData: iconData,
          iconColor: iconColor,
          leading: leading,
          danger: danger,
          accent: accent,
          pick: popup.enabled,
          onTap: popup.enabled
              ? () => popup._open(anchor, anchor, title: label)
              : null,
          subWidget: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (subWidget != null)
                subWidget!
              else if (s != null && s.isNotEmpty)
                Text(s, style: Grouped.subStyle()),
              choice,
            ],
          ),
        )._row(anchor);
      });

  Widget _row(BuildContext context) {
    final menu = trailing;
    if (kMobile && menu is SettingsPopup) return _picker(menu);
    final failure =
        danger && RegExp(r"^(Couldn|Unable|Failed)").hasMatch(label);
    final tint = failure
        ? AppColors.fault
        : danger
            ? AppColors.danger
            : accent
                ? AppColors.accent
                : null;
    // Desktop pages name their rows in words only.
    final lead = leading ??
        ((icon != null || iconData != null) &&
                !SettingsChromeScope.flat(context)
            ? SettingsIcon(icon, iconData: iconData, color: iconColor ?? tint)
            : null);
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    final flat = SettingsChromeScope.flat(context);
    final saving = SettingsRowSaving.of(context);
    final s = sub;
    final hasSub = subWidget != null || (s != null && s.isNotEmpty);
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        labelWidget ??
            Text(label,
                maxLines: largeText ? null : 1,
                overflow: largeText ? null : TextOverflow.ellipsis,
                style: flat
                    ? sans(14,
                        height: 20 / 14,
                        color: tint ?? AppColors.fg1)
                    : Grouped.titleStyle(tint)),
        if (hasSub)
          Padding(
            padding: EdgeInsets.only(top: flat ? 0 : 2),
            child: subWidget ??
                Text(s!,
                    maxLines: subMaxLines,
                    overflow:
                        subMaxLines == null ? null : TextOverflow.ellipsis,
                    style: flat
                        ? sans(13, height: 19 / 13, color: AppColors.fg3)
                        : Grouped.subStyle()),
          ),
      ],
    );
    final double minHeight = flat
        ? 44
        : hasSub
            ? Grouped.rowMinTwoLine
            : Grouped.rowMin;
    final pad = EdgeInsets.symmetric(
        horizontal: kMobile
            ? Grouped.padX
            : flat
                ? 0
                : 16,
        vertical: flat ? 6 : Grouped.padY);
    final double gap = flat ? 18 : 12;
    TextStyle valueStyle() => flat
        ? sans(13, height: 19 / 13, color: valueColor ?? AppColors.fg3)
        : Grouped.valueStyle(valueColor);
    final v = value;
    final hasValue = v != null && v.isNotEmpty;
    final control = trailing is SettingsSwitch || trailing is SettingsPopup;
    // A narrow page gives the menu a line of its own.
    if (flat && trailing is SettingsPopup && SettingsFit.of(context).stacked) {
      return MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                if (lead != null) ...[lead, SizedBox(width: Grouped.iconGap)],
                Expanded(child: text),
                if (saving) SettingsRowSaving.mark(),
              ]),
              const SizedBox(height: 8),
              trailing!,
            ],
          ),
        ),
      );
    }
    // Large text: the value or control wraps under the name, never clips.
    if (largeText && (hasValue || trailing != null)) {
      final stacked = ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: pad,
          child: Row(children: [
            if (lead != null) ...[lead, SizedBox(width: Grouped.iconGap)],
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    text,
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                          spacing: 12,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (saving) SettingsRowSaving.mark(),
                            if (hasValue) Text(v, style: valueStyle()),
                            if (trailing != null) trailing!,
                          ]),
                    ),
                  ]),
            ),
            if (pick)
              _down()
            else if (chevron && !(kMobile && kAndroidLook))
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: AppIcon('chevron-right',
                    size: Grouped.chevron, color: Grouped.faint),
              ),
          ]),
        ),
      );
      if (flat && control) return _controlRow(stacked);
      if (onTap == null && onLongPress == null) return stacked;
      if (flat && onTap != null) {
        return SettingsFlatTap(onTap: onTap!, child: stacked);
      }
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          hoverColor: kMobile ? null : Colors.transparent,
          highlightColor: kMobile ? null : Colors.transparent,
          splashColor: kMobile ? null : Colors.transparent,
          child: stacked,
        ),
      );
    }
    Widget row(double? valueMax) => Row(children: [
          if (lead != null) ...[lead, SizedBox(width: Grouped.iconGap)],
          Expanded(child: text),
          if (saving) ...[SizedBox(width: gap), SettingsRowSaving.mark()],
          if (v != null && v.isNotEmpty) ...[
            SizedBox(width: gap),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: valueMax ?? 200),
              child: Text(v,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: valueStyle()),
            ),
          ],
          if (trailing != null) ...[SizedBox(width: gap), trailing!],
          if (pick)
            _down()
          else if (chevron && !(kMobile && kAndroidLook))
            Transform.translate(
              offset: const Offset(4, 0),
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: AppIcon('chevron-right',
                    size: Grouped.chevron, color: Grouped.faint),
              ),
            ),
        ]);
    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: pad,
        child: v == null || v.isEmpty
            ? row(null)
            : LayoutBuilder(
                builder: (context, c) =>
                    row(c.maxWidth.isFinite ? c.maxWidth * 0.45 : null)),
      ),
    );
    if (flat && control) return _controlRow(content);
    if (onTap == null && onLongPress == null) return content;
    if (flat && onTap != null) {
      return SettingsFlatTap(onTap: onTap!, child: content);
    }
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        hoverColor: kMobile ? null : AppColors.hoverPlate,
        highlightColor: kMobile ? null : Colors.transparent,
        splashColor: kMobile ? null : Colors.transparent,
        child: content,
      ),
    );
  }

  Widget _down() => Padding(
        padding: const EdgeInsets.only(left: 8),
        child: AppIcon('chevron-down',
            size: Grouped.chevron, color: Grouped.faint),
      );

  /// The switch or menu takes the focus and is spoken with the row's name.
  Widget _controlRow(Widget row) => MergeSemantics(
        child: onTap == null
            ? row
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: onTap,
                child: row),
      );
}

/// A pressable row on the reader: its focus ring reaches 10 past the text.
class SettingsFlatTap extends StatelessWidget {
  const SettingsFlatTap(
      {super.key, required this.onTap, required this.child, this.focusNode});
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final Widget child;

  @override
  Widget build(BuildContext context) => DeskPress(
        onTap: onTap,
        focusNode: focusNode,
        builder: (context, state) => Stack(clipBehavior: Clip.none, children: [
          Positioned(
            left: -10,
            right: -10,
            top: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration:
                  deskFocusRing(state.focus, 7) ?? const BoxDecoration(),
            ),
          ),
          child,
        ]),
      );
}

/// A row that picks a value. Phones show the choice under the title, never
/// truncated; desktop shows it on the right. Tapping opens [items] as the
/// app menu, or calls [onTap] for a custom picker.
class SettingsPickerRow<T> extends StatelessWidget {
  const SettingsPickerRow({
    super.key,
    required this.label,
    required this.value,
    this.detail,
    this.icon,
    this.iconData,
    this.items,
    this.selected,
    this.onSelected,
    this.onTap,
    this.sheetHeightFactor,
    this.valueColor,
    this.enabled = true,
  }) : assert(items == null || onSelected != null);

  final String label;

  /// The current choice.
  final String value;

  /// Extra context after the choice ("Normal listening").
  final String? detail;
  final String? icon;
  final IconData? iconData;
  final List<(T, String)>? items;
  final T? selected;
  final ValueChanged<T>? onSelected;
  final VoidCallback? onTap;
  final double? sheetHeightFactor;
  final Color? valueColor;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Builder(builder: (rowAnchor) {
        // Desktop anchors the menu to the dropdown box, not the whole row.
        final boxKey = GlobalKey();
        VoidCallback? tap;
        if (enabled) {
          final list = items;
          tap = list == null
              ? onTap
              : () async {
                  final anchor =
                      (!kMobile ? boxKey.currentContext : null) ?? rowAnchor;
                  final picked = await showAppMenu<T>(context,
                      anchor: anchor,
                      below: true,
                      alignEnd: !kMobile,
                      minWidth: 160,
                      maxWidth: 300,
                      sheetHeightFactor: sheetHeightFactor,
                      title: label,
                      items: [
                        for (final (v, l) in list)
                          appMenuItem(
                              value: v, label: l, selected: v == selected),
                      ]);
                  if (picked != null) onSelected!(picked);
                };
        }
        final d = detail;
        final hasDetail = d != null && d.isNotEmpty;
        if (kMobile) {
          final line = hasDetail ? '$value · $d' : value;
          return SettingsRow(
            label: label,
            icon: icon,
            iconData: iconData,
            sub: valueColor == null ? line : null,
            subWidget: valueColor == null
                ? null
                : Text(line, style: Grouped.subStyle(valueColor)),
            chevron: items == null,
            pick: items != null && tap != null,
            onTap: tap,
          );
        }
        final choices = items;
        if (choices != null && SettingsChromeScope.flat(context)) {
          return SettingsRow(
            label: label,
            icon: icon,
            iconData: iconData,
            sub: hasDetail ? d : null,
            trailing: SettingsPopup<T?>(
              label: value,
              color: valueColor,
              items: choices,
              selected: selected,
              onSelected: enabled ? (v) => onSelected!(v as T) : null,
            ),
          );
        }
        return SettingsRow(
          label: label,
          icon: icon,
          iconData: iconData,
          sub: hasDetail ? d : null,
          trailing: items == null
              ? null
              : SettingsDropdownBox(
                  key: boxKey, label: value, color: valueColor),
          value: items == null ? value : null,
          valueColor: valueColor,
          chevron: items == null,
          onTap: tap,
        );
      });
}

/// Desktop select: an outlined box with the choice and a down chevron.
class SettingsDropdownBox extends StatelessWidget {
  const SettingsDropdownBox(
      {super.key, required this.label, this.leading, this.color});
  final String label;
  final Widget? leading;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
          height: 28,
          constraints: const BoxConstraints(minWidth: 112, maxWidth: 240),
          padding: const EdgeInsets.fromLTRB(10, 0, 8, 0),
          decoration: BoxDecoration(
            color: AppColors.fg1.withValues(alpha: 0.035),
            borderRadius: BorderRadius.circular(R.of(6)),
            border: Border.all(
                color: kMobile
                    ? AppColors.fg1.withValues(alpha: 0.1)
                    : Desk.switchOutline),
          ),
          child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (leading != null) ...[
                      leading!,
                      const SizedBox(width: 7)
                    ],
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(12.5, color: color ?? AppColors.fg1)),
                    ),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child:
                      AppIcon('chevron-down', size: 12, color: AppColors.fg3),
                ),
              ]),
        );
}

/// Compatibility name for the round 5 icon tile: now a bare icon, no tile.
class V5IconTile extends StatelessWidget {
  const V5IconTile(this.icon, {super.key, this.color, this.iconData})
      : assert(icon != null || iconData != null);

  final String? icon;
  final IconData? iconData;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      SettingsIcon(icon, iconData: iconData, color: color);
}

/// Compatibility wrapper for the round 5 row API; renders a [SettingsRow].
class V5SettingsRow extends StatelessWidget {
  const V5SettingsRow({
    super.key,
    required this.label,
    this.leading,
    this.value,
    this.valueColor,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.chevron,
    this.danger = false,
    this.labelWidget,
  });

  final String label;
  final Widget? leading;
  final String? value;
  final Color? valueColor;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool? chevron;
  final bool danger;
  final Widget? labelWidget;

  @override
  Widget build(BuildContext context) => SettingsRow(
        label: label,
        leading: leading,
        value: value,
        valueColor: valueColor,
        sub: subtitle,
        trailing: trailing,
        onTap: onTap,
        chevron: trailing == null && (chevron ?? onTap != null),
        danger: danger,
        labelWidget: labelWidget,
      );
}

/// The 40px round header button on the row surface (back, close).
class GroupedCircleButton extends StatelessWidget {
  const GroupedCircleButton(
      {super.key, required this.icon, required this.onTap, this.tooltip});
  final String icon;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = Semantics(
      button: true,
      label: tooltip,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // Quiet: a bare glyph on a 48pt target, no plate.
        child: SizedBox(
          width: kMobile ? 48 : Grouped.circle,
          height: kMobile ? 48 : Grouped.circle,
          child: Center(
            child: AppIcon(icon, size: kMobile ? 20 : 18, color: AppColors.fg1),
          ),
        ),
      ),
    );
    return tooltip == null
        ? button
        : IconName(tooltip!, excludeFromSemantics: !kMobile, child: button);
  }
}

/// The 40px header pill (Edit, Done): plate fill, 1px border, 17/500 label.
class GroupedPillButton extends StatelessWidget {
  const GroupedPillButton(this.label, {super.key, required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: Grouped.pillHeight,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Grouped.plate,
              borderRadius: BorderRadius.circular(Grouped.pillHeight / 2),
              border: Border.all(color: Grouped.pillBorder),
            ),
            child: Text(label,
                style: sans(kMobile ? 17 : 15,
                    weight: FontWeight.w500, color: AppColors.fg1)),
          ),
        ),
      );
}

/// An entity page's centred hero: [avatar] on a 112 plate circle (or bare
/// when [plate] is false), the name at 24/600 and a muted line.
class SettingsHero extends StatelessWidget {
  const SettingsHero({
    super.key,
    required this.avatar,
    required this.name,
    this.sub,
    this.plate = true,
    this.onTap,
    this.onLongPress,
  });

  final Widget avatar;
  final String name;
  final String? sub;
  final bool plate;

  /// Tapping the picture opens where it is changed.
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final size = kMobile ? Grouped.avatar : 88.0;
    final s = sub;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          onTap: onTap,
          onLongPress: onLongPress,
          child: plate
              ? Container(
                  width: size,
                  height: size,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                      color: Grouped.plate, shape: BoxShape.circle),
                  child: Center(child: avatar),
                )
              : avatar,
        ),
        const SizedBox(height: 14),
        Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Grouped.heroStyle()),
        if (s != null && s.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(s,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Grouped.subStyle()),
        ],
      ]),
    );
  }
}

/// On/off switch. Phones: 52 x 32 with a 24 knob; on is a light neutral, not
/// the accent, so the accent stays free for a screen's one primary action.
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({super.key, required this.value, this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (SettingsChromeScope.flat(context)) return _deskSwitch(context);
    final w = kMobile ? 52.0 : 30.0;
    final h = kMobile ? 32.0 : 18.0;
    final knob = kMobile ? 24.0 : 14.0;
    return Semantics(
      toggled: value,
      child: TapDetector(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: MouseRegion(
          cursor: onChanged == null
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.enter,
            width: w,
            height: h,
            padding: EdgeInsets.all((h - knob) / 2),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            decoration: BoxDecoration(
              color: value ? Grouped.toggleOn : Grouped.toggleOff,
              borderRadius: BorderRadius.circular(h / 2),
            ),
            child: Container(
              width: knob,
              height: knob,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                // Desktop rows are translucent; the knob must be opaque.
                color: value
                    ? (kMobile
                        ? Grouped.row
                        : AppColors.quietDesk
                            ? AppColors.fg1
                            : Colors.white)
                    : (kMobile ? AppColors.fg1 : AppColors.fg2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _deskSwitch(BuildContext context) {
    final change = onChanged;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        child: ReaderPressable(
          radius: 11,
          onTap: change == null ? null : () => change(!value),
          child: Padding(
            // 22 tall to the eye, 28 to the pointer.
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: AnimatedContainer(
              duration: reduceMotion(context) ? Duration.zero : Motion.fast,
              width: 36,
              height: 22,
              padding: const EdgeInsets.all(4),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(
                color: value ? AppColors.accent : Desk.secondaryFill,
                border: Border.all(
                    color: value ? AppColors.accent : Desk.switchOutline),
                borderRadius: BorderRadius.circular(11),
              ),
              child: OverflowBox(
                maxWidth: 14,
                maxHeight: 14,
                // Filling the track would centre the knob whichever way it is set.
                fit: OverflowBoxFit.deferToChild,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: value ? AppColors.accentFg : Desk.readerIcon),
                  child: const SizedBox.square(dimension: 14),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsPopup<T> extends StatelessWidget {
  const SettingsPopup({
    super.key,
    required this.label,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.leading,
    this.color,
    this.sheetHeightFactor,
  });
  final double? sheetHeightFactor;
  final Color? color;
  final String label;
  final List<(T, String)> items;
  final T selected;

  /// Null while the choice cannot be changed.
  final ValueChanged<T>? onSelected;
  final Widget? leading;

  // Read here: a caller holding an untyped popup cannot touch [onSelected].
  bool get enabled => onSelected != null;

  Future<void> _open(BuildContext context, BuildContext anchor,
      {String? title}) async {
    final width = SettingsChromeScope.flat(context) ? anchor.size?.width : null;
    final picked = await showAppMenu<T>(context,
        anchor: anchor,
        below: true,
        alignEnd: !kMobile,
        minWidth: width ?? 160,
        maxWidth: math.max(width ?? 0, 300),
        sheetHeightFactor: sheetHeightFactor,
        title: title,
        items: [
          for (final (v, l) in items)
            appMenuItem(value: v, label: l, selected: v == selected),
        ]);
    if (picked != null) onSelected?.call(picked);
  }

  @override
  Widget build(BuildContext context) {
    if (SettingsChromeScope.flat(context)) {
      return Builder(
        builder: (anchor) => ReaderPressable(
          label: label,
          radius: 8,
          outlined: true,
          onTap: onSelected == null ? null : () => _open(context, anchor),
          child: Container(
            width: SettingsFit.of(context).control,
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(children: [
              if (leading != null) ...[leading!, const SizedBox(width: 7)],
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13,
                        height: 20 / 13,
                        color: onSelected == null
                            ? AppColors.fg3
                            : color ?? AppColors.fg1)),
              ),
              const SizedBox(width: 8),
              AppIcon('chevron-down', size: 15, color: AppColors.fg2),
            ]),
          ),
        ),
      );
    }
    if (!kMobile) {
      return Builder(
        builder: (anchor) => MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _open(context, anchor),
            child: SettingsDropdownBox(label: label, leading: leading),
          ),
        ),
      );
    }
    return Builder(
      builder: (anchor) => Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(R.of(7)),
          onTap: enabled ? () => _open(context, anchor) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: EdgeInsets.only(left: S.s4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (leading != null) ...[leading!, SizedBox(width: S.of(7))],
                Flexible(
                    child: Text(label, style: sans(15, color: AppColors.fg3))),
                SizedBox(width: S.s6),
                AppIcon('chevron-down', size: 14, color: AppColors.fg3),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsField extends StatelessWidget {
  const SettingsField({
    super.key,
    required this.controller,
    this.hint,
    this.width = 240,
    this.mono = false,
    this.obscure = false,
    this.number = false,
    this.onChanged,
    this.onSubmitted,
    this.suffix,
    this.focusNode,
  });
  final TextEditingController controller;
  final String? hint;
  final double width;
  final bool mono;
  final bool obscure;
  final bool number;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffix;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final flat = SettingsChromeScope.flat(context);
    final style = mono
        ? sans(kMobile ? 15 : 13, color: AppColors.fg1)
        : sans(kMobile ? 15 : 13, color: AppColors.fg1);
    return SizedBox(
      width: kMobile ? (width > 210 ? 210 : width) : width,
      child: Container(
        height: flat
            ? null
            : kMobile
                ? 34
                : 28,
        constraints: flat ? const BoxConstraints(minHeight: 32) : null,
        padding: kMobile
            ? EdgeInsets.zero
            : EdgeInsets.symmetric(horizontal: flat ? 12 : S.of(9)),
        decoration: flat
            ? BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppColors.border2),
              )
            : kMobile
                ? null
                : BoxDecoration(
                    color: AppColors.fg1.withValues(alpha: 0.035),
                    borderRadius: BorderRadius.circular(R.of(6)),
                    border:
                        Border.all(color: AppColors.fg1.withValues(alpha: 0.1)),
                  ),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              obscureText: obscure,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              textAlign: kMobile ? TextAlign.right : TextAlign.left,
              keyboardType: number ? TextInputType.number : null,
              inputFormatters:
                  number ? [FilteringTextInputFormatter.digitsOnly] : null,
              style: style,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: style.copyWith(color: AppColors.fg3),
              ),
            ),
          ),
          if (suffix != null) ...[SizedBox(width: S.s6), suffix!],
        ]),
      ),
    );
  }
}

class SettingsPill extends StatelessWidget {
  const SettingsPill(this.label,
      {super.key, required this.onTap, this.danger = false, this.busy = false});
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  /// Working: the label stays and a small spinner sits before it.
  final bool busy;

  @override
  Widget build(BuildContext context) => Material(
        color: danger ? Colors.transparent : AppColors.surface2,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kMobile ? R.pill : R.sm),
            side: BorderSide(
                color: danger
                    ? AppColors.danger.withValues(alpha: 0.3)
                    : Colors.transparent)),
        child: InkWell(
          borderRadius: BorderRadius.circular(kMobile ? R.pill : R.sm),
          onTap: busy ? null : onTap,
          child: Container(
            height: 28,
            padding: EdgeInsets.symmetric(horizontal: S.s12),
            alignment: Alignment.center,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (busy) ...[
                Spinner(
                    size: 11, color: danger ? AppColors.danger : AppColors.fg2),
                SizedBox(width: S.s6),
              ],
              Text(label,
                  style: sans(13,
                      color: danger ? AppColors.danger : AppColors.fg2)),
            ]),
          ),
        ),
      );
}
