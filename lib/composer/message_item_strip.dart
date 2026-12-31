import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../api.dart' show DaemonClient;
import '../canvas/artifact_cards.dart';
import '../canvas/canvas_link.dart';
import '../canvas/canvas_models.dart' show CanvasSnapshot, CanvasFrame;
import '../chat/item_reader.dart';
import '../chat/message_items.dart';
import '../components.dart' show Spinner;
import '../dialog_widgets.dart' show showAppSheet;
import '../menu_widgets.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../tap_detector.dart';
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

/// Turns the selected words into a link to [id]. False when nothing usable is
/// selected, or the words are in code or another link.
bool linkSelectedWords(TextEditingController input, String id) {
  final range = input.selection, text = input.text;
  if (!range.isValid || range.isCollapsed || range.end > text.length) {
    return false;
  }
  final label = range.textInside(text);
  if (label.trim().isEmpty ||
      messageItemLinks(text)
          .any((l) => l.start < range.end && l.end > range.start)) {
    return false;
  }
  final link = '[$label](meta:$id)';
  final body = text.replaceRange(range.start, range.end, link);
  final end = range.start + link.length;
  if (!messageItemLinks(body)
      .any((l) => l.start == range.start && l.end == end)) {
    return false;
  }
  input.value = TextEditingValue(
      text: body, selection: TextSelection.collapsed(offset: end));
  return true;
}

/// What goes with the message, in one row above the words. Each file, note or
/// thing from Snippet says how it shows and can change it.
class MessageItemStrip extends StatefulWidget {
  const MessageItemStrip(
      {super.key,
      required this.attachments,
      this.input,
      this.onInsertText});
  final ComposerAttachmentController attachments;

  /// The words that can open an item. Off where the chat takes files only.
  final TextEditingController? input;
  final void Function(String text)? onInsertText;

  @override
  State<MessageItemStrip> createState() => _MessageItemStripState();
}

class _MessageItemStripState extends State<MessageItemStrip> {
  /// Waiting for the words that open this item.
  String? _linking;

  ComposerAttachmentController get _all => widget.attachments;

  String get _text => widget.input?.text ?? '';

  Set<String> get _linked =>
      {for (final link in messageItemLinks(_text)) link.id};

  bool _link(ComposerAttachment a) {
    if (!linkSelectedWords(widget.input!, a.itemId)) return false;
    setState(() => _linking = null);
    return true;
  }

  Future<void> _choose(BuildContext anchor, ComposerAttachment a) async {
    final now = _state(a, _linked);
    final pick = await showAppMenu<String>(
      anchor,
      anchor: anchor,
      alignEnd: true,
      title: a.name,
      items: [
        for (final (label, detail) in const [
          ('Attached', 'Shows with the message'),
          ('In your words', 'Opens from words you pick'),
          ('Hidden', 'Nothing shows in the message'),
        ])
          appMenuItem(
              value: label, label: label, detail: detail, selected: now == label),
      ],
    );
    if (!mounted || pick == null) return;
    setState(() => _linking = null);
    if (pick == now) return;
    if (pick == 'In your words') {
      setState(() => _linking = a.itemId);
      return;
    }
    a.attach = pick == 'Attached';
    _unlink(a);
    _all.changed();
  }

  static String _state(ComposerAttachment a, Set<String> linked) =>
      linked.contains(a.itemId)
          ? 'In your words'
          : a.attach
              ? 'Attached'
              : 'Hidden';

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
        : item.md != null
            ? writeMessageNote(context, _all, a)
            : openMessageItem(
                context,
                MessageItems(client: _all.client, meta: [item.toJson()]),
                item));
  }

  Widget _tile(ComposerAttachment a, Set<String> linked) {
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
      state: !_all.takesItems || pasted != null || a.voiceNote || a.failed
          ? null
          : _StateButton(
              name: a.name,
              state: _state(a, linked),
              onTap: (anchor) => unawaited(_choose(anchor, a))),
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

  Widget _say(String words) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: Text(words,
            style: sans(12, height: 16 / 12, color: AppColors.fg2)),
      );

  /// Picking the words for an item, or what Hidden does not mean.
  Widget? _hint(Set<String> linked) {
    final wanted = _all.items.where((a) => a.itemId == _linking).firstOrNull;
    if (wanted == null) {
      final hidden = _all.takesItems &&
          _all.items.any((a) =>
              a.pastedText == null &&
              !a.failed &&
              _state(a, linked) == 'Hidden');
      return hidden
          ? _say('Hidden is not private. Anyone in this chat can open it.')
          : null;
    }
    final range = widget.input!.selection;
    final picked = range.isValid &&
        range.end <= _text.length &&
        range.textInside(_text).trim().isNotEmpty;
    return Row(children: [
      Expanded(
        child: !picked
            ? _say('Select the words that open ${wanted.name}.')
            : Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: AppIcon('link', size: 14, color: AppColors.fg1),
                  label: Text('Open ${wanted.name} from here'),
                  onPressed: () {
                    if (!_link(wanted)) {
                      _all.onToast('Pick words outside code and other links.');
                    }
                  },
                ),
              ),
      ),
      TextButton(
          onPressed: () => setState(() => _linking = null),
          child: const Text('Cancel')),
    ]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([widget.input, _all]),
        builder: (context, _) {
          final linked = _linked;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ComposerAttachmentBar(
                  tiles: [for (final a in _all.items) _tile(a, linked)]),
              if (_hint(linked) case final hint?) hint,
            ],
          );
        },
      );
}

class _StateButton extends StatelessWidget {
  const _StateButton(
      {required this.name, required this.state, required this.onTap});
  final String name;
  final String state;
  final void Function(BuildContext anchor) onTap;

  Widget _face(Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
            child: Text(state,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(13, height: 20 / 13, color: color))),
        const SizedBox(width: 3),
        AppIcon('down', size: 11, color: color),
      ]);

  @override
  Widget build(BuildContext context) {
    final label = '$name: $state. Change how it shows';
    if (!kMobile) {
      return DeskPress(
        label: label,
        onTap: () => onTap(context),
        builder: (_, press) => Container(
          constraints: const BoxConstraints(minHeight: 28),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          foregroundDecoration: deskFocusRing(press.focus, 6),
          child: _face(press.hover ? AppColors.fg1 : AppColors.fg2),
        ),
      );
    }
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: () => onTap(context),
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, maxWidth: 140),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: _face(AppColors.fg2),
          ),
        ),
      ),
    );
  }
}

MessageItem _withNote(MessageItem item, String md, {String? title}) =>
    MessageItem(
        id: item.id,
        title: title ?? item.title,
        md: md,
        attach: item.attach,
        extra: item.extra);

/// Writes a note to go with the message, or edits [existing].
Future<void> writeMessageNote(
    BuildContext context, ComposerAttachmentController attachments,
    [ComposerAttachment? existing]) async {
  if (existing == null && attachments.full) {
    attachments.onToast('Remove an item to add a note.');
    return;
  }
  final note = await showDialog<({String title, String md})>(
    context: context,
    // A stray tap never loses what was written.
    barrierDismissible: false,
    builder: (_) => _NoteEditor(existing?.item),
  );
  if (note == null) return;
  if (existing case ComposerAttachment(:final item?)) {
    existing
      ..item = _withNote(item, note.md, title: note.title)
      ..name = messageItemTitle(existing.item!);
    attachments.changed();
    return;
  }
  attachments.addItem(MessageItem(
      id: attachments.newItemId(),
      title: note.title.isEmpty ? null : note.title,
      md: note.md));
}

class _NoteEditor extends StatefulWidget {
  const _NoteEditor(this.item);
  final MessageItem? item;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final _title = TextEditingController(text: widget.item?.title);
  late final _note = TextEditingController(text: widget.item?.md);
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final md = _note.text;
    if (md.trim().isEmpty) {
      setState(() => _error = 'Write a note first.');
    } else if (utf8.encode(md).length > maxMessageNoteBytes) {
      setState(() => _error = 'This note is too long. Keep it under 32 KB.');
    } else {
      Navigator.pop(context, (title: _title.text.trim(), md: md));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        backgroundColor: AppColors.surface1,
        insetPadding: const EdgeInsets.all(16),
        title: Text(widget.item == null ? 'Write a note' : 'Edit note',
            style: sans(16, weight: FontWeight.w500, color: AppColors.fg1)),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: _title,
                decoration:
                    const InputDecoration(labelText: 'Title, if it needs one')),
            const SizedBox(height: 12),
            TextField(
                controller: _note,
                autofocus: true,
                minLines: 5,
                maxLines: 12,
                decoration:
                    InputDecoration(labelText: 'Note', errorText: _error)),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: _save,
              child: Text(widget.item == null ? 'Add' : 'Save')),
        ],
      );
}

/// Adds something already in Snippet at the version shown now.
Future<void> pickMessageItem(
    BuildContext context, ComposerAttachmentController attachments) async {
  final item = await showAppSheet<MessageItem>(
    context,
    title: 'From Snippet',
    child: _SnippetPicker(attachments.client),
  );
  if (item == null) return;
  attachments.addItem(MessageItem(
      id: attachments.newItemId(), title: item.title, ref: item.ref));
}

class _SnippetPicker extends StatefulWidget {
  const _SnippetPicker(this.client);
  final DaemonClient client;

  @override
  State<_SnippetPicker> createState() => _SnippetPickerState();
}

class _SnippetPickerState extends State<_SnippetPicker> {
  late Future<List<ArtifactCard>> _cards = _load();

  /// A canvas is sent one screen at a time.
  ArtifactCard? _canvas;
  Future<List<CanvasFrame>>? _frames;
  String _query = '';

  Future<List<ArtifactCard>> _load() async => [
        for (final json in await widget.client.getArtifactCards())
          if (ArtifactCard.fromJson(json) case final card
              when card.rev > 0 &&
                  (card.isCanvas
                      ? card.id.isNotEmpty
                      : card.documentRef != null))
            card,
      ];

  Future<List<CanvasFrame>> _loadFrames(ArtifactCard canvas) async =>
      CanvasSnapshot.fromJson(
              await widget.client.getCanvas(canvasId: canvas.id))
          .frames;

  void _pick(String title, String ref) =>
      Navigator.pop(context, MessageItem(id: 'picked', title: title, ref: ref));

  void _choose(ArtifactCard card) {
    if (card.isCanvas) {
      setState(() {
        _canvas = card;
        _frames = _loadFrames(card);
      });
    } else {
      _pick(card.displayTitle, ArtifactRef(card.id, card.rev).format());
    }
  }

  Widget _row(String icon, String title, String detail, VoidCallback onTap) =>
      InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: kMobile ? 56 : 44),
          child: Row(children: [
            const SizedBox(width: 4),
            AppIcon(icon, size: 18, color: AppColors.fg2),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(kMobile ? 15 : 13, color: AppColors.fg1)),
                  Text(detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, color: AppColors.fg2)),
                ],
              ),
            ),
          ]),
        ),
      );

  Widget _list<T>(Future<List<T>> load, VoidCallback again, String none,
          Widget Function(T) row) =>
      FutureBuilder(
        future: load,
        builder: (context, read) {
          final words = sans(13, color: AppColors.fg2);
          if (read.connectionState != ConnectionState.done) {
            return const Padding(
                padding: EdgeInsets.all(16), child: Center(child: Spinner()));
          }
          if (read.hasError) {
            return Row(children: [
              Expanded(child: Text(thrownText(read.error!), style: words)),
              TextButton(onPressed: again, child: const Text('Retry')),
            ]);
          }
          final rows = read.requireData;
          if (rows.isEmpty) return Text(none, style: words);
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final r in rows) row(r)]);
        },
      );

  @override
  Widget build(BuildContext context) {
    if (_canvas case final canvas?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: AppIcon('back', size: 14, color: AppColors.fg1),
              label: Text(canvas.displayTitle),
              onPressed: () => setState(() => _canvas = null),
            ),
          ),
          _list<CanvasFrame>(
            _frames!,
            () => setState(() => _frames = _loadFrames(canvas)),
            'This canvas has no screens yet.',
            (f) => _row(
                'board',
                f.title.isEmpty ? f.id : f.title,
                'Version ${f.rev}',
                () => _pick(
                    f.title.isEmpty ? canvas.displayTitle : f.title,
                    formatCanvasRef(
                        canvasId: canvas.id, frameId: f.id, rev: f.rev))),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          autofocus: !kMobile,
          onChanged: (query) => setState(() => _query = query),
          decoration: const InputDecoration(hintText: 'Search'),
        ),
        const SizedBox(height: 8),
        _list<ArtifactCard>(
          _cards.then((all) => filterArtifactCards(all, query: _query)),
          () => setState(() => _cards = _load()),
          _query.isEmpty ? 'Nothing here yet.' : 'Nothing matches.',
          (c) => _row(
              c.isCanvas ? 'board' : 'artifacts',
              c.displayTitle,
              c.isCanvas ? c.kindLabel : '${c.kindLabel} · Version ${c.rev}',
              () => _choose(c)),
        ),
      ],
    );
  }
}
