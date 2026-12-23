import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart' show SvgAssetLoader, SvgTheme, vg;

import '../desk_tokens.dart';
import '../quiet_icons.dart' show quietIconAsset;
import '../solar_icons.dart';
import '../theme.dart';
import 'canvas_models.dart';
import 'canvas_threads.dart';
import 'canvas_viewport.dart';
import 'spatial_index.dart';
import 'thumb_cache.dart';

/// Below this zoom a frame still waiting for its thumbnail shows a titled
/// wireframe card. Loaded thumbnails stay visible at every zoom.
const double kCanvasBlockZoom = 0.20;

/// Pins and frame labels shrink with zoom: full size from 0.5x, 45% at 0.22x.
double canvasChromeScale(double zoom) => (zoom / 0.5).clamp(0.45, 1.0);

/// Far out, desktop pins would cover the frames: each frame's name carries a
/// mark for them instead.
bool canvasPinsByName(double zoom) => zoom < kCanvasBlockZoom;

/// The mark's place on a frame's name line, or null when it has no room.
Rect? canvasPinMarkRect(CanvasFrame frame, CanvasViewportController viewport) {
  final corner = viewport.worldToScreen(frame.bounds.topRight);
  if (!_named(frame, viewport.scale)) return null;
  return Rect.fromLTWH(corner.dx - 22, corner.dy - 22, 22, 18);
}

bool _named(CanvasFrame frame, double zoom) =>
    frame.w * zoom >= 42 &&
    (!canvasPinsByName(zoom) || frame.h * zoom >= 56);

/// One look for a pin on the canvas, in a card's place and in the list.
void paintDeskPin(Canvas canvas, Offset at,
    {required int number,
    required CanvasPinLook look,
    bool current = false,
    bool resolved = false}) {
  const radius = 12.0;
  final yours = !resolved && look == CanvasPinLook.needsYou;
  final filled = !yours && (current || look == CanvasPinLook.answered);
  final corner = resolved || look == CanvasPinLook.comment ? radius : 8.0;
  RRect shape(double grow) => RRect.fromRectAndRadius(
      Rect.fromCircle(center: at, radius: radius + grow),
      Radius.circular(corner + grow));
  canvas.drawRRect(
      shape(1.5), Paint()..color = yours ? Desk.amberInk : Desk.focusRing);
  canvas.drawRRect(
      shape(0),
      Paint()
        ..color = yours
            ? Desk.amber
            : filled
                ? AppColors.fg1
                : AppColors.surface2);
  final ink = yours
      ? Desk.amberInk
      : filled
          ? AppColors.surface1
          : resolved
              ? AppColors.fg3
              : AppColors.fg1;
  if (resolved) {
    canvas.drawPath(
      Path()
        ..moveTo(at.dx - radius * 0.38, at.dy + radius * 0.02)
        ..lineTo(at.dx - radius * 0.10, at.dy + radius * 0.28)
        ..lineTo(at.dx + radius * 0.38, at.dy - radius * 0.26),
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  } else if (yours) {
    _paintHand(canvas, at, 14);
  } else {
    final tp = InfiniteCanvasPainter._layoutCachedText(
      text: look == CanvasPinLook.comment ? '$number' : '?',
      fontSize: 12,
      weight: W.label,
      color: ink,
      maxWidth: double.infinity,
      ellipsis: null,
    );
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
  }
}

ui.Picture? _hand;

/// The app's hand is an SVG, which a painter cannot wait for.
Future<void> loadCanvasHand() async {
  if (_hand != null) return;
  final info = await vg.loadPicture(
      SvgAssetLoader(quietIconAsset('hand'),
          theme: SvgTheme(currentColor: Desk.amberInk)),
      null);
  _handSize = info.size.width;
  _hand = info.picture;
}

double _handSize = 24;

void _paintHand(Canvas canvas, Offset at, double size) {
  final hand = _hand;
  if (hand == null) return;
  canvas
    ..save()
    ..translate(at.dx - size / 2, at.dy - size / 2)
    ..scale(size / _handSize)
    ..drawPicture(hand)
    ..restore();
}

/// Revision whose thumbnail to show for [frame]: its own, or the preview
/// revision when previewing an older version and the frame has changed since.
int canvasEffectiveRev(CanvasFrame frame, int? previewRev) =>
    (previewRev != null && frame.rev > previewRev) ? previewRev : frame.rev;

/// Callback notified with the visible frames and active thumbnail scale bucket on paint.
typedef CanvasVisibleCallback = void Function(
  List<CanvasFrame> visibleFrames,
  double scaleBucket,
);

class _CachedTextPainterKey {
  const _CachedTextPainterKey(
    this.text,
    this.fontSizeBucket,
    this.weightIndex,
    this.colorValue,
    this.maxWidthBucket,
    this.isMono,
  );

  final String text;
  final int fontSizeBucket;
  final int weightIndex;
  final int colorValue;
  final int maxWidthBucket;
  final bool isMono;

  @override
  bool operator ==(Object other) =>
      other is _CachedTextPainterKey &&
      other.text == text &&
      other.fontSizeBucket == fontSizeBucket &&
      other.weightIndex == weightIndex &&
      other.colorValue == colorValue &&
      other.maxWidthBucket == maxWidthBucket &&
      other.isMono == isMono;

  @override
  int get hashCode => Object.hash(
        text,
        fontSizeBucket,
        weightIndex,
        colorValue,
        maxWidthBucket,
        isMono,
      );
}

/// Single CustomPainter that renders the infinite canvas, culled frames,
/// cached thumbnails, selection overlays, and anchored pins.
class InfiniteCanvasPainter extends CustomPainter {
  static final Map<_CachedTextPainterKey, TextPainter> _textCache =
      <_CachedTextPainterKey, TextPainter>{};

  static TextPainter _layoutCachedText({
    required String text,
    required double fontSize,
    required FontWeight weight,
    required Color color,
    required double maxWidth,
    bool isMono = false,
    String? ellipsis = '...',
  }) {
    final sizeBucket = (fontSize * 20).round();
    final widthBucket = maxWidth.isFinite ? (maxWidth / 4).round() * 4 : -1;
    final key = _CachedTextPainterKey(
      text,
      sizeBucket,
      weight.value,
      color.toARGB32(),
      widthBucket,
      isMono,
    );
    final existing = _textCache.remove(key);
    if (existing != null) {
      _textCache[key] = existing;
      return existing;
    }
    if (_textCache.length >= 512) {
      _textCache.remove(_textCache.keys.first);
    }
    final resolvedSize = sizeBucket / 20.0;
    final style = isMono
        ? mono(resolvedSize, weight: weight, color: color)
        : sans(resolvedSize, weight: weight, color: color);
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: ellipsis,
    )..layout(
        maxWidth: widthBucket > 0 ? widthBucket.toDouble() : double.infinity,
      );
    _textCache[key] = tp;
    return tp;
  }

  InfiniteCanvasPainter({
    required this.viewport,
    required this.index,
    required this.cache,
    required this.devicePixelRatio,
    required this.isInteracting,
    this.isPhone = false,
    this.paintVersion = 0,
    this.previewRev,
    this.theme = '',
    this.selectedFrameId,
    this.selectedElement,
    this.pins = const <CanvasPin>[],
    this.selectedPinId,
    this.looks = const {},
    this.showResolved = true,
    this.failedFrameIds = const {},
    this.layouts = const <String, List<CanvasElementRect>>{},
    this.onVisibleFrames,
    this.onTapPin,
    this.onTapFrame,
  }) : super(repaint: viewport);

  final CanvasViewportController viewport;
  final CanvasSpatialIndex index;
  final ThumbLruCache<ui.Image> cache;
  final double devicePixelRatio;
  final bool isInteracting;
  final bool isPhone;
  final int paintVersion;
  final int? previewRev;

  /// Theme identity of the content on show, part of the thumbnail key.
  final String theme;
  final String? selectedFrameId;
  final CanvasElementRect? selectedElement;
  final List<CanvasPin> pins;
  final String? selectedPinId;
  final Map<String, List<CanvasElementRect>> layouts;

  /// Desktop only: how each pin looks, and whether settled ones are on show.
  final Map<String, CanvasPinLook> looks;
  final bool showResolved;

  /// Desktop frames whose picture could not be loaded.
  final Set<String> failedFrameIds;

  bool hidden(CanvasPin pin) =>
      pin.isResolved && !showResolved && pin.id != selectedPinId;
  final CanvasVisibleCallback? onVisibleFrames;
  final ValueChanged<CanvasPin>? onTapPin;
  final ValueChanged<CanvasFrame>? onTapFrame;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = AppColors.bg;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final zoom = viewport.scale;
    final worldRect = viewport.worldViewport(size);
    _paintDotGrid(canvas, size, worldRect, zoom);

    final visible = index.query(worldRect);
    final scaleBucket =
        pickThumbScaleBucket(zoom, devicePixelRatio: devicePixelRatio);
    final blockMode = zoom < kCanvasBlockZoom;
    onVisibleFrames?.call(visible, scaleBucket);

    final frameFillPaint = Paint()..color = AppColors.surface1;
    final frameBorderPaint = Paint()
      ..color = AppColors.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final selectedBorderPaint = Paint()
      ..color = AppColors.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final imgPaint = Paint()
      ..filterQuality =
          isInteracting ? FilterQuality.low : FilterQuality.medium;

    final visibleIds = <String>{};
    final labels = <_FrameLabel>[];
    // Names on a desktop stay one size.
    final chrome = isPhone ? canvasChromeScale(zoom) : 1.0;

    for (final frame in visible) {
      visibleIds.add(frame.id);
      final tl = viewport.worldToScreen(Offset(frame.x, frame.y));
      final screenW = frame.w * zoom;
      final screenH = frame.h * zoom;
      final screenRect = Rect.fromLTWH(tl.dx, tl.dy, screenW, screenH);
      final isSelected = frame.id == selectedFrameId;

      final image = _imageFor(frame, scaleBucket);

      if (image != null) {
        final src = Rect.fromLTWH(
            0, 0, image.width.toDouble(), image.height.toDouble());
        canvas.drawImageRect(image, src, screenRect, imgPaint);
      } else if (!isPhone) {
        canvas.drawRect(screenRect, Paint()..color = AppColors.surface2);
      } else if (blockMode) {
        _paintSemanticFrameCard(canvas, frame, screenRect);
      } else {
        canvas.drawRect(screenRect, frameFillPaint);
        if (screenW > 56 && screenH > 40) {
          _paintSemanticFrameCard(canvas, frame, screenRect, titleBar: false);
        }
      }

      if (isPhone) {
        canvas.drawRect(
          screenRect,
          isSelected ? selectedBorderPaint : frameBorderPaint,
        );
        if (isSelected && screenW > 72 && screenH > 72) {
          _paintSelectionHandles(canvas, screenRect);
        }
      } else if (isSelected) {
        canvas.drawRect(
          screenRect.inflate(1),
          Paint()
            ..color = Desk.focusRing
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }

      // Frame title label sits cleanly above the frame when legible. Far out,
      // short frames sit too close together for one.
      if (screenW >= 42 && (!blockMode || ((image != null || !isPhone) && screenH >= 56))) {
        labels.add(_FrameLabel(frame.title, screenRect, isSelected,
            isPhone ? null : _frameNote(frame, image != null)));
      }

      // Selected element highlight when zoomed into the frame.
      if (isSelected && selectedElement != null && screenW > 120) {
        _paintSelectedElement(canvas, frame, selectedElement!, zoom);
      }
    }

    // Labels paint last so a neighbouring frame never covers them.
    for (final l in labels) {
      _paintFrameTitle(canvas, l.title, l.rect, l.selected, chrome, l.note);
    }

    if (!isPhone && canvasPinsByName(zoom)) {
      for (final frame in visible) {
        _paintPinMark(canvas, frame);
      }
    } else if (pins.isNotEmpty) {
      _paintPins(canvas, visible, visibleIds, zoom);
    }
  }

  /// Said beside the name while the frame's own picture is on its way.
  String? _frameNote(CanvasFrame frame, bool shown) {
    if (failedFrameIds.contains(frame.id)) return null;
    if (!shown) return 'Loading';
    if (previewRev != null) return null;
    final current = cache.hasContent(ThumbCacheKey(
        frameId: frame.id,
        rev: canvasEffectiveRev(frame, null),
        scale: 1,
        theme: theme));
    return current ? null : 'Updating';
  }

  ui.Image? _imageFor(CanvasFrame frame, double scale) => cache.bestAvailable(
        frame.id,
        rev: canvasEffectiveRev(frame, previewRev),
        theme: theme,
        preferredScale: scale,
        // A past revision must never show another revision's pixels.
        allowOlder: previewRev == null,
      );

  void _paintDotGrid(Canvas canvas, Size size, Rect worldRect, double zoom) {
    // Continuous quiet grid lines preserve spatial orientation better than an
    // empty flat floor. Choose world spacing so the screen pitch remains
    // comfortable at every semantic zoom tier.
    var step = 32.0;
    while (step * zoom < 24.0 && step < 4096.0) {
      step *= 2.0;
    }
    while (step * zoom > 56.0 && step > 4.0) {
      step /= 2.0;
    }
    final pitch = step * zoom;
    if (pitch < 18.0) return;

    final alpha = ((pitch - 18.0) / 24.0).clamp(0.35, 1.0) * 0.12;
    final paint = Paint()
      ..color =
          isPhone ? AppColors.fg3.withValues(alpha: alpha) : Desk.canvasGrid
      ..strokeWidth = 1.0;

    final startX = (worldRect.left / step).floor() * step;
    final startY = (worldRect.top / step).floor() * step;
    for (var wx = startX; wx <= worldRect.right; wx += step) {
      final sx = wx * zoom + viewport.tx;
      if (sx >= -1 && sx <= size.width + 1) {
        canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), paint);
      }
    }
    for (var wy = startY; wy <= worldRect.bottom; wy += step) {
      final sy = wy * zoom + viewport.ty;
      if (sy >= -1 && sy <= size.height + 1) {
        canvas.drawLine(Offset(0, sy), Offset(size.width, sy), paint);
      }
    }
  }

  void _paintSemanticFrameCard(
    Canvas canvas,
    CanvasFrame frame,
    Rect rect, {
    bool titleBar = true,
  }) {
    canvas.drawRect(rect, Paint()..color = AppColors.surface1);
    var content = rect.deflate(math.min(8.0, math.max(2.0, rect.width * 0.03)));
    if (titleBar && rect.height > 28) {
      final barH = math.min(18.0, math.max(9.0, rect.height * 0.10));
      final bar = Rect.fromLTWH(rect.left, rect.top, rect.width, barH);
      canvas.drawRect(bar, Paint()..color = AppColors.surface2);
      if (rect.width > 42) {
        final tp = _layoutCachedText(
          text: frame.title.isEmpty ? frame.id : frame.title,
          fontSize: math.min(10.0, math.max(6.0, barH * 0.48)),
          weight: W.label,
          color: AppColors.fg2,
          maxWidth: math.max(24.0, rect.width - 10),
        );
        tp.paint(
            canvas, Offset(rect.left + 5, rect.top + (barH - tp.height) / 2));
      }
      content = Rect.fromLTRB(
          content.left, bar.bottom + 4, content.right, content.bottom);
    }
    if (content.width < 18 || content.height < 14) return;
    final line = Paint()..color = AppColors.surface3;
    final strong = Paint()..color = AppColors.fg3.withValues(alpha: 0.55);
    final seed = frame.id.codeUnits.fold<int>(0, (a, b) => (a + b) % 7);
    final heroH = content.height * (0.22 + seed * 0.015);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(content.left, content.top, content.width, heroH),
        const Radius.circular(2),
      ),
      line,
    );
    var y = content.top + heroH + math.max(3.0, content.height * 0.05);
    final rows = math.max(2, math.min(5, (content.height / 18).floor()));
    for (var i = 0; i < rows && y < content.bottom - 3; i++) {
      final w = content.width *
          (i == seed % rows ? 0.82 : 0.55 + ((i + seed) % 3) * 0.12);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
              content.left, y, w, math.max(2.0, content.height * 0.035)),
          const Radius.circular(1.5),
        ),
        i == 0 ? strong : line,
      );
      y += math.max(5.0, content.height * 0.09);
    }
  }

  void _paintFrameTitle(
    Canvas canvas,
    String title,
    Rect screenRect,
    bool isSelected,
    double chrome,
    String? note,
  ) {
    if (title.isEmpty) return;
    final tp = _layoutCachedText(
      text: title,
      fontSize: math.max(8.5, (isPhone ? 11 : 12) * chrome),
      weight: isSelected ? W.label : W.body,
      color: isSelected ? AppColors.fg1 : AppColors.fg3,
      maxWidth: math.max(
          40,
          screenRect.width -
              (!isPhone && canvasPinsByName(viewport.scale) ? 24 : 0)),
    );
    final at = Offset(
      screenRect.left,
      screenRect.top - tp.height - 6 * chrome,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(at.dx - 2, at.dy - 1, tp.width + 4, tp.height + 2),
        const Radius.circular(3),
      ),
      Paint()..color = AppColors.bg.withValues(alpha: 0.85),
    );
    tp.paint(canvas, at);
    if (note == null || tp.width + 80 > screenRect.width) return;
    _layoutCachedText(
      text: note,
      fontSize: 12,
      weight: W.body,
      color: AppColors.fg3,
      maxWidth: double.infinity,
      ellipsis: null,
    ).paint(canvas, at + Offset(tp.width + 8, 0));
  }

  void _paintSelectionHandles(Canvas canvas, Rect rect) {
    const side = 7.0;
    final paint = Paint()..color = AppColors.accent;
    for (final c in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight
    ]) {
      canvas.drawRect(
          Rect.fromCenter(center: c, width: side, height: side), paint);
    }
  }

  void _paintSelectedElement(
    Canvas canvas,
    CanvasFrame frame,
    CanvasElementRect el,
    double zoom,
  ) {
    final tl = viewport.worldToScreen(Offset(frame.x + el.x, frame.y + el.y));
    final elRect = Rect.fromLTWH(tl.dx, tl.dy, el.w * zoom, el.h * zoom);
    if (!isPhone) {
      canvas.drawRect(
        elRect,
        Paint()
          ..color = Desk.focusRing
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      return;
    }

    canvas.drawRect(
      elRect,
      Paint()..color = AppColors.accent.withValues(alpha: 0.12),
    );
    canvas.drawRect(
      elRect,
      Paint()
        ..color = AppColors.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final label = el.id.isNotEmpty ? el.id : el.tag;
    if (label.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: mono(10, weight: W.label, color: AppColors.accentFg),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 220);

    final badgeRect = Rect.fromLTWH(
      elRect.left,
      math.max(4.0, elRect.top - tp.height - 8),
      tp.width + 10,
      tp.height + 4,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(badgeRect, const Radius.circular(4)),
      Paint()..color = AppColors.accent,
    );
    tp.paint(canvas, Offset(badgeRect.left + 5, badgeRect.top + 2));
  }

  void _paintPinMark(Canvas canvas, CanvasFrame frame) {
    final open = [
      for (final p in pins)
        if (p.frameId == frame.id && !p.isResolved) p
    ];
    final rect = canvasPinMarkRect(frame, viewport);
    if (open.isEmpty || rect == null) return;
    final yours = open.any((p) => looks[p.id] == CanvasPinLook.needsYou);
    final tp = yours
        ? null
        : _layoutCachedText(
            text: '${open.length}',
            fontSize: 12,
            weight: W.label,
            color: AppColors.fg1,
            maxWidth: double.infinity,
            ellipsis: null);
    final width = math.max(18.0, (tp?.width ?? 0) + 8);
    final mark = Rect.fromLTWH(
        rect.right - width, rect.top, width, rect.height);
    canvas.drawRRect(
        RRect.fromRectAndRadius(mark, Radius.circular(yours ? 6 : 9)),
        Paint()..color = yours ? Desk.amber : AppColors.surface3);
    if (tp == null) {
      _paintHand(canvas, mark.center, 12);
    } else {
      tp.paint(canvas, mark.center - Offset(tp.width / 2, tp.height / 2));
    }
  }

  void _paintPins(
    Canvas canvas,
    List<CanvasFrame> visibleFrames,
    Set<String> visibleIds,
    double zoom,
  ) {
    final frameById = <String, CanvasFrame>{
      for (final f in visibleFrames) f.id: f,
    };

    for (var i = 0; i < pins.length; i++) {
      final pin = pins[i];
      if (!visibleIds.contains(pin.frameId)) continue;
      if (isPhone &&
          pin.isResolved &&
          zoom < 0.8 &&
          pin.id != selectedPinId) {
        continue;
      }
      final frame = frameById[pin.frameId]!;
      final worldPos = pinWorldAnchor(pin, frame, layouts);
      final screenPos = viewport.worldToScreen(worldPos);
      final isSelected = pin.id == selectedPinId;
      if (!isPhone) {
        if (hidden(pin)) continue;
        paintDeskPin(canvas, screenPos,
            number: i + 1,
            look: looks[pin.id] ?? CanvasPinLook.comment,
            current: isSelected,
            resolved: pin.isResolved);
        continue;
      }
      final chrome = canvasChromeScale(zoom);
      final radius = math.max(7.0, (isSelected ? 11.5 : 9.5) * chrome);
      final fillColor =
          pin.isResolved ? AppColors.surface3 : AppColors.surface1;
      final ringColor = isSelected
          ? AppColors.accent
          : pin.isResolved
              ? AppColors.fg3
              : AppColors.run;
      final markColor = pin.isResolved ? AppColors.fg2 : AppColors.fg1;

      if (isSelected) {
        canvas.drawCircle(
          screenPos,
          radius + 3 * chrome,
          Paint()..color = fillColor.withValues(alpha: 0.28),
        );
      }
      canvas.drawCircle(screenPos, radius, Paint()..color = fillColor);
      canvas.drawCircle(
        screenPos,
        radius,
        Paint()
          ..color = ringColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.2 : 1.6,
      );

      if (pin.isResolved) {
        final check = Path()
          ..moveTo(screenPos.dx - radius * 0.42, screenPos.dy)
          ..lineTo(screenPos.dx - radius * 0.10, screenPos.dy + radius * 0.34)
          ..lineTo(screenPos.dx + radius * 0.46, screenPos.dy - radius * 0.34);
        canvas.drawPath(
          check,
          Paint()
            ..color = markColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.4, 1.8 * chrome)
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      } else {
        final tp = _layoutCachedText(
          text: '${i + 1}',
          fontSize: math.max(7.5, 10 * chrome),
          weight: W.strong,
          color: markColor,
          maxWidth: double.infinity,
          isMono: true,
          ellipsis: null,
        );
        tp.paint(
          canvas,
          Offset(screenPos.dx - tp.width / 2, screenPos.dy - tp.height / 2),
        );
        final badgeR = math.max(4.2, 5.4 * chrome);
        final badgeCenter = screenPos + Offset(radius * 0.72, -radius * 0.76);
        canvas.drawCircle(badgeCenter, badgeR, Paint()..color = AppColors.run);
        final hand = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(SolarIcons.hand.codePoint),
            style: TextStyle(
              fontFamily: SolarIcons.hand.fontFamily,
              fontSize: badgeR * 1.45,
              color: AppColors.bg,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        hand.paint(
          canvas,
          Offset(badgeCenter.dx - hand.width / 2,
              badgeCenter.dy - hand.height / 2),
        );
      }
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => _buildSemantics;

  List<CustomPainterSemantics> _buildSemantics(Size size) {
    if (size.isEmpty) return const <CustomPainterSemantics>[];
    final worldRect = viewport.worldViewport(size);
    final visible = index.query(worldRect);
    if (visible.isEmpty) return const <CustomPainterSemantics>[];
    final frameById = <String, CanvasFrame>{
      for (final f in visible) f.id: f,
    };
    final hitRadius = math.max(
        12.0, isPhone ? 22.0 * canvasChromeScale(viewport.scale) : 18.0);
    final canvasBounds = Offset.zero & size;
    final nodes = <CustomPainterSemantics>[];
    final scaleBucket = pickThumbScaleBucket(viewport.scale,
        devicePixelRatio: devicePixelRatio);

    for (final frame in visible) {
      final tl = viewport.worldToScreen(Offset(frame.x, frame.y));
      final rect = Rect.fromLTWH(
          tl.dx, tl.dy, frame.w * viewport.scale, frame.h * viewport.scale);
      if (!rect.overlaps(canvasBounds)) continue;
      final openCount = pins
          .where((pin) => pin.frameId == frame.id && !pin.isResolved)
          .length;
      final image = _imageFor(frame, scaleBucket);
      final renderState = image == null
          ? 'server render pending'
          : 'server render available';
      final title = frame.title.isEmpty ? frame.id : frame.title;
      final pinText = openCount == 0
          ? 'no open pins'
          : '$openCount open ${openCount == 1 ? 'pin' : 'pins'}';
      nodes.add(CustomPainterSemantics(
        rect: rect,
        properties: SemanticsProperties(
          button: onTapFrame != null,
          selected: frame.id == selectedFrameId,
          label:
              'Frame $title, ${frame.w.round()} by ${frame.h.round()} pixels, '
              '$renderState, $pinText',
          textDirection: TextDirection.ltr,
          onTap: onTapFrame == null ? null : () => onTapFrame!(frame),
        ),
      ));
    }

    for (var i = 0; i < pins.length; i++) {
      final pin = pins[i];
      final frame = frameById[pin.frameId];
      if (frame == null || (!isPhone && hidden(pin))) continue;
      final screenPos =
          viewport.worldToScreen(pinWorldAnchor(pin, frame, layouts));
      final rect = Rect.fromCircle(center: screenPos, radius: hitRadius);
      if (!rect.overlaps(canvasBounds)) continue;
      final status = pin.isResolved ? 'resolved' : 'open';
      final note = pin.text.trim();
      final yours = looks[pin.id] == CanvasPinLook.needsYou;
      final label = note.isNotEmpty
          ? 'Pin ${i + 1}, ${yours ? 'needs your answer' : status}: $note'
          : 'Pin ${i + 1}, $status';
      nodes.add(CustomPainterSemantics(
        rect: rect,
        properties: SemanticsProperties(
          button: true,
          selected: pin.id == selectedPinId,
          label: label,
          textDirection: TextDirection.ltr,
          onTap: onTapPin == null ? null : () => onTapPin!(pin),
        ),
      ));
    }
    return nodes;
  }

  @override
  bool shouldRepaint(covariant InfiniteCanvasPainter oldDelegate) =>
      oldDelegate.paintVersion != paintVersion ||
      oldDelegate.previewRev != previewRev ||
      oldDelegate.theme != theme ||
      oldDelegate.viewport != viewport ||
      oldDelegate.index != index ||
      oldDelegate.devicePixelRatio != devicePixelRatio ||
      oldDelegate.isInteracting != isInteracting ||
      oldDelegate.isPhone != isPhone ||
      oldDelegate.selectedFrameId != selectedFrameId ||
      oldDelegate.selectedElement != selectedElement ||
      oldDelegate.selectedPinId != selectedPinId ||
      oldDelegate.showResolved != showResolved ||
      !mapEquals(oldDelegate.looks, looks) ||
      !setEquals(oldDelegate.failedFrameIds, failedFrameIds) ||
      oldDelegate.pins != pins;
}

class _FrameLabel {
  const _FrameLabel(this.title, this.rect, this.selected, this.note);
  final String? note;
  final String title;
  final Rect rect;
  final bool selected;
}
