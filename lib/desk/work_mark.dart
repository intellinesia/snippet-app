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
/// Three looks were tried for the working state; [WorkMark.look] picks the
/// one the app uses and the others stay for side-by-side pictures.
enum WorkLook {
  /// A small rounded square that breathes in and out.
  breath,

  /// Three dots that light in turn.
  dots,

  /// A 2 by 2 grid whose cells light in turn.
  grid,
}

/// Where the work stands.
enum WorkState { working, waiting, failed, stopped, done }

/// The box every mark sits in, so words after it start on one line.
const double kWorkMark = 16;

class WorkMark extends StatefulWidget {
  const WorkMark({
    super.key,
    this.state = WorkState.working,
    this.color,
    this.look,
    this.size = kWorkMark,
  });

  final WorkState state;

  /// The working colour; the app's quiet text colour when not given.
  final Color? color;

  /// Which look; the app's own ([appLook]) when not given.
  final WorkLook? look;

  final double size;

  /// The look the app uses.
  static const WorkLook appLook = WorkLook.dots;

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
  final _c = AmbientLoop(const Duration(milliseconds: 1200));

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
    final look = widget.look ?? WorkMark.appLook;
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
                  look: working ? look : null,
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
  _WorkPainter({required this.look, required this.phase, required this.color});

  /// Null: a still dot in [color].
  final WorkLook? look;

  /// Null: the still form of [look].
  final double? phase;
  final Color color;

  // How lit a cell is, 0 to 1, when the light sits at [at] of [n] cells
  // going round: full on its own cell, falling off over one cell either side.
  static double _lit(double at, int i, int n) {
    var d = (at - i).abs();
    d = math.min(d, n - d);
    return math.max(0, 1 - d).toDouble();
  }

  Paint _paint(double lit) => Paint()
    ..color = color.withValues(alpha: color.a * (.28 + .72 * lit));

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final s = size.width / kWorkMark;
    switch (look) {
      case null:
        // Its left side where the first of the three dots starts, so it sits
        // on the same edge as the working mark it replaces.
        canvas.drawCircle(
            c + Offset((-5.5 - 1.5 + 3.5) * s, 0), 3.5 * s, Paint()..color = color);
      case WorkLook.breath:
        // In and out over the whole period; still at its fullest.
        final t = phase == null ? 1.0 : .5 - .5 * math.cos(phase! * 2 * math.pi);
        final side = (5 + 2 * t) * s;
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromCenter(center: c, width: side, height: side),
                Radius.circular(2 * s)),
            Paint()..color = color.withValues(alpha: color.a * (.45 + .55 * t)));
      case WorkLook.dots:
        // Three dots 3 wide, 2.5 apart, each lifting a beat after the last
        // with a long rest between: the phone's own calm pulse. Still: the
        // middle one lit.
        for (var i = 0; i < 3; i++) {
          final double lift;
          if (phase == null) {
            lift = i == 1 ? 1 : 0;
          } else {
            final p = (phase! - i * .16) % 1.0;
            lift = p < .4 ? math.sin(p / .4 * math.pi) : 0;
          }
          canvas.drawCircle(c + Offset((i - 1) * 5.5 * s, 0),
              1.5 * s * (.85 + .15 * lift), _paint(lift));
        }
      case WorkLook.grid:
        // Four cells 5 wide, 2 apart, lit clockwise from the top left.
        // Still: the top left and bottom right lit.
        const order = [Offset(-1, -1), Offset(1, -1), Offset(1, 1), Offset(-1, 1)];
        for (var i = 0; i < 4; i++) {
          final lit = phase == null ? (i.isEven ? 1.0 : 0.0) : _lit(phase! * 4, i, 4);
          final o = c + order[i] * (3.5 * s);
          canvas.drawRRect(
              RRect.fromRectAndRadius(
                  Rect.fromCenter(center: o, width: 5 * s, height: 5 * s),
                  Radius.circular(1.4 * s)),
              _paint(lit));
        }
    }
  }

  @override
  bool shouldRepaint(_WorkPainter old) =>
      old.look != look || old.phase != phase || old.color != color;
}
