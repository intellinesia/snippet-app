import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../mochi.dart';
import '../desktop_layout.dart';
import '../models.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../swr.dart' show DeviceEventHub;
import '../theme.dart';
import '../wake_models.dart';
import '../widgets.dart';
import '../settings_target.dart';
import 'agent_wake_panel.dart';
import 'shell_nav.dart';
import '../tap_detector.dart';

/// Every wake on this machine in one list: one-offs, recurring wakes and
/// watches, for agents, Lead and sessions alike.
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
  StreamSubscription<Map<String, dynamic>>? _events;
  Timer? _debounce;

  Map<String, String> _sessionTitles = const {};
  List<CoordinationAgent>? _agents;

  /// One-offs seen on the last load, so one that leaves the list can still
  /// be shown as fired or cancelled.
  Map<String, WakeEntry> _pendingOnce = const {};
  final Map<String, WakeEntry> _gone = {};
  final Set<String> _cancelling = {};

  @override
  void initState() {
    super.initState();
    _future = _load();
    _events = widget.client.deviceEvents.stream.listen((event) {
      final kind = event['kind'];
      if (kind == 'recurring' || kind == DeviceEventHub.reconnected) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 150), _refresh);
      }
    });
  }

  int _loadGen = 0;

  @override
  void dispose() {
    _events?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  int get _now => wakeClock().millisecondsSinceEpoch ~/ 1000;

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
      final now = _now;
      final once = {
        for (final w in wakes.once) w.id: WakeEntry.once(w, now: now)
      };
      for (final e in _pendingOnce.values) {
        if (once.containsKey(e.id) || _gone.containsKey(e.id)) continue;
        // Gone before its time means someone cancelled it; after, it fired.
        final due = e.nextAt;
        _gone[e.id] = e.withStatus(
            _cancelling.contains(e.id) || (due != null && due > now)
                ? WakeStatus.cancelled
                : WakeStatus.fired);
      }
      _pendingOnce = once;
      _sessionTitles = titles;
      _agents = agents;
    }
    return (wakes, agents);
  }

  void _refresh() {
    if (!mounted) return;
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
      {String? wakeName, bool create = false}) {
    showAgentWakeSettings(ctx,
        client: widget.client,
        owner: owner,
        name: name,
        point: lastPointerDown,
        wakeName: wakeName,
        create: create,
        onChanged: _refresh);
  }

  Widget _newButton(List<CoordinationAgent> agents) => Builder(
      builder: (ctx) => Btn('New wake',
          key: const Key('wake-new'),
          small: true,
          icon: 'plus',
          variant: BtnVariant.secondary,
          onTap: () => _newWake(ctx, agents)));

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final desk = !kMobile && widget.embedded && widget.onBack == null;
    const title = 'Wakes';
    const subtitle =
        'Once, every so often, or on a watch: when each agent wakes on its own.';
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
                        Row(children: [
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(title,
                                      style: sans(16,
                                          weight: FontWeight.w600,
                                          color: AppColors.fg1)),
                                  const SizedBox(height: 4),
                                  Text(subtitle,
                                      style: sans(12.5, color: AppColors.fg4)),
                                ]),
                          ),
                          if (_agents != null) _newButton(_agents!),
                        ]),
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
                  if (_agents != null) _newButton(_agents!),
                ]),
                SizedBox(height: S.s8),
                ...children,
              ])
            : PageBody(children: children);
    final body = FutureBuilder<(WakeBook, List<CoordinationAgent>)>(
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
        final entries =
            WakeEntry.list(book, now: _now, gone: _gone.values);
        if (entries.isEmpty) {
          const empty = 'Nothing wakes on its own yet';
          const hint =
              'Wake an agent once, every so often, or when something it watches changes.';
          // One empty state that fills the pane; a scrolling column cannot centre it.
          if (!desk) {
            return EmptyState(
              icon: 'calendar-clock',
              title: empty,
              body: hint,
              action: Btn('New wake', onTap: () => _newWake(context, agents)),
            );
          }
          return page([
            SettingsGroup(children: [
              SettingsRow(
                icon: 'calendar-clock',
                label: empty,
                sub: hint,
                onTap: () => _newWake(context, agents),
              ),
            ]),
          ]);
        }
        return page([
          SettingsGroup(children: [
            if (kMobile)
              Builder(
                  builder: (ctx) => SettingsRow(
                      key: const Key('wake-new-row'),
                      icon: 'plus',
                      label: 'New wake',
                      accent: true,
                      onTap: () => _newWake(ctx, agents))),
            for (final e in entries) _row(context, e, agents),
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

  static Color _statusColor(WakeStatus s) => switch (s) {
        WakeStatus.pending => AppColors.accent,
        WakeStatus.watching => AppColors.ok,
        WakeStatus.queued || WakeStatus.overdue => AppColors.run,
        WakeStatus.failed => AppColors.danger,
        _ => AppColors.fg4,
      };

  static String _typeIcon(WakeType t) => switch (t) {
        WakeType.once => 'clock',
        WakeType.every => 'repeat',
        WakeType.watch => 'eye',
      };

  /// "Pending · fires today 09:00 · last fired today 07:00"
  Widget _statusLine(WakeEntry e) {
    final now = wakeClock();
    final next = e.nextAt;
    final times = [
      if (next != null)
        e.status == WakeStatus.pending ||
                e.status == WakeStatus.watching ||
                e.status == WakeStatus.queued ||
                e.status == WakeStatus.failed
            ? 'fires ${wakeTime(next, now)}'
            : e.status == WakeStatus.cancelled
                ? 'was set for ${wakeTime(next, now)}'
                : 'was due ${wakeTime(next, now)}',
      if (e.lastAt != null) 'last fired ${wakeTime(e.lastAt!, now)}',
      if (e.error != null) e.error!,
    ];
    return Text.rich(
      TextSpan(children: [
        TextSpan(
            text: e.status.label,
            style: Grouped.subStyle(_statusColor(e.status))
                .copyWith(fontWeight: FontWeight.w500)),
        if (times.isNotEmpty)
          TextSpan(text: ' · ${times.join(' · ')}', style: Grouped.subStyle()),
      ]),
      key: ValueKey('wake-status-${e.id}'),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _row(
      BuildContext context, WakeEntry e, List<CoordinationAgent> agents) {
    final name = _name(e.owner, agents);
    final label = e.title.isNotEmpty
        ? e.title
        : e.type == WakeType.once
            ? 'One-off wake'
            : name;
    final meta = [
      if (label != name) name,
      if (e.detail.isNotEmpty) e.detail,
    ].join(' · ');
    final live = e.status.live;
    final key = switch (e.type) {
      WakeType.every => 'wake-${e.id.isEmpty ? e.owner : e.id}',
      WakeType.once => 'once-${e.id}',
      WakeType.watch => 'watch-${e.id}',
    };
    final pendingOnce = e.type == WakeType.once && live;
    final Widget? trailing = switch (e.type) {
      WakeType.once => pendingOnce ? _cancelButton(e) : null,
      _ => e.id.isEmpty
          ? null
          : AppSwitch(on: e.enabled, onChanged: (on) => _setEnabled(e.id, on)),
    };
    return Builder(
      builder: (ctx) => SettingsRow(
        key: ValueKey(key),
        label: label,
        labelWidget: Row(children: [
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Grouped.titleStyle(live ? null : AppColors.fg3)),
          ),
          SizedBox(width: S.s6),
          Tag(e.type.label, key: ValueKey('wake-type-${e.id}')),
        ]),
        subWidget: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (meta.isNotEmpty)
              Text(meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Grouped.subStyle()),
            _statusLine(e),
          ],
        ),
        leading: _ownerLeading(
            e.owner, e.ownerKind, live || e.enabled, _typeIcon(e.type)),
        trailing: trailing,
        // One-offs cannot be edited; the others open their owner's editor.
        onTap: e.type == WakeType.once
            ? null
            : () => _open(ctx, e.owner, name, wakeName: e.wakeName),
      ),
    );
  }

  Widget _cancelButton(WakeEntry e) => TapDetector(
        key: ValueKey('once-cancel-${e.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _cancelOnce(e),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: kMobile ? 44 : 32),
          child: Center(
              widthFactor: 1, child: Text('Cancel', style: TS.meta())),
        ),
      );

  Future<void> _setEnabled(String id, bool on) async {
    try {
      await widget.client.patchWake(id, {'enabled': on});
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    }
    _refresh();
  }

  Future<void> _cancelOnce(WakeEntry e) async {
    _cancelling.add(e.id);
    try {
      await widget.client.deleteWake(e.id);
    } catch (err) {
      _cancelling.remove(e.id);
      if (mounted) toast(context, '$err', danger: true);
    }
    _refresh();
  }

  /// A new wake starts from its owner: an agent or Lead is picked, then the
  /// owner's wake editor opens ready to fill in.
  Future<void> _newWake(
      BuildContext ctx, List<CoordinationAgent> agents) async {
    final picked = await showAppMenu<String>(ctx,
        anchor: ctx,
        point: kMobile ? null : lastPointerDown,
        items: [
          appMenuHeading<String>('Wake who?'),
          appMenuItem(value: 'lead', label: 'Lead', icon: 'sparkles'),
          for (final a in agents)
            appMenuItem(
                value: a.id,
                label: a.displayName.trim().isEmpty ? a.id : a.displayName,
                icon: 'agent'),
        ]);
    if (!mounted || picked == null) return;
    // ignore: use_build_context_synchronously
    _open(ctx, picked, _name(picked, agents), create: true);
  }
}
