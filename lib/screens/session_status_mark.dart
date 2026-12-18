import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';
import 'session_list_row.dart' show sessionNeedsYou;
import 'shell_nav.dart' show sessionBusy;

enum SessionMark { needsYou, running, done, idle }

/// A quiet 14px status glyph, drawn rather than picked from the icon set so
/// the four states read as one family: a ring for idle, a half disc for
/// running, an amber ring with a dot for needs you, a filled disc with a
/// check for done.
class SessionStatusMark extends StatelessWidget {
  const SessionStatusMark(this.mark, {super.key, this.size = 14});
  final SessionMark mark;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(
            painter: _MarkPainter(mark, switch (mark) {
          SessionMark.needsYou => AppColors.run,
          SessionMark.running => AppColors.fg2,
          SessionMark.done => AppColors.fg3,
          SessionMark.idle => AppColors.fgDisabled,
        }, AppColors.bg)),
      );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.mark, this.color, this.cut);
  final SessionMark mark;
  final Color color;
  final Color cut;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 1;
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final fill = Paint()..color = color;
    switch (mark) {
      case SessionMark.idle:
        canvas.drawCircle(c, r, ring);
      case SessionMark.running:
        canvas.drawCircle(c, r, ring);
        canvas.drawArc(Rect.fromCircle(center: c, radius: r - 2.5), -1.5708,
            3.1416, true, fill);
      case SessionMark.needsYou:
        canvas.drawCircle(c, r, ring);
        canvas.drawCircle(c, r - 3.5, fill);
      case SessionMark.done:
        canvas.drawCircle(c, r + 0.5, fill);
        final tick = Path()
          ..moveTo(c.dx - r * 0.42, c.dy + r * 0.02)
          ..lineTo(c.dx - r * 0.1, c.dy + r * 0.34)
          ..lineTo(c.dx + r * 0.45, c.dy - r * 0.3);
        canvas.drawPath(
            tick,
            Paint()
              ..color = cut
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter o) =>
      o.mark != mark || o.color != color || o.cut != cut;
}


/// Which mark a session shows: needs you, running, done (it has a result or
/// changes) or idle.
SessionMark sessionMarkOf(SessionInfo s) {
  if (sessionNeedsYou(s)) return SessionMark.needsYou;
  if (sessionBusy(s)) return SessionMark.running;
  final c = s.shownChanges;
  final hasChanges = c != null && (c.added > 0 || c.removed > 0);
  if (hasChanges || (s.resultSummary ?? '').trim().isNotEmpty) {
    return SessionMark.done;
  }
  return SessionMark.idle;
}
