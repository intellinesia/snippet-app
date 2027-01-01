import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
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

/// Sets the PDF engine up once: where it keeps what it reads by ranges, and
/// the engine itself. The full viewer does this for itself, but a preview
/// opens a document directly, so without it a first page never draws until
/// a PDF has been opened in the viewer.
Future<void> _pdfEngineReady() => pdfrxFlutterInitialize();

Future<ui.Image?> _pdfrxFirstPage(Uri uri, int width) async {
  PdfDocument? doc;
  try {
    await _pdfEngineReady();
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

/// Whether a file is a PDF, by its name.
bool isPdfName(String name) => name.trim().toLowerCase().endsWith('.pdf');

/// A PDF's first page whose address has to be looked up first, as a file
/// sent with a message is: the page's shape from the start, the same
/// loading sheet while it is found, and its icon tile when it can't be.
class FoundPdfCover extends StatefulWidget {
  const FoundPdfCover(
      {super.key,
      required this.uri,
      required this.onSize,
      required this.onLost,
      this.width = 640});
  final Future<Uri?> uri;
  final ValueChanged<Size> onSize;
  final VoidCallback onLost;
  final int width;

  @override
  State<FoundPdfCover> createState() => _FoundPdfCoverState();
}

class _FoundPdfCoverState extends State<FoundPdfCover> {
  Uri? _uri;

  @override
  void initState() {
    super.initState();
    widget.onSize(kPdfPageShape);
    widget.uri.then((uri) {
      if (!mounted) return;
      if (uri == null) return widget.onLost();
      setState(() => _uri = uri);
    }, onError: (_) {
      if (mounted) widget.onLost();
    });
  }

  @override
  Widget build(BuildContext context) {
    final uri = _uri;
    if (uri == null) {
      return ColoredBox(
          key: const ValueKey('pdf-loading'),
          color: AppColors.surface2,
          child: Center(child: Spinner(size: 16)));
    }
    return PdfFirstPageCover(
        uri: uri,
        width: widget.width,
        onSize: widget.onSize,
        onLost: widget.onLost);
  }
}

/// Draws the first page of a PDF on this device [width] pixels wide, for a
/// file still in the message box. Null when it is locked or broken.
typedef LocalPdfFirstPage = Future<ui.Image?> Function(
    {String? path, Uint8List? bytes, required int width});

@visibleForTesting
LocalPdfFirstPage localPdfFirstPage = _pdfrxLocalFirstPage;

Future<ui.Image?> _pdfrxLocalFirstPage(
    {String? path, Uint8List? bytes, required int width}) async {
  PdfDocument? doc;
  try {
    await _pdfEngineReady();
    final open = path != null
        ? PdfDocument.openFile(path,
            firstAttemptByEmptyPassword: true, passwordProvider: null)
        : PdfDocument.openData(bytes!,
            firstAttemptByEmptyPassword: true, passwordProvider: null);
    doc = await open.timeout(const Duration(seconds: 10));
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

final _localPdfPages = <String, Future<ui.Image?>>{};

/// The first page of a PDF in the message box, small, from the start of the
/// page; until it draws, and when it can't, [fallback].
class LocalPdfThumb extends StatefulWidget {
  const LocalPdfThumb(
      {super.key,
      this.path,
      this.bytes,
      required this.width,
      required this.fallback});
  final String? path;
  final Uint8List? bytes;
  final int width;
  final Widget fallback;

  @override
  State<LocalPdfThumb> createState() => _LocalPdfThumbState();
}

class _LocalPdfThumbState extends State<LocalPdfThumb> {
  late final Future<ui.Image?> _page;

  @override
  void initState() {
    super.initState();
    final path = widget.path;
    final key = path != null
        ? '$path@${widget.width}'
        : 'bytes:${identityHashCode(widget.bytes)}:${widget.bytes?.length}@${widget.width}';
    _page = _localPdfPages.putIfAbsent(
        key,
        () => localPdfFirstPage(
            path: path, bytes: widget.bytes, width: widget.width));
    _page.then((img) {
      if (img == null) _localPdfPages.remove(key);
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ui.Image?>(
        future: _page,
        builder: (context, snap) {
          final img = snap.data;
          if (img == null) return widget.fallback;
          return ColoredBox(
            color: Colors.white,
            child: RawImage(
              key: const ValueKey('pdf-thumb'),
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

/// Forgets the message box's first pages drawn so far.
@visibleForTesting
void resetLocalPdfPages() => _localPdfPages.clear();

/// Whether a file named [entry] is a video.
bool isVideoEntry(String entry) =>
    mediaKindOf(entry) == MediaKind.video ||
    const {'webm', 'ogv'}.contains(entry.split('.').last.toLowerCase());

/// Whether this device plays a video to take its first frame: the Mac's
/// player. Phones read a still instead (see [videoStill]); Windows and
/// Linux have no video player here, so they show the play tile.
bool get videoFramesHere => kMacOS;

/// A video's first frame as a JPEG, and its length.
typedef VideoStillShot = ({Uint8List jpeg, Duration length});

/// Videos bigger than this get no frame on a phone: the play tile stays.
const int kVideoStillMaxBytes = 500 << 20;

const _stillChannel = MethodChannel('snippet/video_still');

/// The phone's own media reader, which asks for byte ranges and so fetches
/// the file's index and first picture rather than the whole video. Null
/// where there is none, or when the video is too big or doesn't answer.
Future<VideoStillShot?> Function(Uri uri, int width) videoStill = _systemStill;

/// Whether this device reads a still for a video's tile.
bool get videoStillsHere => kMobile;

Future<VideoStillShot?> _systemStill(Uri uri, int width) async {
  try {
    final head = await http.head(uri).timeout(const Duration(seconds: 6));
    final size = int.tryParse(head.headers['content-length'] ?? '');
    if (head.statusCode >= 400) return null;
    if (size != null && size > kVideoStillMaxBytes) return null;
    final got = await _stillChannel.invokeMapMethod<String, Object?>('still', {
      'url': uri.toString(),
      'width': width
    }).timeout(const Duration(seconds: 20));
    final jpeg = got?['jpeg'];
    if (jpeg is! Uint8List || jpeg.isEmpty) return null;
    final ms = got?['ms'];
    return (
      jpeg: jpeg,
      length: Duration(milliseconds: ms is int ? ms : 0),
    );
  } catch (_) {
    return null;
  }
}

/// Stills read this run, newest last, so a tile seen again reads none.
final _stills = <String, Future<VideoStillShot?>>{};

Future<VideoStillShot?> _stillOf(Uri uri, int width) {
  final key = '$uri@$width';
  final had = _stills.remove(key);
  final f = had ?? videoStill(uri, width);
  _stills[key] = f;
  while (_stills.length > 40) {
    _stills.remove(_stills.keys.first);
  }
  return f;
}

/// Forgets the stills read so far, for tests.
@visibleForTesting
void resetVideoStills() => _stills.clear();

/// A video's tile: its first frame where this device can get one, or a
/// quiet sheet, with a round play button and its length.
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
      this.frames,
      this.stills});
  final Uri uri;

  /// Where its length is kept in [videoLengths] once known.
  final String? lengthKey;
  final ValueChanged<Size> onSize;
  final bool small;

  /// Overrides [videoFramesHere], for tests.
  final bool? frames;

  /// Overrides [videoStillsHere], for tests.
  final bool? stills;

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
    if (widget.frames ?? videoFramesHere) {
      unawaited(_open());
    } else if (widget.stills ?? videoStillsHere) {
      unawaited(_readStill());
    }
  }

  Uint8List? _still;

  Future<void> _readStill() async {
    final shot = await _stillOf(widget.uri, widget.small ? 360 : 720);
    if (!mounted || shot == null) return;
    setState(() {
      _still = shot.jpeg;
      if (shot.length > Duration.zero) _length = shot.length;
    });
    final key = widget.lengthKey;
    if (key != null && shot.length > Duration.zero) {
      videoLengths.value = {...videoLengths.value, key: shot.length};
    }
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
    final still = _still;
    return Stack(fit: StackFit.expand, children: [
      ColoredBox(
          color: ready || still != null ? Colors.black : AppColors.surface2),
      if (still != null)
        Image.memory(still,
            key: const ValueKey('video-still'),
            fit: BoxFit.cover,
            gaplessPlayback: true),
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
