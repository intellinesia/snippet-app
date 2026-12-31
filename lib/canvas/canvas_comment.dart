import 'package:flutter/material.dart';

import '../api.dart' show DaemonClient;
import '../chat/message_body.dart' show ChatMessageBody;
import '../chat/message_items.dart' show storedMessageItems;
import '../composer/composer_attachments.dart'
    show ComposerAttachmentController;
import '../composer/desk_plus_menu.dart' show ItemsPlusButton;
import 'canvas_models.dart';

/// Words and items written on a card. They outlive it, so closing never loses
/// them.
class CanvasDraft {
  CanvasDraft({this.items});

  /// Null where nothing can be attached.
  final ComposerAttachmentController? items;
  String text = '';

  /// Set once the Comment or Question switch was used.
  bool? asks;
  int? choice;

  /// Whether there is something to send with [words].
  bool holds(String words) =>
      words.trim().isNotEmpty || (items?.isNotEmpty ?? false);

  /// Whether [words] can go with the items; says why not.
  bool check(String words) =>
      items?.checkMessage(words, optional: true, voiceNotes: false) ?? true;
}

/// A comment's words, with its items to open.
class CanvasCommentBody extends StatelessWidget {
  const CanvasCommentBody(this.comment,
      {super.key, required this.client, this.style});
  final CanvasComment comment;
  final DaemonClient? client;

  /// Words with no items to open.
  final TextStyle? style;

  static bool drawsItems(CanvasComment comment, DaemonClient? client) =>
      client != null && storedMessageItems(comment.meta).isNotEmpty;

  @override
  Widget build(BuildContext context) => drawsItems(comment, client)
      ? ChatMessageBody(
          client: client!,
          body: comment.text,
          mine: false,
          meta: comment.meta,
          eventId: comment.messageId)
      : Text(comment.words, style: style);
}

/// A comment [field] with the strip of what goes along over it, and a + at its
/// side unless [plus] is off.
class CanvasItemsField extends StatelessWidget {
  const CanvasItemsField(
      {super.key,
      required this.draft,
      required this.input,
      required this.field,
      this.plus = true});
  final CanvasDraft? draft;
  final TextEditingController input;
  final Widget field;
  final bool plus;

  @override
  Widget build(BuildContext context) {
    final items = draft?.items;
    if (items == null) return field;
    return ListenableBuilder(
      listenable: items,
      child: field,
      builder: (context, field) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: items.buildBar(context, input: input)),
          if (plus)
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              ItemsPlusButton(items),
              const SizedBox(width: 6),
              Expanded(child: field!),
            ])
          else
            field!,
        ],
      ),
    );
  }
}
