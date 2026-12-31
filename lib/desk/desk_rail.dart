import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../widgets.dart';
import 'desk_faces.dart';
import 'desk_press.dart';
import 'desk_seam.dart';
import 'desk_tip.dart';
import '../fill_decoration.dart';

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
        if (badge == DeskBadge.error) 'stopped with an error',
        if (unread > 0) '$unread unread',
      ].join(', ');

  String get state => [
        switch (badge) {
          DeskBadge.none || DeskBadge.unread => 'Not working',
          DeskBadge.working => 'Working',
          DeskBadge.needsYou => 'Needs you',
          DeskBadge.error => 'Stopped with an error',
        },
        if (unread > 0) '$unread unread',
      ].join(', ');
}

class DeskRailTool {
  const DeskRailTool(this.id, this.icon, this.label, this.onTap,
      {this.selected = false, this.shortcut, this.count = 0});
  final String id;

  /// Shown as a small badge when above 0, like the asks waiting on you.
  final int count;
  final String icon;
  final String label;
  final String? shortcut;
  final void Function(BuildContext anchor) onTap;
  final bool selected;
}

/// The left column: the list's sections, then the tools pinned at the foot.
class DeskRail extends StatelessWidget {
  const DeskRail({
    super.key,
    this.faces = const [],
    this.sections = const [],
    required this.tools,
    this.onShowList,
  });

  final List<DeskRailFace> faces;

  /// Sessions, Agents and Needs you: each shows the list of its own.
  final List<DeskRailTool> sections;
  final List<DeskRailTool> tools;

  /// Offered while the list is hidden.
  final VoidCallback? onShowList;

  /// Kept at the foot of the strip; the other tools sit under the sections.
  static const _foot = {'terminal', 'settings'};

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final compact = MediaQuery.sizeOf(context).height < 810;
    final upTop = sections.isEmpty
        ? const <DeskRailTool>[]
        : [
            for (final t in tools)
              if (!_foot.contains(t.id)) t
          ];
    final foot = sections.isEmpty
        ? tools
        : [
            for (final t in tools)
              if (_foot.contains(t.id)) t
          ];
    Widget tool(DeskRailTool t) => SizedBox(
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
        );
    return Column(children: [
      Expanded(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ListView(
            key: const ValueKey('desk-rail-faces'),
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 5),
            children: [
              if (onShowList != null)
                // The tab row carries the page's own Show list button once it
                // holds the page's header; one button for it is enough.
                ValueListenableBuilder(
                  valueListenable: DeskSeam.instance.header,
                  builder: (context, header, _) =>
                      (header?.leading ?? const <Widget>[]).any((w) =>
                              w.key == const ValueKey('reader-list-toggle'))
                          ? const SizedBox.shrink()
                          : Padding(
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
                ),
              for (final s in sections)
                Center(
                  child: SizedBox(
                    width: 36,
                    height: 38,
                    child: DeskToolButton(
                      key: ValueKey('desk-section-${s.id}'),
                      icon: s.icon,
                      label: s.label,
                      shortcut: s.shortcut,
                      selected: s.selected,
                      count: s.count,
                      onTap: s.onTap,
                    ),
                  ),
                ),
              if (upTop.isNotEmpty) ...[
                const _StripLine(),
                for (final t in upTop) Center(child: tool(t)),
              ],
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
      if (foot.isNotEmpty) ...[
        if (sections.isEmpty) const _StripLine(),
        for (final t in foot) tool(t),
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
          final mark = face.badge == DeskBadge.none && face.unread > 0
              ? DeskBadge.unread
              : face.badge;
          final small = mark == DeskBadge.working || mark == DeskBadge.unread;
          // With no name under it, the face itself grows with the text.
          final grow =
              MediaQuery.textScalerOf(context).scale(10).clamp(10, 15) / 10;
          // Clear at rest, so the rail's glass shows through.
          final fill = face.selected
              ? Desk.stripSelected
              : state.hover
                  ? Desk.stripHover
                  : Colors.transparent;
          final cell = AnimatedContainer(
            duration: deskFade(context),
            // A face alone: the name shows on hover, so the strip stays slim.
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(vertical: 5),
            alignment: Alignment.center,
            decoration: FillDecoration(
                color: fill, borderRadius: BorderRadius.circular(10)),
            foregroundDecoration: deskFocusRing(state.focus, 10),
            child: Stack(clipBehavior: Clip.none, children: [
              DeskFaces(
                  ids: face.faces,
                  size: 28 * grow,
                  group: face.group,
                  clearCorner: true,
                  groupFace: 17 * grow,
                  groupSize: Size(34 * grow, 28 * grow)),
              Positioned(
                  right: small ? -2 : -6,
                  top: small ? -1 : -3,
                  child: DeskFaceBadge(
                      badge: mark,
                      ground:
                          fill == Colors.transparent ? Desk.stripFill : fill)),
            ]),
          );
          return cell;
        },
      ),
    );
  }
}

/// A 2px ring just inside the target's edge, or 2px clear of it.
/// What keyboard focus lays over a target: a soft fill in its own shape. It
/// shows only while focus moves by key (see [movingByKeyboard]); a click
/// never draws it. [outside] is kept for callers and no longer changes it.
BoxDecoration? deskFocusRing(bool on, double radius, {bool outside = false}) =>
    on
        ? FillDecoration(
            borderRadius: BorderRadius.circular(radius), color: Desk.focusFill)
        : null;

class DeskToolButton extends StatelessWidget {
  const DeskToolButton({
    super.key,
    required this.icon,
    required this.label,
    this.shortcut,
    required this.onTap,
    this.selected = false,
    this.count = 0,
  });

  final String icon;
  final String label;
  final String? shortcut;
  final void Function(BuildContext anchor) onTap;
  final bool selected;
  final int count;

  @override
  Widget build(BuildContext context) => DeskTip(
        title: label,
        state: shortcut,
        child: DeskPress(
          label: count > 0 ? '$label, $count' : label,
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
                decoration: FillDecoration(
                  color: selected
                      ? Desk.stripSelected
                      : state.hover
                          ? Desk.stripHover
                          : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                ),
                foregroundDecoration: deskFocusRing(state.focus, 9),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Stack(clipBehavior: Clip.none, children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: AppIcon(icon,
                          size: 19,
                          color: selected ? Desk.onSelected : Desk.stripTool),
                    ),
                    if (count > 0)
                      Positioned(
                        right: -8,
                        top: -6,
                        child: ExcludeSemantics(child: _Count(count)),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

class _Count extends StatelessWidget {
  const _Count(this.n);
  final int n;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 15),
        height: 15,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: Desk.amber, borderRadius: BorderRadius.circular(8)),
        child: Text(n > 99 ? '99+' : '$n',
            style: TextStyle(
                fontSize: 10,
                height: 1,
                fontWeight: FontWeight.w500,
                color: Desk.amberInk)),
      );
}
