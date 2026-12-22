import 'package:flutter/material.dart';

import '../../clock.dart';
import '../../desk_tokens.dart';
import '../../models.dart' show AgentWatch;
import '../../theme.dart';
import '../../wake_models.dart';
import '../../widgets.dart';
import '../desk_button.dart';
import '../reader/reader_header.dart';
import '../reader/reader_markdown.dart';
import '../reader/session_report.dart' show ReaderFact, ReaderFacts;
import 'wakes_list.dart' show WakeFace;
import 'wakes_model.dart';

/// "Today, 21:00", "Thu, 09:00", "12 Dec, 09:00".
String wakeWhenLabel(int at, DateTime now) {
  final text = wakeTime(at, now);
  final time = wallClock(DateTime.fromMillisecondsSinceEpoch(at * 1000));
  final day = text.substring(0, text.length - time.length - 1);
  return '${day[0].toUpperCase()}${day.substring(1)}, $time';
}

/// One wake: who it wakes and when, its brief, and its limits.
class WakeReader extends StatelessWidget {
  const WakeReader({
    super.key,
    required this.model,
    required this.entry,
    this.onPrevious,
    this.onNext,
    this.onToggle,
    this.onEdit,
    this.onMore,
  });

  final WakesModel model;
  final WakeEntry entry;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onToggle;
  final VoidCallback? onEdit;
  final void Function(BuildContext anchor)? onMore;

  Widget _header() => ReaderHeader(
        leading: [
          ReaderIconButton('chevron-up',
              key: const Key('wake-previous'),
              tooltip: 'Previous wake',
              onTap: onPrevious),
          ReaderIconButton('chevron-down',
              key: const Key('wake-next'), tooltip: 'Next wake', onTap: onNext),
        ],
        actions: [
          if (onToggle != null)
            DeskButton(entry.enabled ? 'Pause' : 'Resume',
                key: const Key('wake-toggle'), onTap: onToggle),
          if (onEdit != null)
            DeskButton('Edit',
                key: const Key('wake-edit'), primary: true, onTap: onEdit),
          if (onMore case final more?)
            Builder(
              builder: (anchor) => ReaderIconButton('more',
                  key: const Key('wake-more'),
                  tooltip: 'More',
                  onTap: () => more(anchor)),
            ),
        ],
      );

  Widget _section(String text) => Semantics(
        header: true,
        child: Text(text, style: readerStrong(14.5, height: 20 / 14.5)),
      );

  Widget _limit(String label, String? note, String value, {bool last = false}) {
    final strong =
        sans(14.5, height: 22 / 14.5, weight: W.label, color: AppColors.fg1);
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
          border: last
              ? null
              : Border(bottom: BorderSide(color: AppColors.border))),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: strong),
              if (note != null)
                Text(note,
                    style: sans(13.5, height: 18 / 13.5, color: AppColors.fg3)),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Flexible(child: Text(value, textAlign: TextAlign.end, style: strong)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final e = entry;
    final now = wakeClock();
    final owner = model.ownerName(e.owner);
    final plan = model.schedule(e);
    final AgentWatch? watch = e.type != WakeType.watch
        ? null
        : model.book?.watches.where((w) => w.id == e.id).firstOrNull;
    final note = e.type != WakeType.once
        ? null
        : model.book?.once.where((w) => w.id == e.id).firstOrNull?.note;
    final brief = (plan?.brief ?? note ?? e.detail).trim();
    final next = e.nextAt;
    final last = e.lastAt;
    final facts = [
      if (next != null)
        (e.status.live ? 'Next' : 'Was set for', wakeWhenLabel(next, now)),
      if (e.type != WakeType.once && e.detail.isNotEmpty)
        (
          e.type == WakeType.watch ? 'Checks' : 'Repeats',
          watch?.mode == 'stream'
              ? 'All the time'
              : watch != null
                  ? 'Every ${watch.intervalMinutes} min'
                  : e.detail
        ),
      if (last != null) ('Last run', wakeWhenLabel(last, now)),
    ];
    final quiet = plan?.quietHours?.label ??
        (watch?.quietStart != null && watch?.quietEnd != null
            ? '${watch!.quietStart} to ${watch.quietEnd}'
            : null);
    final cap = plan?.maxRunsPerDay ?? watch?.maxWakesPerDay ?? 0;
    final limits = [
      if (quiet != null) ('Quiet hours', 'No wakes between these times', quiet),
      if (cap > 0)
        (watch != null ? 'Wakes per day' : 'Runs per day', null, '$cap'),
      if (plan != null)
        (
          'Only when something changed',
          null,
          plan.report.onlyOnChange ? 'On' : 'Off'
        ),
    ];
    return Column(
      key: const Key('wake-reader'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(),
        Expanded(
          child: SelectionArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 48, 24, 48),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 704),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        WakeFace(e, size: 28),
                        const SizedBox(width: 10),
                        Flexible(
                            child: Text(owner,
                                style: readerStrong(14, height: 20 / 14))),
                        const SizedBox(width: 10),
                        Text(e.status.label,
                            style: sans(13,
                                height: 18 / 13,
                                color: e.status == WakeStatus.failed
                                    ? AppColors.danger
                                    : Desk.time)),
                      ]),
                      const SizedBox(height: 12),
                      Semantics(
                        header: true,
                        child: Text(wakeTitle(e, owner),
                            style: readerStrong(28,
                                height: 35 / 28, spacing: -0.028 * 28)),
                      ),
                      if (e.error case final reason?) ...[
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: AppIcon('alert-triangle',
                                  size: 15, color: AppColors.danger),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                                child: Text(reason,
                                    style: sans(14,
                                        height: 21 / 14,
                                        color: AppColors.danger))),
                          ],
                        ),
                      ],
                      const SizedBox(height: 21),
                      if (facts.isNotEmpty) ...[
                        ReaderFacts([
                          for (final (label, value) in facts)
                            ReaderFact(label,
                                child: Text(value,
                                    style: sans(14.5,
                                        height: 21 / 14.5,
                                        weight: W.label,
                                        color: AppColors.fg1))),
                        ]),
                        const SizedBox(height: 24),
                      ],
                      if (brief.isNotEmpty) ...[
                        _section(watch == null ? 'Brief' : 'Wakes on'),
                        const SizedBox(height: 9),
                        Text(
                            watch == null
                                ? brief
                                : (watch.filter ?? 'Any change'),
                            style: readerBody()),
                      ],
                      if (limits.isNotEmpty) ...[
                        const SizedBox(height: 27),
                        _section('Limits'),
                        for (final (i, (label, about, value)) in limits.indexed)
                          _limit(label, about, value,
                              last: i == limits.length - 1),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
