// The phone activity sheet: a run as 48px rows with icon tiles, and one step
// opened as a page with Prev / Copy / Open / Next at the thumb.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion_routes.dart';
import '../api.dart' show DaemonClient;
import '../media_views.dart' show DaemonScope, ImageThumb;
import '../platform.dart';
import '../morph_sheet.dart';
import '../desk_tokens.dart';
import '../theme.dart';
import '../tool_activity.dart';
import 'model/step_groups.dart';
import 'model/step.dart';
import '../tool_sheet.dart' show ToolBatch;
import '../tool_views.dart';
import '../transcript.dart' show TerminalBlock, isLookupStep, isSearchStep;
import '../widgets.dart';
import 'tool_call_row.dart';
import '../mobile_kit/controls.dart' show MkIconButton;
import '../mobile_kit/chrome.dart' show MkPage;
import '../mobile_kit/lists.dart' show MkGroupRow;
import '../mobile_kit/tokens.dart' show kAndroidLook;
import '../tap_detector.dart';

Future<void> showActivitySheet(
  BuildContext context, {
  required DaemonClient client,
  required ValueListenable<ToolBatch> batch,
  int? initial,
  DateTime? startedAt,
  Duration? took,
  void Function(String path)? onOpenFile,
}) {
  return showSpringSheet<void>(context, builder: (ctx, scroll) {
    final h = math.min(MediaQuery.of(ctx).size.height * 0.78, 640.0);
    return Material(
      type: MaterialType.transparency,
      child: AppSheetSurface(
        // The sheet sits above the page's scope; images need the client.
        child: DaemonScope(
          client: client,
          // Sized to the run, up to the cap; no dead space under short runs.
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: h),
            child: ActivitySheet(
              batch: batch,
              scroll: scroll,
              initial: initial,
              startedAt: startedAt,
              took: took,
              onOpenFile: onOpenFile,
            ),
          ),
        ),
      ),
    );
  });
}

class ActivitySheet extends StatefulWidget {
  const ActivitySheet({
    super.key,
    required this.batch,
    required this.scroll,
    this.initial,
    this.startedAt,
    this.took,
    this.onOpenFile,
  });

  final ValueListenable<ToolBatch> batch;
  final ScrollController scroll;
  final int? initial;
  final DateTime? startedAt;
  final Duration? took;
  final void Function(String path)? onOpenFile;

  @override
  State<ActivitySheet> createState() => _ActivitySheetState();
}

class _ActivitySheetState extends State<ActivitySheet> {
  int? _open;
  bool _forward = true;
  final Set<int> _expanded = {};
  String _kind = 'all';

  @override
  void initState() {
    super.initState();
    _open = widget.initial;
  }

  void _show(int? i) => setState(() {
        _forward = i != null;
        _open = i;
      });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ToolBatch>(
      valueListenable: widget.batch,
      builder: (context, batch, _) {
        final steps = batch.steps;
        final open = _open != null && _open! < steps.length ? _open : null;
        return PopScope(
          canPop: open == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _show(null);
          },
          child: AnimatedSwitcher(
            duration: Motion.base,
            switchInCurve: Motion.enter,
            switchOutCurve: Motion.reverse,
            transitionBuilder: (child, a) {
              final incoming = child.key == ValueKey(open ?? -1);
              final dx = _forward == incoming ? 0.12 : -0.12;
              return FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position:
                      Tween(begin: Offset(dx, 0), end: Offset.zero).animate(a),
                  child: child,
                ),
              );
            },
            child: open == null
                ? _ListPage(
                    key: const ValueKey(-1),
                    batch: batch,
                    scroll: widget.scroll,
                    startedAt: widget.startedAt,
                    took: widget.took,
                    expanded: _expanded,
                    onToggle: (i) => setState(() => _expanded.contains(i)
                        ? _expanded.remove(i)
                        : _expanded.add(i)),
                    onOpen: _show,
                    kind: _kind,
                    onKind: (k) => setState(() => _kind = k),
                  )
                : _DetailPage(
                    key: ValueKey(open),
                    steps: steps,
                    index: open,
                    onBack: () => _show(null),
                    onGo: _show,
                    onOpenFile: widget.onOpenFile,
                  ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// List
// ---------------------------------------------------------------------------

class _Entry {
  const _Entry(this.indexes, this.kind);
  final List<int> indexes;
  final String kind; // step | explore | edit
}

List<_Entry> _entries(List<ToolStep> steps) {
  final out = <_Entry>[];
  var i = 0;
  // A skip stands alone: it explored and edited nothing.
  bool isEdit(ToolStep s) =>
      !s.skipped && toolBaseName(s.tool) == 'change_files';
  while (i < steps.length) {
    final lookup = isLookupStep(steps[i]);
    final edit = isEdit(steps[i]);
    if (!lookup && !edit) {
      out.add(_Entry([i], 'step'));
      i++;
      continue;
    }
    var j = i;
    while (j < steps.length &&
        (lookup ? isLookupStep(steps[j]) : isEdit(steps[j]))) {
      j++;
    }
    final run = [for (var k = i; k < j; k++) k];
    if (run.length >= 2) {
      out.add(_Entry(run, lookup ? 'explore' : 'edit'));
    } else {
      out.add(_Entry(run, 'step'));
    }
    i = j;
  }
  return out;
}

class _ListPage extends StatelessWidget {
  const _ListPage({
    super.key,
    required this.batch,
    required this.scroll,
    required this.expanded,
    required this.onToggle,
    required this.onOpen,
    this.startedAt,
    this.took,
    this.kind = 'all',
    this.onKind,
  });

  final String kind;
  final ValueChanged<String>? onKind;
  final ToolBatch batch;
  final ScrollController scroll;
  final Set<int> expanded;
  final void Function(int first) onToggle;
  final void Function(int index) onOpen;
  final DateTime? startedAt;
  final Duration? took;

  @override
  Widget build(BuildContext context) {
    final steps = batch.steps;
    final rows = <Widget>[];
    for (final e in _entries(steps)) {
      if (e.kind == 'step') {
        final i = e.indexes.first;
        rows.add(_StepRow(step: steps[i], onTap: () => onOpen(i)));
        continue;
      }
      final group = [for (final i in e.indexes) steps[i]];
      final open = expanded.contains(e.indexes.first);
      rows.add(_GroupRow(
        steps: group,
        edit: e.kind == 'edit',
        open: open,
        onTap: () => onToggle(e.indexes.first),
      ));
      if (open) {
        for (final i in e.indexes) {
          rows.add(
              _StepRow(step: steps[i], indent: 24, onTap: () => onOpen(i)));
        }
      }
    }
    final t = took ?? stepsDuration(steps);
    if (!kMobile) {
      final state = batch.running ? 'Running' : 'Done';
      final meta = [
        state,
        '${steps.length} ${steps.length == 1 ? 'step' : 'steps'}',
        if (t != null) formatWorkDuration(t),
      ].join(' · ');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                Text('Activity',
                    style: sans(13, weight: W.label, color: AppColors.fg1)),
                const Spacer(),
                Text(meta, style: mono(11, color: AppColors.fg3)),
              ]),
            ),
          ),
          Container(height: 1, color: AppColors.line),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
              children: rows,
            ),
          ),
        ],
      );
    }
    // Phone: a header with the run's own sentence, then the steps on a thin
    // rail, each one tap from its detail.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitleBar(
          title: toolGroupSummary(steps, running: batch.running, article: true),
          leadingIcon: 'x',
          leadingLabel: 'Close',
          onLeading: () => Navigator.of(context).maybePop(),
        ),
        Flexible(
          child: ListView(
            controller: scroll,
            shrinkWrap: true,
            padding: EdgeInsets.fromLTRB(
                20, 4, 16, 20 + MediaQuery.of(context).padding.bottom),
            children: [
              // A long run folds neighbouring steps of one kind into one
              // line, as on desktop; a failure always keeps its own.
              for (final g in foldSteps(steps, live: batch.running))
                if (!g.folded)
                  _RailStep(
                    step: steps[g.first],
                    last: g.end == steps.length,
                    onTap: () => onOpen(g.first),
                  )
                else ...[
                  _RailGroup(
                    steps: steps.sublist(g.first, g.end),
                    kind: g.kind,
                    open: expanded.contains(g.first),
                    last: g.end == steps.length && !expanded.contains(g.first),
                    onTap: () => onToggle(g.first),
                  ),
                  if (expanded.contains(g.first))
                    for (var i = g.first; i < g.end; i++)
                      Padding(
                        padding: const EdgeInsets.only(left: 24),
                        child: _RailStep(
                          step: steps[i],
                          last: i == steps.length - 1,
                          onTap: () => onOpen(i),
                        ),
                      ),
                ],
            ],
          ),
        ),
      ],
    );
  }
}

/// The sheet's top bar on phone: a round action at the left, the title
/// centred, and an empty slot of the same width at the right.
class SheetTitleBar extends StatelessWidget {
  const SheetTitleBar({
    super.key,
    required this.title,
    required this.leadingIcon,
    required this.leadingLabel,
    required this.onLeading,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final String leadingIcon;
  final String leadingLabel;
  final VoidCallback onLeading;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Row(children: [
          MkIconButton(
              icon: leadingIcon,
              label: leadingLabel,
              bare: true,
              onTap: onLeading),
          Expanded(
            child: Semantics(
              header: true,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(title,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: sans(17,
                        height: 1.3,
                        weight: FontWeight.w500,
                        color: AppColors.fg1)),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!,
                        textAlign: TextAlign.center,
                        style: sans(13.5, color: AppColors.fg3, tabular: true)),
                  ),
              ]),
            ),
          ),
          const SizedBox(width: 48),
        ]),
      );
}

/// The glyph a step shows on the rail.
String _railIcon(ToolStep s) => switch (stepKind(s)) {
      StepKind.command => 'terminal',
      StepKind.edit => 'edit',
      StepKind.search => 'search',
      StepKind.read => 'file-text',
      StepKind.web => 'globe',
      StepKind.other => toolIcon(s.tool),
    };

/// A finished image step's picture, shown small under its title.
Widget? _railImage(BuildContext context, ToolStep step) {
  final client = DaemonScope.maybeOf(context);
  final name = toolBaseName(step.tool);
  if (client == null ||
      (name != 'view_image' && name != 'present_file') ||
      step.running ||
      step.failed ||
      step.skipped) {
    return null;
  }
  final a = step.args is Map ? step.args as Map : const {};
  final path = (step.data?['path'] ?? a['path'] ?? '').toString().trim();
  final ext = path.split('.').last.toLowerCase();
  if (!path.startsWith('/') ||
      !const {'png', 'jpg', 'jpeg', 'gif', 'webp'}.contains(ext)) {
    return null;
  }
  return ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: ImageThumb(client: client, path: path, width: 96, height: 96),
  );
}

/// One step in the phone list: its glyph on a faint rail, a plain title, the
/// edit's line counts, a few lines of the diff for an edit, and a chevron.
/// Several neighbouring steps of one kind as one line on the rail: what
/// they did together, how many, and a chevron that opens them in place.
class _RailGroup extends StatelessWidget {
  const _RailGroup(
      {required this.steps,
      required this.kind,
      required this.open,
      required this.last,
      required this.onTap});
  final List<ToolStep> steps;
  final StepKind kind;
  final bool open;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final said = foldedSentence(kind, steps);
    final rail = AppColors.fg1.withValues(alpha: 0.09);
    return Semantics(
      button: true,
      expanded: open,
      label: '${said.words}, ${steps.length} steps',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              width: 22,
              child: Column(children: [
                const SizedBox(height: 3),
                AppIcon(_railIcon(steps.first), size: 18, color: AppColors.fg2),
                if (!last)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 2),
                      child: Container(width: 1, color: rail),
                    ),
                  ),
              ]),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: last ? 0 : 20),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Flexible(
                    child: Text(said.words,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(16, height: 1.35, color: AppColors.fg1)),
                  ),
                  if (said.added + said.removed > 0)
                    Text.rich(
                        TextSpan(children: [
                          if (said.added > 0)
                            TextSpan(
                                text: '  +${said.added}',
                                style: TextStyle(color: AppColors.diffAddFg)),
                          if (said.removed > 0)
                            TextSpan(
                                text: '  −${said.removed}',
                                style: TextStyle(color: AppColors.diffDelFg)),
                        ]),
                        style: sans(15, height: 1.43, tabular: true)),
                  const Spacer(),
                  Text('${steps.length}',
                      style: sans(14, height: 1.5, color: AppColors.fg3)),
                  const SizedBox(width: 6),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: DisclosureChevron(
                        open: open, down: true, size: 14, color: AppColors.fg3),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _RailStep extends StatelessWidget {
  const _RailStep(
      {required this.step, required this.last, required this.onTap});
  final ToolStep step;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final failed = _stepTone(step) == _Tone.bad;
    final edit = toolBaseName(step.tool) == 'change_files' && !step.skipped;
    final files = edit ? fileChanges([step]) : const <FileChange>[];
    final added = files.fold<int>(0, (n, c) => n + c.added);
    final removed = files.fold<int>(0, (n, c) => n + c.removed);
    final diff = edit && !failed ? compactStepDiff(step.args) : null;
    String? note;
    if (failed) {
      final chip = stepChip(step);
      final why = chip?.text.split(' · ').last;
      note = why == null || why == 'ok' ? 'Failed' : 'Failed · $why';
    } else if (step.skipped) {
      note = 'skipped';
    } else if (step.running) {
      note = 'Running';
    } else if (added + removed == 0) {
      final last = stepChip(step)?.text.split(' · ').last;
      if (last != null && last.isNotEmpty && last != 'ok') note = last;
    }
    final image = _railImage(context, step);
    final saved = isOutputSavedNotice(step) ? _stepSub(step, '') : null;
    final rail = AppColors.fg1.withValues(alpha: 0.09);
    return Semantics(
      button: true,
      label: [stepTitle(step), if (note != null) note].join(', '),
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              width: 22,
              child: Column(children: [
                const SizedBox(height: 3),
                step.running
                    ? Spinner(size: 16, color: AppColors.fg2)
                    : AppIcon(failed ? 'alert-triangle' : _railIcon(step),
                        size: 18,
                        color: failed ? AppColors.danger : AppColors.fg2),
                if (!last)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 2),
                      child: Container(width: 1, color: rail),
                    ),
                  ),
              ]),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: last ? 0 : 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Row(children: [
                              Flexible(
                                child: Text(stepTitle(step),
                                    maxLines: edit ? 1 : 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: sans(16,
                                        height: 1.35, color: AppColors.fg1)),
                              ),
                              if (added + removed > 0)
                                Text.rich(
                                    TextSpan(children: [
                                      if (added > 0)
                                        TextSpan(
                                            text: '  +$added',
                                            style: TextStyle(
                                                color: AppColors.diffAddFg)),
                                      if (removed > 0)
                                        TextSpan(
                                            text: '  −$removed',
                                            style: TextStyle(
                                                color: AppColors.diffDelFg)),
                                    ]),
                                    style:
                                        sans(15, height: 1.43, tabular: true)),
                            ]),
                          ),
                          const SizedBox(width: 10),
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: AppIcon('chevron-right',
                                size: 16, color: AppColors.fg3),
                          ),
                        ]),
                    if (note != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(note,
                            style: sans(13.5,
                                color:
                                    failed ? AppColors.danger : AppColors.fg3)),
                      ),
                    if (saved != null && saved != note)
                      Padding(
                        padding: const EdgeInsets.only(top: 2, right: 26),
                        child: Text(saved,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: sans(13.5, color: AppColors.fg3)),
                      ),
                    if (diff != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 10, right: 26),
                          child: diff),
                    if (image != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Align(
                              alignment: Alignment.centerLeft, child: image)),
                  ],
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The kit's tonal well: a 40 circle on Android, a 30 tile on iPhone.
Widget _well({required Widget child, bool clip = false}) {
  final a = kAndroidLook;
  final d = a ? 40.0 : 30.0;
  return Container(
    width: d,
    height: d,
    clipBehavior: clip ? Clip.antiAlias : Clip.none,
    decoration: BoxDecoration(
      color: AppColors.surface3,
      shape: a ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: a ? null : BorderRadius.circular(9),
    ),
    child: Center(child: child),
  );
}

/// The command without its setup (cd, export, ulimit), first line only.
String _coreCommand(String raw) {
  final line = raw.trim().split('\n').first.trim();
  final parts =
      line.split(RegExp(r'\s*(?:;|&&)\s*')).where((p) => p.isNotEmpty).toList();
  final setup = RegExp(r'^(?:(?:cd|export|ulimit|source|set)\s|[A-Za-z_]\w*=)');
  final core = parts.where((p) => !setup.hasMatch(p)).toList();
  return (core.isEmpty ? parts : core).join('; ');
}

/// The second line of a step row: the command or the path it touched.
String? _stepSub(ToolStep s, String title) {
  if (s.skipped) return null;
  if (stepFailed(s)) {
    final e = _errorLines(s);
    if (e.isNotEmpty) return e.first.trim();
  }
  if (toolBaseName(s.tool) == 'bash') {
    final a = s.args is Map ? s.args as Map : const {};
    final c = _coreCommand((a['command'] ?? '').toString());
    return c.isEmpty ? null : c;
  }
  final savedPath = outputSavedPath(s);
  if (savedPath != null) return 'Output saved to $savedPath';
  if (isOutputSavedNotice(s)) return 'Output saved';
  final t = stepTarget(s);
  if (t.isEmpty || title.contains(t.split('/').last)) return null;
  return t;
}

enum _Tone { neutral, ok, bad, run }

(Color bg, Color fg) _toneColors(_Tone t) => switch (t) {
      _Tone.ok => (AppColors.okBg, AppColors.ok),
      _Tone.bad => (AppColors.surface3, AppColors.fg2),
      _Tone.run => (AppColors.surface3, AppColors.fg2),
      _Tone.neutral => (AppColors.surface3, AppColors.fg2),
    };

class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.tone = _Tone.neutral});
  final String text;
  final _Tone tone;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _toneColors(tone);
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Center(
        widthFactor: 1,
        child: Text(text,
            style: sans(13, weight: W.label, color: fg, tabular: true)),
      ),
    );
  }
}

_Tone _stepTone(ToolStep s) {
  if (s.running) return _Tone.run;
  if (stepFailed(s)) return _Tone.bad;
  if (stepChip(s)?.tone == StepChipTone.ok) return _Tone.ok;
  return _Tone.neutral;
}

class _Tile extends StatelessWidget {
  const _Tile(this.icon, this.tone);
  final String icon;
  final _Tone tone;

  @override
  Widget build(BuildContext context) {
    // Quiet rows: an 18pt fg2 icon, no tinted tile; state is told in words.
    return SizedBox.square(
      dimension: 24,
      child: Center(child: AppIcon(icon, size: 20, color: AppColors.fg2)),
    );
  }
}

String _argLabel(ToolStep s) {
  final a = s.args is Map ? s.args as Map : const {};
  return (a['label'] ?? '').toString().trim();
}

String stepTitle(ToolStep s) {
  if (s.running) return liveStepText(s);
  if (s.skipped) return skippedTitle(s);
  if (toolBaseName(s.tool) == 'bash') {
    final label = _argLabel(s);
    if (label.isNotEmpty) return label;
    final c = stepCommand(s);
    return c != null ? 'Ran ${c.label}' : 'Ran a command';
  }
  if (toolBaseName(s.tool) == 'delegate_task') {
    final a = s.args is Map ? s.args as Map : const {};
    final what = (a['title'] ?? a['description'] ?? '').toString().trim();
    if (what.isNotEmpty) return 'Delegated $what';
  }
  return toolSentence(s);
}

List<String> _errorLines(ToolStep s) {
  final d = s.data;
  var text = (d?['stderr'] ?? '').toString();
  final err = s.result is Map ? (s.result as Map)['error'] : null;
  if (text.trim().isEmpty && err is Map) {
    text = (err['message'] ?? '').toString();
  }
  if (text.trim().isEmpty) text = s.stdout;
  final lines = text
      .split('\n')
      .map((l) => l.trimRight())
      .where((l) => l.isNotEmpty)
      .toList();
  final errors = lines
      .where((l) =>
          RegExp(r'^\s*(error|fatal|panic|fail)', caseSensitive: false)
              .hasMatch(l))
      .toList();
  if (errors.isNotEmpty) return errors.take(2).toList();
  final hits = lines.where(errorLineMarker.hasMatch).toList();
  if (hits.isNotEmpty) return hits.take(2).toList();
  return lines.length > 2 ? lines.sublist(lines.length - 2) : lines;
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step, required this.onTap, this.indent = 0});
  final ToolStep step;
  final VoidCallback onTap;
  final double indent;

  /// An image step shows its picture in place of the icon.
  Widget _leading(BuildContext context) {
    final client = DaemonScope.maybeOf(context);
    final name = toolBaseName(step.tool);
    if (client != null &&
        (name == 'view_image' || name == 'present_file') &&
        !step.running &&
        !step.failed &&
        !step.skipped) {
      final a = step.args is Map ? step.args as Map : const {};
      final path = (step.data?['path'] ?? a['path'] ?? '').toString().trim();
      final ext = path.split('.').last.toLowerCase();
      if (path.startsWith('/') &&
          const {'png', 'jpg', 'jpeg', 'gif', 'webp'}.contains(ext)) {
        final d = kAndroidLook ? 40.0 : 30.0;
        return _well(
            clip: true,
            child: ImageThumb(client: client, path: path, width: d, height: d));
      }
    }
    if (!kMobile) return _Tile(toolIcon(step.tool), _stepTone(step));
    if (step.running) {
      return _well(child: Spinner(size: 16, color: AppColors.fg2));
    }
    if (_stepTone(step) == _Tone.bad) {
      return _well(
          child: AppIcon('alert-triangle', size: 18, color: AppColors.fg1));
    }
    return _well(
        child: AppIcon(toolIcon(step.tool),
            size: kAndroidLook ? 19 : 17, color: AppColors.fg2));
  }

  @override
  Widget build(BuildContext context) {
    if (!kMobile) {
      return Padding(
        padding: EdgeInsets.only(left: indent, top: 2),
        child: ToolCallRow(
          step: step,
          onTap: onTap,
          filled: false,
          showChevron: true,
        ),
      );
    }
    final tone = _stepTone(step);
    final chip = stepChip(step);
    final failed = tone == _Tone.bad;
    final title = stepTitle(step);
    Widget? meta;
    if (failed) {
      meta = Text('Failed',
          style: sans(13.5, weight: W.label, color: AppColors.fg1));
    } else if (step.running) {
      meta = null;
    } else if (step.skipped) {
      meta = Text('skipped', style: sans(13, color: AppColors.fg3));
    } else if (chip != null && (chip.added > 0 || chip.removed > 0)) {
      meta = _diffStat(chip.added, chip.removed);
    } else {
      final d = stepDuration(step);
      final last = chip?.text.split(' · ').last;
      final text = d ?? (last == 'ok' ? null : last);
      if (text != null && text.isNotEmpty) {
        meta = Text(text, style: sans(13, color: AppColors.fg3, tabular: true));
      }
    }
    final sub = _stepSub(step, title);
    final cmd = toolBaseName(step.tool) == 'bash' || sub == stepTarget(step);
    final row = MkGroupRow(
      leading: indent > 0 ? _childMark(step) : _leading(context),
      label: title,
      subtitle: step.running && sub == null ? 'Running' : sub,
      subtitleMono: sub != null && cmd && !failed,
      chevron: false,
      trailing: meta,
      onTap: onTap,
    );
    return row;
  }

  /// A child of a group row: a bare glyph in the well's column.
  Widget _childMark(ToolStep s) => SizedBox(
        width: kAndroidLook ? 40 : 30,
        child: Center(
          child: s.running
              ? Spinner(size: 14, color: AppColors.fg2)
              : AppIcon(toolIcon(s.tool), size: 16, color: AppColors.fg3),
        ),
      );
}

Widget _diffStat(int added, int removed) => Text.rich(
    TextSpan(children: [
      TextSpan(text: '+$added', style: TextStyle(color: AppColors.diffAddFg)),
      TextSpan(text: ' −$removed', style: TextStyle(color: AppColors.fg2)),
    ]),
    style: sans(13, tabular: true));

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.steps,
    required this.edit,
    required this.open,
    required this.onTap,
  });

  final List<ToolStep> steps;
  final bool edit;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final live = steps.any((s) => s.running);
    String title;
    String sub;
    Widget? meta;
    if (edit) {
      final files = fileChanges(steps);
      final added = files.fold<int>(0, (n, c) => n + c.added);
      final removed = files.fold<int>(0, (n, c) => n + c.removed);
      title = live
          ? 'Editing ${files.length} files'
          : 'Edited ${files.length} files';
      sub = files.map((c) => c.path.split('/').last).join(', ');
      if (added + removed > 0) meta = _diffStat(added, removed);
    } else {
      final searches = steps.where(isSearchStep).length;
      final fileCount = steps.length - searches;
      title = live ? 'Exploring' : 'Explored';
      sub = [
        if (fileCount > 0) '$fileCount ${fileCount == 1 ? 'file' : 'files'}',
        if (searches > 0) '$searches ${searches == 1 ? 'search' : 'searches'}',
      ].join(', ');
    }
    if (!kMobile) {
      return TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 28,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 8, 0),
            child: Row(children: [
              SizedBox(
                width: 14,
                height: 14,
                child: Center(
                  child: live
                      ? Spinner(size: 13, color: AppColors.fg2)
                      : AppIcon('check', size: 13, color: AppColors.fg3),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: title,
                        style: TextStyle(
                            color: live ? AppColors.fg1 : AppColors.fg2)),
                    if (sub.isNotEmpty)
                      TextSpan(
                          text: ' $sub',
                          style: TextStyle(color: AppColors.fg3)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12),
                ),
              ),
              if (meta != null) ...[
                const SizedBox(width: 10),
                DefaultTextStyle(
                  style: mono(11, color: AppColors.fg3),
                  child: meta,
                ),
              ],
              const SizedBox(width: 6),
              AnimatedRotation(
                turns: open ? 0.25 : 0,
                duration: Motion.fast,
                child: AppIcon('chevron-right', size: 12, color: AppColors.fg3),
              ),
            ]),
          ),
        ),
      );
    }
    return MkGroupRow(
      leading: _well(
          child: live
              ? Spinner(size: 16, color: AppColors.fg2)
              : AppIcon(edit ? 'edit' : 'layers',
                  size: kAndroidLook ? 19 : 17, color: AppColors.fg2)),
      label: title,
      subtitle: sub.isEmpty ? null : sub,
      chevron: false,
      onTap: onTap,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (meta != null) ...[meta, const SizedBox(width: 8)],
        AnimatedRotation(
          turns: open ? 0.5 : 0,
          duration: Motion.fast,
          child: AppIcon('chevron-down', size: 18, color: AppColors.fg3),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Detail
// ---------------------------------------------------------------------------

String _copyText(ToolStep s) {
  if (s.skipped) return s.skippedMessage ?? skippedTitle(s);
  final a = s.args is Map ? s.args as Map : const {};
  final d = s.data;
  if (toolBaseName(s.tool) == 'bash') {
    return [
      (a['command'] ?? '').toString(),
      s.stdout,
      (d?['stderr'] ?? '').toString(),
    ].where((p) => p.trim().isNotEmpty).join('\n');
  }
  if (toolBaseName(s.tool) == 'change_files') {
    return [for (final c in s.changes) (c['path'] ?? '').toString()].join('\n');
  }
  return toolSentence(s);
}

/// A long output's last [cap] lines, said so above them.
Widget _capped(String text, int cap) {
  final ls = text.split('\n');
  final cut = ls.length > cap;
  final shown = cut ? ls.sublist(ls.length - cap).join('\n') : text;
  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    if (cut)
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text('Last $cap lines', style: sans(12.5, color: AppColors.fg3)),
      ),
    SelectableText(shown, style: codeMono(13, height: 1.5, color: AppColors.fg1)),
  ]);
}

/// What a step was given, in a line: the command, the file, the pattern,
/// the page. Null when the title already says all of it.
String? _stepInput(ToolStep s) {
  final a = s.args is Map ? s.args as Map : const {};
  String v(String k) => (a[k] ?? '').toString().trim();
  switch (toolBaseName(s.tool)) {
    case 'bash':
      final c = v('command');
      return c.isEmpty ? '(no command)' : c;
    case 'read_file':
    case 'view_file':
      return v('path').isEmpty ? null : v('path');
    case 'search_content':
    case 'grep_search':
      final q = v('pattern').isNotEmpty ? v('pattern') : v('query');
      final where = v('path');
      if (q.isEmpty) return null;
      return where.isEmpty ? q : '$q  in $where';
    case 'web_search':
      return v('query').isEmpty ? null : v('query');
    case 'web_read':
    case 'web_fetch':
      return v('url').isEmpty ? null : v('url');
    case 'change_files':
    case 'view_image':
    case 'present_file':
      return null;
  }
  final parts = <String>[];
  for (final e in a.entries) {
    final val = e.value;
    if (val is String && val.trim().isNotEmpty && val.length <= 200) {
      parts.add('${e.key}: ${val.trim()}');
    } else if (val is num || val is bool) {
      parts.add('${e.key}: $val');
    }
  }
  return parts.isEmpty ? null : parts.join('\n');
}

/// What a step gave back, as plain text to copy.
String? _stepOutput(ToolStep s) {
  final d = s.data;
  if (d == null) return s.skipped ? s.skippedMessage : null;
  for (final k in const ['content', 'output', 'text', 'stdout', 'message']) {
    final t = (d[k] ?? '').toString();
    if (t.trim().isNotEmpty) return t;
  }
  final m = d['matches'];
  if (m is List && m.isNotEmpty) {
    return [
      for (final x in m)
        if (x is Map)
          [x['path'], x['line'], x['text']]
              .where((p) => p != null && '$p'.isNotEmpty)
              .join(':')
    ].join('\n');
  }
  return null;
}

/// The step's input as one quiet line with its icon, and Copy at the right.
class _InputLine extends StatelessWidget {
  const _InputLine(
      {required this.icon, required this.text, required this.onCopy});
  final String icon;
  final String text;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: AppIcon(icon, size: 16, color: AppColors.fg3),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: SelectableText(text,
                  style: codeMono(13.5, height: 1.5, color: AppColors.fg2)),
            ),
          ),
          _CopyButton(onTap: onCopy, label: 'Copy'),
        ],
      );
}

/// What came back, in a plain frame with its own Copy in the corner.
class _OutBlock extends StatelessWidget {
  const _OutBlock({required this.child, this.onCopy});
  final Widget child;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14, 12, onCopy == null ? 14 : 44, 12),
            child: child,
          ),
          if (onCopy != null)
            Positioned(
                top: 0, right: 0, child: _CopyButton(onTap: onCopy!, label: 'Copy output')),
        ]),
      );
}

class _CopyButton extends StatelessWidget {
  const _CopyButton({required this.onTap, required this.label});
  final VoidCallback onTap;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(child: AppIcon('copy', size: 16, color: AppColors.fg3)),
          ),
        ),
      );
}

class _DetailPage extends StatelessWidget {
  const _DetailPage({
    super.key,
    required this.steps,
    required this.index,
    required this.onBack,
    required this.onGo,
    this.onOpenFile,
  });

  final List<ToolStep> steps;
  final int index;
  final VoidCallback onBack;
  final void Function(int index) onGo;
  final void Function(String path)? onOpenFile;

  Widget _body(BuildContext context, ToolStep step) {
    if (kMobile && toolBaseName(step.tool) == 'bash') {
      return TerminalBlock(
          step: step,
          commandLines: 3,
          outputCap: 14,
          tail: step.running,
          size: 13);
    }
    final detail = safeToolDetailView(context,
        tool: step.tool, args: step.args, result: step.result);
    if (kMobile) return detail;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(8),
      ),
      child: detail,
    );
  }

  void _openFull(BuildContext context, ToolStep step) {
    if (kMobile) {
      Navigator.of(context).push(AppPageRoute<void>(
        builder: (ctx) => Material(
          color: AppColors.bg,
          child: MkPage(
            title: stepTitle(step),
            onBack: () => Navigator.of(ctx).maybePop(),
            bottomClearance: false,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                    16, 12, 16, 24 + MediaQuery.of(ctx).padding.bottom),
                sliver: SliverToBoxAdapter(
                  child: toolBaseName(step.tool) == 'bash'
                      ? TerminalBlock(step: step, outputCap: 100000, size: 13)
                      : _body(ctx, step),
                ),
              ),
            ],
          ),
        ),
      ));
      return;
    }
    Navigator.of(context).push(AppPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(children: [
                _RoundButton(
                    icon: 'chevron-left',
                    onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(stepTitle(step),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            sans(17, weight: W.title, color: AppColors.fg1))),
              ]),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                child: kMobile && toolBaseName(step.tool) == 'bash'
                    ? TerminalBlock(step: step, outputCap: 100000, size: 13)
                    : _body(context, step),
              ),
            ),
          ]),
        ),
      ),
    ));
  }

  /// Phone detail: back at the left, the step and its state centred, then
  /// what was asked and what came back, each in a plain framed block.
  Widget _phoneDetail(BuildContext context, ToolStep step, _Tone tone,
      dynamic chip, int added, int removed, String? dur, String? file) {
    final why = chip?.text.split(' · ').last;
    final state = step.running
        ? 'Running'
        : step.skipped
            ? 'Skipped'
            : tone == _Tone.bad
                ? (why == null || why == 'ok' ? 'Failed' : 'Failed · $why')
                : 'Completed';
    final status = [
      state,
      if (added + removed > 0) '+$added −$removed',
      if (dur != null) dur,
    ].join(' · ');
    final bash = toolBaseName(step.tool) == 'bash';
    final a = step.args is Map ? step.args as Map : const {};
    final label = (a['label'] ?? '').toString().trim();
    final out = [step.stdout, (step.data?['stderr'] ?? '').toString()]
        .where((p) => p.trim().isNotEmpty)
        .join('\n')
        .trimRight();
    void copy(String text) {
      HapticFeedback.selectionClick();
      Clipboard.setData(ClipboardData(text: text));
      toast(context, 'Copied');
    }

    Widget link(String text, VoidCallback onTap) => TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Text(text,
                style: sans(13.5, weight: W.label, color: AppColors.fg3)),
          ),
        );

    // No headings: what was asked reads as one quiet line with the step's
    // icon, what came back sits under it in a framed block, and each has
    // its own Copy at its right edge.
    final input = _stepInput(step);
    final output = bash ? out : _stepOutput(step);
    final body = <Widget>[];
    if (label.isNotEmpty && bash) {
      body.add(Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Text(label, style: sans(15, height: 1.4, color: AppColors.fg2)),
      ));
    }
    if (input != null) {
      body.add(Padding(
        padding: const EdgeInsets.only(top: 10),
        child: _InputLine(
            icon: _railIcon(step),
            text: input,
            onCopy: () => copy(input)),
      ));
    }
    if (bash) {
      if (out.isNotEmpty || !step.running) {
        body.add(Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _OutBlock(
            onCopy: out.isEmpty ? null : () => copy(out),
            child: _capped(out.isEmpty ? 'No output' : out, 40),
          ),
        ));
        if (out.split('\n').length > 40) {
          body.add(Align(
              alignment: Alignment.centerLeft,
              child: link('Show all', () => _openFull(context, step))));
        }
      }
    } else {
      final framed = !const {'change_files', 'view_image', 'present_file'}
          .contains(toolBaseName(step.tool));
      body.add(Padding(
        padding: EdgeInsets.only(top: input == null ? 14 : 8),
        child: framed
            ? _OutBlock(
                onCopy: output == null || output.trim().isEmpty
                    ? null
                    : () => copy(output),
                child: _body(context, step),
              )
            : _body(context, step),
      ));
      if (file != null) {
        body.add(Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Align(
              alignment: Alignment.centerLeft,
              child: link('Open file', () => onOpenFile!(file))),
        ));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitleBar(
          title: stepTitle(step),
          subtitle: status,
          leadingIcon: kAndroidLook ? 'arrow-left' : 'chevron-left',
          leadingLabel: 'Back',
          onLeading: onBack,
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                20, 0, 20, 20 + MediaQuery.of(context).padding.bottom),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final step = steps[index];
    final tone = _stepTone(step);
    final chip = stepChip(step);
    final files = toolBaseName(step.tool) == 'change_files'
        ? fileChanges([step])
        : const <FileChange>[];
    final added = files.fold<int>(0, (n, c) => n + c.added);
    final removed = files.fold<int>(0, (n, c) => n + c.removed);
    final dur = stepDuration(step);
    final single = files.length == 1 ? files.first.path : null;
    final canOpenFile = single != null && onOpenFile != null;
    if (kMobile) {
      return _phoneDetail(context, step, tone, chip, added, removed, dur,
          canOpenFile ? single : null);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: Row(children: [
            _RoundButton(
                icon: 'chevron-left', onTap: onBack, size: kMobile ? 40 : 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(stepTitle(step),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(17, weight: W.title, color: AppColors.fg1)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text('${index + 1} of ${steps.length}',
                style: mono(kMobile ? 13 : 11, color: AppColors.fg3)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            if (added > 0) _Pill('+$added', tone: _Tone.ok),
            if (removed > 0) _Pill('−$removed', tone: _Tone.bad),
            if (step.running)
              Text('Running', style: sans(13, color: AppColors.fg2)),
            if (tone == _Tone.bad && chip != null)
              _Pill(chip.text.split(' · ').last, tone: _Tone.bad),
            if (dur != null) _Pill(dur),
          ]),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: _body(context, step),
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(
              16, 12, 16, 12 + MediaQuery.of(context).padding.bottom),
          child: Row(children: [
            _NavButton(
                icon: 'chevron-left',
                enabled: index > 0,
                onTap: () => onGo(index - 1)),
            const SizedBox(width: 10),
            Expanded(
              child: _WideButton(
                  icon: 'copy',
                  label: 'Copy',
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Clipboard.setData(ClipboardData(text: _copyText(step)));
                    toast(context, 'Copied');
                  }),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _WideButton(
                  icon: 'expand',
                  label: canOpenFile ? 'Open file' : 'Open full',
                  onTap: () => canOpenFile
                      ? onOpenFile!(single)
                      : _openFull(context, step)),
            ),
            const SizedBox(width: 10),
            _NavButton(
                icon: 'chevron-right',
                enabled: index < steps.length - 1,
                onTap: () => onGo(index + 1)),
          ]),
        ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap, this.size = 44});
  final String icon;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.border2)),
          child: AppIcon(icon, size: 18, color: AppColors.fg2),
        ),
      );
}

class _NavButton extends StatelessWidget {
  const _NavButton(
      {required this.icon, required this.enabled, required this.onTap});
  final String icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.35,
          child: Container(
            width: kMobile ? 48 : 28,
            height: kMobile ? 48 : 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: AppColors.surface3,
                borderRadius: BorderRadius.circular(kMobile ? 24 : 6)),
            child: AppIcon(icon, size: kMobile ? 18 : 13, color: AppColors.fg1),
          ),
        ),
      );
}

class _WideButton extends StatelessWidget {
  const _WideButton(
      {required this.icon, required this.label, required this.onTap});
  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: kMobile ? 44 : 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: AppColors.surface3,
              borderRadius: BorderRadius.circular(kMobile ? 22 : 6)),
          foregroundDecoration: Desk.buttonOutline(6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(icon, size: kMobile ? 18 : 13, color: AppColors.fg1),
            SizedBox(width: kMobile ? 8 : 6),
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(kMobile ? 15 : 12,
                      weight: W.label, color: AppColors.fg1)),
            ),
          ]),
        ),
      );
}
