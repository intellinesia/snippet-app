import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../platform.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';
import 'desk_faces.dart';
import 'desk_layout.dart';
import 'desk_press.dart';

/// One agent or group on the rail.
class DeskRailFace {
  const DeskRailFace({
    required this.id,
    required this.name,
    required this.faces,
    this.group = false,
    this.badge = DeskBadge.none,
    this.selected = false,
    required this.onTap,
    this.onMiddle,
    this.onMenu,
  });

  /// `agent:<id>` or `group:<id>`.
  final String id;
  final String name;
  final List<String> faces;
  final bool group;
  final DeskBadge badge;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onMiddle;
  final void Function(Offset point)? onMenu;

  String get spoken => switch (badge) {
        DeskBadge.none => name,
        DeskBadge.working => '$name, working',
        DeskBadge.needsYou => '$name, needs you',
      };
}

class DeskRailTool {
  const DeskRailTool(this.id, this.icon, this.label, this.onTap,
      {this.selected = false});
  final String id;
  final String icon;
  final String label;
  final void Function(BuildContext anchor) onTap;
  final bool selected;
}

/// The left column: groups, then agents, then the tools pinned at the foot.
class DeskRail extends StatelessWidget {
  const DeskRail({
    super.key,
    required this.faces,
    required this.tools,
    this.onShowList,
  });

  final List<DeskRailFace> faces;
  final List<DeskRailTool> tools;

  /// Offered while the list is hidden.
  final VoidCallback? onShowList;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Column(children: [
      SizedBox(height: kMacOS ? kMacTitlebar : 0),
      Expanded(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ListView(
            key: const ValueKey('desk-rail-faces'),
            padding: const EdgeInsets.fromLTRB(5, 12, 5, 8),
            children: [
              if (onShowList != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Center(
                    child: DeskToolButton(
                      key: const ValueKey('desk-show-list'),
                      icon: 'sidebar',
                      label: 'Show list',
                      tooltip: kMacOS ? 'Show list (⌘B)' : 'Show list (Ctrl+B)',
                      onTap: (_) => onShowList!(),
                    ),
                  ),
                ),
              for (final (i, f) in faces.indexed)
                Padding(
                  padding: EdgeInsets.only(
                      bottom: i == faces.length - 1
                          ? 0
                          : f.group
                              ? 6
                              : 1),
                  child: _RailItem(key: ValueKey('desk-face-${f.id}'), face: f),
                ),
            ],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 10),
        child: Column(children: [
          for (var i = 0; i < tools.length; i += 3)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final t in tools.skip(i).take(3))
                DeskToolButton(
                  key: ValueKey('desk-tool-${t.id}'),
                  icon: t.icon,
                  label: t.label,
                  selected: t.selected,
                  onTap: t.onTap,
                ),
            ]),
        ]),
      ),
    ]);
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({super.key, required this.face});
  final DeskRailFace face;

  @override
  Widget build(BuildContext context) => DeskPress(
        label: face.spoken,
        selected: face.selected,
        onTap: face.onTap,
        onMiddle: face.onMiddle,
        onMenu: face.onMenu,
        builder: (context, state) {
          final fill = face.selected
              ? Desk.selectedFill
              : state.hover
                  ? Desk.hoverFill
                  : AppColors.windowChrome;
          return AnimatedContainer(
            duration: deskFade(context),
            padding: const EdgeInsets.fromLTRB(0, 7, 0, 6),
            decoration: BoxDecoration(
                color: fill, borderRadius: BorderRadius.circular(12)),
            foregroundDecoration: deskFocusRing(state.focus, 12),
            child: Column(children: [
              Stack(clipBehavior: Clip.none, children: [
                DeskFaces(
                    ids: face.faces,
                    size: 34,
                    group: face.group,
                    groupFace: 23,
                    groupSize: const Size(48, 37)),
                Positioned(
                    right: -6,
                    bottom: -3,
                    child: DeskFaceBadge(badge: face.badge, ground: fill)),
              ]),
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  face.name,
                  textAlign: TextAlign.center,
                  maxLines: desktopTextScale(context) > 1.3 ? 4 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12,
                      weight: W.label,
                      height: 14 / 12,
                      color: face.selected ? Desk.onSelected : Desk.railText),
                ),
              ),
            ]),
          );
        },
      );
}

/// A 2px ring just inside the target's edge.
BoxDecoration? deskFocusRing(bool on, double radius) => on
    ? BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Desk.focusRing, width: 2))
    : null;

class DeskToolButton extends StatelessWidget {
  const DeskToolButton({
    super.key,
    required this.icon,
    required this.label,
    this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  final String icon;
  final String label;
  final String? tooltip;
  final void Function(BuildContext anchor) onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip ?? label,
        excludeFromSemantics: true,
        child: DeskPress(
          label: label,
          selected: selected ? true : null,
          onTap: () => onTap(context),
          builder: (context, state) => AnimatedContainer(
            duration: deskFade(context),
            constraints: BoxConstraints.tightFor(
                    width: (deskRailWidth(desktopTextScale(context)) - 12) / 3)
                .copyWith(minHeight: 36, maxHeight: double.infinity),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: selected
                  ? Desk.selectedFill
                  : state.hover
                      ? Desk.hoverFill
                      : AppColors.windowChrome,
              borderRadius: BorderRadius.circular(8),
            ),
            foregroundDecoration: deskFocusRing(state.focus, 8),
            // Three share the rail, so a big icon gives way rather than spill.
            child: Center(
              heightFactor: 1,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: AppIcon(icon,
                    size: 19,
                    color: selected ? Desk.onSelected : Desk.railText),
              ),
            ),
          ),
        ),
      );
}
