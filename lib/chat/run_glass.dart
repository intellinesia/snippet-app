// Phone: a run's tools as small overlapping circles under the message they
// led to, on the chat's right edge, and the floating glass that opens over
// the chat to show them. Messages with other agents ride along as faces and
// open into the same glass as real bubbles. The circles, the faces, the
// glass, its grow-out route and the step rows' facts and details are the
// desktop's own; the phone sizes them for a finger.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_popover.dart' show DeskGlass;
import '../chat/signal_row.dart' show agentDisplayName, agentNames;
import '../desk/reader/agent_notes.dart' show AgentNote, FaceDot;
import '../desk/reader/work_log.dart'
    show
        StepDot,
        WorkRow,
        WorkState,
        runKinds,
        showClusterGlass,
        stepDetail,
        workRows;
import '../desk_tokens.dart' show Desk;
import '../mochi.dart';
import '../platform.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../tool_activity.dart';
import '../widgets.dart' show tapHaptic;
import 'model/step.dart' show stepStopped;

const double _step = StepDot.size - 4;

String _name(String id) => agentDisplayName(id, agentNames.value);

bool _failed(ToolStep s) => s.failed && !stepStopped(s);

/// A run's circles and the faces of the agents its message heard from,
/// on one line at the chat's right edge, under the message. One tap opens
/// the glass; each mark is a finger-sized target.
class PhoneRunTag extends StatefulWidget {
  const PhoneRunTag(
      {super.key, this.steps = const [], this.notes = const [], this.floor});
  final List<ToolStep> steps;
  final List<AgentNote> notes;

  /// The top of what the glass must leave in view: the ask, the composer.
  final double? Function()? floor;

  @override
  State<PhoneRunTag> createState() => _PhoneRunTagState();
}

class _PhoneRunTagState extends State<PhoneRunTag> {
  final _faces = GlobalKey();
  final _dots = GlobalKey();
  bool _open = false;

  Future<void> _show(GlobalKey from, {required bool notes}) async {
    final box = from.currentContext?.findRenderObject();
    final tag = context.findRenderObject();
    if (box is! RenderBox || !box.attached || _open) return;
    final at = box.localToGlobal(Offset.zero) & box.size;
    final right = tag is RenderBox
        ? tag.localToGlobal(Offset(tag.size.width, 0)).dx
        : at.right;
    tapHaptic();
    setState(() => _open = true);
    await showClusterGlass(context,
        from: at.inflate(3),
        right: right,
        floor: widget.floor?.call(),
        builder: (appear) => notes
            ? PhoneNotesGlass(notes: widget.notes, appear: appear)
            : PhoneStepsGlass(steps: widget.steps, appear: appear));
    if (mounted) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final steps = widget.steps;
    final notes = widget.notes;
    final failed = steps.where(_failed).length;
    final quiet = sans(13, height: 18 / 13, color: Desk.time, tabular: true);
    final out = <Widget>[];
    if (notes.isNotEmpty) {
      final who = <String>[];
      for (final n in notes) {
        if (!who.contains(n.agentId)) who.add(n.agentId);
      }
      final shown = who.take(3).toList();
      final allOut = notes.every((n) => n.outbound);
      out.add(_Target(
        key: const ValueKey('run-faces'),
        label: '${notes.length} ${notes.length == 1 ? 'message' : 'messages'} '
            '${allOut ? 'to' : 'with'} ${who.map(_name).join(', ')}',
        onTap: () => _show(_faces, notes: true),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Opacity(
            opacity: _open ? 0 : 1,
            child: SizedBox(
              key: _faces,
              width: FaceDot.size + (shown.length - 1) * _step,
              height: FaceDot.size,
              child: Stack(clipBehavior: Clip.none, children: [
                for (var i = shown.length - 1; i >= 0; i--)
                  Positioned(
                      left: i * _step,
                      child: FaceDot(shown[i], ringed: true, out: allOut)),
              ]),
            ),
          ),
          const SizedBox(width: 6),
          Text('${notes.length}', style: quiet),
        ]),
      ));
    }
    if (steps.isNotEmpty) {
      final kinds = runKinds(steps);
      final more = kinds.length > 4 ? kinds.length - 3 : 0;
      final dots = more > 0 ? _keepFailed(kinds, 3) : kinds;
      final n = dots.length + (more > 0 ? 1 : 0);
      out.add(_Target(
        key: const ValueKey('run-marks'),
        label: [
          '${steps.length} ${steps.length == 1 ? 'step' : 'steps'}',
          if (failed > 0) '$failed failed',
        ].join(', '),
        onTap: () => _show(_dots, notes: false),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Opacity(
            opacity: _open ? 0 : 1,
            child: SizedBox(
              key: _dots,
              width: StepDot.size + (n - 1) * _step + (more > 0 ? 8 : 0),
              height: StepDot.size,
              child: Stack(clipBehavior: Clip.none, children: [
                if (more > 0)
                  Positioned(left: dots.length * _step, child: _More(more)),
                for (var i = dots.length - 1; i >= 0; i--)
                  Positioned(
                      left: i * _step,
                      child: StepDot(dots[i].kind,
                          failed: dots[i].failed, ringed: true)),
              ]),
            ),
          ),
          const SizedBox(width: 8),
          Text('${steps.length}', style: quiet),
          if (failed > 0) ...[
            Text(' · ', style: quiet),
            Text('$failed failed',
                style: quiet.copyWith(color: AppColors.danger)),
          ],
        ]),
      ));
    }
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Align(
        alignment: Alignment.centerRight,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final (i, w) in out.indexed) ...[
            if (i > 0) const SizedBox(width: 6),
            w,
          ],
        ]),
      ),
    );
  }
}

/// The first [n] kinds, but a kind that failed keeps its own circle.
List<({String kind, bool failed, int n})> _keepFailed(
    List<({String kind, bool failed, int n})> all, int n) {
  final keep = <int>{
    for (final (i, k) in all.indexed)
      if (k.failed) i
  };
  for (var i = 0; i < all.length && keep.length < n; i++) {
    keep.add(i);
  }
  final pick = keep.toList()..sort();
  return [for (final i in pick.take(math.max(n, 1))) all[i]];
}

class _More extends StatelessWidget {
  const _More(this.n);
  final int n;
  @override
  Widget build(BuildContext context) => Container(
        height: StepDot.size,
        constraints: const BoxConstraints(minWidth: StepDot.size),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
            color: Color.alphaBlend(
                AppColors.fg1.withValues(alpha: .1), AppColors.surface1),
            border: Border.all(color: AppColors.surface1, width: 1.5),
            borderRadius: BorderRadius.circular(StepDot.size / 2)),
        alignment: Alignment.center,
        child: Text('+$n',
            style: sans(10.5, height: 1, color: AppColors.fg2, tabular: true)),
      );
}

/// A finger-sized target around a small mark.
class _Target extends StatelessWidget {
  const _Target(
      {super.key,
      required this.label,
      required this.onTap,
      required this.child});
  final String label;
  final VoidCallback onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        hint: 'Opens the details',
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: kTapTarget, minWidth: 44),
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Align(
                  widthFactor: 1,
                  alignment: Alignment.centerRight,
                  child: child),
            ),
          ),
        ),
      );
}

/// The glass's own frame: the app's menu glass, its words faded at the
/// top and bottom edges when there is more to scroll.
class _PhoneGlass extends StatefulWidget {
  const _PhoneGlass(
      {required this.label, required this.appear, required this.children});
  final String label;
  final Animation<double> appear;
  final List<Widget> children;

  @override
  State<_PhoneGlass> createState() => _PhoneGlassState();
}

class _PhoneGlassState extends State<_PhoneGlass> {
  final _scroll = ScrollController();
  bool _top = false, _bottom = false;

  void _edges() {
    if (!mounted || !_scroll.hasClients) return;
    final p = _scroll.position;
    final top = p.pixels > 1;
    final bottom = p.pixels < p.maxScrollExtent - 1;
    if (top != _top || bottom != _bottom) {
      setState(() {
        _top = top;
        _bottom = bottom;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_edges);
    WidgetsBinding.instance.addPostFrameCallback((_) => _edges());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const fade = 22.0;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: widget.label,
      child: DeskGlass(
        radius: 18,
        tint: Desk.light ? const Color(0xEBF7F7F8) : const Color(0xF0141518),
        child: FadeTransition(
          opacity: widget.appear,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _edges());
              return false;
            },
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) {
                final f = fade / math.max(r.height, fade * 2);
                return LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    _top ? Colors.transparent : Colors.black,
                    Colors.black,
                    Colors.black,
                    _bottom ? Colors.transparent : Colors.black,
                  ],
                  stops: [0, f, 1 - f, 1],
                ).createShader(r);
              },
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: widget.children,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A run's steps in the glass: one short line each, its circle at the
/// left; a step opens in place to its output, changes or error.
class PhoneStepsGlass extends StatefulWidget {
  const PhoneStepsGlass({super.key, required this.steps, required this.appear});
  final List<ToolStep> steps;
  final Animation<double> appear;
  @override
  State<PhoneStepsGlass> createState() => _PhoneStepsGlassState();
}

class _PhoneStepsGlassState extends State<PhoneStepsGlass> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final rows = workRows(
        [for (final (i, s) in widget.steps.indexed) ('$i', s)],
        live: false);
    return _PhoneGlass(
      label: 'Steps',
      appear: widget.appear,
      children: [
        for (final r in rows)
          _StepRow(
            key: ValueKey('glass-step-${r.id}'),
            row: r,
            open: _open == r.id,
            onTap: () => setState(() => _open = _open == r.id ? null : r.id),
          ),
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow(
      {super.key, required this.row, required this.open, required this.onTap});
  final WorkRow row;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final failed = r.state == WorkState.failed;
    final words = r.subject.isEmpty ? r.verb : '${r.verb} ${r.subject}';
    final fs = r.facts.where((f) => !failed || f != 'Failed').toList();
    final diff = fs.isNotEmpty &&
        fs.every(
            (f) => f.startsWith('+') || f.startsWith('-') || f.startsWith('−'));
    final detail = open ? stepDetail(r, max: 14) : null;
    final tone = failed ? AppColors.danger : AppColors.fg1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Semantics(
        button: true,
        expanded: open,
        label: words,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            decoration: BoxDecoration(
              color: open
                  ? AppColors.fg1.withValues(alpha: Desk.light ? .06 : .07)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: kTapTarget),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(children: [
                      StepDot(r.icon, failed: failed),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(words,
                            maxLines: open ? 3 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(15,
                                height: 20 / 15,
                                color:
                                    failed ? AppColors.danger : AppColors.fg1)),
                      ),
                      if (fs.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Text.rich(
                            TextSpan(children: [
                              for (final (k, f) in fs.indexed) ...[
                                if (k > 0) TextSpan(text: diff ? ' ' : ' · '),
                                TextSpan(
                                    text: f,
                                    style: TextStyle(
                                        color: failed
                                            ? AppColors.danger
                                            : f.startsWith('+')
                                                ? AppColors.diffAddFg
                                                : f.startsWith('-') ||
                                                        f.startsWith('−')
                                                    ? AppColors.diffDelFg
                                                    : AppColors.fg3)),
                              ],
                            ]),
                            style: sans(13,
                                height: 18 / 13,
                                color: AppColors.fg3,
                                tabular: true)),
                      ],
                    ]),
                  ),
                ),
                if (detail != null)
                  Container(
                    margin: const EdgeInsets.fromLTRB(36, 0, 8, 10),
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    decoration: BoxDecoration(
                      color: tone.withValues(
                          alpha: failed ? .12 : (Desk.light ? .05 : .06)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: detail,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Messages with other agents in the glass, as real bubbles: theirs at the
/// left with their face and name, this agent's to them at the right, both
/// grey (only your own messages are blue).
class PhoneNotesGlass extends StatelessWidget {
  const PhoneNotesGlass({super.key, required this.notes, required this.appear});
  final List<AgentNote> notes;
  final Animation<double> appear;

  @override
  Widget build(BuildContext context) => _PhoneGlass(
        label: 'Messages with other agents',
        appear: appear,
        children: [for (final n in notes) _NoteBubble(n)],
      );
}

class _NoteBubble extends StatelessWidget {
  const _NoteBubble(this.note);
  final AgentNote note;

  @override
  Widget build(BuildContext context) {
    final name = _name(note.agentId);
    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.fg1
            .withValues(alpha: note.outbound ? .06 : (Desk.light ? .07 : .09)),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(note.body, style: sans(15, height: 1.4, color: AppColors.fg1)),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(note.outbound ? 48 : 10, 6, 10, 6),
      child: Column(
        crossAxisAlignment:
            note.outbound ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(
                left: note.outbound ? 0 : 36, right: 4, bottom: 4),
            child: Text(note.outbound ? 'To $name' : name,
                style: sans(12.5, color: AppColors.fg3)),
          ),
          if (note.outbound)
            bubble
          else
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              AgentMochi(note.agentId, size: 28),
              const SizedBox(width: 8),
              Flexible(child: bubble),
            ]),
        ],
      ),
    );
  }
}
