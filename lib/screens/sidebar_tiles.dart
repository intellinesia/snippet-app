import 'package:flutter/material.dart';
import '../mochi.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

// The dark sidebar keeps labels near B6; a selected title goes to fg1.
Color sidebarTitleInk() {
  if (!kMobile && currentTheme.name == 'quiet') {
    return const Color(0xFFC2C2C8);
  }
  if (!kMobile && currentTheme.name == 'quiet-light') return PaneRow.labelOn;
  return AppColors.fg2;
}

/// Selected sidebar row: an s3 plate (hover is s2) at [kSidebarRowRadius],
/// inset [kSidebarRowInset] from the column edge.
Color sidebarSelectedPlate() => AppColors.sidebarPlate;

/// Mac source-list rows: a small radius, not a pill.
const double kSidebarRowRadius = 7;
const double kSidebarRowInset = 6;

Color sidebarMetaInk() => AppColors.fg3;

/// Tells section headers whether the pointer is over the sidebar, so their
/// action buttons only appear then.
class SidebarHoverScope extends StatefulWidget {
  const SidebarHoverScope({super.key, required this.child});
  final Widget child;

  static bool hovered(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HoverData>()?.hovered ??
      false;

  @override
  State<SidebarHoverScope> createState() => _SidebarHoverScopeState();
}

class _SidebarHoverScopeState extends State<SidebarHoverScope> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: _HoverData(hovered: _hovered, child: widget.child),
      );
}

class _HoverData extends InheritedWidget {
  const _HoverData({required this.hovered, required super.child});
  final bool hovered;

  @override
  bool updateShouldNotify(_HoverData old) => old.hovered != hovered;
}

class SidebarSectionAction {
  const SidebarSectionAction({
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.enabled = true,
  });

  final String icon;
  final String tooltip;
  final void Function(BuildContext)? onTap;
  final bool enabled;
}

/// Desktop sidebar section title ("Agents", "Sessions") with quiet + and ...
/// buttons.
class SidebarSectionHeader extends StatelessWidget {
  const SidebarSectionHeader(
    this.title, {
    super.key,
    this.onAdd,
    this.addTooltip,
    this.onMore,
    this.moreTooltip,
    this.addBuilder,
    this.moreBuilder,
    this.actions = const <SidebarSectionAction>[],
    this.count,
    this.collapsed = false,
    this.onToggle,
    this.link,
    this.onLink,
  });

  final String title;
  final VoidCallback? onAdd;
  final String? addTooltip;
  final VoidCallback? onMore;
  final String? moreTooltip;

  /// Anchored actions (menus) need the button's own context.
  final void Function(BuildContext)? addBuilder;
  final void Function(BuildContext)? moreBuilder;
  final List<SidebarSectionAction> actions;
  final int? count;
  final bool collapsed;
  final VoidCallback? onToggle;

  /// Desktop only: a quiet trailing text link such as "View all".
  final String? link;
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) {
    Widget btn(String icon, String tip, void Function(BuildContext) tap,
            {double iconSize = 12}) =>
        Builder(
          builder: (ctx) => _SectionBtn(
              icon: icon,
              tooltip: tip,
              iconSize: iconSize,
              onTap: () => tap(ctx)),
        );
    final add = addBuilder ?? (onAdd == null ? null : (_) => onAdd!());
    final more = moreBuilder ?? (onMore == null ? null : (_) => onMore!());
    final collapsible = onToggle != null || collapsed;
    if (!kMobile) {
      final toggle = onToggle;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 11, 6, 0),
        // Min heights keep the targets yet let 200% text grow the row.
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 30),
          child: Row(children: [
            Expanded(
              // Only the label and its chevron collapse the list; the rest
              // of the row is not a target, so a stray click keeps it open.
              child: Align(
                alignment: Alignment.centerLeft,
                child: MouseRegion(
                  cursor: toggle != null
                      ? SystemMouseCursors.click
                      : SystemMouseCursors.basic,
                  child: GestureDetector(
                    key: const ValueKey('sidebar-section-toggle'),
                    behavior: HitTestBehavior.opaque,
                    onTap: toggle,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 24),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                          child: Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(12,
                                  weight: W.label, color: sidebarMetaInk())),
                        ),
                        // Show no count; it stays as a hint once collapsed.
                        if (count != null && collapsed) ...[
                          const SizedBox(width: 6),
                          Text('$count',
                              style: sans(11.5, color: sidebarMetaInk())),
                        ],
                        if (collapsible) ...[
                          const SizedBox(width: 4),
                          DisclosureChevron(
                              key: const ValueKey('sidebar-section-chevron'),
                              open: !collapsed,
                              size: 12,
                              color: sidebarMetaInk()),
                        ],
                      ]),
                    ),
                  ),
                ),
              ),
            ),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (link != null && onLink != null)
                _SectionLink(label: link!, onTap: onLink!),
              for (final action in actions)
                Builder(
                  builder: (ctx) => _SectionBtn(
                    icon: action.icon,
                    tooltip: action.tooltip,
                    iconSize: 14,
                    enabled: action.enabled && action.onTap != null,
                    onTap:
                        action.onTap == null ? null : () => action.onTap!(ctx),
                  ),
                ),
              if (add != null)
                btn('plus', addTooltip ?? 'New', add, iconSize: 14),
              if (more != null)
                btn('more-horizontal', moreTooltip ?? 'More', more,
                    iconSize: 14),
            ]),
          ]),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 24),
        child: Row(children: [
          if (collapsible) ...[
            _SectionBtn(
              icon: collapsed ? 'chevron-right' : 'chevron-down',
              tooltip: collapsed ? 'Expand' : 'Collapse',
              iconSize: 10,
              enabled: onToggle != null,
              color: AppColors.fg3,
              onTap: onToggle == null ? null : () => onToggle!(),
            ),
            const SizedBox(width: 2),
          ],
          Expanded(
            child: Row(children: [
              Flexible(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12,
                        weight: FontWeight.w500, color: AppColors.fg3)),
              ),
              if (count != null) ...[
                const SizedBox(width: 4),
                Text('$count', style: sans(11, color: AppColors.fg3)),
              ],
            ]),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [
            for (final action in actions)
              Builder(
                builder: (ctx) => _SectionBtn(
                  icon: action.icon,
                  tooltip: action.tooltip,
                  enabled: action.enabled && action.onTap != null,
                  onTap: action.onTap == null ? null : () => action.onTap!(ctx),
                ),
              ),
            if (add != null) btn('plus', addTooltip ?? 'New', add),
            if (more != null)
              btn('more-horizontal', moreTooltip ?? 'More', more),
          ]),
        ]),
      ),
    );
  }
}

class _SectionLink extends StatefulWidget {
  const _SectionLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_SectionLink> createState() => _SectionLinkState();
}

class _SectionLinkState extends State<_SectionLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label,
        excludeSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 24),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.centerLeft,
              child: Text(widget.label,
                  maxLines: 1,
                  style: sans(11.5,
                      color: _hover ? sidebarTitleInk() : sidebarMetaInk())),
            ),
          ),
        ),
      );
}

class _SectionBtn extends StatefulWidget {
  const _SectionBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconSize = 12,
    this.enabled = true,
    this.color,
  });
  final String icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double iconSize;
  final bool enabled;
  final Color? color;

  @override
  State<_SectionBtn> createState() => _SectionBtnState();
}

class _SectionBtnState extends State<_SectionBtn> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && widget.onTap != null;
    final radius = BorderRadius.circular(R.of(6));
    final fill = _focus
        ? AppColors.sidebarFocus
        : _hover && enabled
            ? AppColors.hoverPlate
            : Colors.transparent;
    return Tooltip(
      message: widget.tooltip,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (v) => setState(() => _focus = v &&
            FocusManager.instance.highlightMode ==
                FocusHighlightMode.traditional),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: radius,
              hoverColor: Colors.transparent,
              focusColor: Colors.transparent,
              splashFactory: NoSplash.splashFactory,
              onTap: enabled ? widget.onTap : null,
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(children: [
                  AnimatedContainer(
                    duration:
                        reduceMotion(context) ? Duration.zero : Motion.quick,
                    width: 24,
                    height: 24,
                    decoration:
                        BoxDecoration(color: fill, borderRadius: radius),
                    child: Center(
                      child: AppIcon(widget.icon,
                          size: widget.iconSize,
                          color: widget.color ??
                              (enabled ? AppColors.fg3 : AppColors.fgDisabled)),
                    ),
                  ),
                  if (_focus)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: 2,
                      child: ColoredBox(color: AppColors.fg1),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The app mark under the traffic lights, with optional trailing actions.
class SidebarBrand extends StatelessWidget {
  const SidebarBrand({super.key, this.trailing = const []});

  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => Row(children: [
        const AgentMochi('snippet', size: 22, tile: false),
        const Spacer(),
        ...trailing,
      ]);
}
/// Desktop sidebar place row ("Home", "Sessions"): icon, label and a plate
/// when it is the open place. Labelled rows replace the old icon-only footer
/// strip, so every place is named and sits where the eye starts.
class SidebarNavRow extends StatefulWidget {
  const SidebarNavRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.tooltip,
    this.trailing,
  });

  final String icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;

  /// Shown on hover; defaults to [label].
  final String? tooltip;
  final Widget? trailing;

  static const double height = 30;

  @override
  State<SidebarNavRow> createState() => _SidebarNavRowState();
}

class _SidebarNavRowState extends State<SidebarNavRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final fill = widget.active
        ? sidebarSelectedPlate()
        : (_hover && enabled ? AppColors.hoverPlate : Colors.transparent);
    final ink = widget.active ? AppColors.fg1 : sidebarTitleInk();
    return Tooltip(
      message: widget.tooltip ?? widget.label,
      waitDuration: const Duration(milliseconds: 700),
      child: Semantics(
        button: true,
        selected: widget.active,
        label: widget.label,
        excludeSemantics: true,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(minHeight: SidebarNavRow.height),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(R.of(7)),
                ),
                child: Row(children: [
                  AppIcon(widget.icon,
                      size: kMobile ? 15 : 17,
                      color: widget.active ? AppColors.fg1 : AppColors.fg3),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13,
                            weight: widget.active ? W.label : W.body,
                            color: ink)),
                  ),
                  if (widget.trailing != null) widget.trailing!,
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
