import 'dart:async';

import 'package:flutter/material.dart';

import '../app_popover.dart';
import '../desk/reader/reader_header.dart' show ReaderIconButton;
import '../desk_tokens.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

/// Desktop CMP-15 plus menu. The composer owns this menu instead of the phone
/// attachment sheet: photo, file, voice note, then a blank canvas.
class DeskComposerPlusButton extends StatelessWidget {
  const DeskComposerPlusButton({
    super.key,
    required this.onPhoto,
    required this.onFile,
    required this.onVoice,
    required this.onCanvas,
    this.model,
    this.onModel,
    this.usage,
    this.onUsage,
  });

  final VoidCallback onPhoto;
  final VoidCallback onFile;
  final VoidCallback onVoice;
  final VoidCallback onCanvas;

  /// "Opus 5, High", and how full the context is, for a session of its own.
  final String? model;
  final void Function(BuildContext anchor)? onModel;
  final String? usage;
  final VoidCallback? onUsage;

  PopupMenuEntry<String> _item(String value, String icon, String label,
          [String? detail]) =>
      AppMenuItem<String>(
        value: value,
        height: 28,
        padding: EdgeInsets.zero,
        searchText: label,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Row(children: [
            AppIcon(icon, size: 14, color: AppColors.fg2),
            const SizedBox(width: 8),
            Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12,
                      weight: FontWeight.w500,
                      height: 17 / 12,
                      color: AppColors.fg1)),
            ),
            if (detail != null) ...[
              const SizedBox(width: 12),
              Text(detail,
                  style: sans(12, height: 17 / 12, color: Desk.time)),
            ],
          ]),
        ),
      );

  Future<void> _open(BuildContext anchor) async {
    final choice = await showAppMenu<String>(
      anchor,
      anchor: anchor,
      minWidth: 168,
      maxWidth: onModel == null && usage == null ? 190 : 300,
      items: [
        _item('photo', 'image', 'Photo'),
        _item('file', 'file', 'File'),
        if (kCanRecord) _item('voice', 'mic', 'Voice'),
        _item('canvas', 'canvas', 'Canvas'),
        if (onModel != null || usage != null) const PopupMenuDivider(),
        if (onModel != null) _item('model', 'cpu', 'Model', model),
        if (usage != null) _item('usage', 'gauge', 'Context', usage),
      ],
    );
    switch (choice) {
      case 'photo':
        onPhoto();
      case 'file':
        onFile();
      case 'voice':
        onVoice();
      case 'canvas':
        onCanvas();
      case 'model':
        if (anchor.mounted) onModel?.call(anchor);
      case 'usage':
        onUsage?.call();
    }
  }

  @override
  Widget build(BuildContext context) => Builder(
        builder: (anchor) => ReaderIconButton('plus',
            tooltip: 'Add',
            iconSize: 19,
            onTap: () => unawaited(_open(anchor))),
      );
}
