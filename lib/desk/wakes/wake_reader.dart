import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../wake_models.dart';
import '../../widgets.dart';
import '../../desk_prefs.dart' show DeskPrefs;
import '../../desk_tokens.dart';
import '../desk_lines.dart';
import '../reader/reader_header.dart';
import '../reader/density.dart' show kInlineIconGap;
import '../reader/reader_markdown.dart' show readerStrong;
import 'wake_words.dart';
import 'wakes_model.dart';

/// One wake: who it wakes and when, its brief, and its limits.
class WakeReader extends StatelessWidget {
  const WakeReader({
    super.key,
    required this.model,
    required this.entry,
    this.onBack,
    this.onPrevious,
    this.onNext,
    this.actions = const [],
    this.firstAction,
    this.onMore,
    this.refused,
  });

  final WakesModel model;
  final WakeEntry entry;

  /// A change to this wake that did not go through.
  final ({String key, String text, VoidCallback retry})? refused;

  /// Set while the list is hidden: Back brings it up again.
  final VoidCallback? onBack;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  /// What the header offers, most likely first.
  final List<({String id, String label, VoidCallback onTap})> actions;
  final FocusNode? firstAction;
  final void Function(BuildContext anchor)? onMore;

  Widget _header() => ReaderHeader(
        title: onBack == null ? null : 'Wakes',
        leading: [
          if (onBack != null)
            ReaderIconButton('back',
                key: const Key('wake-back'),
                iconSize: 17,
                tooltip: 'Back to wakes',
                onTap: onBack)
          else ...[
            ReaderIconButton('chevron-up',
                key: const Key('wake-previous'),
                iconSize: 17,
                tooltip: 'Previous wake',
                onTap: onPrevious),
            ReaderIconButton('chevron-down',
                key: const Key('wake-next'),
                iconSize: 17,
                tooltip: 'Next wake',
                onTap: onNext),
          ],
        ],
        actions: [
          for (final (i, a) in actions.indexed)
            DeskAct(a.label,
                key: Key('wake-${a.id}'),
                focusNode: i == 0 ? firstAction : null,
                onTap: a.onTap),
          if (onMore case final more?)
            Builder(
              builder: (anchor) => ReaderIconButton('more-horizontal',
                  key: const Key('wake-more'),
                  tooltip: 'More',
                  onTap: () => more(anchor)),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final e = entry;
    final now = wakeClock();
    final owner = model.ownerName(e.owner);
    final plan = model.schedule(e);
    final watch = model.watch(e);
    final note = e.type != WakeType.once
        ? null
        : model.book?.once.where((w) => w.id == e.id).firstOrNull?.note;
    final brief = (watch != null
            ? watch.filter ?? 'Any change'
            : plan?.brief ?? note ?? e.detail)
        .trim();
    final status = wakeStatusLine(model, e, now);
    final running = model.running(e) != null;
    final failed = e.status == WakeStatus.failed && !running;
    final next = e.nextAt;
    final last = e.lastAt;
    final quiet = plan?.quietHours?.label ??
        (watch?.quietStart != null && watch?.quietEnd != null
            ? '${watch!.quietStart} to ${watch.quietEnd}'
            : null);
    final cap = plan?.maxRunsPerDay ?? watch?.maxWakesPerDay ?? 0;
    final limits = <(String?, String)>[
      if (quiet != null) ('Quiet hours', quiet),
      if (cap > 0) (watch != null ? 'Wakes per day' : 'Runs per day', '$cap'),
      if (plan != null) ('Report', wakeReportRule(plan.report.onlyOnChange)),
    ];
    final facts = <(String?, String)>[
      (null, owner),
      if (status != null && !failed) (null, status),
      if (next != null && (status == null || (failed && e.status.live)))
        ('Next', wakeWhenLabel(next, now)),
      if (e.type == WakeType.every && e.detail.isNotEmpty)
        ('Repeats', e.detail),
      if (watch != null) ('Checks', wakeRhythm(e, watch)),
      if (last != null && !failed) ('Last run', wakeWhenLabel(last, now)),
    ];
    return Column(
      key: const Key('wake-reader'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(),
        Expanded(
          child: SelectionArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
              child: Center(
                child: ConstrainedBox(
                  // The page's measure, so its left line is the other pages'.
                  constraints:
                      BoxConstraints(maxWidth: DeskPrefs.instance.chatMeasure),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(wakeTitle(e, owner),
                            style: readerStrong(20,
                                height: 27 / 20, spacing: -0.02 * 20)),
                      ),
                      if (refused case final no?)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Semantics(
                            liveRegion: true,
                            child: Row(children: [
                              Expanded(
                                child: Text(no.text,
                                    style:
                                        deskLineText(color: AppColors.danger)),
                              ),
                              const SizedBox(width: 10),
                              DeskAct('Retry', onTap: no.retry),
                            ]),
                          ),
                        ),
                      const SizedBox(height: 4),
                      _line(facts, key: const Key('wake-facts')),
                      const SizedBox(height: 14),
                      Container(height: 1, color: Desk.factsLine),
                      // Under the title, on the title's own line, as on the
                      // task and pull request pages.
                      Padding(
                        padding: EdgeInsets.zero,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (failed) ...[
                              const SizedBox(height: 14),
                              // Its icon starts on the title's line and
                              // the words follow it, as every row's do.
                              Row(
                                  key: const Key('wake-failed'),
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                        width: 16,
                                        height: 18,
                                        child: Center(
                                            child: AppIcon('alert-circle',
                                                size: 14,
                                                color: AppColors.danger))),
                                    const SizedBox(width: kInlineIconGap),
                                    Expanded(
                                      child: Text(status!,
                                          style: sans(13,
                                              height: 18 / 13,
                                              color: AppColors.danger)),
                                    ),
                                  ]),
                              if (e.error case final reason?)
                                Padding(
                                  padding: const EdgeInsets.only(
                                      top: 2, left: 16 + kInlineIconGap),
                                  child: Text(reason,
                                      style: sans(12.5,
                                          height: 18 / 12.5,
                                          color: Desk.time)),
                                ),
                            ],
                            if (brief.isNotEmpty) ...[
                              _head(watch == null ? 'Brief' : 'Wakes on'),
                              Text(brief,
                                  style: sans(14,
                                      height: 21 / 14, color: AppColors.fg1)),
                            ],
                            if (limits.isNotEmpty) ...[
                              _head('Limits'),
                              _line(limits),
                            ],
                          ],
                        ),
                      ),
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

/// Facts on one quiet line: a label where it helps, then its value.
Widget _line(List<(String?, String)> facts, {Key? key}) {
  final quiet = sans(12.5, height: 18 / 12.5, color: Desk.time);
  return Wrap(
    key: key,
    crossAxisAlignment: WrapCrossAlignment.center,
    runSpacing: 2,
    children: [
      for (final (i, (label, value)) in facts.indexed) ...[
        if (i > 0) Text('  \u00b7  ', style: quiet),
        if (label != null) Text('$label ', style: quiet),
        Text(value, style: sans(12.5, height: 18 / 12.5, color: AppColors.fg2)),
      ],
    ],
  );
}

Widget _head(String label) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 6),
      child: Semantics(
          header: true,
          child: Text(label, style: readerStrong(13, height: 18 / 13))),
    );

String wakeReportRule(bool onlyOnChange) =>
    onlyOnChange ? 'Only when something changed' : 'After every run';
