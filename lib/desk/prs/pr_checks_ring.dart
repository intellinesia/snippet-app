import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../github_models.dart';
import '../../theme.dart';

/// What a pull request's checks need said in words: only a failure, named.
/// "test failed", "test and build failed", "3 checks failed". Passing and
/// running checks say nothing; the ring shows them.
String? prChecksWords(List<PrCheck> checks) {
  final failed = [
    for (final c in checks)
      if (c.state == ChecksState.failing) c.name
  ];
  // A list row from an older daemon knows only the checks' overall state,
  // and a newer one names only the first few.
  if (failed.isNotEmpty && failed.every((n) => n.isEmpty)) {
    return failed.length == 1 ? 'Checks failed' : '${failed.length} checks failed';
  }
  if (failed.any((n) => n.isEmpty)) return '${failed.length} checks failed';
  return switch (failed.length) {
    0 => null,
    1 => '${failed.single} failed',
    2 => '${failed[0]} and ${failed[1]} failed',
    _ => '${failed.length} checks failed',
  };
}

/// The ring's meaning for a screen reader, so the state never rests on
/// colour alone.
String prChecksLabel(List<PrCheck> checks) {
  final n = checks.length;
  if (n == 0) return 'No checks';
  final failed = checks.where((c) => c.state == ChecksState.failing).length;
  final running = checks.where((c) => c.state == ChecksState.pending).length;
  final word = n == 1 ? 'check' : 'checks';
  if (failed > 0) {
    final words = prChecksWords(checks)!;
    return '$failed of $n $word failed: $words';
  }
  if (running > 0) return '$running of $n $word running';
  return n == 1 ? 'The check passed' : 'All $n checks passed';
}

/// A thin ring around a pull request's mark that shows its checks at a
/// glance: whole and green when they all pass; split by share into red and
/// green, with gaps, when some fail; a dashed arc that turns while some are
/// running; a faint hairline when there are none. The shape differs as well
/// as the colour, and [prChecksLabel] reads it aloud.
class PrChecksRing extends StatefulWidget {
  const PrChecksRing({
    super.key,
    required this.checks,
    required this.size,
    this.child,
    this.stroke = 2,
  });

  final List<PrCheck> checks;
  final double size;
  final double stroke;
  final Widget? child;

  @override
  State<PrChecksRing> createState() => _PrChecksRingState();
}

class _PrChecksRingState extends State<PrChecksRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 3));

  bool get _running =>
      widget.checks.any((c) => c.state == ChecksState.pending);

  void _sync() {
    final still = reduceMotion(context);
    if (_running && !still) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PrChecksRing old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final checks = widget.checks;
    final failed = checks.where((c) => c.state == ChecksState.failing).length;
    final running = checks.where((c) => c.state == ChecksState.pending).length;
    final passed = checks.length - failed - running;
    final paint = AnimatedBuilder(
      animation: _spin,
      builder: (context, child) => CustomPaint(
        painter: _RingPainter(
          failed: failed,
          running: running,
          passed: passed,
          turn: _spin.value,
          stroke: widget.stroke,
          // The theme's own green for added lines, which reads in light too,
          // where the plain ok colour is graphite.
          ok: AppColors.diffAddFg,
          bad: AppColors.danger,
          quiet: AppColors.fg3,
          faint: AppColors.fg1.withValues(alpha: 0.12),
        ),
        child: child,
      ),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: widget.child == null ? null : Center(child: widget.child),
      ),
    );
    return Semantics(
      label: prChecksLabel(checks),
      child: ExcludeSemantics(child: RepaintBoundary(child: paint)),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.failed,
    required this.running,
    required this.passed,
    required this.turn,
    required this.stroke,
    required this.ok,
    required this.bad,
    required this.quiet,
    required this.faint,
  });

  final int failed;
  final int running;
  final int passed;
  final double turn;
  final double stroke;
  final Color ok;
  final Color bad;
  final Color quiet;
  final Color faint;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (math.min(size.width, size.height) - stroke) / 2;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: r);
    Paint pen(Color c) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;
    final n = failed + running + passed;
    if (n == 0) {
      canvas.drawCircle(rect.center, r, pen(faint)..strokeWidth = 1);
      return;
    }
    const full = math.pi * 2;
    // Parts start at the top and run clockwise: failed, then running, then
    // passed. With more than one kind each part keeps a small gap.
    final kinds = [failed, running, passed].where((k) => k > 0).length;
    final gap = kinds > 1 ? stroke * 1.6 / r : 0.0;
    var at = -math.pi / 2;
    void part(int count, Color c, {bool dashed = false}) {
      if (count == 0) return;
      final sweep = full * count / n - gap;
      if (!dashed) {
        canvas.drawArc(rect, at + gap / 2, sweep, false, pen(c));
      } else {
        // Running: short dashes that turn, so it reads as under way even in
        // one colour.
        final dash = stroke * 1.4 / r;
        final step = dash * 2.2;
        final offset = (turn * full) % step;
        for (var a = -step + offset; a < sweep; a += step) {
          final s0 = math.max(a, 0.0);
          final s1 = math.min(a + dash, sweep);
          if (s1 > s0) {
            canvas.drawArc(rect, at + gap / 2 + s0, s1 - s0, false, pen(c));
          }
        }
      }
      at += full * count / n;
    }

    part(failed, bad);
    part(running, quiet, dashed: true);
    part(passed, ok);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.turn != turn ||
      old.failed != failed ||
      old.running != running ||
      old.passed != passed ||
      old.ok != ok ||
      old.bad != bad ||
      old.quiet != quiet;
}
