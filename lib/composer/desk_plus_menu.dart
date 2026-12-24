import 'dart:async';

import 'package:flutter/material.dart';

import '../desk/reader/reader_header.dart' show ReaderIconButton;
import '../platform.dart';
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
    this.usage,
    this.onUsage,
  });

  final VoidCallback onPhoto;
  final VoidCallback onFile;
  final VoidCallback onVoice;
  final VoidCallback onCanvas;

  /// How full the context is, for a session of its own.
  final String? usage;
  final VoidCallback? onUsage;

  PopupMenuEntry<String> _item(String value, String icon, String label,
          [String? detail]) =>
      appMenuItem(value: value, icon: icon, label: label, detail: detail);

  Future<void> _open(BuildContext anchor) async {
    final choice = await showAppMenu<String>(
      anchor,
      anchor: anchor,
      minWidth: 168,
      maxWidth: usage == null ? 190 : 300,
      items: [
        _item('photo', 'image', 'Photo'),
        _item('file', 'file', 'File'),
        if (kCanRecord) _item('voice', 'mic', 'Voice'),
        _item('canvas', 'canvas', 'Canvas'),
        if (usage != null) const PopupMenuDivider(),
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
