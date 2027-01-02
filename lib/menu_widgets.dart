import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_popover.dart';
import 'mobile_kit/controls.dart' show MkSheetGlass;
import 'mobile_kit/tokens.dart' show kAndroidLook, MK;
import 'platform.dart';
import 'theme.dart';
import 'widgets.dart';

export 'toast.dart' show toast;

/// The one left and right edge of every phone sheet: its title, group
/// labels, the first icon of each row, cards and fields all start here.
const double kSheetEdge = 24;

ShapeBorder get appMenuShape => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(R.card),
      side: BorderSide(color: AppColors.glassBorder),
    );

PopupMenuItem<T> appMenuItem<T>({
  required T value,
  required String label,
  String? icon,
  String? detail,
  bool danger = false,
  bool selected = false,
  bool enabled = true,
  double height = 30,

  /// Phone sheet only: an avatar or other 28 mark in place of the icon.
  Widget? leading,
}) {
  if (kMobile) {
    return PopupMenuItem<T>(
      value: value,
      enabled: enabled,
      height: M.minTarget + 8,
      padding: EdgeInsets.zero,
      child: _SheetRowBody(
        icon: icon,
        leading: leading,
        label: label,
        detail: enabled ? null : detail,
        trailing: enabled ? detail : null,
        danger: danger,
        selected: selected,
        disabled: !enabled,
      ),
    );
  }
  return AppMenuItem<T>(
    value: value,
    enabled: enabled,
    height: height,
    padding: EdgeInsets.zero,
    searchText: '$label ${detail ?? ''}',
    child: AppPopoverRowBody(
      label: label,
      icon: icon,
      trailing: detail,
      danger: danger,
      selected: selected,
      disabled: !enabled,
    ),
  );
}

/// A richer popover row: icon, title, optional one-line description, and a
/// trailing check when selected. Used by the composer's approval and provider
/// menus, where the choice needs explaining rather than just naming.
PopupMenuItem<T> appMenuRow<T>({
  required T value,
  String? icon = 'sparkles',
  int labelLines = 1,
  Widget? leading,
  required String label,
  String? description,
  String? trailing,
  TextStyle? trailingStyle,
  Widget? trailingWidget,
  bool selected = false,
  bool enabled = true,
  double? height,
}) {
  if (kMobile) {
    return PopupMenuItem<T>(
      value: value,
      enabled: enabled,
      height: M.minTarget + 8,
      padding: EdgeInsets.zero,
      child: _SheetRowBody(
        icon: icon,
        leading: leading,
        label: label,
        detail: description,
        trailing: trailing,
        trailingWidget: trailingWidget,
        selected: selected,
        disabled: !enabled,
      ),
    );
  }
  return AppMenuItem<T>(
    value: value,
    enabled: enabled,
    height: height ?? (description != null ? 40 : 30) + (labelLines - 1) * 20,
    padding: EdgeInsets.zero,
    searchText: '$label ${description ?? ''}',
    child: AppPopoverRowBody(
      label: label,
      labelLines: labelLines,
      icon: leading == null ? icon : null,
      leading: leading,
      detail: description,
      trailing: trailing,
      trailingStyle: trailingStyle,
      trailingWidget: trailingWidget,
      selected: selected,
      disabled: !enabled,
    ),
  );
}

/// One inference profile in a picker. Desktop: one line, the name and its
/// model to the right; the icon already says the provider. Phone: two lines.
PopupMenuItem<T> profileMenuRow<T>({
  required T value,
  required String name,
  required String provider,
  required String model,
  bool selected = false,
  String? note,
}) =>
    kMobile
        ? appMenuRow<T>(
            value: value,
            icon: 'provider:$provider',
            label: name,
            description: [provider, model, if (note != null) note].join(' · '),
            selected: selected,
          )
        : AppMenuItem<T>(
            value: value,
            height: 30,
            padding: EdgeInsets.zero,
            searchText: '$name $provider $model',
            child: AppPopoverRowBody(
              label: name,
              icon: 'provider:$provider',
              trailing: model == name ? null : model,
              selected: selected,
            ),
          );

/// A quiet line of text in a menu: what the rows mean, never a row itself.
PopupMenuItem<T> appMenuNote<T>(String text) => PopupMenuItem<T>(
      enabled: false,
      height: 26,
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 4),
        child: Text(text,
            maxLines: 2,
            style: sans(12, height: 16 / 12, color: AppColors.fg3)),
      ),
    );

/// A menu title placed above a group of rows (showMenu takes these as disabled
/// items, which is the only way to put non-selectable text in a popup menu).
PopupMenuItem<T> appMenuHeading<T>(String label) => PopupMenuItem<T>(
      enabled: false,
      height: 34,
      // Desktop inset matches the item content edge (10px item padding).
      padding: EdgeInsets.zero,
      child: kMobile ? _MenuHeading(label) : AppMenuHeading(label),
    );

class _MenuHeading extends StatelessWidget {
  const _MenuHeading(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Text(
        label,
        style: sans(13, weight: FontWeight.w500, color: AppColors.fg3),
      );
}

/// The row body shared by every phone menu entry: the session Actions row
/// (leading icon, [TS.rowTitle] title, quiet detail line, optional value and a
/// check for the selected item), without its own tap target.
class _SheetRowBody extends StatelessWidget {
  const _SheetRowBody({
    this.icon,
    this.leading,
    required this.label,
    this.detail,
    this.trailing,
    this.trailingWidget,
    this.danger = false,
    this.selected = false,
    this.disabled = false,
  });

  final bool disabled;
  final String? icon;
  final Widget? leading;
  final String label;
  final String? detail;
  final String? trailing;
  final Widget? trailingWidget;
  final bool danger;
  final bool selected;

  /// The height of the label's first line, which the icon centres on.
  double _labelLine(BuildContext context) {
    final p = TextPainter(
      text: TextSpan(text: 'Ag', style: sans(15, weight: FontWeight.w400)),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout();
    final h = p.height;
    p.dispose();
    return h;
  }

  @override
  Widget build(BuildContext context) {
    final lead = leading ??
        (icon == null
            ? null
            : AppIcon(
                icon!,
                size: 20,
                color: disabled
                    ? AppColors.fgDisabled
                    : danger
                        ? AppColors.danger
                        : AppColors.fg1,
              ));
    return Semantics(
      button: true,
      enabled: !disabled,
      selected: selected ? true : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        // One edge for the whole sheet: the title, group labels and every
        // icon or avatar start at x24, labels at x64, and the check, the
        // trailing text and the hairlines all stop 24 from the right. The
        // hairlines between rows also start at x24, under the icon.
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
          child: Row(
            // With a line under the label, the icon stays on the label's
            // own line, as every other row's icon does, not between the two.
            crossAxisAlignment: detail == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              if (lead != null) ...[
                SizedBox(
                    width: 28,
                    height: detail == null ? null : _labelLine(context),
                    // Icons are decoration; the row's words carry the meaning.
                    child: ExcludeSemantics(
                        child: Align(
                            alignment: Alignment.centerLeft, child: lead))),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Values tell choices apart, so they wrap and never cut.
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(
                          label,
                          style: sans(
                            15,
                            weight: FontWeight.w400,
                            color: disabled
                                ? AppColors.fg3
                                : danger
                                    ? AppColors.danger
                                    : AppColors.fg1,
                          ),
                        ),
                        if (trailing != null)
                          Text(trailing!,
                              style: sans(12, color: AppColors.fg3)),
                      ],
                    ),
                    if (detail != null)
                      Text(detail!, style: sans(13, color: AppColors.fg3)),
                  ],
                ),
              ),
              if (trailingWidget != null) ...[
                const SizedBox(width: 8),
                trailingWidget!,
              ],
              if (selected) ...[
                const SizedBox(width: 10),
                ExcludeSemantics(
                    child: AppIcon('check', size: 18, color: AppColors.fg1)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Scrolls the sheet's current choice into view when it opens.
class _Reveal extends StatefulWidget {
  const _Reveal({required this.child});
  final Widget child;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The kit sheet header: 22 start-aligned on Android, 17 centred on iPhone.
class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => SheetHeader(title: text);
}

/// The one header every phone sheet wears, whichever helper opened it: on
/// Android 22 start-aligned at the sheet's 24 edge, on iPhone 17 centred,
/// with an optional quiet line under it.
class SheetHeader extends StatelessWidget {
  const SheetHeader(
      {super.key, required this.title, this.subtitle, this.edge = kSheetEdge});
  final String title;
  final String? subtitle;

  /// Side inset; a sheet that already pads its body passes what is left.
  final double edge;

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    final align = a ? TextAlign.start : TextAlign.center;
    final sub = subtitle;
    return Padding(
      padding: EdgeInsets.fromLTRB(edge, a ? 4 : 2, edge, a ? 12 : 10),
      child: Semantics(
        header: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: align,
              style: a
                  ? sans(22, weight: W.label, color: AppColors.fg1)
                  : sans(17, weight: W.label, color: AppColors.fg1),
            ),
            if (sub != null && sub.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: align,
                  style: sans(13, color: AppColors.fg3)),
            ],
          ],
        ),
      ),
    );
  }
}

/// The 36x4 grab handle every phone sheet carries.
class SheetGrabHandle extends StatelessWidget {
  const SheetGrabHandle({super.key, this.compact = false});

  /// Tight spacing for a sheet header that is already a fixed-height bar.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    // Phones: the platform grabber, as in the kit sheet (M3 32x4, iOS 36x5).
    if (kMobile) {
      final a = kAndroidLook;
      return Padding(
        padding: compact
            ? EdgeInsets.only(top: a ? 10 : 6)
            : EdgeInsets.only(top: a ? 14 : 6, bottom: a ? 16 : 10),
        child: Center(
          child: Container(
            width: a ? 32 : 36,
            height: a ? 4 : 5,
            decoration: BoxDecoration(
              // The kit sheet's grabber ink, readable on light glass too.
              color: a
                  ? AppColors.fg3
                  : AppColors.fg1.withValues(alpha: MK.light ? 0.2 : 0.3),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: compact
          ? EdgeInsets.only(top: S.s4)
          : EdgeInsets.only(top: S.s8, bottom: S.s8),
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.surface3,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

/// Sheet fill on phones: between the first and second surface, as in the kit.
Color get kitSheetFill => kAndroidLook
    ? Color.lerp(AppColors.surface1, AppColors.surface2, 0.5)!
    : AppColors.surface1;

/// The one phone sheet surface: [R.sheetTop] top corners, raised fill, grab
/// handle. [child] gets the remaining height.
class AppSheetSurface extends StatelessWidget {
  const AppSheetSurface({
    super.key,
    required this.child,
    this.color,
    this.expand = false,
    this.handle = true,
  });

  /// False when the child draws [SheetGrabHandle] itself (inside a target).
  final bool handle;

  /// Fill the height the route gives (medium and large sheets).
  final bool expand;

  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (kMobile) return _phone(context);
    final fill = color ?? AppColors.raised;
    final body = DecoratedBox(
      decoration: BoxDecoration(
        color: fill, // spec G: opaque, no backdrop blur
      ),
      child: Column(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (handle) const SheetGrabHandle(),
          expand ? Expanded(child: child) : Flexible(child: child),
        ],
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.vertical(top: Radius.circular(R.sheetTop)),
      child: body,
    );
  }

  /// The kit sheet: on Android a Material 3 bottom sheet (28 top corners,
  /// container fill); on iPhone a floating glass card inset 8 with 38
  /// corners, or a full-width glass page sheet when it fills the height.
  /// [color] replaces the glass tint (opaque fills opt out of see-through).
  Widget _phone(BuildContext context) {
    final a = kAndroidLook;
    Widget column(Widget c) => Column(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (handle) const SheetGrabHandle(),
            expand ? Expanded(child: c) : Flexible(child: c),
          ],
        );
    if (a) {
      return ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: ColoredBox(color: color ?? kitSheetFill, child: column(child)),
      );
    }
    if (expand) {
      return MkSheetGlass(
        radius: const BorderRadius.vertical(top: Radius.circular(38)),
        color: color,
        child: column(child),
      );
    }
    final mq = MediaQuery.of(context);
    final bottom = mq.viewInsets.bottom > 0 ? 8.0 : mq.padding.bottom + 8;
    return Padding(
      padding: EdgeInsets.fromLTRB(8, 0, 8, bottom),
      child: MkSheetGlass(
        radius: BorderRadius.circular(38),
        color: color,
        // The card already clears the home indicator.
        child: MediaQuery.removePadding(
          context: context,
          removeBottom: true,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: column(child),
          ),
        ),
      ),
    );
  }
}

/// Present a menu in the shape the platform expects.
///
/// ONE entry point for every `appMenuItem`/`appMenuRow` menu in the app: a bottom
/// sheet on a phone (full width, rows at real touch height, thumb reachable) and
/// an anchored popover on desktop.
///
/// Callers previously each computed a `RelativeRect` and called `showMenu`
/// directly, which is why the same menu opened as a cramped floating card on a
/// phone — 40px rows, 12px padding, no grab handle, no sheet affordance.
Future<T?> showAppMenu<T>(
  BuildContext context, {
  required List<PopupMenuEntry<T>> items,

  /// The control this menu belongs to; the desktop popover anchors to it.
  BuildContext? anchor,

  /// Optional vertical reference box (e.g. the composer card container).
  /// When provided, the menu positions its top/bottom edge relative to this
  /// box instead of the anchor control, avoiding covering the input area.
  BuildContext? verticalAnchor,

  /// Explicit screen point (long-press / right-click). Wins over [anchor].
  Offset? point,
  Color? color,

  /// Open BELOW the anchor instead of above it. Set for controls at the TOP of
  /// the window (the shell menu), where an upward menu would be clipped offscreen.
  bool below = false,

  /// Align the popover's RIGHT edge with the anchor's, instead of its left.
  /// Set for a control at the right end of a narrow bar — a section header's
  /// actions, say — where a left-aligned popover would open away from the button
  /// it belongs to.
  bool alignEnd = false,

  /// Centre the popover on the anchor, for a centred label.
  bool alignCentre = false,
  double? sheetHeightFactor,

  /// Overrides the outlined default, for menus drawn as a bare stepped surface.
  ShapeBorder? shape,

  /// Phone sheet only: a header naming the choice ("Owner", "Priority").
  String? title,

  /// Desktop only: takes a pick without closing the menu and returns the rows
  /// to show next, for menus where people make several choices.
  List<PopupMenuEntry<T>> Function(T value)? onStay,
}) {
  if (kMobile) {
    return showModalBottomSheet<T>(
      sheetAnimationStyle: sheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor:
          alreadyDimmed(context) ? Colors.transparent : AppColors.scrim,
      isScrollControlled: true,
      builder: (sheet) {
        final media = MediaQuery.of(sheet);
        final keyboard = media.viewInsets.bottom;
        final height = media.size.height;
        // The route strips the top inset, so read the status bar off the view.
        final top = MediaQueryData.fromView(View.of(sheet)).padding.top;
        return Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(
                  0,
                  math.min(height * (sheetHeightFactor ?? 0.85),
                      height - keyboard - top - 8)),
            ),
            child: AppSheetSurface(
              color: color,
              child: SafeArea(
                top: false,
                bottom: false,
                child: Material(
                  color: Colors.transparent,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (title != null) _SheetTitle(title),
                      Flexible(
                        child: SingleChildScrollView(
                          padding:
                              EdgeInsets.only(bottom: media.padding.bottom),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: _appMenuSheetEntries(sheet, items),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  final overlay = Overlay.of(context, rootOverlay: true)
      .context
      .findRenderObject() as RenderBox?;
  Rect rectOf(BuildContext c) {
    final box = c.findRenderObject() as RenderBox?;
    if (overlay == null || box == null || !box.attached) {
      return const Rect.fromLTWH(16, 80, 0, 0);
    }
    return box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  }

  // A menu opened from one place but anchored to another (a panel row that
  // reuses the composer's model menu, say) opens where it was asked for:
  // when the press that opened it is well away from its anchor, the press
  // wins. A keyboard opening has no recent press and keeps its anchor.
  if (point == null && anchor != null) {
    final press = recentPressWasInMenu ? null : recentPointerDown();
    if (press != null) {
      final near = rectOf(anchor).inflate(24);
      final alsoNear =
          verticalAnchor == null ? false : rectOf(verticalAnchor).contains(press);
      if (!near.contains(press) && !alsoNear) {
        point = press;
        verticalAnchor = null;
      }
    }
  }
  final Rect control;
  Rect vertical;
  if (point != null) {
    control = Rect.fromLTWH(point.dx, point.dy, 0, 0);
    vertical = control;
  } else if (anchor != null) {
    control = rectOf(anchor);
    vertical = verticalAnchor != null ? rectOf(verticalAnchor) : control;
  } else {
    control = const Rect.fromLTWH(16, 80, 0, 0);
    vertical = control;
  }
  // Menus fit their rows: at least 168 and no wider than 340. A dropdown
  // from a wide field starts at the field's width; a wider "control" is a
  // whole pane passed as a fallback anchor.
  final width = point == null && anchor != null && control.width <= 480
      ? control.width.clamp(kMenuMinWidth, 340.0)
      : kMenuMinWidth;
  // Custom entries (the reaction card) size their own surface.
  final custom =
      items.any((e) => e is! PopupMenuItem<T> && e is! PopupMenuDivider);
  return trackMenuTrigger<T?>(
    control.expandToInclude(vertical),
    () => showAppPopoverMenu<T>(
      context,
      items: items,
      onStay: onStay,
      minWidth: custom && point != null ? 200 : width,
      maxWidth: custom && point != null ? 260 : 340,
      anchor: AppPopoverAnchor(
        control: control,
        vertical: vertical,
        below: below || point != null,
        alignEnd: alignEnd,
        alignCentre: alignCentre && point == null,
      ),
    ),
  );
}

/// The phone menu sheet's rows: headings as group labels, hairlines between
/// consecutive rows (as ActionGroup draws them), dividers as group gaps.
List<Widget> _appMenuSheetEntries<T>(
  BuildContext sheet,
  List<PopupMenuEntry<T>> items,
) {
  final out = <Widget>[];
  var prevRow = false;
  bool isCurrent(PopupMenuEntry<T> e) =>
      e is PopupMenuItem<T> &&
      e.enabled &&
      e.child is _SheetRowBody &&
      (e.child as _SheetRowBody).selected;
  bool isSafe(PopupMenuEntry<T> e) =>
      e is PopupMenuItem<T> &&
      e.enabled &&
      !(e.child is _SheetRowBody && (e.child as _SheetRowBody).danger);
  // Keyboard focus starts on the current choice, else the first safe one.
  final current = items.where(isCurrent).firstOrNull;
  final focused = current ?? items.where(isSafe).firstOrNull;
  // Hairlines run the full row, from the icon edge at x24 to 24 from the
  // right, so every line in the sheet shares the title's edge.
  Widget hairline([Widget? next]) => Container(
        height: 1,
        margin: const EdgeInsets.symmetric(horizontal: kSheetEdge),
        color: AppColors.line,
      );
  for (var i = 0; i < items.length; i++) {
    final entry = items[i];
    if (entry is PopupMenuDivider) {
      out.add(
        Container(
          height: 1,
          margin: const EdgeInsets.fromLTRB(24, 8, 24, 8),
          color: AppColors.line,
        ),
      );
      prevRow = false;
      continue;
    }
    if (entry is! PopupMenuItem<T>) continue;
    if (!entry.enabled) {
      final child = entry.child;
      if (child is _SheetRowBody) {
        if (prevRow) out.add(hairline(child));
        out.add(MergeSemantics(child: child));
        prevRow = true;
        continue;
      }
      out.add(
        Padding(padding: const EdgeInsets.fromLTRB(24, 12, 24, 4), child: child),
      );
      prevRow = false;
      continue;
    }
    if (prevRow) out.add(hairline(entry.child));
    final row = MergeSemantics(
      child: InkWell(
        autofocus: identical(entry, focused),
        onTap: () => Navigator.pop(sheet, entry.value),
        splashFactory: NoSplash.splashFactory,
        hoverColor: Colors.transparent,
        highlightColor: AppColors.surface2,
        // Drawn for keyboard users only; touch shows no preselection.
        focusColor: AppColors.surface2,
        child: entry.child,
      ),
    );
    out.add(identical(entry, current) ? _Reveal(child: row) : row);
    prevRow = true;
  }
  return out;
}

/// Open a markdown link in the external browser (fire-and-forget).
/// Compact relative time like "now", "5m", "3h", "2d", "4mo" (empty for 0).
String relativeTime(int unixSec) {
  if (unixSec == 0) return '';
  final d = DateTime.now().difference(
    DateTime.fromMillisecondsSinceEpoch(unixSec * 1000),
  );
  if (d.inMinutes < 1) return 'now';
  if (d.inMinutes < 60) return '${d.inMinutes}m';
  if (d.inHours < 24) return '${d.inHours}h';
  if (d.inDays < 30) return '${d.inDays}d';
  if (d.inDays < 365) return '${(d.inDays / 30).floor()}mo';
  return '${(d.inDays / 365).floor()}y';
}

/// Human-readable byte size (B / KB / MB). Accepts an int or anything parseable.
String formatBytes(dynamic n) {
  final b = n is int ? n : int.tryParse(n.toString()) ?? 0;
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
  return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// Last non-empty path segment (the folder/file name), or [ifEmpty] when there is none.
String lastPathSegment(String path, {String ifEmpty = ''}) {
  final seg = path.split('/').where((p) => p.isNotEmpty).lastOrNull;
  return seg ?? (path.isEmpty ? ifEmpty : path);
}

/// A row of selectable rounded pills. [items] maps each value to its label;

/// One row in an anchored phone menu: icon, label, optional quiet detail.
class AnchoredMenuItem<T> {
  const AnchoredMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.leading,
    this.detail,
    this.danger = false,
    this.enabled = true,
    this.chevron = false,
  });

  final T value;
  final String label;
  final String? icon;
  final Widget? leading;
  final String? detail;
  final bool danger;
  final bool enabled;

  /// A trailing fg3 chevron: the row opens a picker rather than acting.
  final bool chevron;
}

/// A group of rows inside [showAnchoredMenu]. [danger] marks the trailing
/// destructive group: it is divided from the rest by a hairline and drawn in
/// danger ink.
class AnchoredMenuSection<T> {
  const AnchoredMenuSection({
    this.label,
    required this.items,
    this.danger = false,
  });

  final String? label;
  final List<AnchoredMenuItem<T>> items;
  final bool danger;
}

/// The Quiet overflow menu (spec section 8): an anchored grouped menu that
/// drops from the control it belongs to instead of a bottom sheet or a jump
/// to a settings page. The destructive group sits divided at the bottom in
/// danger ink.
Future<T?> showAnchoredMenu<T>(
  BuildContext context, {
  required BuildContext anchor,
  required List<AnchoredMenuSection<T>> sections,
  String? title,
  double minWidth = 220,
  double maxWidth = 320,
  bool below = true,
  bool alignEnd = true,
}) {
  final overlay = Overlay.of(context, rootOverlay: true)
      .context
      .findRenderObject() as RenderBox?;
  final box = anchor.findRenderObject() as RenderBox?;
  final Rect control;
  final anchored = overlay != null && box != null && box.attached;
  // A menu that cannot sit whole beside its control becomes a sheet.
  if (kMobile &&
      (!anchored ||
          !_fitsBeside(context,
              box.localToGlobal(Offset.zero, ancestor: overlay) & box.size,
              sections,
              title))) {
    return showAppMenu<T>(context,
        title: title, items: _sheetEntries<T>(sections));
  }
  if (anchored) {
    control = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  } else {
    control = const Rect.fromLTWH(16, 80, 0, 0);
  }
  return showAnchoredPopover<T>(
    context,
    anchor: AppPopoverAnchor(
      control: control,
      vertical: control,
      below: below,
      alignEnd: alignEnd,
    ),
    minWidth: kMobile ? minWidth : kMenuMinWidth,
    maxWidth: kMobile ? maxWidth : 340,
    child: _AnchoredMenu<T>(
      sections: sections,
      title: title,
      onPick: (v) => Navigator.of(context).pop(v),
    ),
  );
}

bool _fitsBeside<T>(BuildContext context, Rect control,
    List<AnchoredMenuSection<T>> sections, String? title) {
  final view = MediaQueryData.fromView(View.of(context));
  final scale = MediaQuery.textScalerOf(context).scale(1);
  if (scale > 1.5) return false;
  var height = 12.0 + (title == null ? 0 : 18 + 20 * scale);
  for (final section in sections) {
    height += 1 + (section.label == null ? 0 : 14 + 18 * scale);
    for (final item in section.items) {
      height += math.max(
          48, 16 + 20 * scale + (item.detail == null ? 0 : 17 * scale));
    }
  }
  final bottom = view.size.height -
      math.max(view.padding.bottom, view.viewInsets.bottom);
  final room = math.max(
      control.top - view.padding.top, bottom - control.bottom);
  return height + 14 <= room;
}

List<PopupMenuEntry<T>> _sheetEntries<T>(
        List<AnchoredMenuSection<T>> sections) =>
    [
      for (var s = 0; s < sections.length; s++) ...[
        if (s > 0) const PopupMenuDivider(),
        if (sections[s].label != null) appMenuHeading<T>(sections[s].label!),
        for (final item in sections[s].items)
          appMenuItem<T>(
            value: item.value,
            label: item.label,
            icon: item.icon,
            leading: item.leading,
            detail: item.detail,
            danger: sections[s].danger || item.danger,
            enabled: item.enabled,
          ),
      ],
    ];

class _AnchoredMenu<T> extends StatelessWidget {
  const _AnchoredMenu(
      {required this.sections, required this.onPick, this.title});
  final List<AnchoredMenuSection<T>> sections;
  final String? title;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) {
    return AppPopoverSurface(
      padding: const EdgeInsets.symmetric(vertical: 6),
      // Scrolls instead of overflowing when the anchor leaves little room.
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: Semantics(
                  header: true,
                  child: Text(
                    title!,
                    style: sans(13, weight: W.label, color: AppColors.fg2),
                  ),
                ),
              ),
            for (var s = 0; s < sections.length; s++) ...[
              if (s > 0 || title != null)
                Container(height: 1, color: AppColors.line),
              if (sections[s].label != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                  child: _MenuHeading(sections[s].label!),
                ),
              for (final item in sections[s].items)
                _AnchoredRow<T>(
                  item: item,
                  danger: sections[s].danger || item.danger,
                  onPick: onPick,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AnchoredRow<T> extends StatelessWidget {
  const _AnchoredRow({
    required this.item,
    required this.danger,
    required this.onPick,
  });
  final AnchoredMenuItem<T> item;
  final bool danger;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) {
    final ink = !item.enabled
        ? AppColors.fgDisabled
        : danger
            ? AppColors.danger
            : AppColors.fg1;
    final lead = item.leading ??
        (item.icon == null || !kMobile
            ? null
            : AppIcon(
                item.icon!,
                size: 20,
                color: !item.enabled
                    ? AppColors.fgDisabled
                    : danger
                        ? AppColors.danger
                        : AppColors.fg2,
              ));
    return Semantics(
      button: true,
      enabled: item.enabled,
      label: item.label,
      value: item.detail,
      onTap: item.enabled ? () => onPick(item.value) : null,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: item.enabled ? () => onPick(item.value) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  if (lead != null) ...[
                    SizedBox(width: 24, child: Center(child: lead)),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.label,
                          style: sans(15, weight: W.label, color: ink),
                        ),
                        if (item.detail != null)
                          Text(
                            item.detail!,
                            style: sans(12, color: AppColors.fg3),
                          ),
                      ],
                    ),
                  ),
                  if (item.chevron) ...[
                    const SizedBox(width: 8),
                    AppIcon('chevron-right', size: 16, color: AppColors.fg3),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
