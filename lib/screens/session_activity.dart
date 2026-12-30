import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../chat/model/session_view.dart';
import '../chat/model/transcript_item.dart';
import '../desk/reader/work_log.dart';
import '../platform.dart';
import '../theme.dart';
import '../transcript.dart';
import '../widgets.dart';
import 'processes.dart';

/// Desktop right-pane Activity: tool steps first, then background jobs.
class SessionActivityPanel extends StatefulWidget {
  const SessionActivityPanel({
    super.key,
    required this.client,
    required this.sessionId,
    required this.view,
    required this.onClose,
    this.onOpenFile,
    this.showBackground = true,
  });

  final DaemonClient client;
  final String sessionId;

  /// The session's classified transcript: its live run and finished runs.
  final ValueListenable<SessionView> view;
  final VoidCallback onClose;
  final void Function(String path)? onOpenFile;

  /// Off in render tests, where there is no daemon to list jobs from.
  final bool showBackground;

  @override
  State<SessionActivityPanel> createState() => _SessionActivityPanelState();
}

const _runCap = 30;

class _SessionActivityPanelState extends State<SessionActivityPanel> {
  bool _all = false;

  Widget _label(String t) => Padding(
        padding: EdgeInsets.only(bottom: S.s8),
        child: Text(t,
            style: sans(11.5, weight: FontWeight.w500, color: AppColors.fg3)),
      );

  // Desktop: each run is the chat's own line, which opens its steps in the
  // glass panel; no list of rows. The phone keeps its rows.
  Widget _log(ToolRunItem run) => WorkLogScope(
        onOpenFile: widget.onOpenFile,
        child: !kMobile
            ? ActivityFold(
                rows: [
                  for (final e in run.entries)
                    if (e is StepEntry)
                      DenseToolRow(e.step, key: ValueKey(e.key)),
                ],
                running: run.live,
                stopped: run.stopped,
                took: run.took,
                open: false,
                onTap: () {})
            : WorkLog(
          rows: [
            for (final e in run.entries)
              if (e is StepEntry) DenseToolRow(e.step, key: ValueKey(e.key)),
          ],
          live: run.live,
          stopped: run.stopped,
        ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final tabRoot = !kMobile && ShellPanelRoot.isRoot(context);
    final gutter = tabRoot ? 24.0 : S.s16;
    return ColoredBox(
      color: AppColors.surface1,
      child: SafeArea(
        bottom: false,
        child: Column(children: [
          if (tabRoot)
            const DeskTabHeader(title: 'Activity')
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              child: Row(children: [
                Text('Activity',
                    style: sans(kMobile ? 20 : 16,
                        weight: FontWeight.w500, color: AppColors.fg1)),
                const Spacer(),
                IconBtn('x',
                    size: 28,
                    iconSize: 14,
                    tooltip: 'Close',
                    onTap: widget.onClose),
              ]),
            ),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.view,
              builder: (context, _) {
                final live = widget.view.value.liveRun;
                final all = widget.view.value.finishedRuns;
                final shown = _all || all.length <= _runCap
                    ? all
                    : all.sublist(all.length - _runCap);
                return ListView(
                  padding: EdgeInsets.fromLTRB(gutter, S.s16, gutter, S.s16),
                  children: [
                    if (live != null) ...[
                      _label('Now'),
                      _log(live),
                      SizedBox(height: S.s20),
                    ],
                    _label('This session'),
                    if (all.isEmpty)
                      Text('No tool steps yet',
                          style: sans(13, color: AppColors.fg3))
                    else ...[
                      for (final r in shown.reversed)
                        Padding(
                          key: ValueKey(r.key),
                          padding: EdgeInsets.only(bottom: S.s16),
                          child: _log(r),
                        ),
                      if (!_all && all.length > _runCap)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => setState(() => _all = true),
                            child: Text('Show older (${all.length - _runCap})',
                                style: sans(12.5, color: AppColors.fg3)),
                          ),
                        ),
                    ],
                    if (widget.showBackground) ...[
                      SizedBox(height: S.s20),
                      _label('Background'),
                      ProcessesScreen(
                          client: widget.client,
                          sessionId: widget.sessionId,
                          embedded: true),
                    ],
                  ],
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
