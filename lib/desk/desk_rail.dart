import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'desk_faces.dart';
import 'desk_layout.dart' show kDeskTopInset;
import 'desk_press.dart';
import 'desk_strip_name.dart';
import 'desk_tip.dart';

/// One agent or group on the rail.
class DeskRailFace {
  const DeskRailFace({
    required this.id,
    required this.name,
    required this.faces,
    this.group = false,
    this.badge = DeskBadge.none,
    this.unread = 0,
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

  /// Messages in its chat the user has not read.
  final int unread;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onMiddle;
  final void Function(Offset point)? onMenu;

  String get spoken => [
        name,
        if (badge == DeskBadge.working) 'working',
        if (badge == DeskBadge.needsYou) 'needs you',
        if (unread > 0) '$unread unread',
      ].join(', ');

  String get state => [
        switch (badge) {
          DeskBadge.none => 'Not working',
          DeskBadge.working => 'Working',
          DeskBadge.needsYou => 'Needs you',
        },
        if (unread > 0) '$unread unread',
      ].join(', ');
}

class DeskRailTool {
  const DeskRailTool(this.id, this.icon, this.label, this.onTap,
      {this.selected = false, this.shortcut});
  final String id;
  final String icon;
  final String label;
  final String? shortcut;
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
    final compact = MediaQuery.sizeOf(context).height < 814;
    return Column(children: [
      SizedBox(height: kMacOS ? kMacTitlebar : 0),
      Expanded(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ListView(
            key: const ValueKey('desk-rail-faces'),
            padding: EdgeInsets.fromLTRB(4, kMacOS ? kDeskTopInset : 6, 4, 5),
            children: [
              if (onShowList != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Center(
                    child: DeskToolButton(
                      key: const ValueKey('desk-show-list'),
                      icon: 'sidebar',
                      label: 'Show list',
                      shortcut: deskShortcut('B'),
                      onTap: (_) => onShowList!(),
                    ),
                  ),
                ),
              for (final (i, f) in faces.indexed) ...[
                if (i > 0)
                  faces[i - 1].group && !f.group
                      ? const _StripLine()
                      : const SizedBox(height: 2),
                _RailItem(key: ValueKey('desk-face-${f.id}'), face: f),
              ],
            ],
          ),
        ),
      ),
      if (tools.isNotEmpty) ...[
        const _StripLine(),
        for (final t in tools)
          SizedBox(
            width: 36,
            height: compact ? 32 : 36,
            child: DeskToolButton(
              key: ValueKey('desk-tool-${t.id}'),
              icon: t.icon,
              label: t.label,
              shortcut: t.shortcut,
              selected: t.selected,
              onTap: t.onTap,
            ),
          ),
        const SizedBox(height: 8),
      ],
    ]);
  }
}

class _StripLine extends StatelessWidget {
  const _StripLine();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Center(
          child: SizedBox(
              width: 36, height: 1, child: ColoredBox(color: Desk.stripLine)),
        ),
      );
}

class _RailItem extends StatelessWidget {
  const _RailItem({super.key, required this.face});
  final DeskRailFace face;

  @override
  Widget build(BuildContext context) {
    return DeskTip(
      title: face.name,
      state: face.state,
      child: DeskPress(
        label: face.spoken,
        selected: face.selected,
        onTap: face.onTap,
        onMiddle: face.onMiddle,
        onMenu: face.onMenu,
        builder: (context, state) {
          final fill = face.selected
              ? Desk.stripSelected
              : state.hover
                  ? Desk.stripHover
                  : Desk.stripFill;
          final ink = face.selected
              ? Desk.onSelected
              : face.badge == DeskBadge.none && !state.lit
                  ? Desk.stripName
                  : Desk.stripNameWorking;
          final name = sans(12,
              weight: W.label, height: 13 / 12, spacing: -0.12, color: ink);
          return AnimatedContainer(
            duration: deskFade(context),
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(
                color: fill, borderRadius: BorderRadius.circular(11)),
            foregroundDecoration: deskFocusRing(state.focus, 11),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Stack(clipBehavior: Clip.none, children: [
                DeskFaces(
                    ids: face.faces,
                    size: 30,
                    group: face.group,
                    groupFace: 18,
                    groupSize: const Size(38, 30)),
                Positioned(
                    right: face.badge == DeskBadge.working ? -2 : -6,
                    bottom: face.badge == DeskBadge.working ? -1 : -3,
                    child: DeskFaceBadge(badge: face.badge, ground: fill)),
                if (face.unread > 0 && !face.group)
                  Positioned(
                      right: -6,
                      top: -3,
                      child: DeskUnreadBadge(count: face.unread)),
              ]),
              const SizedBox(height: 2),
              Padding(
                padding: MediaQuery.textScalerOf(context).scale(1) >= 2
                    ? const EdgeInsets.only(bottom: 1)
                    : const EdgeInsets.fromLTRB(2, 0, 2, 1),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // Holds the badge's height, so a message moves nothing.
                    if (face.group)
                      const SizedBox(height: DeskUnreadBadge.height),
                    Flexible(
                      child: DeskStripName(face.name,
                          style: face.selected
                              ? name.copyWith(fontWeight: FontWeight.w600)
                              : name),
                    ),
                    // Beside the name, so it never covers a member's face.
                    if (face.unread > 0 && face.group) ...[
                      const SizedBox(width: 2),
                      DeskUnreadBadge(count: face.unread),
                    ],
                  ],
                ),
              ),
            ]),
          );
        },
      ),
    );
  }
}

/// A 2px ring just inside the target's edge, or 2px clear of it.
BoxDecoration? deskFocusRing(bool on, double radius, {bool outside = false}) =>
    on
        ? BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
                color: Desk.focusRing,
                width: 2,
                strokeAlign: outside ? 3 : BorderSide.strokeAlignInside))
        : null;

class DeskToolButton extends StatelessWidget {
  const DeskToolButton({
    super.key,
    required this.icon,
    required this.label,
    this.shortcut,
    required this.onTap,
    this.selected = false,
  });

  final String icon;
  final String label;
  final String? shortcut;
  final void Function(BuildContext anchor) onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => DeskTip(
        title: label,
        state: shortcut,
        child: DeskPress(
          label: label,
          selected: selected ? true : null,
          onTap: () => onTap(context),
          builder: (context, state) => ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
            child: Padding(
              padding: const EdgeInsets.all(1),
              child: AnimatedContainer(
                duration: deskFade(context),
                constraints: const BoxConstraints(minWidth: 26, minHeight: 30),
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: selected
                      ? Desk.stripSelected
                      : state.hover
                          ? Desk.stripHover
                          : Desk.stripFill,
                  borderRadius: BorderRadius.circular(9),
                ),
                foregroundDecoration: deskFocusRing(state.focus, 9),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: AppIcon(icon,
                        size: 19,
                        color: selected ? Desk.onSelected : Desk.stripTool),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
