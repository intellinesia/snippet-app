import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme.dart';
import '../../wake_models.dart';
import '../desk_lines.dart';
import '../reader/reader_header.dart';
import 'wake_words.dart';
import 'wakes_model.dart';

/// A wake's recent runs, or only what it reported.
class WakeHistory extends StatefulWidget {
  const WakeHistory({
    super.key,
    required this.model,
    required this.entry,
    required this.reports,
    required this.onBack,
    required this.onOpen,
  });
  final WakesModel model;
  final WakeEntry entry;
  final bool reports;
  final VoidCallback onBack;

  /// Opens a run's session.
  final void Function(String session) onOpen;

  @override
  State<WakeHistory> createState() => _WakeHistoryState();
}

class _WakeHistoryState extends State<WakeHistory> {
  /// Null until the first answer.
  List<WakeRun>? _runs;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    final e = widget.entry;
    final job = widget.model.schedule(e)?.jobId ?? e.id;
    try {
      final all =
          await widget.model.client.wakeRuns(owner: e.owner, limit: 100);
      if (!mounted) return;
      setState(() => _runs = [
            for (final r in all)
              if (r.jobId == job && (!widget.reports || r.reportedTo != null)) r
          ]);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  static bool _bad(WakeRun r) => r.status == 'failed' || r.status == 'error';

  static String _word(WakeRun r) => switch (r.status) {
        'failed' || 'error' => 'Failed',
        'skipped' => 'Skipped',
        'running' || 'started' || 'fired' when r.finishedAt == null =>
          'Started',
        _ => 'Finished',
      };

  Widget _run(WakeRun r, DateTime now) {
    final said = (r.summary ?? '').trim();
    final word = _word(r);
    return DeskLinkLine(
      key: ValueKey('wake-run-${r.id}'),
      side: 0,
      icon: _bad(r) ? 'alert-circle' : 'history',
      title: said.isEmpty
          ? word
          : word == 'Failed' || word == 'Skipped'
              ? '$word: $said'
              : said,
      detail: wakeWhenLabel(r.firedAt, now),
      maxLines: 2,
      color: _bad(r) ? AppColors.danger : null,
      chevron: r.sessionId.isNotEmpty,
      onTap: r.sessionId.isEmpty ? null : () => widget.onOpen(r.sessionId),
    );
  }

  Widget _report(WakeRun r, DateTime now) {
    final to = WakeReport.labelFor(r.reportedTo!);
    final known = to != r.reportedTo;
    final said = (r.summary ?? '').trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DeskFactLabel(
            '${wakeWhenLabel(r.firedAt, now)}${known ? ', to $to' : ''}'),
        SelectableText(said.isEmpty ? _word(r) : said,
            style: sans(14, height: 21 / 14, color: AppColors.fg1)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final runs = _runs;
    final now = wakeClock();
    final what = widget.reports ? 'reports' : 'runs';
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onBack
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReaderHeader(
            leading: [
              ReaderIconButton('back',
                  key: const Key('wake-history-back'),
                  iconSize: 17,
                  tooltip: 'Back to the wake',
                  onTap: widget.onBack),
            ],
            title: widget.reports ? 'Reports' : 'Recent runs',
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 724),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_failed)
                        DeskLineNote("Couldn't load $what",
                            action:
                                DeskAct('Retry', autofocus: true, onTap: _load))
                      else if (runs == null)
                        DeskLate(child: DeskLineLoading('Loading $what'))
                      else if (runs.isEmpty)
                        DeskLineNote('No recent $what.')
                      else
                        for (final r in runs)
                          widget.reports ? _report(r, now) : _run(r, now),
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
}
