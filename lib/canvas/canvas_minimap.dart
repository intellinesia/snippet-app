import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../platform.dart';
import '../theme.dart';
import 'canvas_models.dart';
import 'canvas_viewport.dart';

/// Maps between world space and a minimap box that always shows the content
/// and the current viewport.
class MinimapGeometry {
  MinimapGeometry._(this.world, this.scale, this.offset);

  final Rect world;
  final double scale;
  final Offset offset;

  factory MinimapGeometry.fit(
    Rect content,
    Rect viewportWorld,
    Size mapSize, {
    double padding = 8,
    bool includeViewport = true,
  }) {
    final world = includeViewport
        ? content.expandToInclude(viewportWorld)
        : content.inflate(math.max(content.width, content.height) * 0.08);
    final w = math.max(1.0, world.width);
    final h = math.max(1.0, world.height);
    final availW = math.max(1.0, mapSize.width - padding * 2);
    final availH = math.max(1.0, mapSize.height - padding * 2);
    final s = math.min(availW / w, availH / h);
    final off = Offset(
      (mapSize.width - w * s) / 2 - world.left * s,
      (mapSize.height - h * s) / 2 - world.top * s,
    );
    return MinimapGeometry._(world, s, off);
  }

  Offset worldToMap(Offset p) =>
      Offset(p.dx * scale + offset.dx, p.dy * scale + offset.dy);
  Offset mapToWorld(Offset p) =>
      Offset((p.dx - offset.dx) / scale, (p.dy - offset.dy) / scale);

  Rect mapRect(Rect r) =>
      Rect.fromPoints(worldToMap(r.topLeft), worldToMap(r.bottomRight));
}

/// Transform that centres [worldPoint] in a viewport of [viewportSize] at [scale].
({double tx, double ty}) centerOn(
        Offset worldPoint, Size viewportSize, double scale) =>
    (
      tx: viewportSize.width / 2 - worldPoint.dx * scale,
      ty: viewportSize.height / 2 - worldPoint.dy * scale,
    );

/// Overview of every frame with the viewport rectangle; tap or drag to jump.
class CanvasMinimap extends StatelessWidget {
  const CanvasMinimap({
    super.key,
    required this.frames,
    required this.contentBounds,
    required this.viewport,
    required this.viewportSize,
    required this.selectedFrameId,
    this.size = const Size(160, 108),
    this.includeViewport = true,
  });

  final List<CanvasFrame> frames;
  final Rect? contentBounds;
  final CanvasViewportController viewport;
  final Size viewportSize;
  final String? selectedFrameId;
  final Size size;
  final bool includeViewport;

  MinimapGeometry? _geometry() {
    final content = contentBounds;
    if (content == null || viewportSize.isEmpty) return null;
    return MinimapGeometry.fit(
      content,
      viewport.worldViewport(viewportSize),
      size,
      includeViewport: includeViewport,
    );
  }

  void _jump(Offset local) {
    final g = _geometry();
    if (g == null) return;
    final c = centerOn(g.mapToWorld(local), viewportSize, viewport.scale);
    viewport.setPanZoom(tx: c.tx, ty: c.ty, scale: viewport.scale);
  }

  @override
  Widget build(BuildContext context) {
    if (contentBounds == null) return const SizedBox.shrink();
    return Semantics(
      label:
          'Canvas map. Viewport relative to frames. Tap or drag to move the view',
      child: Container(
        width: size.width,
        height: size.height,
        clipBehavior: Clip.antiAlias,
        decoration: kMobile
            ? BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(R.of(7)),
                border: Border.all(
                    color: AppColors.paneLine, width: AppColors.hairline),
              )
            : BoxDecoration(
                color: AppColors.bg, borderRadius: BorderRadius.circular(6)),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _jump(d.localPosition),
          onPanUpdate: (d) => _jump(d.localPosition),
          child: RepaintBoundary(
            child: CustomPaint(
              size: size,
              painter: _MinimapPainter(
                frames: frames,
                geometry: _geometry,
                viewportSize: viewportSize,
                viewport: viewport,
                selectedFrameId: selectedFrameId,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MinimapPainter extends CustomPainter {
  _MinimapPainter({
    required this.frames,
    required this.geometry,
    required this.viewportSize,
    required this.viewport,
    required this.selectedFrameId,
  }) : super(repaint: viewport);

  final List<CanvasFrame> frames;
  final MinimapGeometry? Function() geometry;
  final Size viewportSize;
  final CanvasViewportController viewport;
  final String? selectedFrameId;

  @override
  void paint(Canvas canvas, Size size) {
    final g = geometry();
    if (g == null) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.bg);
    if (!kMobile) return _paintDesk(canvas, size, g);
    final block = Paint()..color = AppColors.surface3;
    final selected = Paint()..color = AppColors.accent.withValues(alpha: 0.42);
    final frameLine = Paint()
      ..color = AppColors.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (final f in frames) {
      var r = g.mapRect(f.bounds);
      if (r.width < 1.5 || r.height < 1.5) {
        r = r.inflate(0.75);
      } else {
        // A small inset keeps neighbouring world frames visually distinct even
        // when they touch on the canvas, avoiding the single-slab reading.
        r = r.deflate(math.min(1.2, math.min(r.width, r.height) / 4));
      }
      final rr = RRect.fromRectAndRadius(
          r, Radius.circular(math.min(2.5, r.width / 3)));
      canvas.drawRRect(rr, f.id == selectedFrameId ? selected : block);
      canvas.drawRRect(rr, frameLine);
      if (r.width > 5 && r.height > 5) {
        final inset = r.deflate(math.min(1.4, r.width / 5));
        final capH = math.min(2.0, inset.height * 0.28);
        canvas.drawRect(
          Rect.fromLTWH(inset.left, inset.top, inset.width, capH),
          Paint()..color = AppColors.surface2,
        );
        if (inset.height > capH + 2) {
          canvas.drawRect(
            Rect.fromLTWH(inset.left, inset.top + capH + 1.2,
                inset.width * 0.68, math.min(1.2, inset.height - capH - 1.2)),
            Paint()..color = AppColors.fg3.withValues(alpha: 0.34),
          );
        }
      }
    }
    final rawVp = g.mapRect(viewport.worldViewport(viewportSize));
    final vp = rawVp.intersect(Offset.zero & size);
    if (!vp.isEmpty) {
      canvas.drawRect(
          vp, Paint()..color = AppColors.accent.withValues(alpha: 0.08));
      canvas.drawRect(
        vp,
        Paint()
          ..color = AppColors.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }
  }

  void _paintDesk(Canvas canvas, Size size, MinimapGeometry g) {
    for (final f in frames) {
      final r = g.mapRect(f.bounds);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            r.width < 1.5 || r.height < 1.5 ? r.inflate(0.75) : r,
            const Radius.circular(1)),
        Paint()
          ..color = f.id == selectedFrameId ? AppColors.fg3 : Desk.mapFrame,
      );
    }
    final view = g
        .mapRect(viewport.worldViewport(viewportSize))
        .intersect((Offset.zero & size).deflate(0.75));
    if (view.width <= 0 || view.height <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(view, const Radius.circular(2)),
      Paint()
        ..color = Desk.focusRing
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_MinimapPainter old) =>
      old.frames != frames ||
      old.selectedFrameId != selectedFrameId ||
      old.viewportSize != viewportSize;
}
