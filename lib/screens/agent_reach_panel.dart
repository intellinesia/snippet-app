import 'package:flutter/material.dart';

import '../api.dart';
import '../chat/chat_info.dart'
    show AgentPageCaption, DockedInfoNav, dockedPick;
import '../desk/desk_lines.dart' show DeskAct, DeskLineNote;
import '../plain_error.dart';
import '../snippet_icons.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../widgets.dart';

/// How an agent reaches you, in a popover on desktop and a sheet on phones.
Future<void> showAgentReachSettings(
  BuildContext context, {
  required DaemonClient client,
  required String agentId,
  required String name,
  Offset? point,
}) {
  final panel = AgentReachPanel(client: client, agentId: agentId);
  final nav = DockedInfoNav.maybeOf(context);
  if (nav != null) {
    nav.push('How it reaches you', (_) => panel);
    return Future<void>.value();
  }
  if (kMobile) {
    return showAppSheet(context,
        title: name,
        subtitle: 'How it reaches you',
        maxHeight: 680,
        child: Padding(
          padding: EdgeInsets.fromLTRB(0, S.s4, 0, S.s12),
          child: panel,
        ));
  }
  return showPointPopover<void>(context,
      point: point,
      width: 400,
      maxHeight: 700,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 700),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(S.s12),
          child: panel,
        ),
      ));
}

/// Preset orders offered for a kind; the service accepts any order.
const _routes = <List<String>>[
  ['push', 'chat'],
  ['chat'],
  ['push'],
  ['voice', 'push', 'chat'],
  ['task_room'],
];

String _routeLabel(List<String> r) =>
    r.isEmpty ? 'Nowhere' : r.map(reachChannelLabel).join(', then ');

class AgentReachPanel extends StatefulWidget {
  const AgentReachPanel(
      {super.key, required this.client, required this.agentId});
  final DaemonClient client;
  final String agentId;

  @override
  State<AgentReachPanel> createState() => _AgentReachPanelState();
}

class _AgentReachPanelState extends State<AgentReachPanel> {
  AgentReach? _reach;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Repeats what failed last: the load, or the change it is about.
  VoidCallback? _again;

  void _load() {
    if (_error != null) setState(() => _error = null);
    _again = _load;
    widget.client.agentReach(widget.agentId).then((r) {
      if (mounted) setState(() => _reach = r);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = thrownText(e));
    });
  }

  Future<void> _save(
      {Map<String, List<String>>? policy,
      Map<String, Map<String, bool>>? channels}) async {
    if (_saving) return;
    _again = () => _save(policy: policy, channels: channels);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final r = await widget.client
          .setAgentReach(widget.agentId, policy: policy, channels: channels);
      if (mounted) setState(() => _reach = r);
    } catch (e) {
      if (mounted) setState(() => _error = thrownText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickRoute(BuildContext anchor, String kind) async {
    final current = _reach!.policy[kind] ?? const [];
    final options = [
      ..._routes,
      if (!_routes.any((r) => _sameRoute(r, current)) && current.isNotEmpty)
        current,
    ];
    final picked = await dockedPick<int>(
      context,
      title: kMobile ? reachKindLabel(kind) : kind,
      options: [
        for (var i = 0; i < options.length; i++)
          (i, _routeLabel(options[i]), null),
      ],
      selected: [
        for (var i = 0; i < options.length; i++)
          if (_sameRoute(options[i], current)) i,
      ].firstOrNull,
      fallback: () => showAppMenu<int>(anchor,
          anchor: anchor,
          title: reachKindLabel(kind),
          items: [
        for (var i = 0; i < options.length; i++)
          appMenuItem(
              value: i,
              selected: _sameRoute(options[i], current),
              label: _routeLabel(options[i])),
      ]),
    );
    if (picked == null || _sameRoute(options[picked], current)) return;
    await _save(policy: {kind: options[picked]});
  }

  static bool _sameRoute(List<String> a, List<String> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  @override
  Widget build(BuildContext context) {
    final reach = _reach;
    if (reach == null && _error != null && !kMobile) {
      return DeskLineNote("Couldn't load how this agent reaches you",
          action: DeskAct('Retry', onTap: _load));
    }
    if (reach == null) {
      if (_error != null) {
        return _retryRow("Couldn't load how this agent reaches you", _load);
      }
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.s24),
        child: const Center(
          child: SizedBox(width: 18, height: 18, child: Spinner(size: 18)),
        ),
      );
    }
    if (!kMobile) return _buildDesktop(context, reach);
    final push = reach.channel('push');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null) _retryRow("Couldn't save that", () => _again?.call()),
        SettingsGroup(children: [
          SettingsRow(
            label: 'Notifications',
            sub: push.enabled
                ? 'Questions and blockers can ping your phone'
                : 'Nothing pings you; messages wait in chat',
            onTap: _saving
                ? null
                : () => _save(channels: {
                      'push': {'enabled': !push.enabled}
                    }),
            trailing: AppSwitch(
              on: push.enabled,
              onChanged: (v) => _save(channels: {
                'push': {'enabled': v}
              }),
            ),
          ),
        ]),
        if (reach.inQuietHours || reach.onCall)
          Padding(
            padding: EdgeInsets.only(bottom: S.s12),
            child: Text(
                reach.onCall
                    ? 'You are on a call, so held channels wait.'
                    : 'Quiet hours now, so held channels wait.',
                style: sans(12, color: AppColors.busy)),
          ),
        const AgentPageCaption('Where each kind goes'),
        SettingsGroup(children: [
          for (final kind in AgentReach.kinds)
            Builder(
              builder: (anchor) => SettingsRow(
                label: reachKindLabel(kind),
                trailing: Text(_routeLabel(reach.policy[kind] ?? const []),
                    style: TS.meta()),
                chevron: true,
                onTap: _saving ? null : () => _pickRoute(anchor, kind),
              ),
            ),
        ]),
        const AgentPageCaption('Channels'),
        SettingsGroup(children: [
          for (final ch in AgentReach.channelOrder) _channel(reach, ch),
        ]),
      ],
    );
  }

  Widget _retryRow(String label, VoidCallback onTap) =>
      SettingsGroup(children: [
        SettingsRow(
          label: label,
          sub: _error,
          subMaxLines: 3,
          trailing: Text('Retry', style: sans(14, color: AppColors.fg1)),
          chevron: false,
          onTap: onTap,
        ),
      ]);

  Widget _desktopChannelIcon(String ch) => switch (ch) {
        'push' => Icon(SnippetIcons.bell, size: 12, color: AppColors.fg2),
        'chat' => AppIcon('chat', size: 12, color: AppColors.fg2),
        'voice' => Icon(SnippetIcons.microphone, size: 12, color: AppColors.fg2),
        'task_room' => Icon(SnippetIcons.hash, size: 12, color: AppColors.fg2),
        _ => Icon(SnippetIcons.bell, size: 12, color: AppColors.fg2),
      };

  Widget _buildDesktop(BuildContext context, AgentReach reach) {
    final push = reach.channel('push');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Semantics(
              liveRegion: true,
              child: DeskLineNote("Couldn't save that. $_error",
                  action: DeskAct('Retry', onTap: _again)),
            ),
          ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Notifications',
                        style: sans(13.5,
                            weight: W.label,
                            height: 19 / 13.5,
                            color: AppColors.fg1)),
                    const SizedBox(height: 2),
                    Text(
                      push.enabled
                          ? 'Questions & blockers can ping your phone'
                          : 'Nothing pings you; messages wait in chat',
                      style:
                          sans(12.5, height: 17 / 12.5, color: AppColors.fg3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SettingsSwitch(
                value: push.enabled,
                onChanged: _saving
                    ? null
                    : (v) => _save(channels: {
                          'push': {'enabled': v}
                        }),
              ),
            ],
          ),
        ),
        if (reach.inQuietHours || reach.onCall)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              reach.onCall
                  ? 'You are on a call, so held channels wait.'
                  : 'Quiet hours now, so held channels wait.',
              style: sans(11.5, color: AppColors.busy),
            ),
          ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('Where each kind goes',
              style: sans(12.5, weight: W.label, color: AppColors.fg2)),
        ),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, kind) in AgentReach.kinds.indexed) ...[
                if (i > 0) Divider(height: 1, color: AppColors.line),
                _desktopRouteRow(reach, kind),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('Channels',
              style: sans(12.5, weight: W.label, color: AppColors.fg2)),
        ),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, ch) in AgentReach.channelOrder.indexed) ...[
                if (i > 0) Divider(height: 1, color: AppColors.line),
                _desktopChannelRow(reach, ch),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _desktopRouteRow(AgentReach reach, String kind) {
    final label = _routeLabel(reach.policy[kind] ?? const []);
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(reachKindLabel(kind),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(13.5, weight: W.label, color: AppColors.fg1)),
          ),
          const SizedBox(width: 8),
          Builder(
            builder: (anchor) => Material(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(R.of(7)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _saving ? null : () => _pickRoute(anchor, kind),
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(R.of(7)),
                    border: Border.all(color: AppColors.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(12.5, color: AppColors.fg1)),
                      ),
                      const SizedBox(width: 6),
                      Icon(SnippetIcons.caretDown,
                          size: 11, color: AppColors.fg3),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopChannelRow(AgentReach reach, String ch) {
    final state = reach.channel(ch);
    final held = state.quietHours;
    final quietLabel = held ? 'Held in quiet hours' : 'Delivers in quiet hours';
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(R.of(7)),
                  border: Border.all(color: AppColors.line),
                ),
                alignment: Alignment.center,
                child: _desktopChannelIcon(ch),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(reachChannelLabel(ch),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13.5, weight: W.label, color: AppColors.fg1)),
              ),
              const SizedBox(width: 8),
              if (AgentReach.alwaysOn(ch))
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.border),
                  ),
                  child:
                      Text('Always on', style: sans(11, color: AppColors.fg3)),
                )
              else
                SettingsSwitch(
                  key: Key('channel-$ch'),
                  value: state.enabled,
                  onChanged: _saving
                      ? null
                      : (v) => _save(channels: {
                            ch: {'enabled': v}
                          }),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 40),
            child: Material(
              key: Key('quiet-$ch'),
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(R.of(7)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _saving
                    ? null
                    : () => _save(channels: {
                          ch: {'quiet_hours': !state.quietHours}
                        }),
                child: Container(
                  height: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(R.of(7)),
                    border: Border.all(color: AppColors.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        held ? SnippetIcons.bellSlash : SnippetIcons.bell,
                        size: 11,
                        color: held ? AppColors.fg3 : AppColors.fg2,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        quietLabel,
                        style: sans(11,
                            color: held ? AppColors.fg3 : AppColors.fg2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _channel(AgentReach reach, String ch) {
    final state = reach.channel(ch);
    final quiet =
        state.quietHours ? 'Held in quiet hours' : 'Delivers in quiet hours';
    return SettingsRow(
      key: Key('quiet-$ch'),
      label: reachChannelLabel(ch),
      sub: kMobile ? quiet : null,
      labelWidget: kMobile
          ? null
          : Row(children: [
              Text(reachChannelLabel(ch), style: TS.rowTitle(AppColors.fg1)),
              SizedBox(width: S.s8),
              Text(quiet, style: TS.meta()),
            ]),
      onTap: _saving
          ? null
          : () => _save(channels: {
                ch: {'quiet_hours': !state.quietHours}
              }),
      trailing: AgentReach.alwaysOn(ch)
          ? Text('Always on', style: TS.meta())
          : AppSwitch(
              key: Key('channel-$ch'),
              on: state.enabled,
              onChanged: (v) => _save(channels: {
                ch: {'enabled': v}
              }),
            ),
    );
  }
}
