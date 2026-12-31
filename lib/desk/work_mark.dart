import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../ambient_loop.dart';
import '../desk_tokens.dart';
import '../theme.dart';
import 'desk_status_row.dart' show DeskStatusInk;

/// The one mark that says an agent is working, and what it turns into when
/// the work stops: a still dot in the state's colour, in the same box, so
/// the row never moves.
///
/// Working is a small 2 by 2 grid whose cells light in turn. Its left side
/// sits where a row's 14 point icon starts, one point into the 16 box, so
/// every row's mark lines up on the message box's edge.
/// Where the work stands.
enum WorkState { working, waiting, failed, stopped, done }

/// The box every mark sits in, so words after it start on one line.
const double kWorkMark = 16;

class WorkMark extends StatefulWidget {
  const WorkMark({
    super.key,
    this.state = WorkState.working,
    this.color,
    this.size = kWorkMark,
  });

  final WorkState state;

  /// The working colour; the app's quiet text colour when not given.
  final Color? color;

  final double size;

  /// Pins the working phase (0 to 1) for pictures. Null in the app.
  @visibleForTesting
  static double? debugPhase;

  /// What the mark says to a screen reader.
  static String label(WorkState s) => switch (s) {
        WorkState.working => 'Working',
        WorkState.waiting => 'Waiting on you',
        WorkState.failed => 'Failed',
        WorkState.stopped => 'Stopped',
        WorkState.done => 'Done',
      };

  @override
  State<WorkMark> createState() => _WorkMarkState();
}

class _WorkMarkState extends State<WorkMark> {
  final _c = AmbientLoop(const Duration(milliseconds: 1600));

  bool get _moving =>
      widget.state == WorkState.working &&
      WorkMark.debugPhase == null &&
      !reduceMotion(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c.bind(context);
    _sync();
  }

  @override
  void didUpdateWidget(WorkMark old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() => _moving ? _c.start() : _c.stop(at: 0);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Color get _ink => switch (widget.state) {
        WorkState.working =>
          widget.color ?? AppColors.fg2.withValues(alpha: .9),
        WorkState.waiting => Desk.needsLabel,
        WorkState.failed => DeskStatusInk.blocked,
        WorkState.stopped => DeskStatusInk.quiet,
        WorkState.done => DeskStatusInk.done,
      };

  @override
  Widget build(BuildContext context) {
    final still = !_moving;
    final working = widget.state == WorkState.working;
    return Semantics(
      label: WorkMark.label(widget.state),
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox.square(
            key: ValueKey('work-mark-${widget.state.name}'),
            dimension: widget.size,
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) => CustomPaint(
                painter: _WorkPainter(
                  working: working,
                  phase: WorkMark.debugPhase ?? (still ? null : _c.value),
                  color: _ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkPainter extends CustomPainter {
  _WorkPainter(
      {required this.working, required this.phase, required this.color});

  /// False: a still dot in [color].
  final bool working;

  /// Null: the grid's still form.
  final double? phase;
  final Color color;

  // How lit cell [i] of [n] is, 0 to 1, when the light sits at [at] going
  // round: full on its own cell, falling off over one cell either side.
  static double _lit(double at, int i, int n) {
    var d = (at - i).abs();
    d = math.min(d, n - d);
    return math.max(0, 1 - d).toDouble();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / kWorkMark;
    final mid = size.height / 2;
    if (!working) {
      // Its left side one point in, where the grid and a row's icon start.
      canvas.drawCircle(Offset(4.5 * s, mid), 3.5 * s, Paint()..color = color);
      return;
    }
    // Four cells 6 wide, 2 apart: 14 in all, from one point in. They light
    // clockwise from the top left; still, the top left and bottom right.
    const order = [(0, 0), (1, 0), (1, 1), (0, 1)];
    for (var i = 0; i < 4; i++) {
      final lit = phase == null
          ? (i.isEven ? 1.0 : 0.0)
          : _lit(phase! * 4, i, 4);
      final (cx, cy) = order[i];
      final r = Rect.fromLTWH((1 + cx * 8) * s, mid + (cy == 0 ? -7 : 1) * s,
          6 * s, 6 * s);
      canvas.drawRRect(
          RRect.fromRectAndRadius(r, Radius.circular(1.6 * s)),
          Paint()
            ..color = color.withValues(alpha: color.a * (.28 + .72 * lit)));
    }
  }

  @override
  bool shouldRepaint(_WorkPainter old) =>
      old.working != working || old.phase != phase || old.color != color;
}
