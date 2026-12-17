import 'package:flutter/material.dart';

import '../mochi.dart';
import '../mobile_kit.dart';
import '../settings_form.dart';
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

Tone wakeStatusTone(WakeStatus s) => switch (s) {
      WakeStatus.pending => Tone.neutral,
      WakeStatus.watching => Tone.ok,
      WakeStatus.queued || WakeStatus.overdue => Tone.run,
      WakeStatus.failed => Tone.danger,
      _ => Tone.neutral,
    };

Color wakeStatusInk(WakeStatus s) => switch (s) {
      WakeStatus.pending => AppColors.fg2,
      WakeStatus.watching => AppColors.ok,
      WakeStatus.queued || WakeStatus.overdue => AppColors.run,
      WakeStatus.failed => AppColors.danger,
      _ => AppColors.fg3,
    };

String wakeTypeIcon(WakeType t) => switch (t) {
      WakeType.once => 'clock',
      WakeType.every => 'repeat',
      WakeType.watch => 'eye',
    };

/// "fires today 09:00", "was due …" or "was set for …"; empty when unknown.
String wakeNextText(WakeEntry e, DateTime now) {
  final next = e.nextAt;
  if (next == null) return '';
  final at = wakeTime(next, now);
  return switch (e.status) {
    WakeStatus.pending ||
    WakeStatus.watching ||
    WakeStatus.queued ||
    WakeStatus.failed =>
      'fires $at',
    WakeStatus.cancelled => 'was set for $at',
    _ => 'was due $at',
  };
}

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

Future<void> _runMenu(BuildContext ctx, WakeEntry e, WakeRowActions a,
    {Offset? point}) async {
  final items = _menuItems(e, a);
  if (items.isEmpty) return;
  final picked = await showAppMenu<String>(ctx,
      anchor: ctx, point: point, alignEnd: true, items: items);
  if (picked == null || !ctx.mounted) return;
  switch (picked) {
    case 'edit':
      a.open!(ctx, e);
    case 'toggle':
      a.toggle!(e, !e.enabled);
    case 'cancel':
      a.cancel!(e);
  }
}

// ---- Phone: owner sections with standard mobile-kit rows ----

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

String _wakeRowTitle(WakeEntry e, String ownerName) => e.title.isNotEmpty
    ? e.title
    : e.type == WakeType.once
        ? 'One-off wake'
        : e.type == WakeType.every
            ? 'Default wake'
            : ownerName;

Future<void> _phoneWakeActions(BuildContext ctx, WakeEntry e, WakeRowActions a,
    String ownerName, DateTime now) async {
  final title = _wakeRowTitle(e, ownerName);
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
  final title = _wakeRowTitle(e, ownerName);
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
    final title = _wakeRowTitle(e, ownerName);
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

// ---- Desktop: a dense table with aligned columns and hover actions ----

class _Cols {
  const _Cols(this.width, {this.type = true});
  final double width;

  /// False when every wake shares one type: a constant column says nothing,
  /// so the name takes its width.
  final bool type;

  // Narrower panes drop the last-fired column, then owner names; below
  // [stackBelow] the table gives way to stacked rows.
  static const stackBelow = 560.0;
  bool get last => width >= 780;
  bool get ownerName => width >= 680;
  static const typeWidth = 64.0;
  static const status = 96.0;
  static const time = 118.0;
  static const actions = 68.0;
  double get owner => ownerName ? 150 : 28;
}

/// Desktop wakes table: a header row, then one 40 px row per wake.
class WakeDeskTable extends StatelessWidget {
  const WakeDeskTable({
    super.key,
    required this.entries,
    required this.ownerName,
    required this.actions,
    required this.now,
  });

  final List<WakeEntry> entries;
  final String Function(String owner) ownerName;
  final WakeRowActions actions;
  final DateTime now;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.5;
        if (c.maxWidth < _Cols.stackBelow || largeText) {
          return SettingsGroup(children: [
            for (final e in entries)
              WakePhoneRow(
                  entry: e,
                  ownerName: ownerName(e.owner),
                  actions: actions,
                  now: now),
          ]);
        }
        final cols = _Cols(c.maxWidth,
            type: entries.map((e) => e.type).toSet().length > 1);
        final head = sans(12, weight: W.label, color: AppColors.fg3);
        Widget cell(double w, Widget child) => SizedBox(width: w, child: child);
        final radius = BorderRadius.circular(R.lg);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: radius,
            border: Border.all(color: AppColors.line),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                        color: Color.lerp(
                            AppColors.surface1, AppColors.panelBg, 0.5),
                        border:
                            Border(bottom: BorderSide(color: AppColors.line))),
                    child: Row(children: [
                      if (cols.type)
                        cell(_Cols.typeWidth, Text('Type', style: head)),
                      Expanded(child: Text('Wake', style: head)),
                      cell(cols.owner,
                          Text(cols.ownerName ? 'Owner' : '', style: head)),
                      cell(_Cols.status, Text('Status', style: head)),
                      cell(_Cols.time, Text('Next', style: head)),
                      if (cols.last)
                        cell(_Cols.time, Text('Last', style: head)),
                      const SizedBox(width: _Cols.actions),
                    ]),
                  ),
                  for (final (i, e) in entries.indexed) ...[
                    if (i > 0) Container(height: 1, color: AppColors.line),
                    _DeskWakeRow(
                        entry: e,
                        cols: cols,
                        ownerName: ownerName(e.owner),
                        actions: actions,
                        now: now),
                  ],
                ]),
          ),
        );
      });
}

class _DeskWakeRow extends StatefulWidget {
  const _DeskWakeRow({
    required this.entry,
    required this.cols,
    required this.ownerName,
    required this.actions,
    required this.now,
  });

  final WakeEntry entry;
  final _Cols cols;
  final String ownerName;
  final WakeRowActions actions;
  final DateTime now;

  @override
  State<_DeskWakeRow> createState() => _DeskWakeRowState();
}

class _DeskWakeRowState extends State<_DeskWakeRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final a = widget.actions;
    final cols = widget.cols;
    final live = e.status.live;
    final ink = live ? AppColors.fg1 : AppColors.fg3;
    final title = e.title.isNotEmpty
        ? e.title
        : e.type == WakeType.once
            ? 'One-off wake'
            : e.detail.isNotEmpty
                ? e.detail
                : 'Default wake';
    final second = e.error ?? (e.title.isNotEmpty ? e.detail : '');
    final small = sans(12, color: AppColors.fg3, tabular: true);
    final next = e.nextAt == null ? '' : wakeTime(e.nextAt!, widget.now);
    final last = e.lastAt == null ? '' : wakeTime(e.lastAt!, widget.now);
    Widget cell(double w, Widget child) => SizedBox(width: w, child: child);
    Widget btn(String icon, String tip, VoidCallback onTap, String key) =>
        IconBtn(icon,
            key: ValueKey(key),
            size: 26,
            iconSize: 14,
            tooltip: tip,
            onTap: onTap);
    final tools = Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      if (a.canToggle(e))
        btn(e.enabled ? 'pause' : 'play', e.enabled ? 'Pause' : 'Resume',
            () => a.toggle!(e, !e.enabled), 'wake-toggle-${e.id}'),
      if (a.canOpen(e))
        btn('edit', 'Edit', () => a.open!(context, e), 'wake-edit-${e.id}'),
      if (a.canCancel(e))
        btn('x', 'Cancel wake', () => a.cancel!(e), 'once-cancel-${e.id}'),
    ]);
    final row = SizedBox(
      height: 50,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          if (cols.type)
            cell(
                _Cols.typeWidth,
                Align(
                    alignment: Alignment.centerLeft,
                    child: Tag(e.type.label,
                        key: ValueKey('wake-type-${e.id}'), mono: true))),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: title,
                    style: sans(13.5, weight: W.label, color: ink)),
                if (second.isNotEmpty)
                  TextSpan(
                      text: '  $second',
                      style: sans(12,
                          color: e.error != null
                              ? AppColors.danger
                              : AppColors.fg3)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          cell(
              cols.owner,
              Row(children: [
                Opacity(
                    opacity: live ? 1 : 0.5, child: WakeOwnerMark(e, size: 18)),
                if (cols.ownerName) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(widget.ownerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12.5, color: AppColors.fg2)),
                  ),
                ],
              ])),
          cell(
              _Cols.status,
              Row(key: ValueKey('wake-state-${e.id}'), children: [
                Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                        color: wakeStatusInk(e.status),
                        shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Text(e.status.label,
                    style: sans(12.5,
                        weight: W.label, color: wakeStatusInk(e.status))),
              ])),
          cell(_Cols.time,
              Text(next, key: ValueKey('wake-next-${e.id}'), style: small)),
          if (cols.last) cell(_Cols.time, Text(last, style: small)),
          cell(
              _Cols.actions,
              AnimatedOpacity(
                opacity: _hover ? 1 : 0,
                duration: Motion.quick,
                child: IgnorePointer(ignoring: !_hover, child: tools),
              )),
        ]),
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Builder(
        builder: (ctx) => HoverSurface(
          key: ValueKey(_rowKey(e)),
          radius: R.of(6),
          hoverColor: AppColors.fg1.withValues(alpha: 0.05),
          onTap: a.canOpen(e) ? () => a.open!(ctx, e) : null,
          onSecondaryTapDown: (d) =>
              _runMenu(ctx, e, a, point: d.globalPosition),
          child: row,
        ),
      ),
    );
  }
}
