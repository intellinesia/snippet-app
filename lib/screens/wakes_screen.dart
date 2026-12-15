import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../mochi.dart';
import '../desktop_layout.dart';
import '../models.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../settings_table.dart';
import '../theme.dart';
import '../wake_models.dart';
import '../widgets.dart';
import '../settings_target.dart';
import 'agent_wake_panel.dart';
import 'shell_nav.dart';
import '../tap_detector.dart';

/// Every agent and session wake schedule.
class WakesScreen extends StatefulWidget {
  const WakesScreen({
    super.key,
    required this.client,
    this.embedded = false,
    this.onBack,
    this.tab = false,
    this.chromeless = false,
  });

  final DaemonClient client;
  final bool embedded;

  /// Phone drill-down back action; the screen then draws its own header.
  final VoidCallback? onBack;

  /// Shown as a workspace tab rather than inside Settings.
  final bool tab;


  /// Hosted in the Settings dialog: no own title, 24 pt side padding.
  final bool chromeless;

  @override
  State<WakesScreen> createState() => _WakesScreenState();
}

class _WakesScreenState extends State<WakesScreen> {
  late Future<(WakeBook, List<CoordinationAgent>)> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Map<String, String> _sessionTitles = const {};
  List<CoordinationAgent>? _agents;
  int _loadGen = 0;

  Future<(WakeBook, List<CoordinationAgent>)> _load() async {
    final gen = ++_loadGen;
    final c = widget.client;
    final wakes = await c.wakeBook();
    final agents =
        await c.coordinationAgents().catchError((_) => <CoordinationAgent>[]);
    final needTitles = wakes.every.any((w) => w.ownerKind == 'session') ||
        wakes.once.any((w) => w.ownerKind == 'session');
    var titles = const <String, String>{};
    if (needTitles) {
      final sessions = await c.sessions().catchError((_) => <SessionInfo>[]);
      titles = {
        for (final s in sessions)
          if (s.title.trim().isNotEmpty) s.id: s.title.trim()
      };
    }
    if (gen == _loadGen) {
      _sessionTitles = titles;
      _agents = agents;
    }
    return (wakes, agents);
  }

  void _refresh() {
    final next = _load();
    setState(() {
      _future = next;
    });
  }

  String _name(String owner, List<CoordinationAgent> agents) {
    if (owner == 'lead') return 'Lead';
    final title = _sessionTitles[owner];
    if (title != null) return title;
    for (final a in agents) {
      if (a.id == owner) {
        return a.displayName.trim().isEmpty ? a.id : a.displayName.trim();
      }
    }
    // Ids are lowercase; a bare id still reads as a name.
    return owner.isEmpty ? owner : owner[0].toUpperCase() + owner.substring(1);
  }

  void _open(BuildContext ctx, String owner, String name,
      List<CoordinationAgent> agents) {
    showAgentWakeSettings(ctx,
        client: widget.client,
        owner: owner,
        name: name,
        point: lastPointerDown,
        onChanged: _refresh);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final desk = !kMobile && widget.embedded && widget.onBack == null;
    const title = 'Wakes';
    final subtitle = desk
        ? 'Agents that wake themselves to check on work.'
        : 'When each agent wakes on its own.';
    Widget page(List<Widget> children) => !kMobile && widget.tab
        ? ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 16),
                        Text(title,
                            style: sans(kMobile ? 20 : 16,
                                weight: FontWeight.w600, color: AppColors.fg1)),
                        const SizedBox(height: 4),
                        Text(subtitle, style: sans(12.5, color: AppColors.fg4)),
                        const SizedBox(height: 12),
                        ...children,
                      ]),
                ),
              ),
            ),
          ])
        : desk && widget.chromeless
            ? SettingsChromelessPage(
                description: subtitle,
                action: _agents != null
                    ? Builder(
                        builder: (ctx) => Btn('New wake',
                            small: true,
                            icon: 'plus',
                            variant: BtnVariant.secondary,
                            onTap: () => _newWake(ctx, _agents!)))
                    : null,
                children: children)
        : desk
            ? SettingsColumn(children: [
                SettingsHeader(title: title, subtitle: subtitle, actions: [
                  if (_agents != null)
                    Builder(
                        builder: (ctx) => Btn('New wake',
                            small: true,
                            icon: 'plus',
                            variant: BtnVariant.secondary,
                            onTap: () => _newWake(ctx, _agents!))),
                ]),
                SizedBox(height: S.s8),
                ...children,
              ])
            : PageBody(children: children);
    final body =
        FutureBuilder<(WakeBook, List<CoordinationAgent>)>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return desk
              ? page([
                  SettingsGroup(children: const [
                    SettingsRow(label: 'Loading wakes…'),
                  ]),
                ])
              : const ListSkeleton();
        }
        if (snap.hasError) {
          return page([
            SettingsGroup(children: [
              SettingsRow(
                label: "Couldn't load wakes",
                sub: '${snap.error}',
                danger: true,
                trailing: Btn('Retry', small: true, onTap: _refresh),
              ),
            ]),
          ]);
        }
        final (book, agents) = snap.data!;
        if (desk) return page([_deskWakeTable(context, book, agents)]);
        if (book.isEmpty) {
          // One empty state that fills the pane; a scrolling column cannot centre it.
          final empty = EmptyState(
            icon: 'calendar-clock',
            title: 'Nothing wakes on its own yet',
            body:
                'Add a schedule, a one-off reminder or a watch and agents act without being asked.',
            action: Btn('New wake', onTap: () => _newWake(context, agents)),
          );
          if (!desk) return empty;
          return page([
            SettingsGroup(header: 'Schedules', children: [
              SettingsRow(
                icon: 'calendar-clock',
                label: 'Nothing wakes on its own yet',
                sub: 'Add a schedule, a one-off reminder or a watch.',
                onTap: () => _newWake(context, agents),
              ),
            ]),
          ]);
        }
        return page([
          SettingsGroup(header: 'Schedules', children: [
            for (final w in book.every) _wakeRow(context, w, agents),
            if (book.every.isEmpty)
              const SettingsRow(
                  label: 'No schedules',
                  sub: 'Agents and sessions on a timetable appear here.'),
            if (kMobile)
              Builder(
                  builder: (ctx) => SettingsRow(
                      key: const Key('wake-new'),
                      icon: 'plus',
                      label: 'New wake',
                      onTap: () => _newWake(ctx, agents))),
          ]),
          if (book.once.isNotEmpty)
            SettingsGroup(header: 'Once', children: [
              for (final w in book.once) _onceRow(context, w, agents),
            ]),
          if (book.watches.isNotEmpty)
            SettingsGroup(header: 'Watches', children: [
              for (final w in book.watches) _watchRow(context, w, agents),
            ]),
        ]);
      },
    );
    final child = kMobile ? CardGroupScope(child: body) : body;
    if (widget.onBack == null) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (kMobile)
          SettingsHeader(title: title, compact: true, onBack: widget.onBack!)
        else
          NavBackRow(title: title, onBack: widget.onBack!),
        Expanded(child: child),
      ],
    );
  }

  // A list of schedules reads better as a clock time than a countdown.
  static String _wakeAt(int unixSec) {
    final t = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
    final now = DateTime.now();
    final days = DateTime(t.year, t.month, t.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    final hm =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    if (days > 6) return 'in ${days}d';
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final day = switch (days) {
      0 => 'today',
      1 => 'tomorrow',
      _ => names[t.weekday - 1],
    };
    return '$day $hm';
  }

  Widget _ownerLeading(String owner, String kind, bool on, String icon) {
    if (kind != 'agent') {
      return Opacity(opacity: on ? 1 : 0.5, child: V5IconTile(icon));
    }
    // Every agent has a face, so the hashed default stands in for unset ones.
    final character = agentCharacterFor(owner) ?? defaultAgentCharacter(owner);
    return Opacity(
        opacity: on ? 1 : 0.5,
        child: AgentCharacter(character, size: kMobile ? 24 : 20));
  }

  Future<void> _setEnabled(String id, bool on, {bool watch = false}) async {
    try {
      await widget.client.patchWake(id, {'enabled': on});
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    }
    if (mounted) _refresh();
  }

  Widget _wakeRow(
      BuildContext context, WakeSchedule w, List<CoordinationAgent> agents) {
    final name = _name(w.owner, agents);
    final next = !w.enabled
        ? 'paused'
        : w.nextRunAt <= 0
            ? ''
            : w.nextRunAt * 1000 < DateTime.now().millisecondsSinceEpoch
                ? 'overdue'
                : 'next ${_wakeAt(w.nextRunAt)}';
    final sub = [
      if (w.name != null || w.legacy)
        name
      else
        w.scheduleText.isEmpty ? w.schedule : w.scheduleText,
      if (w.legacy && w.scheduleText.isNotEmpty) w.scheduleText,
      if (next.isNotEmpty) next,
    ].join(' · ');
    final label = w.name ?? (w.legacy && w.title.isNotEmpty ? w.title : name);
    return Builder(
      builder: (ctx) => SettingsRow(
        key: ValueKey('wake-${w.id.isEmpty ? w.owner : w.id}'),
        label: label,
        sub: w.lastError != null ? '$sub · ${w.lastError}' : sub,
        leading: _ownerLeading(w.owner, w.ownerKind, w.enabled, 'repeat'),
        trailing: w.id.isEmpty
            ? null
            : AppSwitch(
                on: w.enabled, onChanged: (on) => _setEnabled(w.id, on)),
        onTap: () => _open(ctx, w.owner, name, agents),
      ),
    );
  }

  Widget _onceRow(
      BuildContext context, OnceWake w, List<CoordinationAgent> agents) {
    final name = _name(w.owner, agents);
    final due = w.dueAt == null ? '' : 'due ${_wakeAt(w.dueAt!)}';
    return SettingsRow(
      key: ValueKey('once-${w.id}'),
      label: w.title.isEmpty ? 'One-off wake' : w.title,
      sub: [name, if (due.isNotEmpty) due].join(' · '),
      leading: _ownerLeading(w.owner, w.ownerKind, true, 'clock'),
      trailing: TapDetector(
        key: ValueKey('once-cancel-${w.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _cancelOnce(w),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: kMobile ? 44 : 32),
          child: Center(
              widthFactor: 1, child: Text('Cancel', style: TS.meta())),
        ),
      ),
    );
  }

  Future<void> _cancelOnce(OnceWake w) async {
    try {
      await widget.client.deleteWake(w.id);
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    }
    if (mounted) _refresh();
  }

  Widget _watchRow(
      BuildContext context, AgentWatch w, List<CoordinationAgent> agents) {
    final name = _name(w.owner, agents);
    final sub = [
      name,
      w.modeLabel,
      if (!w.enabled) 'paused' else '${w.firesLastDay} fires today',
    ].join(' · ');
    return Builder(
      builder: (ctx) => SettingsRow(
        key: ValueKey('watch-${w.id}'),
        label: w.name,
        sub: w.lastError != null ? '$sub · ${w.lastError}' : sub,
        leading: _ownerLeading(w.owner, 'agent', w.enabled, 'eye'),
        trailing: AppSwitch(
            on: w.enabled,
            onChanged: (on) => _setEnabled(w.id, on, watch: true)),
        onTap: () => _open(ctx, w.owner, name, agents),
      ),
    );
  }

  String _cap(String t) => t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);

  /// Desktop row menu: pause or resume (repeating wakes and watches) and
  /// delete. A one-off has no [enabled] and only offers Cancel.
  Widget _rowMenu(String id, String label, {bool? enabled}) => Builder(
        builder: (ctx) => Tooltip(
          message: 'More',
          child: TapDetector(
            key: ValueKey('wake-menu-$id'),
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_openRowMenu(ctx, id, label, enabled)),
            child: Center(
                child: AppIcon('more-horizontal',
                    size: 14, color: AppColors.fg3)),
          ),
        ),
      );

  Future<void> _openRowMenu(
      BuildContext ctx, String id, String label, bool? enabled) async {
    final picked = await showAppMenu<String>(ctx,
        anchor: ctx,
        alignEnd: true,
        items: [
          if (enabled != null)
            appMenuItem(
                value: 'toggle',
                label: enabled ? 'Pause' : 'Resume',
                icon: enabled ? 'pause' : 'play'),
          appMenuItem(
              value: 'delete',
              label: enabled == null ? 'Cancel wake' : 'Delete',
              icon: 'trash',
              danger: true),
        ]);
    if (!mounted || picked == null) return;
    if (picked == 'toggle') return _setEnabled(id, !enabled!);
    try {
      await widget.client.deleteWake(id);
      if (mounted) toast(context, 'Deleted $label');
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    }
    if (mounted) _refresh();
  }

  /// Desktop Wakes (sc-wakes-d): one table of every wake, opened per row.
  Widget _deskWakeTable(
      BuildContext context, WakeBook book, List<CoordinationAgent> agents) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final rows = <SettingsTableRowData>[
      for (final w in book.every)
        SettingsTableRowData(
          key: ValueKey('wake-${w.id.isEmpty ? w.owner : w.id}'),
          cells: [
            _name(w.owner, agents),
            !w.enabled
                ? 'Paused'
                : w.nextRunAt <= 0
                    ? (w.scheduleText.isEmpty ? w.schedule : w.scheduleText)
                    : w.nextRunAt * 1000 < now
                        ? 'Overdue'
                        : _cap(_wakeAt(w.nextRunAt)),
            w.lastError ??
                w.name ??
                (w.title.isNotEmpty
                    ? w.title
                    : (w.scheduleText.isEmpty ? w.schedule : w.scheduleText)),
          ],
          onTap: () => _open(context, w.owner, _name(w.owner, agents), agents),
          action: w.id.isEmpty
              ? null
              : _rowMenu(w.id, w.name ?? _name(w.owner, agents),
                  enabled: w.enabled),
        ),
      for (final w in book.once)
        SettingsTableRowData(
          key: ValueKey('once-${w.id}'),
          cells: [
            _name(w.owner, agents),
            w.dueAt == null ? 'Once' : _cap(_wakeAt(w.dueAt!)),
            w.title.isEmpty ? 'One-off wake' : w.title,
          ],
          onTap: () => _open(context, w.owner, _name(w.owner, agents), agents),
          action: _rowMenu(w.id, w.title.isEmpty ? 'One-off wake' : w.title),
        ),
      for (final w in book.watches)
        SettingsTableRowData(
          key: ValueKey('watch-${w.id}'),
          cells: [
            _name(w.owner, agents),
            w.enabled ? 'Watching' : 'Paused',
            w.lastError ?? w.name,
          ],
          onTap: () => _open(context, w.owner, _name(w.owner, agents), agents),
          action: _rowMenu(w.id, w.name, enabled: w.enabled),
        ),
    ];
    return SettingsTable(
      columns: const [
        SettingsColumnSpec('Agent', flex: 3),
        SettingsColumnSpec('Next wake', flex: 3),
        SettingsColumnSpec('Reason', flex: 6),
      ],
      rows: rows,
      empty: 'Nothing wakes on its own yet',
      footnote:
          'A wake starts a short run with the note you gave. Open a row to change it; the menu pauses or deletes it.',
    );
  }

  /// A new wake starts from its owner: an agent, Lead or a session
  /// is picked, then the owner's wake panel takes the schedule.
  Future<void> _newWake(
      BuildContext ctx, List<CoordinationAgent> agents) async {
    final picked = await showAppMenu<String>(ctx,
        anchor: ctx,
        point: kMobile ? null : lastPointerDown,
        items: [
          appMenuHeading<String>('Wake who?'),
          appMenuItem(
              value: 'lead',
              label: 'Lead',
              icon: 'sparkles'),
          for (final a in agents)
            appMenuItem(
                value: a.id,
                label: a.displayName.trim().isEmpty ? a.id : a.displayName,
                icon: 'agent'),
        ]);
    if (!mounted || picked == null) return;
    // ignore: use_build_context_synchronously
    _open(ctx, picked, _name(picked, agents), agents);
  }
}
