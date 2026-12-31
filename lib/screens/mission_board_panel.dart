import 'dart:async';

import 'package:flutter/material.dart';
import '../platform.dart';

import '../api.dart';
import '../desk/desk_lines.dart' show DeskAct, DeskLineNote;
import '../desk/panels/panel_parts.dart';
import '../desk/panels/record_entry.dart';
import '../desk/reader/reader_header.dart' show ReaderIconButton;
import '../models.dart';
import '../task_reason.dart';
import '../theme.dart';
import '../widgets.dart';
import '../swr.dart';

import 'shell_models.dart' show RightTab;
import 'tasks/task_common.dart' show TaskEmptyNote;
import '../tap_detector.dart';
import '../clock.dart';
import '../fill_decoration.dart';

class MissionBoardPanel extends StatefulWidget {
  const MissionBoardPanel({
    super.key,
    required this.client,
    required this.onOpenSession,
    this.readouts = const [],
    this.activeReadout,
    this.readoutBody,
    this.onSelectReadout,
    this.onCloseReadout,
    this.onClearReadout,
    this.onExpandReadout,
  });

  final DaemonClient client;
  final void Function(String sessionId, String title) onOpenSession;
  final List<RightTab> readouts;
  final String? activeReadout;
  final Widget Function(RightTab readout)? readoutBody;
  final ValueChanged<RightTab>? onSelectReadout;
  final ValueChanged<RightTab>? onCloseReadout;
  final VoidCallback? onClearReadout;
  final ValueChanged<RightTab>? onExpandReadout;

  @override
  State<MissionBoardPanel> createState() => _MissionBoardPanelState();
}

class _MissionBoardPanelState extends State<MissionBoardPanel> {
  List<LeadTask> _tasks = const [];
  List<RecurringJob> _jobs = const [];
  bool _loaded = false;

  /// Part of the last load failed, so an empty board proves nothing.
  bool _failed = false;
  Revalidator? _live;
  _BoardFilter _filter = _BoardFilter.active;

  @override
  void initState() {
    super.initState();
    _load();
    _bindLive();
  }

  @override
  void didUpdateWidget(MissionBoardPanel old) {
    super.didUpdateWidget(old);
    if (old.client != widget.client) {
      _bindLive();
      _load();
    }
  }

  void _bindLive() {
    _live?.dispose();
    _live = Revalidator(
        client: widget.client,
        on: (e) => Swr.coordination(e) || e['kind'] == 'recurring',
        debounce: const Duration(seconds: 1),
        onRevalidate: ({required bool force}) => _load());
  }

  @override
  void dispose() {
    _live?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final o = await widget.client.leadOverview();
      List<RecurringJob>? jobs;
      try {
        jobs = await widget.client.recurringJobs();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _tasks = o.recentTasks.where((t) => !t.archived).toList();
        _failed = jobs == null;
        if (jobs != null || kMobile) {
          _jobs = [
            for (final j in jobs ?? const <RecurringJob>[])
              if (j.enabled && j.nextRunAt > 0) j
          ]..sort((a, b) => a.nextRunAt.compareTo(b.nextRunAt));
        }
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = _failed = true);
    }
  }

  String _at(int secs) {
    final t = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
    final now = DateTime.now();
    final hm = wallClock(t);
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return hm;
    }
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return t.difference(now).inDays < 6
        ? days[t.weekday - 1]
        : '${t.day}/${t.month}';
  }

  Widget _label(String text) => !kMobile
      ? Padding(
          padding: const EdgeInsets.symmetric(horizontal: kPanelRowSide),
          child: DeskPanelLabel(text))
      : Padding(
          padding: EdgeInsets.fromLTRB(S.s12, S.s16, S.s12, S.s8),
          child: Text(text, style: sans(12.5, color: AppColors.fg3)),
        );

  TaskNote _note(LeadTask t) {
    final titles = {for (final x in _tasks) x.id: x.title};
    return taskNote(
      status: t.status,
      statusReason: t.statusReason,
      waitingOn: t.waitingOn,
      currentStep: t.currentStep,
      supersededBy: t.supersededBy,
      titleOf: (id) => titles[id],
    );
  }

  (String, Color, Color) _pill(LeadTask t) => switch (t.status) {
        'in_review' => ('In review', AppColors.accent, AppColors.accentBg),
        'blocked' => ('Blocked', AppColors.danger, AppColors.dangerBg),
        'done' => ('Done', AppColors.ok, AppColors.okBg),
        _ => ('Working', AppColors.busy, AppColors.busyBg),
      };

  String _when(LeadTask t) {
    if (t.status == 'done' || t.status == 'in_review') return _at(t.updatedAt);
    final m = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(t.updatedAt * 1000))
        .inMinutes;
    if (m < 1) return 'now';
    return m < 60 ? '$m min' : _at(t.updatedAt);
  }

  Widget _taskCard(LeadTask t) {
    final sid = t.sessionId;
    final open = sid == null ? null : () => widget.onOpenSession(sid, t.title);
    final review = t.status == 'in_review';
    final (label, fg, bg) = _pill(t);
    final note = _note(t).line;
    if (!kMobile) {
      return Padding(
        key: ValueKey('board-card-${t.id}'),
        padding: const EdgeInsets.symmetric(horizontal: kPanelRowSide),
        child: DeskRecordEntry(
            kind: label,
            tag: t.id,
            time: _when(t),
            title: t.title.isEmpty ? '(untitled)' : t.title,
            text: note ?? '',
            onTap: open),
      );
    }
    final radius = BorderRadius.circular(R.of(20));
    return Padding(
      key: ValueKey('board-card-${t.id}'),
      padding: EdgeInsets.fromLTRB(S.s12, 0, S.s12, S.s8),
      child: Material(
        color: AppColors.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side:
              BorderSide(color: review ? AppColors.border2 : AppColors.border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: open,
          child: Padding(
            padding:
                EdgeInsets.fromLTRB(S.of(15), S.of(13), S.of(15), S.of(13)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Container(
                    padding:
                        EdgeInsets.symmetric(horizontal: S.s6, vertical: S.s2),
                    decoration: BoxDecoration(
                      color: AppColors.surface3,
                      borderRadius: BorderRadius.circular(R.of(6)),
                    ),
                    child: Text(t.id, style: mono(11, color: AppColors.fg3)),
                  ),
                  SizedBox(width: S.s8),
                  Container(
                    padding:
                        EdgeInsets.symmetric(horizontal: S.s8, vertical: S.s2),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(R.of(8)),
                    ),
                    child: Text(label,
                        style: sans(12, weight: W.label, color: fg)),
                  ),
                  const Spacer(),
                  Text(_when(t),
                      style: sans(12, color: AppColors.fg3, tabular: true)),
                ]),
                SizedBox(height: S.s6),
                Text(t.title.isEmpty ? '(untitled)' : t.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sans(15,
                        weight: W.label,
                        height: 20 / 15,
                        color: AppColors.fg1)),
                SizedBox(height: S.s6),
                Row(children: [
                  Expanded(
                    child: Text(note ?? '',
                        key: ValueKey('note-${t.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12,
                            color: t.status == 'blocked'
                                ? AppColors.danger
                                : AppColors.fg3)),
                  ),
                  if (open != null) ...[
                    SizedBox(width: S.s8),
                    _cardButton(
                        review
                            ? 'Review'
                            : t.status == 'done'
                                ? 'Read'
                                : 'Open',
                        primary: review,
                        onTap: open),
                  ],
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _cardButton(String text,
          {required bool primary, required VoidCallback onTap}) =>
      Material(
        color: primary ? AppColors.accentFill : AppColors.surface3,
        borderRadius: BorderRadius.circular(R.of(10)),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.of(10)),
          onTap: onTap,
          child: Container(
            height: 30,
            padding: EdgeInsets.symmetric(horizontal: S.of(11)),
            alignment: Alignment.center,
            child: Text(text,
                style: sans(12,
                    weight: W.label,
                    color: primary ? AppColors.accentFg : AppColors.fg1)),
          ),
        ),
      );

  Widget _deskFilters() => Padding(
        padding: const EdgeInsets.fromLTRB(kPanelRowSide, 6, kPanelRowSide, 0),
        child: Wrap(spacing: 2, runSpacing: 2, children: [
          for (final f in _BoardFilter.values)
            DeskPanelFilter(
                key: ValueKey('board-filter-${f.name}'),
                label: f.label,
                selected: _filter == f,
                onTap: () => setState(() => _filter = f)),
        ]),
      );

  Widget _filterBar() => Padding(
        padding: EdgeInsets.fromLTRB(S.s12, S.s4, S.s12, S.s4),
        child: Container(
          padding: EdgeInsets.all(S.s4),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.of(16)),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(children: [
            for (final f in _BoardFilter.values)
              Expanded(
                child: TapDetector(
                  key: ValueKey('board-filter-${f.name}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _filter = f),
                  child: AnimatedContainer(
                    duration: Motion.quick,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: FillDecoration(
                      color: _filter == f
                          ? AppColors.surface3
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(R.of(12)),
                    ),
                    child: Text(f.label,
                        style: sans(13,
                            weight: _filter == f ? W.label : W.body,
                            color:
                                _filter == f ? AppColors.fg1 : AppColors.fg3)),
                  ),
                ),
              ),
          ]),
        ),
      );

  int get _activeCount => _tasks
      .where((t) =>
          t.status == 'in_progress' ||
          t.status == 'in_review' ||
          t.status == 'blocked')
      .length;

  RightTab? get _readout =>
      widget.readouts.where((r) => r.key == widget.activeReadout).firstOrNull;

  Widget _seg(String text, bool on, VoidCallback onTap,
      {VoidCallback? onClose}) {
    return Padding(
      padding: EdgeInsets.only(right: S.s2),
      child: Material(
        color: on ? PaneRow.plate : Colors.transparent,
        borderRadius: BorderRadius.circular(PaneRow.radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(PaneRow.radius),
          onTap: onTap,
          child: Container(
            height: PaneRow.pill,
            alignment: Alignment.center,
            padding: EdgeInsets.fromLTRB(
                S.of(10), 0, onClose != null ? S.s6 : S.of(10), 0),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(text,
                  style: sans(PaneRow.label,
                      color: on ? PaneRow.labelOn : PaneRow.labelOff)),
              if (onClose != null) ...[
                SizedBox(width: S.of(5)),
                TapDetector(
                  onTap: onClose,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: EdgeInsets.all(S.s2),
                    child: AppIcon('x', size: 11, color: AppColors.fg3),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _deskHeader() {
    final reading = _readout;
    return PanelTitleBar(
      title: 'Task board',
      tabs: [
        DeskPanelTab(
            label: 'Board',
            selected: reading == null,
            onTap: widget.onClearReadout),
        for (final r in widget.readouts)
          DeskPanelTab(
              label: r.label,
              selected: r.key == widget.activeReadout,
              onTap: () => widget.onSelectReadout?.call(r),
              onClose: () => widget.onCloseReadout?.call(r)),
      ],
      actions: [
        if (reading != null && widget.onExpandReadout != null)
          ReaderIconButton('maximize-2',
              tooltip: 'Open in main view',
              onTap: () => widget.onExpandReadout!(reading))
        else if (_activeCount > 0)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text('$_activeCount active', style: panelNote()),
          ),
      ],
    );
  }

  Widget _headerBar() {
    if (!kMobile) return _deskHeader();
    if (widget.readouts.isEmpty) {
      return Container(
        height: PaneRow.height,
        padding: EdgeInsets.symmetric(horizontal: S.s12),
        alignment: Alignment.centerLeft,
        child: Row(children: [
          Text('Task board',
              style: sans(12.5, weight: W.label, color: PaneRow.labelOn)),
          const Spacer(),
          if (_activeCount > 0)
            Text('$_activeCount active', style: sans(12, color: AppColors.fg3)),
        ]),
      );
    }
    final reading = _readout;
    return Container(
      height: PaneRow.height,
      padding: EdgeInsets.fromLTRB(S.of(10), S.s2, S.s8, S.s2),
      child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              _seg('Board', reading == null,
                  () => widget.onClearReadout?.call()),
              for (final r in widget.readouts)
                _seg(r.label, r.key == widget.activeReadout,
                    () => widget.onSelectReadout?.call(r),
                    onClose: () => widget.onCloseReadout?.call(r)),
            ]),
          ),
        ),
        if (reading != null && widget.onExpandReadout != null)
          IconBtn('maximize-2',
              size: 28,
              iconSize: 13,
              tooltip: 'Open in main view',
              onTap: () => widget.onExpandReadout!(reading)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reading = _readout;
    if (reading != null && widget.readoutBody != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _headerBar(),
          Expanded(
            child: widget.readoutBody!(reading),
          ),
        ],
      );
    }
    final now = DateTime.now();
    bool today(int s) {
      final t = DateTime.fromMillisecondsSinceEpoch(s * 1000);
      return t.year == now.year && t.month == now.month && t.day == now.day;
    }

    final review = _tasks.where((t) => t.status == 'in_review').toList();
    final flight = _tasks
        .where((t) => t.status == 'in_progress' || t.status == 'blocked')
        .toList();
    final done = _tasks
        .where((t) =>
            t.status == 'done' &&
            (_filter == _BoardFilter.done || today(t.updatedAt)))
        .toList();
    final showReview = _filter != _BoardFilter.done;
    final showFlight = _filter == _BoardFilter.active;
    final showDone = _filter != _BoardFilter.review;
    final doing = [...review, ...flight];
    return ColoredBox(
      color: Colors.transparent,
      child: !_loaded
          ? const DeskListSkeleton(faces: false)
          : ListView(
              padding: EdgeInsets.only(bottom: S.s24),
              children: [
                _headerBar(),
                if (_failed && !kMobile)
                  DeskLineNote("Couldn't load all of the task board",
                      action: DeskAct('Retry', onTap: _load))
                else if (doing.isEmpty && _jobs.isEmpty && done.isEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(24, 72, 24, 0),
                    child: TaskEmptyNote(
                      title: 'All quiet',
                      mood: EmptyMood.done,
                      body:
                          'Work your agents pick up, wakes that ran and what finished today land here.',
                    ),
                  ),
                if (_tasks.isNotEmpty) kMobile ? _filterBar() : _deskFilters(),
                if (showReview && review.isNotEmpty) ...[
                  _label('Needs review'),
                  for (final t in review) _taskCard(t),
                ],
                if (showFlight && flight.isNotEmpty) ...[
                  _label('In flight'),
                  for (final t in flight) _taskCard(t),
                ],
                if (_filter != _BoardFilter.active &&
                    (showReview ? review.isEmpty : done.isEmpty))
                  Padding(
                    padding: EdgeInsets.fromLTRB(S.s12, S.s24, S.s12, 0),
                    child: Text(
                        showReview
                            ? 'Nothing waiting for review.'
                            : 'Nothing finished yet.',
                        textAlign: TextAlign.center,
                        style: sans(13, color: AppColors.fg3)),
                  ),
                if (showFlight && _jobs.isNotEmpty) ...[
                  _label('Up next'),
                  if (!kMobile)
                    for (final j in _jobs.take(6))
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: kPanelRowSide),
                        child: DeskPanelRow(
                            icon: 'wakes',
                            label: j.title,
                            value: _at(j.nextRunAt)),
                      )
                  else
                    for (final j in _jobs.take(6))
                      Padding(
                        padding: EdgeInsets.fromLTRB(S.s12, S.s6, S.s12, S.s6),
                        child: Row(children: [
                          SizedBox(
                            width: 48,
                            child: Text(_at(j.nextRunAt),
                                style: mono(11, color: AppColors.fg3)),
                          ),
                          Expanded(
                            child: Text(j.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sans(13, color: AppColors.fg2)),
                          ),
                        ]),
                      ),
                ],
                if (showDone && done.isNotEmpty) ...[
                  _label(_filter == _BoardFilter.done ? 'Done' : 'Done today'),
                  for (final t
                      in done.take(_filter == _BoardFilter.done ? 30 : 8))
                    _taskCard(t),
                ],
              ],
            ),
    );
  }
}

enum _BoardFilter {
  active('Active'),
  review('Needs review'),
  done('Done');

  const _BoardFilter(this.label);
  final String label;
}
