import 'package:flutter/foundation.dart';
import 'desk/work_mark.dart' show WorkMark;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'media_views.dart';
import 'platform.dart';
import 'theme.dart';
import 'tool_activity.dart';
import 'tool_views.dart';
import 'widgets.dart';
import 'tap_detector.dart';

/// One batch of consecutive tool calls, as the sheet shows it.
class ToolBatch {
  final List<ToolStep> steps;
  final bool running;
  const ToolBatch(this.steps, {this.running = false});
}

/// The sheet's content: the list of calls, and one call's full detail pushed on
/// top of it with a horizontal slide.
class ToolBatchView extends StatefulWidget {
  final ValueListenable<ToolBatch> batch;
  final VoidCallback onClose;
  final ScrollController? scroll;
  final int? initialStep;

  /// Shown in the desktop side pane, whose tab strip already closes it.
  final bool docked;
  const ToolBatchView({
    super.key,
    required this.batch,
    required this.onClose,
    this.scroll,
    this.initialStep,
    this.docked = false,
  });

  @override
  State<ToolBatchView> createState() => _ToolBatchViewState();
}

class _ToolBatchViewState extends State<ToolBatchView> {
  int? _open;
  bool _forward = true;

  @override
  void initState() {
    super.initState();
    _open = widget.initialStep;
  }

  void _show(int? index) => setState(() {
        _forward = index != null;
        _open = index;
      });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ToolBatch>(
      valueListenable: widget.batch,
      builder: (context, batch, _) {
        final open =
            _open != null && _open! < batch.steps.length ? _open : null;
        return PopScope(
          canPop: open == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _show(null);
          },
          // The host paints the surface: the pane and drawer are the app's
          // background, the phone sheet its own raised colour.
          child: Material(
            type: MaterialType.transparency,
            child: AnimatedSwitcher(
              duration: Motion.base,
              switchInCurve: Motion.enter,
              switchOutCurve: Motion.reverse,
              transitionBuilder: (child, animation) {
                final incoming = child.key == ValueKey(open ?? -1);
                final dx = (_forward == incoming) ? 0.12 : -0.12;
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(begin: Offset(dx, 0), end: Offset.zero)
                        .animate(animation),
                    child: child,
                  ),
                );
              },
              child: open == null
                  ? _Timeline(
                      key: const ValueKey(-1),
                      batch: batch,
                      scroll: widget.scroll,
                      onClose: widget.docked ? null : widget.onClose,
                      onShowAll: _show,
                      docked: widget.docked,
                    )
                  : _StepDetail(
                      key: ValueKey(open),
                      step: batch.steps[open],
                      index: open,
                      total: batch.steps.length,
                      scroll: widget.scroll,
                      onBack: () => _show(null),
                      onClose: widget.docked ? null : widget.onClose,
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _SheetHeader extends StatelessWidget {
  final Widget? leading;
  final String title;
  final String? subtitle;
  final bool compact;
  final VoidCallback? onClose;
  const _SheetHeader({
    this.leading,
    required this.title,
    this.subtitle,
    this.compact = false,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (kMobile) const SheetGrabHandle(compact: true),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: S.s8, vertical: kMobile ? 0 : S.s8),
        child: Row(children: [
          leading ?? SizedBox(width: S.s8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(compact ? 13 : 15,
                        weight: W.label, color: AppColors.fg1)),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, color: AppColors.fg3)),
              ],
            ),
          ),
          if (onClose != null && !kMobile)
            IconBtn('x',
                size: 34, iconSize: 16, tooltip: 'Close', onTap: onClose),
        ]),
      ),
      Container(height: 1, color: AppColors.border),
    ]);
  }
}

class _StepDetail extends StatelessWidget {
  final ToolStep step;
  final int index;
  final int total;
  final ScrollController? scroll;
  final VoidCallback onBack;
  final VoidCallback? onClose;
  const _StepDetail({
    super.key,
    required this.step,
    required this.index,
    required this.total,
    required this.scroll,
    required this.onBack,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final (verb, object) = toolSentenceParts(step);
    // The command itself is in the body; the header carries its label only.
    final title = step.tool == 'bash'
        ? (object.isEmpty ? verb : 'Command')
        : (object.isEmpty ? verb : '$verb $object');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (kMobile)
        _SheetHeader(
          leading: IconBtn('chevron-left',
              size: 34, iconSize: 18, tooltip: 'Back', onTap: onBack),
          title: title,
          subtitle: null,
          compact: true,
          onClose: onClose,
        )
      else
        Padding(
          padding: EdgeInsets.fromLTRB(S.of(10), S.of(10), S.s16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton.icon(
                onPressed: onBack,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.fg3,
                  minimumSize: const Size(0, 28),
                  padding: EdgeInsets.symmetric(horizontal: S.s6),
                ),
                icon: AppIcon('chevron-left', size: 14, color: AppColors.fg3),
                label: Text('All steps', style: sans(13, color: AppColors.fg3)),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(S.s6, S.s6, 0, 0),
                child: Text(title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sans(15, height: 20 / 15, color: AppColors.fg1)),
              ),
            ],
          ),
        ),
      Expanded(
        child: SingleChildScrollView(
          controller: scroll,
          padding: EdgeInsets.fromLTRB(S.s16, S.s12, S.s16, S.s24),
          // A running step shows what it already carries (a diff, a long
          // command); only an empty one says it is running.
          child: step.running && !toolHasDetail(step)
              ? Row(children: [
                  WorkMark(size: 14, color: AppColors.busy),
                  SizedBox(width: S.s8),
                  Text('Running…', style: sans(13, color: AppColors.fg3)),
                ])
              : DefaultTextStyle(
                  style: codeMono(12, height: 1.45, color: AppColors.fg2),
                  child: safeToolDetailView(context,
                      tool: step.tool, args: step.args, result: step.result),
                ),
        ),
      ),
    ]);
  }
}

/// The phone's activity view: a summary, then every step on one timeline. A
/// step opens in place; failed and running steps open by themselves, so what
/// needs attention shows without a tap. "Show all" goes to the full detail.
class _Timeline extends StatefulWidget {
  final ToolBatch batch;
  final ScrollController? scroll;
  final VoidCallback? onClose;
  final ValueChanged<int> onShowAll;
  final bool docked;
  const _Timeline({
    super.key,
    required this.batch,
    required this.scroll,
    required this.onClose,
    required this.onShowAll,
    this.docked = false,
  });

  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  final Map<int, bool> _choice = {};

  bool _isOpen(int i, ToolStep step) =>
      _choice[i] ?? (step.failed || (step.running && _hasOutput(step)));

  @override
  Widget build(BuildContext context) {
    final steps = widget.batch.steps;
    final running = widget.batch.running && steps.any((s) => s.running);
    final failed = steps.where((s) => s.failed).length;
    final done = steps.where((s) => !s.skipped);
    final commands = done
        .where((s) => s.tool == 'bash' || s.tool == 'manage_process')
        .length;
    final searches = done
        .where((s) => s.tool == 'web_search' || s.tool == 'web_read')
        .length;
    final files = fileChanges(steps);
    final added = files.fold<int>(0, (n, f) => n + f.added);
    final removed = files.fold<int>(0, (n, f) => n + f.removed);
    final chips = <Widget>[
      if (commands > 0)
        _chip(Text('$commands ${commands == 1 ? 'command' : 'commands'}',
            style: sans(12, color: AppColors.fg2))),
      if (files.isNotEmpty)
        _chip(Row(mainAxisSize: MainAxisSize.min, children: [
          Text('${files.length} ${files.length == 1 ? 'file' : 'files'} ',
              style: sans(12, color: AppColors.fg2)),
          if (added > 0) Text('+$added ', style: sans(12, color: AppColors.ok)),
          if (removed > 0)
            Text('−$removed', style: sans(12, color: AppColors.danger)),
        ])),
      if (searches > 0)
        _chip(Text('$searches ${searches == 1 ? 'search' : 'searches'}',
            style: sans(12, color: AppColors.fg2))),
    ];
    final lastPassed = !running && failed == 0;
    final pad = widget.docked ? 16.0 : 20.0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!widget.docked) ...[
        Center(
          child: Container(
            margin: EdgeInsets.only(top: S.s8, bottom: S.s6),
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.lineStrong,
              borderRadius: BorderRadius.circular(R.pill),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(S.s20, S.s4, S.s12, 0),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Activity', style: TS.sectionTitle()),
                  if (running) ...[
                    SizedBox(height: S.of(3)),
                    Row(children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                            color: AppColors.busy, shape: BoxShape.circle),
                      ),
                      SizedBox(width: S.s6),
                      Flexible(
                          child: Text('Running', style: TS.meta())),
                    ]),
                  ],
                ],
              ),
            ),
            if (widget.onClose != null && !kMobile)
              IconBtn('x',
                  size: M.minTarget,
                  iconSize: 16,
                  tooltip: 'Close',
                  onTap: widget.onClose),
          ]),
        ),
      ],
      if (chips.isNotEmpty)
        Padding(
          padding: EdgeInsets.fromLTRB(pad, widget.docked ? S.of(14) : S.s12, pad, 0),
          child: Wrap(spacing: 8, runSpacing: 8, children: chips),
        ),
      SizedBox(height: widget.docked ? 12 : 14),
      Expanded(
        child: ListView.builder(
          controller: widget.scroll,
          padding: EdgeInsets.fromLTRB(pad, 0, pad, S.of(28)),
          itemCount: steps.length,
          itemBuilder: (_, i) => _TimelineStep(
            step: steps[i],
            last: i == steps.length - 1,
            passedDot: lastPassed && i == steps.length - 1,
            open: _isOpen(i, steps[i]),
            onToggle: () => setState(() => _choice[i] = !_isOpen(i, steps[i])),
            onShowAll: () => widget.onShowAll(i),
          ),
        ),
      ),
    ]);
  }

  Widget _chip(Widget child) => Container(
        height: 26,
        padding: EdgeInsets.symmetric(horizontal: S.of(10)),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(R.pill),
        ),
        child: Center(widthFactor: 1, child: child),
      );
}

Map _data(ToolStep step) {
  final r = step.result;
  if (r is! Map || step.skipped) return const {};
  return r['data'] is Map ? r['data'] as Map : r;
}

String _output(ToolStep step) {
  // A policy skip shows only the daemon's user-safe message.
  if (step.skipped) return step.skippedMessage ?? '';
  final d = _data(step);
  final parts = [
    for (final key in const ['stdout', 'stderr', 'output', 'content', 'text'])
      (d[key] ?? '').toString().trimRight(),
    if (step.failed && step.result is Map)
      ((step.result as Map)['error'] ?? '').toString().trim(),
  ].where((s) => s.isNotEmpty);
  return parts.join('\n');
}

bool _hasOutput(ToolStep step) => _output(step).isNotEmpty;

class _TimelineStep extends StatelessWidget {
  final ToolStep step;
  final bool last;
  final bool passedDot;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback onShowAll;
  const _TimelineStep({
    required this.step,
    required this.last,
    required this.passedDot,
    required this.open,
    required this.onToggle,
    required this.onShowAll,
  });

  String _sub() {
    final a = step.args is Map ? step.args as Map : const {};
    switch (step.tool) {
      case 'bash':
        return (a['command'] ?? '').toString().split('\n').first.trim();
      case 'change_files':
        final paths = {
          for (final c in step.changes) (c['path'] ?? '').toString()
        }..removeWhere((p) => p.isEmpty);
        return paths.length == 1 ? paths.first : '';
      default:
        final (_, object) = toolSentenceParts(step);
        return object;
    }
  }

  String? _imagePath(BuildContext context) {
    if (step.tool != 'view_image' ||
        step.running ||
        step.failed ||
        step.skipped) {
      return null;
    }
    if (DaemonScope.maybeOf(context) == null) return null;
    final a = step.args is Map ? step.args as Map : const {};
    final path = (_data(step)['path'] ?? a['path'] ?? '').toString().trim();
    return path.startsWith('/') ? path : null;
  }

  bool get _monoSub => step.tool == 'bash' || step.tool == 'change_files';

  Widget? _meta() {
    if (step.running) {
      return Text('running', style: sans(12, color: AppColors.busy));
    }
    if (step.skipped) {
      return Text('skipped', style: sans(12, color: AppColors.fg3));
    }
    if (step.tool == 'change_files') {
      final f = fileChanges([step]);
      final add = f.fold<int>(0, (n, c) => n + c.added);
      final del = f.fold<int>(0, (n, c) => n + c.removed);
      if (add + del == 0) return null;
      return Text.rich(TextSpan(children: [
        if (add > 0)
          TextSpan(text: '+$add', style: sans(12, color: AppColors.ok)),
        if (add > 0 && del > 0) const TextSpan(text: ' '),
        if (del > 0)
          TextSpan(text: '−$del', style: sans(12, color: AppColors.danger)),
      ]));
    }
    final d = _data(step);
    final exit = step.exitCode;
    if (step.tool == 'bash' && d['background'] == true) {
      final moved = (d['moved_after_secs'] as num?)?.toInt();
      return Text(moved != null ? 'background after ${moved}s' : 'background',
          style: sans(12, color: AppColors.busy, tabular: true));
    }
    if (step.tool == 'bash' && exit != null) {
      return Text('exit $exit',
          style: sans(12,
              color: exit == 0 ? AppColors.fg3 : AppColors.danger,
              tabular: true));
    }
    final results = d['results'];
    if (results is List && results.isNotEmpty) {
      return Text('${results.length} results',
          style: sans(12, color: AppColors.fg3));
    }
    if (step.failed) {
      return Text('failed', style: sans(12, color: AppColors.danger));
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final (verb, object) = toolSentenceParts(step);
    final title = step.tool == 'change_files'
        ? (object.isEmpty ? verb : '$verb $object')
        : object.isEmpty
            ? verb
            : step.tool == 'bash'
                ? (step.running ? 'Running a command' : 'Ran a command')
                : verb.replaceFirst(RegExp(r' (for|of)$'), '');
    final sub = _sub();
    final meta = _meta();
    final dotColor = step.running
        ? AppColors.busy
        : step.failed
            ? AppColors.danger
            : passedDot
                ? AppColors.ok
                : AppColors.fg3;
    final openable = toolHasDetail(step) || _hasOutput(step);
    return Stack(children: [
      Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: 12,
        child: Column(children: [
          SizedBox(height: S.of(7)),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
              boxShadow: step.running
                  ? [
                      BoxShadow(
                          color: AppColors.busy.withValues(alpha: 0.22),
                          spreadRadius: 4)
                    ]
                  : null,
            ),
          ),
          if (!last)
            Expanded(
              child: Container(
                width: 1,
                margin: EdgeInsets.only(top: S.s4),
                color: AppColors.border2,
              ),
            ),
        ]),
      ),
      Padding(
        padding: EdgeInsets.only(left: S.of(26)),
        child: Padding(
          padding: EdgeInsets.only(bottom: last ? 0 : S.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: openable ? onToggle : null,
                borderRadius: BorderRadius.circular(R.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: sans(15,
                                    height: 20 / 15,
                                    color: step.failed
                                        ? AppColors.diffDelFg
                                        : AppColors.fg1)),
                          ),
                          if (meta != null) ...[
                            SizedBox(width: S.of(10)),
                            Padding(
                                padding: EdgeInsets.only(top: S.s2),
                                child: meta),
                          ],
                        ]),
                    if (sub.isNotEmpty && sub != title) ...[
                      SizedBox(height: S.of(3)),
                      Text(sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _monoSub
                              ? codeMono(12, color: AppColors.fg3)
                              : sans(12, color: AppColors.fg3)),
                    ],
                  ],
                ),
              ),
              if (open && openable) ...[
                SizedBox(height: S.of(10)),
                _StepBody(step: step, onShowAll: onShowAll),
              ] else if (_imagePath(context) case final path?) ...[
                SizedBox(height: S.s8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(R.sm),
                    child: ImageThumb(
                        client: DaemonScope.maybeOf(context)!,
                        path: path,
                        width: 160,
                        height: 100),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ]);
  }
}

class _StepBody extends StatelessWidget {
  final ToolStep step;
  final VoidCallback onShowAll;
  const _StepBody({required this.step, required this.onShowAll});

  @override
  Widget build(BuildContext context) {
    final output = _output(step);
    final tail = step.tool != 'change_files' && output.isNotEmpty;
    final lines = output.split('\n');
    final shown = lines.length > 6 ? lines.sublist(lines.length - 6) : lines;
    Widget link(String label, VoidCallback onTap, {bool muted = false}) =>
        TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: S.s4),
            child: Text(label,
                style:
                    sans(13, color: muted ? AppColors.fg3 : AppColors.accent)),
          ),
        );
    if (!tail && !(step.running && output.isEmpty)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DefaultTextStyle(
            style: codeMono(12, height: 1.45, color: AppColors.fg2),
            child: safeToolDetailView(context,
                tool: step.tool, args: step.args, result: step.result),
          ),
          SizedBox(height: S.s4),
          link('Show all', onShowAll),
        ],
      );
    }
    return Container(
      padding: EdgeInsets.fromLTRB(S.s12, S.of(10), S.s12, S.s8),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(R.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tail)
            for (final line in shown)
              Text(line,
                  style: codeMono(12,
                      height: 18 / 11.5,
                      color:
                          RegExp(r'FAIL|error|panicked', caseSensitive: false)
                                  .hasMatch(line)
                              ? AppColors.diffDelFg
                              : AppColors.fg3))
          else if (step.running && output.isEmpty)
            Text('Waiting for output…', style: sans(13, color: AppColors.fg3))
          else
            DefaultTextStyle(
              style: codeMono(12, height: 1.45, color: AppColors.fg2),
              child: safeToolDetailView(context,
                  tool: step.tool, args: step.args, result: step.result),
            ),
          SizedBox(height: S.s6),
          Row(children: [
            link('Show all', onShowAll),
            if (tail) ...[
              SizedBox(width: S.of(18)),
              link('Copy', () {
                Clipboard.setData(ClipboardData(text: output));
                toast(context, 'Copied');
              }, muted: true),
            ],
          ]),
        ],
      ),
    );
  }
}
