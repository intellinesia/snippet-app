import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' as http;
import 'package:pdfrx/pdfrx.dart';

import '../desk_tokens.dart';
import '../media_views.dart';
import '../tap_detector.dart';
import '../theme.dart';
import '../widgets.dart';
import '../scrubbed_client.dart';
import 'attachment_tile.dart';

const _textPreviewLimit = 64 * 1024;

/// Inner artwork for one desktop composer attachment preview.
///
/// The tile owns the outer sizing, clipping, fill and chrome; this widget only
/// draws the content inside that box.
class DesktopAttachmentContent extends StatelessWidget {
  const DesktopAttachmentContent({
    super.key,
    required this.tile,
    this.onDuration,
  });

  final ComposerAttachmentTile tile;

  /// Called when playback discovers an audio duration. This widget never
  /// probes a file only to learn its duration.
  final ValueChanged<Duration>? onDuration;

  @override
  Widget build(BuildContext context) {
    final pasted = tile.pastedText;
    if (pasted != null) return _PastedTextArtwork(text: pasted);

    final kind = tile.isAudio || tile.voiceNote
        ? MediaKind.audio
        : tile.isImage
            ? MediaKind.image
            : mediaKindOf(tile.name);
    if (kind == MediaKind.audio) {
      return _AudioArtwork(tile: tile, onDuration: onDuration);
    }
    if (kind == MediaKind.image) return _ImageArtwork(tile: tile);
    if (kind == MediaKind.pdf) return _PdfArtwork(tile: tile);
    if (_extension(tile.name) == 'csv') {
      return _FileTextArtwork(tile: tile, csv: true);
    }
    if (kind == MediaKind.text || kind == MediaKind.code) {
      return _FileTextArtwork(tile: tile, csv: false);
    }
    return _TypeIcon(tile: tile, kind: kind);
  }
}

String _extension(String name) {
  final slash = math.max(name.lastIndexOf('/'), name.lastIndexOf('\\'));
  final base = name.substring(slash + 1);
  final dot = base.lastIndexOf('.');
  return dot <= 0 ? '' : base.substring(dot + 1).toLowerCase();
}

File? _existingLocalFile(ComposerAttachmentTile tile) {
  final path = tile.localPath;
  if (path == null || path.isEmpty) return null;
  try {
    final file = File(path);
    return file.existsSync() ? file : null;
  } catch (_) {
    return null;
  }
}

String _sourceStamp(ComposerAttachmentTile tile) {
  final bytes = tile.bytes;
  return Object.hash(
    tile.localPath,
    tile.remotePath,
    bytes?.length,
    bytes == null ? null : identityHashCode(bytes),
  ).toString();
}

Future<Uint8List?> _readAllBytes(ComposerAttachmentTile tile) async {
  final local = _existingLocalFile(tile);
  if (local != null) {
    try {
      return await local.readAsBytes();
    } catch (_) {}
  }
  final memory = tile.bytes;
  if (memory != null) return memory;
  final remote = tile.remotePath;
  final client = tile.client;
  if (remote != null && remote.isNotEmpty && client != null) {
    try {
      return await client.downloadFile(remote);
    } catch (_) {}
  }
  return null;
}

Future<Uint8List?> _readBytePrefix(
    ComposerAttachmentTile tile, int limit) async {
  final local = _existingLocalFile(tile);
  if (local != null) {
    try {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in local.openRead(0, limit)) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {}
  }
  final memory = tile.bytes;
  if (memory != null) {
    return memory.length <= limit
        ? memory
        : Uint8List.sublistView(memory, 0, limit);
  }
  final remote = tile.remotePath;
  final client = tile.client;
  if (remote == null || remote.isEmpty || client == null) return null;
  try {
    return await _downloadPrefix(client.fileUrl(remote), limit);
  } catch (_) {
    return null;
  }
}

final _rangeHttp = ScrubbedClient(http.Client());

Future<Uint8List> _downloadPrefix(String url, int limit) async {
  final request = http.Request('GET', Uri.parse(url))
    ..headers['Range'] = 'bytes=0-${limit - 1}'
    ..headers['Accept-Encoding'] = 'identity';
  final response =
      await _rangeHttp.send(request).timeout(const Duration(seconds: 20));
  if (response.statusCode != 200 && response.statusCode != 206) {
    throw HttpException('HTTP ${response.statusCode}');
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in response.stream) {
    final remaining = limit - builder.length;
    if (remaining <= 0) break;
    if (chunk.length <= remaining) {
      builder.add(chunk);
    } else {
      builder.add(chunk.sublist(0, remaining));
    }
    if (builder.length >= limit) break;
  }
  return builder.takeBytes();
}

String _decodeText(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe) {
    return String.fromCharCodes([
      for (var i = 2; i + 1 < bytes.length; i += 2)
        bytes[i] | (bytes[i + 1] << 8),
    ]);
  }
  if (bytes.length >= 2 && bytes[0] == 0xfe && bytes[1] == 0xff) {
    return String.fromCharCodes([
      for (var i = 2; i + 1 < bytes.length; i += 2)
        (bytes[i] << 8) | bytes[i + 1],
    ]);
  }
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('\ufeff')) text = text.substring(1);
  return text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}

class _TypeIcon extends StatelessWidget {
  const _TypeIcon({required this.tile, required this.kind});

  final ComposerAttachmentTile tile;
  final MediaKind kind;

  @override
  Widget build(BuildContext context) {
    final icon = switch (kind) {
      MediaKind.image => 'image',
      MediaKind.audio => tile.voiceNote ? 'mic' : 'music',
      MediaKind.video => 'film',
      MediaKind.pdf => 'pdf',
      MediaKind.archive => 'archive',
      MediaKind.code => 'file-code',
      MediaKind.text => 'file-text',
      MediaKind.other => 'file',
    };
    return Center(
      child: AppIcon(
        icon,
        size: 30,
        color: Desk.railText,
      ),
    );
  }
}

class _PastedTextArtwork extends StatelessWidget {
  const _PastedTextArtwork({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final pad = scaler.scale(10);
    final line = scaler.scale(17);
    return LayoutBuilder(builder: (_, box) {
      final lines = ((box.maxHeight - pad * 2) / line).floor().clamp(1, 200);
      return Padding(
        padding: EdgeInsets.all(pad),
        child: Align(
          alignment: Alignment.topLeft,
          child: Text(
            text.trimRight(),
            maxLines: lines,
            overflow: TextOverflow.clip,
            style: sans(12, height: 17 / 12, color: Desk.listText),
          ),
        ),
      );
    });
  }
}

class _FileTextArtwork extends StatefulWidget {
  const _FileTextArtwork({required this.tile, required this.csv});

  final ComposerAttachmentTile tile;
  final bool csv;

  @override
  State<_FileTextArtwork> createState() => _FileTextArtworkState();
}

class _FileTextArtworkState extends State<_FileTextArtwork> {
  late Future<String?> _future;
  late String _stamp;

  @override
  void initState() {
    super.initState();
    _stamp = _sourceStamp(widget.tile);
    _future = _load(widget.tile);
  }

  @override
  void didUpdateWidget(_FileTextArtwork old) {
    super.didUpdateWidget(old);
    final stamp = _sourceStamp(widget.tile);
    if (stamp != _stamp) {
      _stamp = stamp;
      _future = _load(widget.tile);
    }
  }

  Future<String?> _load(ComposerAttachmentTile tile) async {
    final bytes = await _readBytePrefix(tile, _textPreviewLimit);
    return bytes == null ? null : _decodeText(bytes);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _future,
      builder: (_, snapshot) {
        final text = snapshot.data;
        if (text == null) {
          return _TypeIcon(
              tile: widget.tile, kind: mediaKindOf(widget.tile.name));
        }
        return widget.csv
            ? _CsvArtwork(text: text)
            : _PlainTextArtwork(text: text);
      },
    );
  }
}

class _PlainTextArtwork extends StatelessWidget {
  const _PlainTextArtwork({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final pad = scaler.scale(8);
    final line = scaler.scale(16);
    return Container(
      color: Colors.white,
      child: LayoutBuilder(builder: (_, box) {
        final lines = ((box.maxHeight - pad * 2) / line).floor().clamp(1, 200);
        return Padding(
          padding: EdgeInsets.all(pad),
          child: Align(
            alignment: Alignment.topLeft,
            child: Text(
              text.trimRight(),
              maxLines: lines,
              overflow: TextOverflow.clip,
              style:
                  mono(9.5, height: 16 / 9.5, color: const Color(0xff1c1d1e)),
            ),
          ),
        );
      }),
    );
  }
}

List<List<String>> _csvRows(String text, int maxRows) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;

  void endCell() {
    row.add(cell.toString());
    cell.clear();
  }

  void endRow() {
    endCell();
    rows.add(row);
    row = <String>[];
  }

  for (var i = 0; i < text.length && rows.length < maxRows; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
      continue;
    }
    if (c == '"' && cell.isEmpty) {
      quoted = true;
    } else if (c == ',') {
      endCell();
    } else if (c == '\n') {
      endRow();
    } else {
      cell.write(c);
    }
  }
  if (rows.length < maxRows && (cell.isNotEmpty || row.isNotEmpty)) endRow();
  return rows;
}

class _CsvArtwork extends StatelessWidget {
  const _CsvArtwork({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final horizontal = scaler.scale(8);
    final vertical = scaler.scale(7);
    final line = scaler.scale(16);
    final rows = _csvRows(text, 6);
    return Container(
      color: Colors.white,
      padding: EdgeInsets.symmetric(horizontal: horizontal, vertical: vertical),
      child: LayoutBuilder(builder: (_, box) {
        final style =
            mono(9.5, height: 16 / 9.5, color: const Color(0xff1c1d1e));
        if (rows.isEmpty) return const SizedBox.expand();
        final count = rows.fold<int>(0, (n, row) => math.max(n, row.length));
        final widths = <double>[
          for (var c = 0; c < count; c++)
            () {
              final longest = rows.fold<int>(0,
                  (n, row) => c < row.length ? math.max(n, row[c].length) : n);
              final logical = (longest * 6 + 12).clamp(36.0, 112.0);
              return scaler.scale(logical.toDouble());
            }(),
        ];
        final available = math.max(0.0, box.maxWidth);
        final columns = <int>[];
        var used = 0.0;
        for (var c = 0; c < count; c++) {
          if (columns.isNotEmpty && used >= available) break;
          columns.add(c);
          used += widths[c];
        }
        return Align(
          alignment: Alignment.topLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // A short window shrinks the preview below six rows.
              for (final row
                  in rows.take((box.maxHeight / line).floor().clamp(1, 6)))
                SizedBox(
                  height: line,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (final c in columns)
                        SizedBox(
                          width: widths[c],
                          child: Padding(
                            padding: EdgeInsets.only(right: scaler.scale(10)),
                            child: Text(
                              c < row.length ? row[c] : '',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.clip,
                              style: style,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      }),
    );
  }
}

class _ImageArtwork extends StatelessWidget {
  const _ImageArtwork({required this.tile});

  final ComposerAttachmentTile tile;

  ImageProvider? _provider() {
    final local = _existingLocalFile(tile);
    if (local != null) return FileImage(local);
    final bytes = tile.bytes;
    if (bytes != null && bytes.isNotEmpty) return MemoryImage(bytes);
    final remote = tile.remotePath;
    final client = tile.client;
    if (remote != null && remote.isNotEmpty && client != null) {
      return client.imageProvider(remote);
    }
    return tile.imageProvider;
  }

  @override
  Widget build(BuildContext context) {
    final kind = mediaKindOf(tile.name);
    if (_extension(tile.name) == 'svg') return _SvgArtwork(tile: tile);
    final provider = _provider();
    if (provider == null) return _TypeIcon(tile: tile, kind: kind);
    return LayoutBuilder(builder: (_, box) {
      final ratio = MediaQuery.devicePixelRatioOf(context);
      final logicalWidth = box.maxWidth.isFinite ? box.maxWidth : 172.0;
      final logicalHeight = box.maxHeight.isFinite ? box.maxHeight : 110.0;
      // Twice the long side: a tall or wide picture is cropped, not enlarged.
      final bound = (math.max(logicalWidth, logicalHeight) * ratio * 2)
          .round()
          .clamp(1, 4096);
      return _StillImage(
        provider: provider,
        width: bound,
        height: bound,
        fallback: _TypeIcon(tile: tile, kind: kind),
      );
    });
  }
}

class _StillImage extends StatefulWidget {
  const _StillImage({
    required this.provider,
    required this.width,
    required this.height,
    required this.fallback,
  });

  final ImageProvider provider;
  final int width;
  final int height;
  final Widget fallback;

  @override
  State<_StillImage> createState() => _StillImageState();
}

class _StillImageState extends State<_StillImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _info;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stream == null && _info == null && !_failed) _resolve();
  }

  @override
  void didUpdateWidget(_StillImage old) {
    super.didUpdateWidget(old);
    if (widget.provider != old.provider ||
        widget.width != old.width ||
        widget.height != old.height) {
      _resolve();
    }
  }

  void _unlisten() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _resolve() {
    _unlisten();
    _info?.dispose();
    _info = null;
    _failed = false;
    final provider = ResizeImage(
      widget.provider,
      width: widget.width,
      height: widget.height,
      policy: ResizeImagePolicy.fit,
    );
    final stream = provider.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      _info?.dispose();
      _info = info;
      _unlisten();
      if (mounted) setState(() {});
    }, onError: (_, __) {
      _failed = true;
      _unlisten();
      if (mounted) setState(() {});
    });
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  void dispose() {
    _unlisten();
    _info?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _info?.image;
    if (image == null) return widget.fallback;
    return RawImage(
      image: image,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      alignment: Alignment.center,
    );
  }
}

class _SvgArtwork extends StatefulWidget {
  const _SvgArtwork({required this.tile});

  final ComposerAttachmentTile tile;

  @override
  State<_SvgArtwork> createState() => _SvgArtworkState();
}

class _SvgArtworkState extends State<_SvgArtwork> {
  late Future<Uint8List?> _future;
  late String _stamp;

  @override
  void initState() {
    super.initState();
    _stamp = _sourceStamp(widget.tile);
    _future = _readAllBytes(widget.tile);
  }

  @override
  void didUpdateWidget(_SvgArtwork old) {
    super.didUpdateWidget(old);
    final stamp = _sourceStamp(widget.tile);
    if (stamp != _stamp) {
      _stamp = stamp;
      _future = _readAllBytes(widget.tile);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fallback = _TypeIcon(tile: widget.tile, kind: MediaKind.image);
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (_, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) return fallback;
        return SvgPicture.memory(
          bytes,
          fit: BoxFit.cover,
          alignment: Alignment.center,
          placeholderBuilder: (_) => fallback,
          errorBuilder: (_, __, ___) => fallback,
        );
      },
    );
  }
}

class _PdfRender {
  const _PdfRender(this.image, this.aspect);

  final ui.Image image;

  /// Width divided by height for the rendered top crop.
  final double aspect;
}

class _PdfArtwork extends StatelessWidget {
  const _PdfArtwork({required this.tile});

  final ComposerAttachmentTile tile;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, box) {
      final ratio = MediaQuery.devicePixelRatioOf(context);
      final logicalWidth = box.maxWidth.isFinite ? box.maxWidth : 148.0;
      final logicalHeight = box.maxHeight.isFinite ? box.maxHeight : 110.0;
      return _PdfFirstPage(
        tile: tile,
        logicalWidth: logicalWidth,
        widthPx: (logicalWidth * ratio).round().clamp(1, 4096),
        heightPx: (logicalHeight * ratio).round().clamp(1, 4096),
      );
    });
  }
}

class _PdfFirstPage extends StatefulWidget {
  const _PdfFirstPage({
    required this.tile,
    required this.logicalWidth,
    required this.widthPx,
    required this.heightPx,
  });

  final ComposerAttachmentTile tile;
  final double logicalWidth;
  final int widthPx;
  final int heightPx;

  @override
  State<_PdfFirstPage> createState() => _PdfFirstPageState();
}

class _PdfFirstPageState extends State<_PdfFirstPage> {
  _PdfRender? _render;
  int _generation = 0;
  late String _stamp;

  @override
  void initState() {
    super.initState();
    _stamp = _sourceStamp(widget.tile);
    _load();
  }

  @override
  void didUpdateWidget(_PdfFirstPage old) {
    super.didUpdateWidget(old);
    final stamp = _sourceStamp(widget.tile);
    if (stamp != _stamp ||
        old.widthPx != widget.widthPx ||
        old.heightPx != widget.heightPx) {
      _stamp = stamp;
      _load();
    }
  }

  Future<_PdfRender?> _renderPdf() async {
    await pdfrxFlutterInitialize();
    final local = _existingLocalFile(widget.tile);
    late final PdfDocument document;
    if (local != null) {
      document = await PdfDocument.openFile(
        local.path,
        useProgressiveLoading: true,
      );
    } else {
      final bytes = await _readAllBytes(widget.tile);
      if (bytes == null || bytes.isEmpty) throw StateError('No PDF bytes');
      document = await PdfDocument.openData(
        bytes,
        sourceName: widget.tile.name,
        useProgressiveLoading: true,
      );
    }
    try {
      if (document.pages.isEmpty) throw StateError('PDF has no pages');
      final page = await document.pages.first.ensureLoaded();
      if (page.width <= 0 || page.height <= 0) {
        throw StateError('PDF page is empty');
      }
      final scale = widget.widthPx / page.width;
      final fullHeight = math.max(1, (page.height * scale).round());
      final outputHeight = math.min(fullHeight, widget.heightPx);
      final rendered = await page.render(
        width: widget.widthPx,
        height: outputHeight,
        fullWidth: widget.widthPx.toDouble(),
        fullHeight: fullHeight.toDouble(),
        backgroundColor: 0xffffffff,
      );
      if (rendered == null) throw StateError('PDF page render failed');
      try {
        final image = await rendered.createImage();
        return _PdfRender(image, widget.widthPx / outputHeight);
      } finally {
        rendered.dispose();
      }
    } finally {
      await document.dispose();
    }
  }

  void _load() {
    final generation = ++_generation;
    _renderPdf().then((render) {
      if (!mounted || generation != _generation) {
        render?.image.dispose();
        return;
      }
      final old = _render;
      setState(() => _render = render);
      old?.image.dispose();
    }).catchError((_) {
      // The type icon already stands in; the file can still be sent.
    });
  }

  @override
  void dispose() {
    _generation++;
    _render?.image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final render = _render;
    if (render == null) {
      return _TypeIcon(tile: widget.tile, kind: MediaKind.pdf);
    }
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: widget.logicalWidth,
        height: widget.logicalWidth / render.aspect,
        child: RawImage(image: render.image, fit: BoxFit.fill),
      ),
    );
  }
}

class _AudioSource {
  const _AudioSource._(this.kind, this.key, this.bytes);

  factory _AudioSource.local(String path) =>
      _AudioSource._('local', path, null);
  factory _AudioSource.remote(String url) =>
      _AudioSource._('remote', url, null);
  factory _AudioSource.memory(Uint8List bytes) => _AudioSource._(
      'memory', '${identityHashCode(bytes)}:${bytes.length}', bytes);

  final String kind;
  final String key;
  final Uint8List? bytes;

  Source playerSource(String name) {
    final mime = _audioMime(name);
    return switch (kind) {
      'local' => DeviceFileSource(key, mimeType: mime),
      'remote' => UrlSource(key, mimeType: mime),
      _ => BytesSource(bytes ?? Uint8List(0), mimeType: mime),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is _AudioSource && other.kind == kind && other.key == key;

  @override
  int get hashCode => Object.hash(kind, key);
}

String? _audioMime(String name) => switch (_extension(name)) {
      'mp3' => 'audio/mpeg',
      'm4a' || 'aac' => 'audio/mp4',
      'wav' => 'audio/wav',
      'oga' || 'ogg' => 'audio/ogg',
      'opus' => 'audio/opus',
      'webm' => 'audio/webm',
      'flac' => 'audio/flac',
      _ => null,
    };

class _AttachmentAudioPlayback extends ChangeNotifier {
  _AttachmentAudioPlayback._();
  static final instance = _AttachmentAudioPlayback._();

  AudioPlayer? _player;
  _AudioSource? source;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  bool loading = false;
  int _generation = 0;

  AudioPlayer _ensure() {
    final existing = _player;
    if (existing != null) return existing;
    final player = AudioPlayer();
    player.onPlayerStateChanged.listen((state) {
      playing = state == PlayerState.playing;
      if (state == PlayerState.completed || state == PlayerState.stopped) {
        position = Duration.zero;
      }
      notifyListeners();
    });
    player.onPositionChanged.listen((value) {
      position = value;
      notifyListeners();
    });
    player.onDurationChanged.listen((value) {
      duration = value;
      notifyListeners();
    });
    return _player = player;
  }

  Future<void> toggle(_AudioSource next, String name) async {
    final player = _ensure();
    final generation = ++_generation;
    if (source == next && playing) {
      loading = true;
      notifyListeners();
      try {
        await player.stop();
      } catch (_) {}
      playing = false;
      position = Duration.zero;
      loading = false;
      notifyListeners();
      return;
    }
    loading = true;
    notifyListeners();
    try {
      await player.stop();
      if (generation != _generation) return;
      source = next;
      position = Duration.zero;
      duration = Duration.zero;
      await player.play(next.playerSource(name));
    } catch (_) {
      if (generation == _generation && source == next) playing = false;
    } finally {
      if (generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> stopIfMine(_AudioSource mine) async {
    if (source != mine) return;
    _generation++;
    try {
      await _player?.stop();
    } catch (_) {}
    playing = false;
    loading = false;
    position = Duration.zero;
    notifyListeners();
  }
}

class _AudioArtwork extends StatefulWidget {
  const _AudioArtwork({required this.tile, this.onDuration});

  final ComposerAttachmentTile tile;
  final ValueChanged<Duration>? onDuration;

  @override
  State<_AudioArtwork> createState() => _AudioArtworkState();
}

class _AudioArtworkState extends State<_AudioArtwork> {
  final _playback = _AttachmentAudioPlayback.instance;
  _AudioSource? _source;
  Duration? _reported;

  @override
  void initState() {
    super.initState();
    _source = _sourceFor(widget.tile);
    _playback.addListener(_changed);
  }

  @override
  void didUpdateWidget(_AudioArtwork old) {
    super.didUpdateWidget(old);
    final next = _sourceFor(widget.tile);
    if (next != _source) {
      final previous = _source;
      _source = next;
      _reported = null;
      if (previous != null) unawaited(_playback.stopIfMine(previous));
    }
  }

  _AudioSource? _sourceFor(ComposerAttachmentTile tile) {
    final local = _existingLocalFile(tile);
    if (local != null) return _AudioSource.local(local.path);
    final bytes = tile.bytes;
    if (bytes != null && bytes.isNotEmpty) return _AudioSource.memory(bytes);
    final remote = tile.remotePath;
    final client = tile.client;
    if (remote != null && remote.isNotEmpty && client != null) {
      return _AudioSource.remote(client.fileUrl(remote));
    }
    return null;
  }

  void _changed() {
    final source = _source;
    final duration = _playback.duration;
    if (source != null &&
        _playback.source == source &&
        duration > Duration.zero &&
        duration != _reported) {
      _reported = duration;
      widget.onDuration?.call(duration);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    final source = _source;
    if (source != null) unawaited(_playback.stopIfMine(source));
    _playback.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final side = scaler.scale(32);
    final gap = scaler.scale(10);
    final source = _source;
    final mine = source != null && _playback.source == source;
    final playing = mine && _playback.playing;
    final loading = mine && _playback.loading;
    final total = mine ? _playback.duration.inMilliseconds : 0;
    final progress = total <= 0
        ? 0.0
        : (_playback.position.inMilliseconds / total).clamp(0.0, 1.0);
    final label = widget.tile.voiceNote ? 'voice note' : 'audio';
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: gap),
      child: Row(children: [
        Semantics(
          button: true,
          label: '${playing ? 'Stop' : 'Play'} $label',
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: source == null
                ? null
                : () => unawaited(_playback.toggle(source, widget.tile.name)),
            child: Container(
              width: side,
              height: side,
              decoration: BoxDecoration(
                color: AppColors.accent,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: loading
                  ? Spinner(size: scaler.scale(13), color: AppColors.accentFg)
                  : Padding(
                      padding: EdgeInsets.only(
                          left: playing ? 0 : scaler.scale(1.5)),
                      child: AppIcon(
                        playing ? 'stop' : 'play',
                        size: 15,
                        color: AppColors.accentFg,
                      ),
                    ),
            ),
          ),
        ),
        SizedBox(width: gap),
        Expanded(
          child: SizedBox(
            height: side,
            child: CustomPaint(
              painter: _AttachmentWaveformPainter(
                seed: widget.tile.attachmentId?.hashCode ??
                    widget.tile.name.hashCode,
                progress: playing ? progress : 1,
                played: Desk.messageBody,
                rest: AppColors.fg3,
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _AttachmentWaveformPainter extends CustomPainter {
  const _AttachmentWaveformPainter({
    required this.seed,
    required this.progress,
    required this.played,
    required this.rest,
  });

  final int seed;
  final double progress;
  final Color played;
  final Color rest;

  @override
  void paint(Canvas canvas, Size size) {
    final bar = math.max(2.0, size.height / 16);
    final gap = math.max(2.0, size.height / 10);
    final count = ((size.width + gap) / (bar + gap)).floor();
    if (count <= 0) return;
    final rnd = math.Random(seed);
    final paint = Paint()
      ..strokeWidth = bar
      ..strokeCap = StrokeCap.round;
    final middle = size.height / 2;
    for (var i = 0; i < count; i++) {
      final wave = (math.sin((i + seed % 17) * 0.9) + 1) / 2;
      final noise = rnd.nextDouble();
      final half = (size.height * (0.08 + (wave * 0.55 + noise * 0.45) * 0.62))
          .clamp(1.0, size.height * 0.45)
          .toDouble();
      final x = i * (bar + gap) + bar / 2;
      paint.color = (i + 0.5) / count <= progress ? played : rest;
      canvas.drawLine(
          Offset(x, middle - half), Offset(x, middle + half), paint);
    }
  }

  @override
  bool shouldRepaint(_AttachmentWaveformPainter old) =>
      old.seed != seed ||
      old.progress != progress ||
      old.played != played ||
      old.rest != rest;
}
