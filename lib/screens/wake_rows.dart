import 'package:flutter/material.dart';

import '../mochi.dart';
import '../mobile_kit.dart';
import '../theme.dart';
import '../wake_models.dart';
import '../widgets.dart';

/// What a wake row can do; null hides the action.
class WakeRowActions {
  const WakeRowActions({this.open, this.toggle, this.cancel});

  /// Opens the owner's wake editor; one-offs cannot be edited.
  final void Function(BuildContext context, WakeEntry e)? open;
  final void Function(WakeEntry e, bool on)? toggle;
  final void Function(WakeEntry e)? cancel;

  bool canOpen(WakeEntry e) => open != null && e.type != WakeType.once;
  bool canToggle(WakeEntry e) =>
      toggle != null && e.type != WakeType.once && e.id.isNotEmpty;
  bool canCancel(WakeEntry e) =>
      cancel != null && e.type == WakeType.once && e.status.live;
}

String wakeTypeIcon(WakeType t) => switch (t) {
      WakeType.once => 'clock',
      WakeType.every => 'repeat',
      WakeType.watch => 'eye',
    };

String _rowKey(WakeEntry e) => switch (e.type) {
      WakeType.every => 'wake-${e.id.isEmpty ? e.owner : e.id}',
      WakeType.once => 'once-${e.id}',
      WakeType.watch => 'watch-${e.id}',
    };

/// The owner's face for agents; a type glyph for Lead and sessions.
class WakeOwnerMark extends StatelessWidget {
  const WakeOwnerMark(this.e, {super.key, required this.size});
  final WakeEntry e;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (e.ownerKind == 'agent') {
      // Every agent has a face, so the hashed default stands in for unset ones.
      final c = agentCharacterFor(e.owner) ?? defaultAgentCharacter(e.owner);
      return AgentCharacter(c, size: size);
    }
    return SizedBox.square(
      dimension: size,
      child: Center(
          child: AppIcon(e.owner == 'lead' ? 'sparkles' : 'chat',
              size: size * 0.7, color: AppColors.fg3)),
    );
  }
}

List<PopupMenuEntry<String>> _menuItems(WakeEntry e, WakeRowActions a) => [
      if (a.canOpen(e)) appMenuItem(value: 'edit', label: 'Edit', icon: 'edit'),
      if (a.canToggle(e))
        appMenuItem(
            value: 'toggle',
            label: e.enabled ? 'Pause' : 'Resume',
            icon: e.enabled ? 'pause' : 'play'),
      if (a.canCancel(e))
        appMenuItem(
            value: 'cancel', label: 'Cancel wake', icon: 'x', danger: true),
    ];

String wakeNaturalLine(WakeEntry e, DateTime now) {
  final parts = <String>[];
  if (e.detail.isNotEmpty) parts.add(e.detail);
  if (e.error != null) return parts.join(', ');
  if (!e.enabled) {
    parts.add(
        e.lastAt == null ? 'paused' : 'paused ${wakeTime(e.lastAt!, now)}');
  } else if (e.lastAt != null) {
    parts.add('last ran ${wakeTime(e.lastAt!, now)}');
  }
  if (parts.isEmpty && e.type == WakeType.once) {
    parts.add('set by ${e.ownerKind}');
  }
  return parts.join(', ');
}

String wakeTrailingTime(WakeEntry e, DateTime now) {
  if (!e.status.live) return e.status.label;
  if (!e.enabled) return 'Paused';
  final next = e.nextAt;
  if (next == null) return '';
  final t = wakeTime(next, now);
  return t[0].toUpperCase() + t.substring(1);
}

/// Owner heading: the face or type glyph plus nickname, using MkSection metrics.
class WakeOwnerSection extends StatelessWidget {
  const WakeOwnerSection(this.owner, this.entry, {super.key});
  final String owner;
  final WakeEntry entry;

  @override
  Widget build(BuildContext context) {
    final a = kAndroidLook;
    return Semantics(
      header: true,
      child: Padding(
        padding: a
            ? const EdgeInsets.fromLTRB(28, 20, 28, 8)
            : const EdgeInsets.fromLTRB(20, 22, 20, 6),
        child: Row(children: [
          SizedBox(
            width: 20,
            height: 20,
            child: Center(child: WakeOwnerMark(entry, size: 18)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(owner,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: a
                    ? sans(14,
                        weight: W.label,
                        color: MK.light ? AppColors.fg1 : AppColors.fg2)
                    : sans(13,
                        color: MK.light ? AppColors.fg1 : AppColors.fg3)),
          ),
        ]),
      ),
    );
  }
}

Future<void> _phoneWakeActions(BuildContext ctx, WakeEntry e, WakeRowActions a,
    String ownerName, DateTime now) async {
  final title = wakeTitle(e, ownerName);
  final subtitle = [
    ownerName,
    if (e.detail.isNotEmpty) e.detail,
    if (e.nextAt != null) 'next ${wakeTime(e.nextAt!, now)}',
  ].join(' · ');
  await showAppSheet<void>(ctx,
      title: title,
      child: Builder(
        builder: (sheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 0, 0, 12),
              child: Text(subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13.5, color: AppColors.fg3)),
            ),
            MkGroup(flush: true, children: [
              if (a.canOpen(e))
                MkGroupRow(
                    icon: 'edit',
                    label: 'Edit',
                    chevron: false,
                    onTap: () {
                      Navigator.pop(sheet);
                      a.open!(ctx, e);
                    }),
              if (a.canToggle(e))
                MkGroupRow(
                    icon: e.enabled ? 'pause' : 'play',
                    label: e.enabled ? 'Pause' : 'Resume',
                    chevron: false,
                    onTap: () {
                      Navigator.pop(sheet);
                      a.toggle!(e, !e.enabled);
                    }),
            ]),
            if (a.canToggle(e))
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 2),
                child: Text(
                    'Paused wakes keep their schedule and move to Paused.',
                    style: sans(13.5, color: AppColors.fg3)),
              ),
          ],
        ),
      ));
}

Future<void> _confirmOneOff(BuildContext ctx, WakeEntry e, WakeRowActions a,
    String ownerName, DateTime now) async {
  final title = wakeTitle(e, ownerName);
  final when = e.nextAt == null ? '' : ' on ${wakeTime(e.nextAt!, now)}';
  final yes = await showAppSheet<bool>(ctx,
      title: 'Cancel this wake?',
      child: Builder(
        builder: (sheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                '$ownerName will not wake$when for “$title”. This cannot be undone.',
                style: sans(14, height: 1.35, color: AppColors.fg2)),
            const SizedBox(height: 22),
            MkBigButton('Cancel wake',
                danger: true, onTap: () => Navigator.pop(sheet, true)),
            const SizedBox(height: 10),
            MkBigButton('Keep wake', onTap: () => Navigator.pop(sheet, false)),
          ],
        ),
      ));
  if (yes == true) a.cancel!(e);
}

/// Phone row: type glyph, strong title, one natural subtitle and trailing time.
class WakePhoneRow extends StatelessWidget {
  const WakePhoneRow({
    super.key,
    required this.entry,
    required this.ownerName,
    required this.actions,
    required this.now,
  });

  final WakeEntry entry;
  final String ownerName;
  final WakeRowActions actions;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final live = e.status.live;
    final title = wakeTitle(e, ownerName);
    final line = wakeNaturalLine(e, now);
    final danger = e.error != null;
    return Builder(
      builder: (ctx) => MkRow(
        key: ValueKey(_rowKey(e)),
        title: title,
        leading: Container(
          width: kAndroidLook ? 40 : 30,
          height: kAndroidLook ? 40 : 30,
          decoration: BoxDecoration(
            color: AppColors.surface3,
            shape: kAndroidLook ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: kAndroidLook ? null : BorderRadius.circular(8),
          ),
          child: Center(
            child: AppIcon(wakeTypeIcon(e.type),
                key: ValueKey('wake-type-${e.id}'),
                size: kAndroidLook ? 19 : 18,
                color: live ? AppColors.fg2 : AppColors.fg3),
          ),
        ),
        titleWidget: Text(title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: mkRowTitle(color: live ? null : AppColors.fg2)),
        subtitleWidget: line.isEmpty && !danger
            ? null
            : danger
                // The failure reason is the point of the row: give it two
                // lines instead of clipping it to an ellipsis.
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (line.isNotEmpty)
                        Text(line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: mkRowSub()),
                      Text(e.error!,
                          key: ValueKey('wake-status-${e.id}'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: mkRowSub(color: AppColors.danger)),
                    ],
                  )
                : Text(line,
                    key: ValueKey('wake-status-${e.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mkRowSub()),
        time: wakeTrailingTime(e, now),
        onTap: actions.canOpen(e) ? () => actions.open!(ctx, e) : null,
        onLongPress: actions.canCancel(e)
            ? () => _confirmOneOff(ctx, e, actions, ownerName, now)
            : _menuItems(e, actions).isEmpty
                ? null
                : () => _phoneWakeActions(ctx, e, actions, ownerName, now),
      ),
    );
  }
}
