import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:video_player/video_player.dart';

import '../../media_views.dart' show MediaKind, mediaKindOf;
import '../../platform.dart';
import '../../theme.dart';
import '../../widgets.dart';

/// The shape a PDF's tile takes before its first page has drawn: a portrait
/// page, so the chat doesn't move when it arrives.
const Size kPdfPageShape = Size(595, 842);

/// Draws a PDF's first page [width] pixels wide. Reads it by ranges, so a
/// long file only sends the parts the first page needs; a locked or broken
/// one gives null and keeps its icon tile.
typedef PdfFirstPage = Future<ui.Image?> Function(Uri uri, int width);

@visibleForTesting
PdfFirstPage pdfFirstPage = _pdfrxFirstPage;

Future<ui.Image?> _pdfrxFirstPage(Uri uri, int width) async {
  PdfDocument? doc;
  try {
    doc = await PdfDocument.openUri(uri,
            preferRangeAccess: true,
            useProgressiveLoading: true,
            firstAttemptByEmptyPassword: true,
            passwordProvider: null)
        .timeout(const Duration(seconds: 20));
    await doc.loadPagesProgressively();
    if (doc.pages.isEmpty) return null;
    final page = doc.pages.first;
    final scale = width / page.width;
    final img = await page.render(
        fullWidth: width.toDouble(),
        fullHeight: page.height * scale,
        backgroundColor: 0xFFFFFFFF);
    if (img == null) return null;
    final out = await img.createImage();
    img.dispose();
    return out;
  } catch (_) {
    return null;
  } finally {
    await doc?.dispose();
  }
}

final _pdfPages = <String, Future<ui.Image?>>{};

/// Forgets the first pages drawn so far.
@visibleForTesting
void resetPdfPages() => _pdfPages.clear();

/// A PDF's first page as its tile's picture, on white like paper, its top
/// showing when the tile is shorter than the page.
class PdfFirstPageCover extends StatefulWidget {
  const PdfFirstPageCover(
      {super.key,
      required this.uri,
      required this.onSize,
      required this.onLost,
      this.width = 640});
  final Uri uri;
  final ValueChanged<Size> onSize;
  final VoidCallback onLost;
  final int width;

  @override
  State<PdfFirstPageCover> createState() => _PdfFirstPageCoverState();
}

class _PdfFirstPageCoverState extends State<PdfFirstPageCover> {
  late final Future<ui.Image?> _page;

  @override
  void initState() {
    super.initState();
    final key = '${widget.uri}@${widget.width}';
    _page = _pdfPages.putIfAbsent(
        key, () => pdfFirstPage(widget.uri, widget.width));
    // The page's shape from the start: no jump when it draws.
    widget.onSize(kPdfPageShape);
    _page.then((img) {
      if (!mounted) return;
      if (img == null) {
        _pdfPages.remove(key);
        widget.onLost();
      } else if (img.width > img.height) {
        // A wide page takes its own shape.
        widget.onSize(Size(img.width.toDouble(), img.height.toDouble()));
      }
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ui.Image?>(
        future: _page,
        builder: (context, snap) {
          final img = snap.data;
          if (img == null) {
            return ColoredBox(
                key: const ValueKey('pdf-loading'),
                color: AppColors.surface2,
                child: snap.connectionState == ConnectionState.done
                    ? null
                    : Center(child: Spinner(size: 16)));
          }
          return ColoredBox(
            color: Colors.white,
            child: RawImage(
              key: const ValueKey('pdf-first-page'),
              image: img,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              width: double.infinity,
              height: double.infinity,
            ),
          );
        },
      );
}

/// Whether a file named [entry] is a video.
bool isVideoEntry(String entry) =>
    mediaKindOf(entry) == MediaKind.video ||
    const {'webm', 'ogv'}.contains(entry.split('.').last.toLowerCase());

/// Whether this device takes a video's first frame for its tile. A phone
/// would fetch much of the video to show one frame, so it doesn't; the
/// desktop players Flutter offers here are the Mac's.
bool get videoFramesHere => kMacOS;

/// A video's tile: its first frame where this device takes one, or a quiet
/// sheet, with a round play button and its length.
/// The lengths learned so far, by [VideoCover.lengthKey], so a caption can
/// say how long a video runs once its first frame has loaded.
final ValueNotifier<Map<String, Duration>> videoLengths = ValueNotifier({});

/// A video's length as a clock: 0:42, 12:05 or 1:02:09.
String videoClock(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

class VideoCover extends StatefulWidget {
  const VideoCover(
      {super.key,
      required this.uri,
      required this.onSize,
      this.small = false,
      this.lengthKey,
      this.frames});
  final Uri uri;

  /// Where its length is kept in [videoLengths] once known.
  final String? lengthKey;
  final ValueChanged<Size> onSize;
  final bool small;

  /// Overrides [videoFramesHere], for tests.
  final bool? frames;

  @override
  State<VideoCover> createState() => _VideoCoverState();
}

class _VideoCoverState extends State<VideoCover> {
  VideoPlayerController? _vc;
  Duration? _length;

  @override
  void initState() {
    super.initState();
    // A video's usual shape until its own is known.
    widget.onSize(const Size(1280, 720));
    if (widget.frames ?? videoFramesHere) unawaited(_open());
  }

  Future<void> _open() async {
    final vc = VideoPlayerController.networkUrl(widget.uri);
    _vc = vc;
    try {
      await vc.initialize().timeout(const Duration(seconds: 15));
      if (!mounted) return;
      final s = vc.value.size;
      if (!s.isEmpty) widget.onSize(s);
      setState(() => _length = vc.value.duration);
      final key = widget.lengthKey;
      final d = vc.value.duration;
      if (key != null && d > Duration.zero && videoLengths.value[key] != d) {
        videoLengths.value = {...videoLengths.value, key: d};
      }
    } catch (_) {
      // No frame: the sheet with its play button stays.
      if (mounted) setState(() => _vc = null);
      await vc.dispose();
    }
  }

  @override
  void dispose() {
    _vc?.dispose();
    super.dispose();
  }

  static String clock(Duration d) => videoClock(d);

  @override
  Widget build(BuildContext context) {
    final vc = _vc;
    final ready = vc != null && vc.value.isInitialized;
    final small = widget.small;
    return Stack(fit: StackFit.expand, children: [
      ColoredBox(color: ready ? Colors.black : AppColors.surface2),
      if (ready)
        FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
              width: vc.value.size.width,
              height: vc.value.size.height,
              child: VideoPlayer(vc)),
        ),
      Center(
        child: Container(
          key: const ValueKey('video-play'),
          width: small ? 34 : 48,
          height: small ? 34 : 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withValues(alpha: .55),
            border: Border.all(color: Colors.white.withValues(alpha: .7)),
          ),
          child: Center(
            child: Padding(
              padding: EdgeInsets.only(left: small ? 2 : 3),
              child:
                  AppIcon('play', size: small ? 14 : 19, color: Colors.white),
            ),
          ),
        ),
      ),
      if (_length != null && _length! > Duration.zero)
        Positioned(
          right: small ? 6 : 10,
          bottom: small ? 6 : 10,
          child: Container(
            key: const ValueKey('video-length'),
            padding: EdgeInsets.symmetric(
                horizontal: small ? 5 : 7, vertical: small ? 1 : 2),
            decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .6),
                borderRadius: BorderRadius.circular(6)),
            child: Text(clock(_length!),
                style:
                    sans(small ? 10 : 12, tabular: true, color: Colors.white)),
          ),
        ),
    ]);
  }
}
