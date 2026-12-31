import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import '../api.dart' show DaemonClient;
import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../desk/desk_tip.dart';
import '../desk_tokens.dart';
import 'desktop_attachment_content.dart';

import 'package:flutter/material.dart';

import '../file_icons.dart' show FileGlyph;
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import '../tap_detector.dart';
part 'desktop_attachment_strip.dart';

class ComposerAttachmentBar extends StatelessWidget {
  const ComposerAttachmentBar({super.key, required this.tiles});

  final List<Widget> tiles;

  /// A phone tile's side: square, the size of a thumbnail you can read.
  static const phoneSide = 84.0;

  /// Under a phone tile, the room for how it shows with the message.
  static const phoneState = 40.0;

  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) return const SizedBox.shrink();
    if (!kMobile) return _AttachmentStrip(tiles: tiles);
    // Phone: one row of square tiles inside the composer, above the words,
    // that swipes sideways when there are more than fit, the next peeking in.
    // Under each, how it shows with the message, where that can change.
    final states = tiles
        .any((tile) => tile is ComposerAttachmentTile && tile.state != null);
    return SizedBox(
      key: const ValueKey('composer-attachments'),
      height: phoneSide + (states ? phoneState : 0),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        primary: false,
        clipBehavior: Clip.none,
        padding: EdgeInsets.zero,
        itemCount: tiles.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) => tiles[i],
      ),
    );
  }
}

/// Thumbnail or file card with an upload overlay and a remove button. A caller
/// with a special body (pasted text, remote image) passes it as [body].
class ComposerAttachmentTile extends StatelessWidget {
  const ComposerAttachmentTile({
    super.key,
    required this.name,
    required this.isImage,
    required this.isAudio,
    required this.uploading,
    required this.onRemove,
    this.progress,
    this.onOpen,
    this.localPath,
    this.body,
    this.sizeBytes,
    this.pastedText,
    this.imageProvider,
    this.onRetry,
    this.missing = false,
    this.voiceNote = false,
    this.remotePath,
    this.client,
    this.bytes,
    this.attachmentId,
    this.onPutBack,
    this.icon,
    this.detail,
    this.state,
    this.onType,
    this.typeLabel,
  });

  /// Set for a note or something from Snippet, which have no file type.
  final String? icon;
  final String? detail;

  /// How it shows with the message, as a control; null where it cannot change.
  final Widget? state;

  /// Phone: the type in the corner opens a menu, spoken as [typeLabel].
  final void Function(BuildContext anchor)? onType;
  final String? typeLabel;

  final bool missing;
  final bool voiceNote;
  final String? remotePath;
  final DaemonClient? client;
  final Uint8List? bytes;
  final Object? attachmentId;

  /// Desktop: turns pasted text back into words in the message.
  final VoidCallback? onPutBack;
  final String name;
  final bool isImage;
  final bool isAudio;
  final bool uploading;

  /// Upload progress, 0 to 1.
  final ValueListenable<double>? progress;
  final VoidCallback onRemove;

  /// Tapping the tile body, e.g. to preview it.
  final VoidCallback? onOpen;
  final String? localPath;
  final Widget? body;

  /// Preview data from the composer.
  final int? sizeBytes;
  final String? pastedText;
  final ImageProvider? imageProvider;

  /// Non-null once the upload failed; the tile shows the failure and Retry.
  final VoidCallback? onRetry;
  bool get _failed => onRetry != null;

  /// The picture itself shows; anything else has an icon.
  bool get _shown => isImage && !_failed && !missing;

  static const side = 56.0;

  @override
  Widget build(BuildContext context) {
    if (!kMobile) return _DesktopTile(tile: this);
    final state = this.state;
    if (state == null) {
      return Align(
          alignment: Alignment.topCenter, child: _PhoneTile(tile: this));
    }
    return SizedBox(
      width: ComposerAttachmentBar.phoneSide,
      child: Column(children: [
        _PhoneTile(tile: this),
        Expanded(child: Center(child: state)),
      ]),
    );
  }

  static String _bytes(int b) => b < 1024
      ? '$b B'
      : b < 1048576
          ? '${(b / 1024).round()} KB'
          : '${(b / 1048576).toStringAsFixed(1)} MB';

  int? get _effectiveSizeBytes {
    if (sizeBytes != null) return sizeBytes;
    if (pastedText != null) return pastedText!.length;
    final path = localPath;
    if (path == null) return null;
    try {
      final f = File(path);
      return f.existsSync() ? f.lengthSync() : null;
    } catch (_) {
      return null;
    }
  }
}

/// A phone attachment: a square tile with rounded corners and a thin edge,
/// its type in a small label at the top left and a round X at the top right.
/// A picture fills it; anything else shows its icon and a short name.
class _PhoneTile extends StatelessWidget {
  const _PhoneTile({required this.tile});
  final ComposerAttachmentTile tile;

  static const _side = ComposerAttachmentBar.phoneSide;

  /// The short type the label shows: PNG, PDF, DART, TEXT, VOICE.
  String get _type {
    if (tile.detail case final detail?) return detail;
    if (tile.pastedText != null) return 'Text';
    if (tile.voiceNote) return 'Voice';
    final dot = tile.name.lastIndexOf('.');
    if (dot <= 0 || dot == tile.name.length - 1) {
      return tile.isImage
          ? 'Image'
          : tile.isAudio
              ? 'Audio'
              : 'File';
    }
    final ext = tile.name.substring(dot + 1).toUpperCase();
    return ext.length > 5 ? ext.substring(0, 5) : ext;
  }

  ImageProvider? get _picture {
    if (!tile._shown) return null;
    final path = tile.localPath;
    if (path != null && File(path).existsSync()) {
      return ResizeImage(FileImage(File(path)), width: 252);
    }
    if (tile.bytes != null) {
      return ResizeImage(MemoryImage(tile.bytes!), width: 252);
    }
    if (tile.imageProvider != null) {
      return ResizeImage(tile.imageProvider!, width: 252);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final picture = _picture;
    final failed = tile._failed;
    final busy = tile.uploading;
    final label = tile.missing
        ? 'Missing'
        : failed
            ? 'Failed'
            : _type;
    final what = tile.pastedText != null
        ? 'Pasted text'
        : tile.voiceNote
            ? 'Voice note'
            : tile.name;
    final state = busy
        ? ', uploading'
        : failed
            ? ', upload failed'
            : tile.missing
                ? ', file not found'
                : '';
    // The tile's own words stay readable at large text, but never outgrow it.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final face = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: _side,
        height: _side,
        child: Stack(fit: StackFit.expand, children: [
          if (picture != null)
            Image(
              image: picture,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => _fileFace(what),
            )
          else if (tile.pastedText != null)
            _pastedFace()
          else
            _fileFace(what),
          if (busy || failed)
            IgnorePointer(
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.38))),
          if (busy)
            Center(
                child: Spinner(
                    size: 20, color: Colors.white.withValues(alpha: 0.92))),
          // The tile's thin edge, over the picture.
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
            ),
          ),
        ]),
      ),
    );
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: scaler),
      child: SizedBox(
        width: _side,
        height: _side,
        child: Stack(clipBehavior: Clip.none, children: [
          Semantics(
            button: tile.onOpen != null && !busy,
            label: '$what$state',
            excludeSemantics: true,
            child: TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: busy ? null : tile.onOpen,
              child: face,
            ),
          ),
          Positioned(
            left: 6,
            top: 6,
            child: _Label(label,
                danger: failed || tile.missing,
                onPicture: picture != null,
                menu: tile.onType != null),
          ),
          if (tile.onType case final open?)
            Positioned(
              left: 0,
              top: 0,
              width: _side - 36,
              height: 40,
              child: Builder(
                builder: (anchor) => Semantics(
                  button: true,
                  label: tile.typeLabel,
                  excludeSemantics: true,
                  onTap: () => open(anchor),
                  child: TapDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => open(anchor),
                      child: const SizedBox.expand()),
                ),
              ),
            ),
          if (failed)
            Center(
              child: Semantics(
                button: true,
                label: 'Retry upload of $what',
                excludeSemantics: true,
                child: TapDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: tile.onRetry,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: AppColors.fg1,
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: AppIcon('refresh',
                              size: 15, color: AppColors.pageCanvas),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // A finger-sized target around the round X in the corner.
          Positioned(
            right: -6,
            top: -6,
            child: Semantics(
              button: true,
              label: 'Remove $what',
              excludeSemantics: true,
              child: TapDetector(
                key: ValueKey('remove-${tile.name}'),
                behavior: HitTestBehavior.opaque,
                onTap: tile.onRemove,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 10, 10, 0),
                      // A white round X with a dark cross on every tile, in
                      // both themes; a faint ring keeps it apart from white.
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: Colors.black.withValues(alpha: 0.14),
                              width: 0.75),
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withValues(alpha: 0.18),
                                blurRadius: 3,
                                offset: const Offset(0, 1)),
                          ],
                        ),
                        child: const Center(
                          child:
                              AppIcon('x', size: 11, color: Color(0xFF1A1A1C)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  /// A file with no picture: its icon and a short name under it.
  Widget _fileFace(String what) {
    final glyph = tile.voiceNote || tile.isAudio
        // A voice note or a sound plays when tapped.
        ? Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
                color: AppColors.surface3, shape: BoxShape.circle),
            child:
                Center(child: AppIcon('play', size: 13, color: AppColors.fg1)),
          )
        : tile.icon != null
            ? AppIcon(tile.icon!, size: 22, color: AppColors.fg2)
            : tile.isImage || tile.missing
                ? AppIcon(tile.missing ? 'file' : 'image',
                    size: 22, color: AppColors.fg2)
                : FileGlyph(tile.name, size: 24);
    return ColoredBox(
      color: AppColors.surface2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 28, 8, 8),
        child: Column(children: [
          Expanded(child: Center(child: glyph)),
          Text(what,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: sans(11, height: 14 / 11, color: AppColors.fg2)),
        ]),
      ),
    );
  }

  /// Pasted words: their first lines, small, under the label.
  Widget _pastedFace() => ColoredBox(
        color: AppColors.surface2,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 30, 8, 6),
          child: Text(tile.pastedText!.trim(),
              maxLines: 4,
              overflow: TextOverflow.clip,
              style: mono(9, height: 12 / 9, color: AppColors.fg2)),
        ),
      );
}

/// The type in the tile's top left: a small rounded label that reads over a
/// picture as well as over a plain tile.
class _Label extends StatelessWidget {
  const _Label(this.text,
      {required this.danger, required this.onPicture, this.menu = false});
  final String text;
  final bool danger;
  final bool onPicture;
  final bool menu;

  Color get _ink => danger || onPicture ? Colors.white : AppColors.fg1;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(maxWidth: 52),
        padding: EdgeInsets.fromLTRB(menu ? 5 : 6, 2, menu ? 3 : 6, 2),
        decoration: BoxDecoration(
          color: danger
              ? AppColors.danger
              : onPicture
                  ? Colors.black.withValues(alpha: 0.55)
                  : AppColors.surface3,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
              // Beside the arrow a longer type gets a little smaller, not cut.
              child: FittedBox(
                  fit: menu ? BoxFit.scaleDown : BoxFit.none,
                  alignment: Alignment.centerLeft,
                  clipBehavior: Clip.hardEdge,
                  child: Text(text,
                      maxLines: 1,
                      softWrap: false,
                      style: sans(10.5, height: 14 / 10.5, color: _ink)))),
          if (menu) ...[
            const SizedBox(width: 1),
            AppIcon('down', size: 9, color: _ink),
          ],
        ]),
      );
}

/// A pasted-text attachment: its size and first line, shared by every composer.
class PastedAttachmentBody extends StatelessWidget {
  const PastedAttachmentBody({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final lines = '\n'.allMatches(text.trimRight()).length + 1;
    final firstLine = text.trim().split('\n').first.trim();
    return Container(
      height: ComposerAttachmentTile.side,
      width: 176,
      padding: EdgeInsets.fromLTRB(S.of(10), S.s8, S.s12, S.s8),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(children: [
            AppIcon('file-text', size: 12, color: AppColors.fg3),
            SizedBox(width: S.of(5)),
            Text('Pasted · $lines lines',
                style: sans(11, weight: W.label, color: AppColors.fg2)),
          ]),
          SizedBox(height: S.s4),
          Text(firstLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mono(11, color: AppColors.fg3)),
        ],
      ),
    );
  }
}
