import 'dart:async';

import 'package:flutter/material.dart';

import '../../../error_text.dart';
import '../../../api.dart';
import '../../../desk/desk_lines.dart';
import '../../../plain_error.dart';
import '../../../platform.dart';
import '../../../theme.dart';
import '../../../widgets.dart';
import '../../shell_nav.dart';
import '../../../swr.dart';
import '../../../tap_detector.dart';
import '../../../clock.dart';

String _relative(int? epoch, {bool future = false}) {
  if (epoch == null) return '';
  final secs = (epoch - DateTime.now().millisecondsSinceEpoch ~/ 1000).abs();
  final text = secs < 60
      ? 'under a minute'
      : secs < 3600
          ? '${secs ~/ 60}m'
          : secs < 86400
              ? '${secs ~/ 3600}h ${(secs % 3600) ~/ 60}m'
              : '${secs ~/ 86400}d';
  return future ? 'in $text' : '$text ago';
}

Future<Map<String, dynamic>> loadAutonomy(DaemonClient client) async {
  final loaded = await client.leadAutonomy();
  final local = DateTime.now().timeZoneOffset.inMinutes;
  if ((loaded['utc_offset_minutes'] as num?)?.toInt() != local) {
    return client.leadSetAutonomy({});
  }
  return loaded;
}

String _offsetLabel(int? minutes) {
  final m = minutes ?? DateTime.now().timeZoneOffset.inMinutes;
  final sign = m < 0 ? '−' : '+';
  final h = m.abs() ~/ 60;
  final mm = (m.abs() % 60).toString().padLeft(2, '0');
  return 'UTC$sign$h:$mm';
}

String autonomyStatusLine(Map<String, dynamic>? autonomy) {
  if (autonomy == null) return '';
  if (autonomy['on'] != true) return 'Wakes off';
  final next = autonomy['next_round_at'] as int?;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final parts = <String>['Wakes on'];
  if (autonomy['in_quiet_hours'] == true) parts.add('quiet hours');
  if (next != null && next > now) {
    parts.add('next wake ${_relative(next, future: true)}');
  }
  return parts.join(' · ');
}

/// Header chip: shows whether Lead is autonomous and opens the panel.
class AutonomyChip extends StatefulWidget {
  final DaemonClient client;
  final void Function(Widget panel) open;
  const AutonomyChip({super.key, required this.client, required this.open});

  @override
  State<AutonomyChip> createState() => _AutonomyChipState();
}

class _AutonomyChipState extends State<AutonomyChip> {
  Map<String, dynamic>? _autonomy;
  Revalidator? _live;

  @override
  void initState() {
    super.initState();
    _load();
    _live = Revalidator(
        client: widget.client,
        on: (e) =>
            Swr.coordination(e) ||
            e['kind'] == 'config' ||
            e['session'] == 'lead',
        debounce: const Duration(seconds: 2),
        onRevalidate: ({required bool force}) => _load());
  }

  @override
  void dispose() {
    _live?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final autonomy = await loadAutonomy(widget.client);
      if (mounted) setState(() => _autonomy = autonomy);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final autonomy = _autonomy;
    if (autonomy == null) return const SizedBox.shrink();
    final on = autonomy['on'] == true;
    return Pressable(
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.open(AutonomyPanel(
            client: widget.client,
            initial: autonomy,
            onChanged: (d) => setState(() => _autonomy = d))),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: S.of(10), vertical: S.s6),
          decoration: BoxDecoration(
            color: on ? AppColors.okBg : AppColors.surface2,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                  color: on ? AppColors.ok : AppColors.fg3,
                  shape: BoxShape.circle),
            ),
            SizedBox(width: S.s6),
            Text(on ? 'Wakes on' : 'Wakes off',
                style: TS.label(on ? AppColors.ok : AppColors.fg3)),
          ]),
        ),
      ),
    );
  }
}

class AutonomyPanel extends StatefulWidget {
  final DaemonClient client;
  final Map<String, dynamic>? initial;
  final ValueChanged<Map<String, dynamic>>? onChanged;
  final bool embedded;
  final VoidCallback? onBack;
  const AutonomyPanel(
      {super.key,
      required this.client,
      this.initial,
      this.onChanged,
      this.embedded = false,
      this.onBack});

  @override
  State<AutonomyPanel> createState() => _AutonomyPanelState();
}

class _AutonomyPanelState extends State<AutonomyPanel> {
  late Map<String, dynamic> _autonomy =
      widget.initial ?? widget.client.cachedLeadAutonomy() ?? const {};

  @override
  void initState() {
    super.initState();
    if (widget.initial == null) _load();
  }

  @override
  void didUpdateWidget(covariant AutonomyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client.baseUrl != widget.client.baseUrl) {
      _autonomy = widget.initial ?? widget.client.cachedLeadAutonomy() ?? const {};
      _error = null;
      _load();
    }
  }

  /// Repeats what failed last: the load, or the change it is about.
  VoidCallback? _again;

  Future<void> _load() async {
    _again = _load;
    if (_error != null) setState(() => _error = null);
    try {
      final loaded = await loadAutonomy(widget.client);
      if (mounted) setState(() => _autonomy = loaded);
    } catch (e) {
      if (mounted) setState(() => _error = thrownText(e));
    }
  }

  String? _error;

  static const _rhythms = [
    (15, '15 min'),
    (30, '30 min'),
    (60, '1 hour'),
    (120, '2 hours')
  ];
  static const _quiet = [
    ('', 'None'),
    ('22:00-08:00', '22–08'),
    ('23:00-07:00', '23–07'),
    ('00:00-09:00', '00–09'),
  ];

  Future<void> _set(Map<String, dynamic> changes) async {
    final before = _autonomy;
    _again = () => _set(changes);
    setState(() {
      _autonomy = {..._autonomy, ...changes};
      _error = null;
    });
    try {
      final saved = await widget.client.leadSetAutonomy(changes);
      if (!mounted) return;
      setState(() => _autonomy = saved);
      widget.onChanged?.call(saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _autonomy = before;
          _error = thrownText(e);
        });
      }
    }
  }

  String get _quietKey {
    final start = _autonomy['quiet_start'] as String?;
    final end = _autonomy['quiet_end'] as String?;
    if (start == null || end == null) return '';
    return '$start-$end';
  }

  Widget _card({required List<Widget> children}) => Container(
        padding: EdgeInsets.fromLTRB(S.of(14), S.s12, S.of(14), S.s12),
        decoration: BoxDecoration(
          color: kMobile ? AppColors.surface1 : AppColors.surface2,
          borderRadius: BorderRadius.circular(R.lg),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _stat(String text) => Container(
        padding: EdgeInsets.symmetric(horizontal: S.of(9), vertical: S.s4),
        decoration: BoxDecoration(
          color: kMobile ? AppColors.surface2 : AppColors.surface3,
          borderRadius: BorderRadius.circular(R.pill),
        ),
        child: Text(text, style: sans(12, color: AppColors.fg2)),
      );

  int? get _offset => (_autonomy['utc_offset_minutes'] as num?)?.toInt();

  String _clock(int? at) {
    if (at == null) return '';
    final offset = _offset ?? DateTime.now().timeZoneOffset.inMinutes;
    final t = DateTime.fromMillisecondsSinceEpoch(at * 1000, isUtc: true)
        .add(Duration(minutes: offset));
    final n = DateTime.now().toUtc().add(Duration(minutes: offset));
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final sameDay = t.year == n.year && t.month == n.month && t.day == n.day;
    final hm = wallClock(t);
    return '${sameDay ? hm : '${days[t.weekday - 1]} $hm'} ${_offsetLabel(offset)}';
  }

  Widget _wakeRow(Map w) {
    final at = (w['due_at'] as num?)?.toInt();
    final general = w['next_wake'] == true;
    final meta = [
      _relative(at, future: true),
      _clock(at),
      if (general) 'Next check-in',
    ].where((p) => p.isNotEmpty).join(' · ');
    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.of(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${w['note'] ?? ''}',
            style: sans(13, height: 1.45, color: AppColors.fg1)),
        SizedBox(height: S.s4),
        Text(meta, style: sans(12, tabular: true, color: AppColors.fg3)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabRoot =
        !kMobile && !widget.embedded && ShellPanelRoot.isRoot(context);
    final on = _autonomy['on'] == true;
    final known = kMobile || _autonomy.containsKey('on');
    final wakes = ((_autonomy['wakes'] ?? _autonomy['followups']) as List? ?? const [])
        .cast<Map>();
    final lastAt = _autonomy['last_round_at'] as int?;
    final summary = _autonomy['last_round_summary'] as String?;
    final held = (_autonomy['held_pings'] as num?)?.toInt() ?? 0;
    final rhythm = (_autonomy['round_minutes'] as num?)?.toInt() ?? 30;
    final quietKey = _quietKey;
    final quietItems = [
      ..._quiet,
      if (!_quiet.any((q) => q.$1 == quietKey))
        (quietKey, quietKey.replaceAll('-', '–')),
    ];
    final children = <Widget>[
      if (!widget.embedded && !tabRoot) ...[
        Text('Automated wakes', style: TS.sectionTitle()),
        SizedBox(height: S.s6),
      ],
      if (!kMobile && known && _error != null)
        Semantics(
          liveRegion: true,
          child: DeskLineNote(_error!,
              action: DeskAct('Retry', onTap: _again)),
        ),
      if (!kMobile) ...[
        Text(
            'With automated wakes on, Lead is woken on a schedule while you are away, like a chief of staff checking in: it looks at running work, verifies results, retries and re-routes, answers workers when it can, and pings your phone only for decisions, finished work and problems.',
            style: TS.meta().copyWith(height: 1.45)),
        SizedBox(height: S.s16),
      ],
      // Nothing is on or off until the setting has been read.
      if (!known && _error == null)
        const DeskLate(child: DeskLineLoading('Loading automated wakes')),
      if (!known && _error != null)
        DeskLineNote("Couldn't load automated wakes",
            action: DeskAct('Retry', onTap: _load)),
      if (known) ...[
        AppToggle(
          flat: kMobile,
          on: on,
          onChanged: (v) => _set({'on': v}),
          label: on ? 'Wakes on' : 'Wakes off',
          sub: on
              ? () {
                  final detail = autonomyStatusLine(_autonomy)
                      .replaceFirst(RegExp(r'^Wakes on( · )?'), '');
                  return detail.isEmpty
                      ? 'Checks in on running work while you are away'
                      : detail;
                }()
              : 'Lead only acts when you message it',
        ),
        SizedBox(height: S.s20),
        Text('Wake every', style: TS.label(AppColors.fg2)),
        SizedBox(height: S.s8),
        Pills<int>(
          items: _rhythms,
          selected: rhythm,
          onSelect: (v) => _set({'round_minutes': v}),
        ),
        if (!kMobile) ...[
          SizedBox(height: S.s6),
          Text(
              'Reports and worker questions wake it at once. A timed wake only runs when something changed, so quiet hours cost nothing.',
              style: TS.meta().copyWith(height: 1.4)),
        ],
        SizedBox(height: S.s20),
        Text('Quiet hours · ${_offsetLabel(_offset)}',
            style: TS.label(AppColors.fg2)),
        SizedBox(height: S.s8),
        Pills<String>(
          items: quietItems,
          selected: quietKey,
          onSelect: (v) {
            final parts = v.split('-');
            _set({
              'quiet_start': parts.length == 2 ? parts[0] : '',
              'quiet_end': parts.length == 2 ? parts[1] : '',
            });
          },
        ),
        if (!kMobile || held > 0) ...[
          SizedBox(height: S.s6),
          Text(
              held > 0
                  ? '$held ping${held == 1 ? '' : 's'} held until quiet hours end.'
                  : 'Non-urgent pings wait until quiet hours end; urgent ones come through.',
              style: TS.meta().copyWith(height: 1.4)),
        ],
        if (lastAt != null) ...[
          SizedBox(height: S.of(22)),
          _card(children: [
            Row(children: [
              AppIcon('activity', size: 13, color: AppColors.fg3),
              SizedBox(width: S.s6),
              Text('Last wake', style: TS.label(AppColors.fg2)),
              const Spacer(),
              Text(_relative(lastAt), style: sans(12, color: AppColors.fg3)),
            ]),
            if (summary != null && summary.trim().isNotEmpty) ...[
              SizedBox(height: S.of(10)),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final part in summary.split(' · '))
                  if (part.trim().isNotEmpty) _stat(part.trim()),
              ]),
            ],
          ]),
        ],
        if (wakes.isNotEmpty) ...[
          SizedBox(height: S.s12),
          _card(children: [
            Row(children: [
              AppIcon('clock', size: 13, color: AppColors.fg3),
              SizedBox(width: S.s6),
              Text('Wake-ups it set', style: TS.label(AppColors.fg2)),
              const Spacer(),
              Text('${wakes.length}', style: sans(12, color: AppColors.fg3)),
            ]),
            SizedBox(height: S.s4),
            for (var i = 0; i < wakes.length; i++) ...[
              if (i > 0) Divider(height: 1, color: AppColors.border),
              _wakeRow(wakes[i]),
            ],
          ]),
        ],
      ],
      if (_error != null && kMobile) ...[
        SizedBox(height: S.s16),
        ErrorText(_error!, style: TS.meta().copyWith(color: AppColors.danger)),
      ],
    ];
    if (tabRoot) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DeskTabHeader(
              title: 'Automated wakes',
              subtitle: 'Lead checks in on running work while you are away'),
          Expanded(
            child: ListView(
              padding:
                  EdgeInsets.fromLTRB(S.s24, S.s4, S.s24, S.s40),
              children: children,
            ),
          ),
        ],
      );
    }
    if (widget.embedded && widget.onBack != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NavBackRow(title: 'Automated wakes', onBack: widget.onBack!),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(S.s20, S.s8, S.s20, S.s40),
              children: children,
            ),
          ),
        ],
      );
    }
    if (widget.embedded) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: S.s8, vertical: S.s4),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
    }
    return ListView(
        padding: EdgeInsets.fromLTRB(S.s20, S.s16, S.s20, S.s32), children: children);
  }
}
