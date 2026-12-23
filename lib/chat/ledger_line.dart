// "Ledger line": desktop tool activity as one sentence of hoverable phrases
// while finished, and a single 40px strip while a step is running.

import '../platform.dart' show kMobile;
import 'dart:async';

import 'package:flutter/material.dart';

import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../theme.dart';
import '../tool_activity.dart';
import 'model/step.dart';
import '../transcript.dart';
import '../widgets.dart';
import '../tap_detector.dart';
import '../app_activity.dart';

class LedgerPhrase {
  const LedgerPhrase({
    required this.kind,
    required this.indices,
    required this.text,
    this.failures = 0,
  });

  final StepKind kind;

  /// Positions in the step list this phrase covers.
  final List<int> indices;

  /// "searched 3 places"; the first phrase of a line starts capitalised.
  final String text;
  final int failures;

  String? get failNote => failures > 0 ? '($failures failed)' : null;
}

/// A skip did no work, so skips share one neutral group whatever their kind.
const _skippedGroup = (StepKind.other, ' skipped');

/// Group key: the kind, plus the tool name for tools with no kind of their own.
(StepKind, String) _groupOf(ToolStep s) {
  if (s.skipped) return _skippedGroup;
  final kind = stepKind(s);
  return (kind, kind == StepKind.other ? toolBaseName(s.tool) : '');
}

String _plural(int n, String one, String many) => n == 1 ? one : many;

String _base(String path) {
  final parts = path.split('/').where((e) => e.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

String? _pathArg(ToolStep s) {
  final a = s.args is Map ? s.args as Map : const {};
  final p = (a['path'] ?? a['AbsolutePath'] ?? a['SearchPath'] ?? '')
      .toString()
      .trim();
  return p.isEmpty ? null : p;
}

String _phraseText(StepKind kind, String tool, List<ToolStep> steps) {
  final n = steps.length;
  if ((kind, tool) == _skippedGroup) {
    return n == 1 ? 'skipped a step' : 'skipped $n steps';
  }
  switch (kind) {
    case StepKind.search:
      final paths = {for (final s in steps) _pathArg(s)}..remove(null);
      if (n == 1 && paths.length == 1) {
        return 'searched ${_base(paths.single!)}';
      }
      if (n == 1) return 'searched the code';
      return 'searched $n places';
    case StepKind.read:
      final paths = {for (final s in steps) _pathArg(s) ?? ''}..remove('');
      if (paths.length == 1) return 'read ${_base(paths.single)}';
      final count = paths.isEmpty ? n : paths.length;
      return count == 1 ? 'read a file' : 'read $count files';
    case StepKind.web:
      return 'searched the web';
    case StepKind.edit:
      final paths = <String>{
        for (final s in steps)
          for (final c in s.changes)
            if ((c['path'] ?? '').toString().isNotEmpty) c['path'].toString(),
      };
      final files = fileChanges(steps);
      if (paths.length == 1) {
        final name = _base(paths.single);
        final f = files.length == 1 ? files.single : null;
        if (f != null && (f.added > 0 || f.removed > 0)) {
          return 'edited $name +${f.added} −${f.removed}';
        }
        return 'edited $name';
      }
      final count = paths.isEmpty ? n : paths.length;
      return 'edited $count ${_plural(count, 'file', 'files')}';
    case StepKind.command:
      final tests =
          steps.where((s) => stepCommand(s)?.kind == CommandKind.test).length;
      if (tests == n) {
        return switch (n) {
          1 => 'ran tests',
          2 => 'ran tests twice',
          _ => 'ran tests $n times',
        };
      }
      return n == 1 ? 'ran a command' : 'ran $n commands';
    case StepKind.other:
      final label = tool.replaceAll('_', ' ');
      return n == 1 ? 'used $label' : 'used $label $n times';
  }
}

/// Steps of one kind fold into one phrase, in order of first appearance, so
/// a read-run-read-run loop reads as two phrases rather than four.
List<LedgerPhrase> ledgerPhrases(List<ToolStep> steps) {
  final groups = <(StepKind, String), List<int>>{};
  for (var i = 0; i < steps.length; i++) {
    groups.putIfAbsent(_groupOf(steps[i]), () => []).add(i);
  }
  final out = <LedgerPhrase>[];
  for (final e in groups.entries) {
    final group = [for (final k in e.value) steps[k]];
    var text = _phraseText(e.key.$1, e.key.$2, group);
    if (out.isEmpty) text = '${text[0].toUpperCase()}${text.substring(1)}';
    out.add(LedgerPhrase(
      kind: e.key.$1,
      indices: e.value,
      text: text,
      failures: group.where(stepFailed).length,
    ));
  }
  return out;
}

String _iconFor(StepKind k) => switch (k) {
      StepKind.search => 'search',
      StepKind.read => 'file-text',
      StepKind.web => 'globe',
      StepKind.edit => 'edit',
      StepKind.command => 'terminal',
      StepKind.other => 'activity',
    };

/// The live label of the strip: what is happening now, by kind.
String ledgerLiveLabel(ToolStep s) {
  final cmd = stepCommand(s);
  if (cmd != null) {
    switch (cmd.kind) {
      case CommandKind.test:
        return 'Running tests';
      case CommandKind.build:
        return 'Building';
      case CommandKind.check:
        return 'Checking';
      default:
    }
  }
  return switch (_groupOf(s).$1) {
    StepKind.edit => 'Editing',
    StepKind.read => 'Reading',
    StepKind.search => 'Searching',
    StepKind.web => 'Searching the web',
    StepKind.command => 'Running',
    StepKind.other => toolSentenceParts(s, running: true).$1,
  };
}

/// How a finished run ended: its icon, and words for anything but success.
({String icon, String? note}) ledgerOutcome(List<ToolStep> steps) {
  final stopped = steps.any(stepStopped);
  final failed = steps.where((s) => stepFailed(s) && !stepStopped(s)).length;
  if (stopped || failed > 0) {
    return (
      icon: stopped ? 'stop' : 'x',
      note: [if (failed > 0) '$failed failed', if (stopped) 'stopped']
          .join(', '),
    );
  }
  // A step without a result has not been seen to work.
  final unproven =
      steps.any((s) => s.running) || steps.every((s) => s.skipped);
  return (icon: unproven ? 'minus' : 'check', note: null);
}

/// Finished run: a sentence of phrases; hover previews, click opens in place.
class LedgerLine extends StatefulWidget {
  const LedgerLine({
    super.key,
    required this.rows,
    required this.steps,
    required this.open,
    required this.onTap,
    this.took,
    this.allRows,
  });

  /// Step rows, one per entry in [steps].
  final List<DenseToolRow> rows;

  /// Every row of the run, including non-tool rows, for the open-all view.
  final List<Widget>? allRows;
  final List<ToolStep> steps;
  final bool open;
  final VoidCallback onTap;
  final Duration? took;

  @override
  State<LedgerLine> createState() => _LedgerLineState();
}

class _LedgerLineState extends State<LedgerLine> {
  int? _phrase;

  // Kept after closing so the collapse animates the rows it was showing.
  int _shown = 0;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final phrases = ledgerPhrases(widget.steps);
    final took = widget.took ?? stepsDuration(widget.steps);
    final base = sans(kMobile ? 13 : 12,
        height: kMobile ? 1.45 : 17 / 12,
        color: kMobile ? AppColors.fg3 : AppColors.fg2,
        tabular: true);
    final spans = <InlineSpan>[];
    for (var i = 0; i < phrases.length; i++) {
      final p = phrases[i];
      if (i > 0) spans.add(TextSpan(text: ', ', style: base));
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: _PhraseTarget(
          phrase: p,
          steps: [for (final k in p.indices) widget.steps[k]],
          style: base,
          active: _phrase == i && !widget.open,
          onTap: () {
            if (widget.open) widget.onTap();
            setState(() {
              _phrase = _phrase == i && !widget.open ? null : i;
              _shown = i;
            });
          },
        ),
      ));
    }
    final shown = _shown < phrases.length ? phrases[_shown] : null;
    if (!kMobile) {
      // Desktop TC-01/02: one s1 surface, a state icon at x+14, the sentence
      // at x+32, mono duration at the right and expansion behind one hairline.
      final lifted = _phrase != null && !widget.open;
      final expanded = widget.open || lifted;
      final outcome = ledgerOutcome(widget.steps);
      // Steps read as quiet text flush with the column; a plate only when open.
      return Container(
        decoration: BoxDecoration(
          color: lifted
              ? AppColors.surface2
              : widget.open
                  ? AppColors.surface1
                  : null,
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (lifted) {
                  setState(() => _phrase = null);
                } else {
                  if (_phrase != null) setState(() => _phrase = null);
                  widget.onTap();
                }
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 30),
                child: Padding(
                  padding: expanded
                      ? const EdgeInsets.fromLTRB(10, 0, 4, 0)
                      : EdgeInsets.zero,
                  child: Row(children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: Center(
                        child: AppIcon(outcome.icon,
                            size: 13, color: AppColors.fg3),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: spans),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: base,
                      ),
                    ),
                    if (outcome.note != null) ...[
                      const SizedBox(width: 10),
                      Text(outcome.note!, style: base),
                    ],
                    if (took != null) ...[
                      const SizedBox(width: 10),
                      Text(formatWorkDuration(took),
                          style: mono(11, color: AppColors.fg3)),
                    ],
                    const SizedBox(width: 4),
                    SizedBox(
                      width: expanded ? 28 : 16,
                      height: 28,
                      child: Center(
                        child: DisclosureChevron(
                            open: expanded, size: 12, color: AppColors.fg3),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
            Reveal(
              show: widget.open,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(height: 1, color: AppColors.line),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
                    child: LedgerGantt(
                        steps: widget.steps,
                        rows: widget.rows,
                        total: took,
                        live: false),
                  ),
                ],
              ),
            ),
            Reveal(
              show: _phrase != null && !widget.open,
              child: shown == null
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(height: 1, color: AppColors.line),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
                          child: LedgerGantt(
                            live: false,
                            steps: [
                              for (final k in shown.indices) widget.steps[k]
                            ],
                            rows: [
                              for (final k in shown.indices) widget.rows[k]
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      );
    }
    // Finished run: the live strip's card settles into its done state.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          constraints: BoxConstraints(minHeight: kMobile ? 48 : 28),
          padding: const EdgeInsets.fromLTRB(0, 4, 4, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              TapDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  // Line tier: one fg2 icon, never a colour face or a red mark.
                  child: AppIcon('terminal',
                      size: kMobile ? 16 : 14, color: AppColors.fg2),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    ...spans,
                    if (phrases.isNotEmpty) TextSpan(text: '.', style: base),
                  ]),
                  style: base,
                ),
              ),
              if (took != null)
                TapDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTap,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: Text(formatWorkDuration(took),
                        style: sans(kMobile ? 13 : 12, color: AppColors.fg2)),
                  ),
                ),
              HoverSurface(
                radius: 6,
                onTap: widget.onTap,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: DisclosureChevron(
                      open: widget.open, size: 13, color: AppColors.fg3),
                ),
              ),
            ],
          ),
        ),
        Reveal(
          show: widget.open,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: LedgerGantt(
                steps: widget.steps, rows: widget.rows, total: took),
          ),
        ),
        Reveal(
          show: _phrase != null && !widget.open,
          child: shown == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                  child: LedgerGantt(
                    steps: [for (final k in shown.indices) widget.steps[k]],
                    rows: [for (final k in shown.indices) widget.rows[k]],
                  ),
                ),
        ),
      ],
    );
  }
}

class _PhraseTarget extends StatelessWidget {
  const _PhraseTarget({
    required this.phrase,
    required this.steps,
    required this.style,
    required this.active,
    required this.onTap,
  });

  final LedgerPhrase phrase;
  final List<ToolStep> steps;
  final TextStyle style;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tone = active ? AppColors.accent : AppColors.fg2;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Text.rich(TextSpan(children: [
          TextSpan(
            text: phrase.text,
            style: style.copyWith(
              color: tone,
              decoration: TextDecoration.none,
            ),
          ),
        ]),
            // The WidgetSpan around this already scales it.
            textScaler: kMobile ? null : TextScaler.noScaling),
      ),
    );
  }
}

/// Session facts the live strip needs but its rows do not carry.
class LedgerLiveScope extends InheritedWidget {
  const LedgerLiveScope({
    super.key,
    required super.child,
    this.agentId,
    this.startedAt,
    this.onStop,
  });

  final String? agentId;

  /// The turn's start, the elapsed fallback when steps carry no stamps.
  final String? startedAt;

  /// Interrupts the run; null when nothing is running or Stop is not ours.
  final VoidCallback? onStop;

  static LedgerLiveScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LedgerLiveScope>();

  @override
  bool updateShouldNotify(LedgerLiveScope old) =>
      agentId != old.agentId ||
      startedAt != old.startedAt ||
      (onStop == null) != (old.onStop == null);
}

String _clock(Duration d) {
  final s = d.inSeconds;
  if (s < 60) return '${s}s';
  final m = d.inMinutes;
  if (m < 60) return '${m}m ${s % 60}s';
  return '${d.inHours}h ${m % 60}m';
}

/// Steps as rows, each with its own track on the run's timeline, then a
/// one-line tally; a row opens its full step when [rows] are given.
class LedgerGantt extends StatefulWidget {
  const LedgerGantt(
      {super.key,
      required this.steps,
      this.rows,
      this.total,
      this.live = true});

  final List<ToolStep> steps;

  /// Full step rows, one per entry in [steps], opened by tapping a row.
  final List<Widget>? rows;

  /// Total shown in the tally; measured from the steps when null.
  final Duration? total;

  /// Whether a step without a result is still running, and so still timed.
  final bool live;

  @override
  State<LedgerGantt> createState() => _LedgerGanttState();
}

class _LedgerGanttState extends State<LedgerGantt> {
  int? _open;

  // Unstamped steps get equal slots by position.
  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final steps = widget.steps;
    final n = steps.length;
    final now = DateTime.now().millisecondsSinceEpoch;
    final starts = [for (final s in steps) s.startMs].whereType<int>();
    final t0 = starts.isEmpty ? null : starts.reduce((a, b) => a < b ? a : b);
    var t1 = t0 ?? 0;
    for (final s in steps) {
      final e = s.running && widget.live ? now : (s.endMs ?? s.startMs);
      if (e != null && e > t1) t1 = e;
    }
    String took(ToolStep s) {
      if (s.startMs == null || (s.running && !widget.live)) return '';
      final ms = (s.running ? now : (s.endMs ?? s.startMs!)) - s.startMs!;
      return ms < 10000
          ? '${(ms / 1000).toStringAsFixed(1)}s'
          : _clock(Duration(milliseconds: ms));
    }

    final tally = <StepKind, int>{};
    for (final s in steps) {
      tally.update(_groupOf(s).$1, (v) => v + 1, ifAbsent: () => 1);
    }
    String noun(StepKind k, int c) => switch (k) {
          StepKind.read => _plural(c, 'read', 'reads'),
          StepKind.search => _plural(c, 'search', 'searches'),
          StepKind.web => _plural(c, 'web lookup', 'web lookups'),
          StepKind.edit => _plural(c, 'edit', 'edits'),
          StepKind.command => _plural(c, 'command', 'commands'),
          StepKind.other => _plural(c, 'other step', 'other steps'),
        };
    final el =
        widget.total ?? (t0 == null ? null : Duration(milliseconds: t1 - t0));

    Widget row(int i) {
      final s = steps[i];
      final (verb, obj) = toolSentenceParts(s);
      final target =
          obj.isNotEmpty ? obj : (verb.contains(' ') ? '' : stepTarget(s));
      final raw = widget.rows != null && i < widget.rows!.length
          ? widget.rows![i]
          : null;
      // The line already names the step; open straight to its output.
      // The peek sits on surface2, so the block takes the sunken tone.
      final Widget? detail = raw is DenseToolRow
          ? toolRowBody(raw, fill: AppColors.surface1)
          : raw;
      final line = Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
        child: Row(children: [
          AppIcon(_iconFor(_groupOf(s).$1), size: 14, color: AppColors.fg2),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: target.isEmpty ? verb : '$verb  ',
                    style: sans(12.5,
                        color: target.isEmpty ? AppColors.fg2 : AppColors.fg3)),
                if (target.isNotEmpty)
                  TextSpan(text: target, style: mono(12, color: AppColors.fg1)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 44,
            child: Text(took(s),
                textAlign: TextAlign.right,
                style: mono(11.5, color: AppColors.fg3)),
          ),
        ]),
      );
      if (detail == null) return line;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HoverSurface(
            radius: 6,
            onTap: () => setState(() => _open = _open == i ? null : i),
            child: line,
          ),
          Reveal(
            show: _open == i,
            child: Padding(
              // Lines the block up with the step text after the icon.
              padding: const EdgeInsets.fromLTRB(28, 2, 4, 6),
              child: raw is DenseToolRow
                  ? detail
                  : WorkSteps(rows: [detail], header: false),
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < n; i++) row(i),
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 2),
          decoration: BoxDecoration(
              border: Border(top: BorderSide(color: AppColors.line))),
          child: Row(children: [
            for (final e in tally.entries) ...[
              Text('${e.value} ${noun(e.key, e.value)}',
                  style: sans(12, color: AppColors.fg3)),
              const SizedBox(width: 12),
            ],
            const Spacer(),
            if (el != null)
              Text(_clock(el), style: mono(11.5, color: AppColors.fg3)),
          ]),
        ),
      ],
    );
  }
}

/// Running run: what is happening in words, the command and the elapsed time.
/// On desktop a click opens the steps beneath, and the composer has Stop. The
/// phone strip carries Peek and Stop.
class LedgerStrip extends StatefulWidget {
  const LedgerStrip({super.key, required this.rows, required this.steps});

  final List<Widget> rows;
  final List<ToolStep> steps;

  @override
  State<LedgerStrip> createState() => _LedgerStripState();
}

class _LedgerStripState extends State<LedgerStrip> {
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  Timer? _tick;
  bool _pinned = false;

  @override
  void initState() {
    super.initState();
    _tick = ActivityPoll(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _togglePeek() {
    if (!mounted) return;
    if (_pinned) {
      setState(() => _pinned = false);
      return;
    }
    _portal.isShowing ? _portal.hide() : _portal.show();
    setState(() {});
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;

  Duration? _elapsed() {
    int? first;
    for (final s in widget.steps) {
      if (s.startMs != null) {
        first = s.startMs;
        break;
      }
    }
    if (first == null) {
      final t = DateTime.tryParse(LedgerLiveScope.of(context)?.startedAt ?? '');
      if (t == null) return null;
      first = t.millisecondsSinceEpoch;
    }
    final ms = _now - first;
    return ms < 0 ? Duration.zero : Duration(milliseconds: ms);
  }

  Widget _btn(String icon, String label, VoidCallback? onTap,
          {bool filled = false}) =>
      HoverSurface(
        radius: 6,
        onTap: onTap,
        child: Container(
          height: kMobile ? 24 : null,
          constraints: const BoxConstraints(minHeight: 28),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: filled
              ? BoxDecoration(
                  color: AppColors.surface3,
                  borderRadius: BorderRadius.circular(6))
              : null,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(icon, size: 13, color: AppColors.fg2),
            const SizedBox(width: 6),
            Text(label, style: sans(12, weight: W.label, color: AppColors.fg2)),
          ]),
        ),
      );

  Widget _peekPanel() => TapRegion(
        groupId: _link,
        onTapOutside: (_) {
          if (!mounted) return;
          _portal.hide();
          setState(() {});
        },
        child: Container(
          width: 470,
          constraints: const BoxConstraints(maxHeight: 340),
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.line),
            boxShadow: overlayShadow,
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 6, 4),
              child: Row(children: [
                Expanded(
                    child: Text('Steps so far',
                        style:
                            sans(12, weight: W.label, color: AppColors.fg2))),
                HoverSurface(
                  radius: 6,
                  onTap: () {
                    _portal.hide();
                    setState(() => _pinned = true);
                  },
                  child: Container(
                    constraints: BoxConstraints(minHeight: kMobile ? 0 : 28),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Row(children: [
                      AppIcon('pin', size: 12, color: AppColors.fg3),
                      const SizedBox(width: 4),
                      Text('Pin', style: sans(11.5, color: AppColors.fg3)),
                    ]),
                  ),
                ),
              ]),
            ),
            Flexible(
              child: SingleChildScrollView(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: LedgerGantt(
                    steps: widget.steps, rows: widget.rows, total: _elapsed()),
              ),
            ),
          ]),
        ),
      );

  /// Laid out as the finished [LedgerLine], so the run settles in place.
  Widget _deskRow(String label, String target, Duration? el) => Container(
        key: const ValueKey('ledger-strip'),
        decoration: BoxDecoration(
          color: _pinned ? AppColors.surface1 : null,
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DeskPress(
              onTap: () => setState(() => _pinned = !_pinned),
              builder: (context, state) => Container(
                constraints: const BoxConstraints(minHeight: 30),
                padding: _pinned
                    ? const EdgeInsets.fromLTRB(10, 0, 4, 0)
                    : EdgeInsets.zero,
                foregroundDecoration: deskFocusRing(state.focus, 8),
                child: Row(children: [
                  Expanded(
                    child: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                              text: label,
                              style: sans(12, color: AppColors.fg1)),
                          if (target.isNotEmpty) ...[
                            const WidgetSpan(child: SizedBox(width: 10)),
                            TextSpan(
                                text: target,
                                style: mono(12, color: AppColors.fg2)),
                          ],
                        ]),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis),
                  ),
                  if (el != null) ...[
                    const SizedBox(width: 10),
                    Text(_clock(el), style: mono(12, color: AppColors.fg3)),
                  ],
                  const SizedBox(width: 4),
                  SizedBox(
                    width: _pinned ? 28 : 16,
                    height: 28,
                    child: Center(
                      child: DisclosureChevron(
                          open: _pinned, size: 12, color: AppColors.fg3),
                    ),
                  ),
                ]),
              ),
            ),
            Reveal(
              key: const ValueKey('ledger-gantt'),
              show: _pinned,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(height: 1, color: AppColors.line),
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: LedgerGantt(
                        steps: widget.steps, rows: widget.rows, total: el),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final scope = LedgerLiveScope.of(context);
    final steps = widget.steps;
    ToolStep? live;
    for (final s in steps.reversed) {
      if (s.running) {
        live = s;
        break;
      }
    }
    // No call in flight: the model is between steps.
    final label = live == null ? 'Thinking' : ledgerLiveLabel(live);
    final target = live == null ? '' : stepTarget(live);
    final el = _elapsed();
    if (!kMobile) return _deskRow(label, target, el);
    final peekOpen = _portal.isShowing || _pinned;

    // Keyed so inserting the clock or progress controls before it never remounts _portal.
    final strip = Container(
      key: const ValueKey('ledger-strip'),
      constraints: BoxConstraints(minHeight: kMobile ? 48 : 28),
      padding: EdgeInsets.only(left: kMobile ? 0 : 10, right: 3),
      decoration: kMobile
          ? null
          : BoxDecoration(
              color: AppColors.surface1,
              borderRadius: BorderRadius.circular(8),
            ),
      child: Row(children: [
        SizedBox(
          width: kMobile ? 16 : 14,
          height: kMobile ? 16 : 14,
          child: Center(child: RunSpinner(size: 12, color: AppColors.fg2)),
        ),
        const SizedBox(width: 8),
        // One line so a long label (any tool name) truncates the target first, never overflows.
        Expanded(
          child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: label,
                    style: sans(kMobile ? 13 : 12,
                        weight: kMobile ? W.label : W.body,
                        color: AppColors.fg1)),
                if (target.isNotEmpty) ...[
                  const WidgetSpan(child: SizedBox(width: 10)),
                  TextSpan(text: target, style: mono(12, color: AppColors.fg2)),
                ],
              ]),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis),
        ),
        const SizedBox(width: 10),
        if (el != null) ...[
          Text(_clock(el),
              style: mono(kMobile ? 12 : 11, color: AppColors.fg3)),
          const SizedBox(width: 8),
        ],
        // Keyed so toggling the progress bar or clock before it never remounts _portal.
        CompositedTransformTarget(
          key: const ValueKey('ledger-peek-portal'),
          link: _link,
          child: OverlayPortal(
            controller: _portal,
            overlayChildBuilder: (_) => CompositedTransformFollower(
              link: _link,
              targetAnchor: Alignment.topRight,
              followerAnchor: Alignment.bottomRight,
              offset: const Offset(0, -8),
              child: Align(
                  alignment: Alignment.bottomRight,
                  child: Material(
                      type: MaterialType.transparency, child: _peekPanel())),
            ),
            child: TapRegion(
              groupId: _link,
              child:
                  _btn('eye', 'Peek', _togglePeek, filled: peekOpen),
            ),
          ),
        ),
        if (scope?.onStop != null) ...[
          const SizedBox(width: 2),
          _btn('stop', 'Stop', scope!.onStop),
        ],
      ]),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        strip,
        Reveal(
          key: const ValueKey('ledger-gantt'),
          show: _pinned,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: LedgerGantt(
                steps: widget.steps, rows: widget.rows, total: _elapsed()),
          ),
        ),
      ],
    );
  }
}
