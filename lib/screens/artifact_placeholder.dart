import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

/// The file type an artifact shows on its placeholder: the extension of
/// [name] when it has one, else a short word for [kind].
String artifactTypeLabel(String kind, String name) {
  final base = name.split('/').last;
  final dot = base.lastIndexOf('.');
  final ext = dot > 0 ? base.substring(dot + 1) : '';
  if (RegExp(r'^[A-Za-z0-9]{1,5}$').hasMatch(ext)) return ext.toUpperCase();
  return switch (kind) {
    'pdf' => 'PDF',
    'html' => 'HTML',
    'markdown' || 'document' => 'DOC',
    'csv' => 'CSV',
    'svg' => 'SVG',
    'audio' => 'AUDIO',
    'collection' => '',
    _ => 'FILE',
  };
}

String? _glyphFor(String kind, String label) => switch (label) {
      'APK' ||
      'ZIP' ||
      'GZ' ||
      'TGZ' ||
      'TAR' ||
      '7Z' ||
      'DMG' ||
      'IPA' ||
      'AAB' ||
      'DEB' =>
        'package',
      'MP3' || 'WAV' || 'M4A' || 'OGG' || 'FLAC' || 'AAC' || 'AUDIO' => 'music',
      'MP4' || 'MOV' || 'WEBM' || 'MKV' || 'AVI' || 'M4V' => 'play',
      'CSV' || 'TSV' || 'XLS' || 'XLSX' => 'list',
      'PNG' ||
      'JPG' ||
      'JPEG' ||
      'GIF' ||
      'WEBP' ||
      'HEIC' ||
      'SVG' ||
      'BMP' ||
      'ICO' ||
      'AVIF' =>
        'image',
      'HTML' || 'HTM' => 'globe',
      'PDF' ||
      'DOC' ||
      'DOCX' ||
      'MD' ||
      'TXT' ||
      'RTF' ||
      'PAGES' ||
      'LOG' =>
        'file-text',
      'JSON' ||
      'YAML' ||
      'YML' ||
      'TOML' ||
      'DART' ||
      'PY' ||
      'JS' ||
      'TS' ||
      'RS' ||
      'GO' ||
      'SH' ||
      'SWIFT' ||
      'KT' =>
        'code',
      _ => switch (kind) {
          'collection' => 'layers',
          'audio' => 'music',
          'code' => 'code',
          _ => null,
        },
    };

/// The default face of an artifact with no picture: a folded page carrying
/// its file type, so an APK, a ZIP and a PDF read apart at a glance.
/// Collections draw a second page behind. [width] is the page width; the
/// page is 1.25 times as tall.
class ArtifactPlaceholder extends StatelessWidget {
  const ArtifactPlaceholder(
      {super.key, required this.kind, this.name = '', this.width = 56});

  final String kind;
  final String name;
  final double width;

  @override
  Widget build(BuildContext context) {
    final label = artifactTypeLabel(kind, name);
    final glyph = _glyphFor(kind, label);
    final h = width * 1.25;
    // Cards sometimes clamp the tile height below its natural 1.25 aspect.
    // Scale the whole page down in that case instead of squeezing its contents
    // into a fractional-height column.
    Widget fit(Widget child) => SizedBox(
          width: width,
          height: h,
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        );
    if (kind == 'collection') {
      // Two pages inside the same footprint as one, so grids stay aligned.
      final inner = width * 0.86;
      return Semantics(
        label: 'Collection',
        excludeSemantics: true,
        child: fit(SizedBox(
          width: width,
          height: h,
          child: Stack(children: [
            Positioned(
              right: 0,
              top: 0,
              child: CustomPaint(
                painter: _PagePainter(
                    fill: AppColors.surface2, fold: AppColors.surface3),
                child: SizedBox(width: inner, height: inner * 1.25),
              ),
            ),
            Positioned(
                left: 0,
                bottom: 0,
                child: _page(inner, inner * 1.25, glyph, label)),
          ]),
        )),
      );
    }
    return Semantics(
      label: '$label file',
      excludeSemantics: true,
      child: fit(_page(width, h, glyph, label)),
    );
  }

  Widget _page(double width, double h, String? glyph, String label) {
    final size = kMobile ? width * 0.2 : math.max(width * 0.2, kDeskSmallest);
    final pad = kMobile ? 4.0 : 2.0;
    final gap = h * 0.06;
    final room = h * 0.58 - gap - (size * 1.05).ceil();
    // A small page drops the word; its glyph and the name beside it remain.
    final named = label.isNotEmpty &&
        (kMobile ||
            label.length * size * 0.62 <= width - pad * 2 &&
                (glyph == null || room >= width * 0.3));
    if (!kMobile && !named) glyph ??= 'file';
    final mark = kMobile || !named ? width * 0.36 : math.min(width * 0.36, room);
    final page = CustomPaint(
      painter: _PagePainter(
          fill: AppColors.surface3,
          fold: Color.lerp(AppColors.surface3, AppColors.fg3, 0.35)!),
      child: SizedBox(
        width: width,
        height: h,
        child: Padding(
          padding: EdgeInsets.fromLTRB(pad, h * 0.3, pad, h * 0.12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (glyph != null) ...[
                AppIcon(glyph, size: mark, color: AppColors.fg2),
                SizedBox(height: gap),
              ],
              if (named)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      style: mono(size,
                          height: 1.05,
                          color:
                              glyph == null ? AppColors.fg1 : AppColors.fg2)),
                ),
            ],
          ),
        ),
      ),
    );
    // The page is a fixed size, so what is on it is too, on the phone as
    // well: large text there pushed the word off the foot of the page.
    return MediaQuery.withNoTextScaling(child: page);
  }
}

class _PagePainter extends CustomPainter {
  const _PagePainter({required this.fill, required this.fold});
  final Color fill;
  final Color fold;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final r = w * 0.14;
    final f = w * 0.3;
    final page = Path()
      ..moveTo(r, 0)
      ..lineTo(w - f, 0)
      ..lineTo(w, f)
      ..lineTo(w, h - r)
      ..quadraticBezierTo(w, h, w - r, h)
      ..lineTo(r, h)
      ..quadraticBezierTo(0, h, 0, h - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();
    canvas.drawPath(page, Paint()..color = fill);
    final corner = Path()
      ..moveTo(w - f, 0)
      ..lineTo(w - f, f - r * 0.6)
      ..quadraticBezierTo(w - f, f, w - f + r * 0.6, f)
      ..lineTo(w, f)
      ..close();
    canvas.drawPath(corner, Paint()..color = fold);
  }

  @override
  bool shouldRepaint(_PagePainter old) => old.fill != fill || old.fold != fold;
}
