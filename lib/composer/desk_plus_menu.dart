import 'dart:async';

import 'package:flutter/material.dart';

import 'composer_attachments.dart' show ComposerAttachmentController;
import 'composer_card.dart' show ComposerIconButton;
import '../desk/desk_seam.dart';
import '../desk/reader/reader_header.dart' show ReaderPressable;
import '../menu_widgets.dart';
import '../platform.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';

/// The + at the left of the desktop composer: a bare mark, lit on hover.
class DeskRoundPlus extends StatelessWidget {
  const DeskRoundPlus({super.key, required this.onTap, this.tooltip = 'Add'});
  final VoidCallback? onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final size = scaledChrome(context, 30);
    return ReaderPressable(
      tooltip: tooltip,
      onTap: onTap,
      radius: size / 2,
      hoverFill: AppColors.fg1.withValues(alpha: 0.09),
      child: SizedBox.square(
        dimension: size,
        child: Center(
            child: AppIcon('plus',
                size: 17,
                color: onTap == null ? AppColors.fg3 : AppColors.fg1)),
      ),
    );
  }
}

/// The desktop composer's + menu: what can go with the message, then what
/// else starts from here. Each chat offers the rows that make sense for it.
class DeskComposerPlusButton extends StatelessWidget {
  const DeskComposerPlusButton({
    super.key,
    required this.onFile,
    this.items,
    this.onPhoto,
    this.onCanvas,
    this.onCommands,
    this.usage,
    this.onUsage,
    this.enabled = true,
    this.newSession = true,
  });

  /// What goes with the message. Off in a new session, which starts with
  /// files only.
  final ComposerAttachmentController? items;

  /// Offers New session; off where the page already starts one.
  final bool newSession;

  final VoidCallback onFile;
  final VoidCallback? onPhoto;
  final VoidCallback? onCanvas;

  /// Opens the "/" menu of commands and skills, where the chat has one.
  final VoidCallback? onCommands;

  /// How full the context is, for a session of its own.
  final String? usage;
  final VoidCallback? onUsage;
  final bool enabled;

  static String get _cmd => kMacOS ? '\u2318' : 'Ctrl+';

  PopupMenuEntry<String> _item(String value, String icon, String label,
          [String? shortcut]) =>
      appMenuItem(value: value, icon: icon, label: label, detail: shortcut);

  Future<void> _open(BuildContext anchor) async {
    final newSession = this.newSession ? DeskSeam.instance.newSession : null;
    final choice = await showAppMenu<String>(
      anchor,
      anchor: anchor,
      items: [
        if (items != null) _item('note', 'edit', 'Write a note'),
        if (onPhoto != null) _item('photo', 'image', 'Photos'),
        _item('file', 'filetext', 'Choose files', '${_cmd}U'),
        if (items != null) _item('snippet', 'artifacts', 'From Snippet'),
        if (onCanvas != null) ...[
          const PopupMenuDivider(),
          _item('canvas', 'board', 'New canvas'),
        ],
        if (newSession != null || onCommands != null) const PopupMenuDivider(),
        if (newSession != null)
          _item('session', 'sessions', 'New session', '${_cmd}N'),
        if (onCommands != null) _item('commands', 'sparkles', 'Skills and commands', '/'),
        if (usage != null && onUsage != null) ...[
          const PopupMenuDivider(),
          _item('usage', 'usage', 'Context used', usage),
        ],
      ],
    );
    switch (choice) {
      case 'note' || 'snippet':
        if (anchor.mounted) await items?.pickAttachChoice(anchor, choice);
      case 'photo':
        onPhoto?.call();
      case 'file':
        onFile();
      case 'canvas':
        onCanvas?.call();
      case 'session':
        newSession?.call();
      case 'commands':
        onCommands?.call();
      case 'usage':
        onUsage?.call();
    }
  }

  @override
  Widget build(BuildContext context) => Builder(
        builder: (anchor) => DeskRoundPlus(
            onTap: enabled ? () => unawaited(_open(anchor)) : null),
      );
}

/// The + beside a note that goes with something else, such as a hand-off.
class ItemsPlusButton extends StatelessWidget {
  const ItemsPlusButton(this.items, {super.key});
  final ComposerAttachmentController items;

  @override
  Widget build(BuildContext context) => kMobile
      ? Builder(
          builder: (anchor) => ComposerIconButton('plus',
              tooltip: 'Attach',
              onTap: () =>
                  unawaited(items.pickFromSheet(context, anchor: anchor))))
      : DeskComposerPlusButton(
          items: items,
          newSession: false,
          onPhoto: () => unawaited(items.pickFiles(imagesOnly: true)),
          onFile: () => unawaited(items.pickFiles()),
        );
}
