import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../desk_tokens.dart';
import '../media_views.dart';
import '../widgets.dart';
import 'attachment_tile.dart';

/// The picture inside an attached image. The tile owns its size and corners.
class DesktopAttachmentContent extends StatelessWidget {
  const DesktopAttachmentContent({super.key, required this.tile});

  final ComposerAttachmentTile tile;

  @override
  Widget build(BuildContext context) => _ImageArtwork(tile: tile);
}

String attachmentIcon(ComposerAttachmentTile tile) {
  if (tile.icon case final icon?) return icon;
  if (tile.pastedText != null) return 'file-text';
  final kind = tile.isAudio || tile.voiceNote
      ? MediaKind.audio
      : tile.isImage
          ? MediaKind.image
          : mediaKindOf(tile.name);
  return switch (kind) {
    MediaKind.image => 'image',
    MediaKind.audio => tile.voiceNote ? 'mic' : 'music',
    MediaKind.video => 'film',
    MediaKind.pdf => 'pdf',
    MediaKind.archive => 'archive',
    MediaKind.code => 'file-code',
    MediaKind.text => 'file-text',
    MediaKind.other => 'file',
  };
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

class _TypeIcon extends StatelessWidget {
  const _TypeIcon({required this.tile});

  final ComposerAttachmentTile tile;

  @override
  Widget build(BuildContext context) => Center(
      child: AppIcon(attachmentIcon(tile), size: 22, color: Desk.railText));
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
    if (_extension(tile.name) == 'svg') return _SvgArtwork(tile: tile);
    final provider = _provider();
    if (provider == null) return _TypeIcon(tile: tile);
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
        fallback: _TypeIcon(tile: tile),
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
    final fallback = _TypeIcon(tile: widget.tile);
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
