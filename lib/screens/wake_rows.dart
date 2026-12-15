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
      WakeStatus.pending => Tone.accent,
      WakeStatus.watching => Tone.ok,
      WakeStatus.queued || WakeStatus.overdue => Tone.run,
      WakeStatus.failed => Tone.danger,
      _ => Tone.neutral,
    };

Color wakeStatusInk(WakeStatus s) => switch (s) {
      WakeStatus.pending => AppColors.accent,
      WakeStatus.watching => AppColors.ok,
      WakeStatus.queued || WakeStatus.overdue => AppColors.run,
      WakeStatus.failed => AppColors.danger,
      _ => AppColors.fg4,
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

// ---- Phone: standard mobile-kit rows with wake-specific content ----

/// Phone row: title, type and status chips, then the owner, timetable and
/// times as quieter lines; actions sit behind the overflow button.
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
    final title = e.title.isNotEmpty
        ? e.title
        : e.type == WakeType.once
            ? 'One-off wake'
            : ownerName;
    final meta = [
      if (title != ownerName) ownerName,
      if (e.detail.isNotEmpty) e.detail,
    ].join(' · ');
    final times = [
      wakeNextText(e, now),
      if (e.lastAt != null) 'last fired ${wakeTime(e.lastAt!, now)}',
    ].where((s) => s.isNotEmpty).join(' · ');
    final hasMenu = _menuItems(e, actions).isNotEmpty;
    return Builder(
      builder: (ctx) => MkRow(
        key: ValueKey(_rowKey(e)),
        title: title,
        titleColor: live ? null : AppColors.fg3,
        leading:
            Opacity(opacity: live ? 1 : 0.5, child: WakeOwnerMark(e, size: 28)),
        subtitleWidget: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(spacing: 6, runSpacing: 6, children: [
              Tag(e.type.label,
                  key: ValueKey('wake-type-${e.id}'),
                  icon: wakeTypeIcon(e.type)),
              Tag(e.status.label,
                  key: ValueKey('wake-state-${e.id}'),
                  tone: wakeStatusTone(e.status),
                  dot: true),
            ]),
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mkRowSub(color: AppColors.fg2)),
            ],
            if (times.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(times,
                  key: ValueKey('wake-status-${e.id}'),
                  maxLines: 2,
                  style: mkRowSub()),
            ],
            if (e.error != null) ...[
              const SizedBox(height: 2),
              Text(e.error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: mkRowSub(color: AppColors.danger)),
            ],
          ],
        ),
        trailing: hasMenu
            ? IconBtn('more-horizontal',
                key: ValueKey('wake-more-${e.id}'),
                size: M.minTarget,
                iconSize: 20,
                tooltip: 'Wake actions',
                onTap: () => _runMenu(ctx, e, actions))
            : null,
        onTap: actions.canOpen(e) ? () => actions.open!(ctx, e) : null,
        onLongPress: hasMenu ? () => _runMenu(ctx, e, actions) : null,
      ),
    );
  }
}

// ---- Desktop: a dense table with aligned columns and hover actions ----

class _Cols {
  const _Cols(this.width);
  final double width;

  // Narrower panes drop the last-fired column, then owner names; below
  // [stackBelow] the table gives way to stacked rows.
  static const stackBelow = 560.0;
  bool get last => width >= 780;
  bool get ownerName => width >= 680;
  static const type = 64.0;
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
        if (c.maxWidth < _Cols.stackBelow) {
          return SettingsGroup(children: [
            for (final e in entries)
              WakePhoneRow(
                  entry: e,
                  ownerName: ownerName(e.owner),
                  actions: actions,
                  now: now),
          ]);
        }
        final cols = _Cols(c.maxWidth);
        final head = TS.caption(AppColors.fg4);
        Widget cell(double w, Widget child) => SizedBox(width: w, child: child);
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: AppColors.line))),
                child: Row(children: [
                  cell(_Cols.type, Text('Type', style: head)),
                  Expanded(child: Text('Wake', style: head)),
                  cell(cols.owner,
                      Text(cols.ownerName ? 'Owner' : '', style: head)),
                  cell(_Cols.status, Text('Status', style: head)),
                  cell(_Cols.time, Text('Next', style: head)),
                  if (cols.last) cell(_Cols.time, Text('Last', style: head)),
                  const SizedBox(width: _Cols.actions),
                ]),
              ),
              const SizedBox(height: 4),
              for (final e in entries)
                _DeskWakeRow(
                    entry: e,
                    cols: cols,
                    ownerName: ownerName(e.owner),
                    actions: actions,
                    now: now),
            ]);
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
    final small = sans(12, color: AppColors.fg4, tabular: true);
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
      height: 40,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          cell(
              _Cols.type,
              Align(
                  alignment: Alignment.centerLeft,
                  child: Tag(e.type.label,
                      key: ValueKey('wake-type-${e.id}'), mono: true))),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: title, style: sans(13, weight: W.label, color: ink)),
                if (second.isNotEmpty)
                  TextSpan(
                      text: '  $second',
                      style: sans(12,
                          color: e.error != null
                              ? AppColors.danger
                              : AppColors.fg4)),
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
