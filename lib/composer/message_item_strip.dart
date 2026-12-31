import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/item_reader.dart';
import '../chat/message_items.dart';
import '../theme.dart';
import 'attachment_tile.dart';
import 'composer_attachments.dart';

/// A message box that shows an item link as its words with a dotted line.
/// Editing into the hidden part of a link turns it back into plain words.
class MessageItemInput extends TextEditingController {
  MessageItemInput({super.text});

  @override
  set value(TextEditingValue next) {
    super.value = next.text == value.text ? next : _keepLinks(value.text, next);
  }

  static TextEditingValue _keepLinks(String old, TextEditingValue next) {
    final links = messageItemLinks(old);
    if (links.isEmpty) return next;
    final text = next.text;
    var from = 0;
    while (from < old.length && from < text.length && old[from] == text[from]) {
      from++;
    }
    var tail = 0;
    while (tail < old.length - from &&
        tail < text.length - from &&
        old[old.length - 1 - tail] == text[text.length - 1 - tail]) {
      tail++;
    }
    final to = old.length - tail;
    final moved = text.length - old.length;
    // What is left of each broken link's brackets and address, last first.
    final leftover = <(int, int)>[];
    for (final link in links.reversed) {
      final words = link.start + 1, address = words + link.label.length;
      final gone = from <= link.start && to >= link.end;
      final broken = (from < words && to > link.start) ||
          (from < link.end && to > address);
      if (gone || !broken) continue;
      for (final (start, end) in [(address, link.end), (link.start, words)]) {
        if (start < from) leftover.add((start, end < from ? end : from));
        if (end > to) {
          leftover.add(((start > to ? start : to) + moved, end + moved));
        }
      }
    }
    if (leftover.isEmpty) return next;
    var out = text;
    var caret = next.selection.extentOffset;
    leftover.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (start, end) in leftover) {
      out = out.replaceRange(start, end, '');
      if (caret > start) caret -= (caret < end ? caret : end) - start;
    }
    return TextEditingValue(
        text: out,
        selection: TextSelection.collapsed(offset: caret.clamp(0, out.length)));
  }

  @override
  TextSpan buildTextSpan(
      {required BuildContext context,
      TextStyle? style,
      required bool withComposing}) {
    final links = messageItemLinks(text);
    if (links.isEmpty) {
      return super.buildTextSpan(
          context: context, style: style, withComposing: withComposing);
    }
    // Kept in the text so every offset still matches, too small to see.
    const hidden =
        TextStyle(fontSize: 0.01, letterSpacing: 0, color: Colors.transparent);
    final marked = TextStyle(
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.dotted,
      decorationColor: AppColors.fg2,
    );
    final spans = <TextSpan>[];
    var at = 0;
    for (final link in links) {
      final words = link.start + 1, address = words + link.label.length;
      spans
        ..add(TextSpan(text: text.substring(at, link.start)))
        ..add(TextSpan(text: text.substring(link.start, words), style: hidden))
        ..add(TextSpan(text: link.label, style: marked))
        ..add(TextSpan(text: text.substring(address, link.end), style: hidden));
      at = link.end;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}

/// The attachments above the words, each with only its preview and remove.
class MessageItemStrip extends StatefulWidget {
  const MessageItemStrip(
      {super.key,
      required this.attachments,
      this.input,
      this.onInsertText});
  final ComposerAttachmentController attachments;

  /// The words, which lose their link when what they open is removed.
  final TextEditingController? input;
  final void Function(String text)? onInsertText;

  @override
  State<MessageItemStrip> createState() => _MessageItemStripState();
}

class _MessageItemStripState extends State<MessageItemStrip> {
  ComposerAttachmentController get _all => widget.attachments;

  String get _text => widget.input?.text ?? '';

  void _unlink(ComposerAttachment a) {
    final text = unlinkMessageItem(_text, a.itemId);
    if (text != _text) widget.input?.text = text;
  }

  void _remove(ComposerAttachment a) {
    _unlink(a);
    for (final other in _all.items) {
      final note = other.item;
      if (note?.md == null) continue;
      other.item = _withNote(note!, unlinkMessageItem(note.md!, a.itemId));
    }
    _all.remove(a);
  }

  void _open(ComposerAttachment a) {
    final item = a.item;
    unawaited(item == null
        ? _all.preview(context, a,
            onInsertText: widget.onInsertText, onRemove: _remove)
        : openMessageItem(context,
            MessageItems(client: _all.client, meta: [item.toJson()]), item));
  }

  Widget _tile(ComposerAttachment a) {
    final item = a.item, pasted = a.pastedText, remote = a.remotePath;
    final insert = widget.onInsertText;
    return ComposerAttachmentTile(
      name: a.name,
      isImage: a.isImage,
      isAudio: a.isAudio,
      uploading: a.uploading,
      progress: a.progress,
      missing: a.missing,
      voiceNote: a.voiceNote,
      remotePath: remote,
      client: _all.client,
      bytes: a.bytes,
      attachmentId: a,
      localPath: a.localPath,
      pastedText: pasted,
      imageProvider: remote == null ? null : _all.client.imageProvider(remote),
      icon: item == null ? null : messageItemIcon(item),
      detail: item == null ? null : messageItemKind(item),
      body: pasted == null ? null : PastedAttachmentBody(text: pasted),
      onOpen: () => _open(a),
      onRemove: () => _remove(a),
      onRetry: a.retryable ? () => _all.retry(a) : null,
      onPutBack: pasted == null || insert == null
          ? null
          : () {
              _all.remove(a);
              insert(pasted);
            },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _all,
        builder: (context, _) => ComposerAttachmentBar(
            tiles: [for (final a in _all.items) _tile(a)]),
      );
}

MessageItem _withNote(MessageItem item, String md) =>
    MessageItem(
        id: item.id,
        title: item.title,
        md: md,
        attach: item.attach,
        extra: item.extra);
