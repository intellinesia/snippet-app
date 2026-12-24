import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../api.dart';
import '../desktop_layout.dart';
import '../models.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../settings_saves.dart';
import '../theme.dart';
import '../widgets.dart';
import '../clock.dart';

const _routeDefs = <(String, String, String)>[
  ('lead', 'Lead', 'Plans and dispatches work'),
  ('inbox', 'Agent inboxes', 'Answers messages and claims tasks'),
  ('lanes', 'Lanes', 'Work a session hands off'),
  ('memory', 'Memory', 'Reflection and compaction notes'),
];

String limitLabel(int resetsAt) {
  final t = DateTime.fromMillisecondsSinceEpoch(resetsAt * 1000);
  final hm = wallClock(t);
  final now = DateTime.now();
  final sameDay =
      t.year == now.year && t.month == now.month && t.day == now.day;
  if (sameDay) return hm;
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec'
  ];
  return '${months[t.month - 1]} ${t.day}, $hm';
}

class RoutingScreen extends StatefulWidget {
  const RoutingScreen({
    super.key,
    required this.client,
    this.embedded = false,
    this.onBack,
    this.onAddProfile,
  });

  final DaemonClient client;
  final bool embedded;
  final VoidCallback? onBack;

  /// Desktop: where a route naming a missing profile can be put right.
  final VoidCallback? onAddProfile;

  @override
  State<RoutingScreen> createState() => _RoutingScreenState();
}

class _RoutingScreenState extends State<RoutingScreen> with SettingsSaves {
  ServerConfig? _config;
  Object? _error;
  final Map<String, List<String>> _routes = {};

  @override
  void initState() {
    super.initState();
    _load(force: true);
  }

  Future<void> _load({bool force = false}) async {
    try {
      final c = await widget.client.getConfig(force: force);
      if (!mounted) return;
      setState(() {
        _config = c;
        _error = null;
        _failed.clear();
        _routes
          ..clear()
          ..addAll({
            for (final e in c.routing.entries) e.key: [...e.value]
          });
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save(String route, List<String> next) async {
    if (!kMobile) {
      await saveRow(route, next, () async {
        await widget.client.setRouting(route, next);
        if (mounted) setState(() => _routes[route] = next);
      });
      return;
    }
    if (_saving.contains(route)) return;
    final before = [...?_routes[route]];
    setState(() {
      _saving.add(route);
      _failed.remove(route);
      _routes[route] = next;
    });
    try {
      await widget.client.setRouting(route, next);
    } catch (e) {
      if (!mounted) return;
      if (listEquals(_routes[route], next)) {
        setState(() {
          _routes[route] = before;
          _failed[route] = (before: before, next: next);
        });
      }
      toast(context, "Couldn't save the route: ${thrownText(e)}", danger: true);
    } finally {
      if (mounted) setState(() => _saving.remove(route));
    }
  }

  /// Phone: routes being saved, and rejected changes that can be retried.
  final _saving = <String>{};
  final _failed = <String, ({List<String> before, List<String> next})>{};

  void _retry(String route) {
    final failed = _failed[route];
    if (failed == null) return;
    if (!listEquals(_routes[route] ?? const [], failed.before)) {
      setState(() => _failed.remove(route));
      toast(context, 'The route changed. Choose again.');
      return;
    }
    _save(route, failed.next);
  }

  String _routeTitle(String key) =>
      _routeDefs.where((d) => d.$1 == key).firstOrNull?.$2 ?? key;

  /// Phone: false when the route moved on while a menu was open.
  bool _stillCurrent(String key, List<String> chosen) {
    if (!kMobile || listEquals(_routes[key] ?? const [], chosen)) return true;
    toast(context, 'The route changed. Choose again.');
    return false;
  }

  Future<void> _addFallbackMenu(
      BuildContext anchor, String key, List<String> chosen) async {
    final profiles = _config?.profiles ?? const <InferenceProfile>[];
    final available = [
      for (final p in profiles)
        if (!chosen.contains(p.name)) p
    ];
    if (kMobile && _saving.contains(key)) return;
    if (available.isEmpty) {
      toast(
          context,
          kMobile && profiles.isEmpty
              ? 'No inference profiles. Add one in Settings.'
              : 'All profiles are already in this route');
      return;
    }
    final picked = await showAppMenu<String>(
      context,
      anchor: anchor,
      minWidth: 230,
      maxWidth: 320,
      title: kMobile
          ? '${_routeTitle(key)}: ${chosen.isEmpty ? 'primary' : 'add fallback'}'
          : null,
      items: [
        if (!kMobile)
          appMenuHeading<String>(chosen.isEmpty
              ? 'Select primary profile'
              : 'Add fallback profile'),
        for (final p in available)
          appMenuRow<String>(
            value: p.name,
            icon: 'provider:${p.provider}',
            label: p.name,
            description: '${p.provider} · ${p.model}',
          ),
      ],
    );
    if (picked == null || !mounted || !_stillCurrent(key, chosen)) return;
    await _save(key, [...chosen, picked]);
  }

  Future<void> _pillMenu(
      BuildContext anchor, String key, List<String> chosen, int index) async {
    final name = chosen[index];
    final profiles = _config?.profiles ?? const <InferenceProfile>[];
    final unused = [
      for (final p in profiles)
        if (!chosen.contains(p.name)) p
    ];
    if (kMobile && _saving.contains(key)) return;
    var action = await showAppMenu<String>(
      context,
      anchor: anchor,
      minWidth: 220,
      maxWidth: 300,
      title: kMobile
          ? '${_routeTitle(key)}, ${index == 0 ? 'primary' : 'fallback $index'}: $name'
          : null,
      items: [
        if (!kMobile)
          appMenuHeading<String>(
              index == 0 ? 'Primary model' : 'Fallback #$index'),
        if (!kMobile &&
            widget.onAddProfile != null &&
            !profiles.any((p) => p.name == name))
          appMenuItem<String>(
              value: 'add-profile', icon: 'plus', label: 'Add profile'),
        if (index > 0)
          appMenuItem<String>(
              value: 'primary', icon: 'sparkles', label: 'Make primary'),
        if (kMobile || index > 0)
          appMenuItem<String>(
              value: 'left',
              icon: 'arrow-left',
              label: 'Move earlier',
              enabled: index > 0,
              detail: index > 0 ? null : 'Already first'),
        if (kMobile || index < chosen.length - 1)
          appMenuItem<String>(
              value: 'right',
              icon: 'arrow-right',
              label: 'Move later',
              enabled: index < chosen.length - 1,
              detail: index < chosen.length - 1 ? null : 'Already last'),
        if (kMobile)
          appMenuItem<String>(
              value: 'replace',
              icon: 'refresh',
              label: 'Replace',
              enabled: unused.isNotEmpty,
              detail: unused.isNotEmpty ? null : 'No other profile to use')
        else
          for (final p in unused)
            appMenuRow<String>(
              value: 'swap:${p.name}',
              icon: 'provider:${p.provider}',
              label: 'Replace with ${p.name}',
              description: p.model,
            ),
        appMenuItem<String>(
            value: 'remove',
            icon: 'trash',
            label: 'Remove from route',
            danger: true),
      ],
    );
    if (action == 'replace' && mounted && anchor.mounted) {
      final picked = await showAppMenu<String>(
        context,
        anchor: anchor,
        title: 'Replace $name',
        items: [
          for (final p in unused)
            appMenuRow<String>(
              value: p.name,
              icon: 'provider:${p.provider}',
              label: p.name,
              description: '${p.provider} · ${p.model}',
            ),
        ],
      );
      action = picked == null ? null : 'swap:$picked';
    }
    if (action == null || !mounted || !_stillCurrent(key, chosen)) return;
    if (action == 'add-profile') return widget.onAddProfile!();
    final next = [...chosen];
    if (action == 'primary') {
      next.removeAt(index);
      next.insert(0, name);
    } else if (action == 'left' && index > 0) {
      next.removeAt(index);
      next.insert(index - 1, name);
    } else if (action == 'right' && index < next.length - 1) {
      next.removeAt(index);
      next.insert(index + 1, name);
    } else if (action.startsWith('swap:')) {
      next[index] = action.substring(5);
    } else if (action == 'remove') {
      next.removeAt(index);
    }
    await _save(key, next);
  }

  Widget _pill({
    required Widget child,
    required VoidCallback? onTap,
    bool primary = false,
    bool add = false,
    String? tip,
  }) {
    final radius = BorderRadius.circular(kMobile ? 999 : R.of(8));
    final body = Material(
      color: add
          ? Colors.transparent
          : primary
              ? (kMobile
                  ? AppColors.surface3
                  : Color.lerp(AppColors.surface2, AppColors.accent, 0.12))
              : AppColors.surface2,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: kMobile ? 40 : 36),
          padding: EdgeInsets.symmetric(
              horizontal: kMobile ? S.of(14) : 10, vertical: S.s4),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: add
                ? Border.all(color: AppColors.border)
                : kMobile
                    ? null
                    : Border.all(
                        color: primary
                            ? AppColors.accent.withValues(alpha: 0.35)
                            : AppColors.line),
          ),
          child: kMobile
              ? child
              : Center(widthFactor: 1, heightFactor: 1, child: child),
        ),
      ),
    );
    return tip == null ? body : Tooltip(message: tip, child: body);
  }

  Widget _chainWrap(String key, List<String> chosen) {
    final profiles = _config?.profiles ?? const <InferenceProfile>[];
    final byName = {for (final p in profiles) p.name: p};
    final limited = _config?.limited ?? const {};
    final hasMoreProfiles = chosen.length < profiles.length;
    final defaultLabel =
        key == 'lanes' || key == 'memory' ? 'Session model' : 'Active profile';

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        if (chosen.isEmpty)
          Builder(
            builder: (anchor) => _pill(
              onTap: () => _addFallbackMenu(anchor, key, chosen),
              child: Text(defaultLabel, style: sans(13, color: AppColors.fg3)),
            ),
          ),
        for (var i = 0; i < chosen.length; i++)
          Builder(
            builder: (anchor) {
              final name = chosen[i];
              final p = byName[name];
              final isPrimary = i == 0;
              final until = limited[name];
              return _pill(
                primary: isPrimary,
                tip:
                    until != null ? 'Limited until ${limitLabel(until)}' : null,
                onTap: () => _pillMenu(anchor, key, chosen, i),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      ProviderLogo(p?.provider ?? name, size: 12),
                      SizedBox(width: S.of(7)),
                      Text(name,
                          style: sans(13,
                              weight: FontWeight.w500, color: AppColors.fg1)),
                      if (until != null) ...[
                        SizedBox(width: S.s6),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                              color: AppColors.busy, shape: BoxShape.circle),
                        ),
                      ],
                    ]),
                    Text(
                        kMobile
                            ? '${isPrimary ? 'Primary' : 'Fallback'} · tap to edit'
                            : p == null
                                ? 'Profile missing'
                                : isPrimary
                                    ? 'Primary'
                                    : 'Fallback $i',
                        style: sans(11, color: AppColors.fg3)),
                  ],
                ),
              );
            },
          ),
        if (hasMoreProfiles && chosen.isNotEmpty)
          Builder(
            builder: (anchor) => _pill(
              add: true,
              onTap: () => _addFallbackMenu(anchor, key, chosen),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                AppIcon('plus', size: 13, color: AppColors.fg3),
                SizedBox(width: S.s4),
                Text('Add fallback', style: sans(13, color: AppColors.fg3)),
              ]),
            ),
          ),
      ],
    );
  }

  /// The plain session's model: the active profile. The daemon has no
  /// fallback chain for it yet, so the card shows the primary only.
  Widget _sessionChain() {
    final profiles = _config?.profiles ?? const <InferenceProfile>[];
    InferenceProfile? active;
    for (final p in profiles) {
      if (p.active || p.name == _config?.active) active = p;
    }
    if (active == null) {
      return kMobile
          ? const SizedBox.shrink()
          : _pill(
              tip: 'Choose one in Inference profiles',
              onTap: null,
              child:
                  Text('Not set', style: sans(13, color: AppColors.fg3)));
    }
    return _pill(
      primary: true,
      tip: 'Change it in Inference profiles',
      onTap: null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            ProviderLogo(active.provider, size: 12),
            SizedBox(width: S.of(7)),
            Text(active.name,
                style: sans(13, weight: FontWeight.w500, color: AppColors.fg1)),
          ]),
          Text('Primary · set in profiles',
              style: sans(11, color: AppColors.fg3)),
        ],
      ),
    );
  }

  Widget _routeCard(String key, String title, String about, {Widget? chain}) {
    final chosen = _routes[key] ?? const [];
    return Container(
      margin: EdgeInsets.only(bottom: S.s12),
      padding: kMobile
          ? EdgeInsets.fromLTRB(S.s12, S.of(10), S.s12, S.s12)
          : const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: kMobile ? AppColors.surface1 : Grouped.card,
        borderRadius: BorderRadius.circular(kMobile ? R.lg : Grouped.radiusEnd),
        border: kMobile ? null : Border.all(color: Grouped.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(title,
                  style: sans(kMobile ? 14 : 13,
                      weight: FontWeight.w500, color: AppColors.fg1)),
              SizedBox(width: S.s8),
              Expanded(
                child: Text(about,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12, color: AppColors.fg3)),
              ),
            ],
          ),
          SizedBox(height: S.s8),
          chain ?? _chainWrap(key, chosen),
          if (_saving.contains(key))
            Padding(
              padding: EdgeInsets.only(top: S.s8),
              child: Text('Saving…', style: sans(12, color: AppColors.fg3)),
            ),
          if (_failed.containsKey(key))
            Row(children: [
              Expanded(
                  child: Text('Not saved',
                      style: sans(12, color: AppColors.danger))),
              TextButton(
                  style:
                      TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => _retry(key),
                  child: Text('Retry',
                      style:
                          sans(14, weight: W.label, color: AppColors.fg1))),
            ]),
        ],
      ),
    );
  }

  /// Desktop: a row per kind of work; the name on the left and its
  /// model chain on the right.
  Widget _deskRow(String key, String title, String about, {Widget? chain}) {
    final chosen = shownValue<List<String>>(key, _routes[key] ?? const []);
    return savedRow(key, Builder(builder: (context) {
      final name =
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: sans(14, height: 20 / 14, color: AppColors.fg1)),
        Text(about, style: sans(13, height: 19 / 13, color: AppColors.fg3)),
      ]);
      final models = Align(
          alignment: Alignment.centerLeft,
          child: chain ?? _chainWrap(key, chosen));
      final stacked = SettingsFit.of(context).stacked;
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                      Row(children: [
                        Expanded(child: name),
                        if (savingRow(key)) SettingsRowSaving.mark(),
                      ]),
                      const SizedBox(height: 8),
                      models,
                    ])
              : Row(children: [
                  SizedBox(width: 200, child: name),
                  const SizedBox(width: 16),
                  if (savingRow(key)) ...[
                    SettingsRowSaving.mark(),
                    const SizedBox(width: 12),
                  ],
                  Expanded(child: models),
                ]),
        ),
      );
    }));
  }

  Widget _deskRoutes() {
    final rows = <Widget>[
      _deskRow('session', 'Session model', 'Chats you start',
          chain: _sessionChain()),
      for (final (key, title, about) in _routeDefs) _deskRow(key, title, about),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) Container(height: 1, color: AppColors.border),
        rows[i],
      ],
      const SettingsFootnote(_note),
    ]);
  }

  static const _note =
      'Select a model to make it primary, reorder it, swap it or remove it. The first model handles the work; the rest step in when it hits a limit.';

  List<Widget> _cards() => [
        Padding(
          // Desktop: a quiet second line under the page subtitle, on the same edge.
          padding: kMobile
              ? EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s12)
              : EdgeInsets.only(bottom: S.s12),
          child: Text(_note,
              style: kMobile
                  ? sans(13, height: 1.5, color: AppColors.fg3)
                  : sans(12, height: 1.5, color: AppColors.fg3)),
        ),
        _routeCard('session', 'Session model', 'Active profile',
            chain: _sessionChain()),
        for (final (key, title, about) in _routeDefs)
          _routeCard(key, title, about),
      ];

  @override
  Widget build(BuildContext context) {
    if (!kMobile && _config == null) {
      return SettingsGroup(children: [
        _error == null
            ? const SettingsRow(label: 'Loading routing…')
            : SettingsFailed("Couldn't load routing",
                  error: _error, onRetry: () => _load(force: true)),
      ]);
    }
    if (!kMobile) return _deskRoutes();
    final Widget body;
    if (_config == null) {
      body = _error == null
          ? const ListSkeleton()
          : EmptyState(
              icon: 'alert-triangle',
              title: "Couldn't load routing",
              body: thrownText(_error!),
              action:
                  Btn('Retry', small: true, onTap: () => _load(force: true)),
            );
    } else {
      body = ListView(
        padding: EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, S.s40),
        children: _cards(),
      );
    }
    final scoped = CardGroupScope(child: body);
    if (widget.embedded && widget.onBack != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsHeader(
              title: 'Routing', compact: true, onBack: widget.onBack!),
          Expanded(child: scoped),
        ],
      );
    }
    return scoped;
  }
}
