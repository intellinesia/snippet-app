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
import 'attachment_hover_preview.dart' show attachmentMetaLine;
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

final _rows = Expando<_MessageItemSectionState>();

/// Moves focus to a file that is holding up the send.
void focusFailedItem(ComposerAttachment file) => _rows[file]?._reveal(file);

/// Files, notes and things from Snippet that go with the message, each with
/// how it shows.
class MessageItemSection extends StatefulWidget {
  const MessageItemSection(
      {super.key, required this.attachments, required this.input});
  final ComposerAttachmentController attachments;
  final TextEditingController input;

  @override
  State<MessageItemSection> createState() => _MessageItemSectionState();
}

class _MessageItemSectionState extends State<MessageItemSection> {
  /// Waiting for the words that open this item.
  String? _linking;

  ComposerAttachmentController get _all => widget.attachments;
  final _stops = <ComposerAttachment, FocusNode>{};

  FocusNode _stop(ComposerAttachment a) {
    _rows[a] = this;
    return _stops.putIfAbsent(a, FocusNode.new);
  }

  void _reveal(ComposerAttachment a) {
    final stop = _stops[a];
    if (stop == null || stop.context == null) return;
    stop.requestFocus();
    unawaited(Scrollable.ensureVisible(stop.context!));
  }

  @override
  void dispose() {
    for (final stop in _stops.values) {
      stop.dispose();
    }
    super.dispose();
  }

  Future<void> _choose(BuildContext anchor, ComposerAttachment a) async {
    final linked = _linked.contains(a.itemId);
    final pick = await showAppMenu<String>(
      anchor,
      anchor: anchor,
      alignEnd: true,
      title: a.name,
      items: [
        for (final (value, label, detail, on) in [
          (
            'hidden',
            'Hidden',
            'Nothing shows in the message',
            !a.attach && !linked
          ),
          ('words', 'In your words', 'Opens from words you pick', linked),
          ('attached', 'Attached', 'Shows with the message', a.attach),
        ])
          appMenuItem(value: value, label: label, detail: detail, selected: on),
      ],
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'hidden':
        a.attach = false;
        widget.input.text = unlinkMessageItem(widget.input.text, a.itemId);
      case 'attached':
        a.attach = !a.attach;
      case 'words':
        if (!linkSelectedWords(widget.input, a.itemId)) {
          setState(() => _linking = a.itemId);
        }
    }
    _all.changed();
  }

  Set<String> get _linked =>
      {for (final link in messageItemLinks(widget.input.text)) link.id};

  void _remove(ComposerAttachment a) {
    final text = unlinkMessageItem(widget.input.text, a.itemId);
    if (text != widget.input.text) widget.input.text = text;
    for (final other in _all.items) {
      final note = other.item;
      if (note?.md == null) continue;
      other.item = _withNote(note!, unlinkMessageItem(note.md!, a.itemId));
    }
    _all.remove(a);
  }

  Widget _row(ComposerAttachment a, Set<String> linked) {
    final item = a.item;
    final note = item?.md != null;
    final failed = a.failed;
    final state = [
      if (a.attach) 'Attached',
      if (linked.contains(a.itemId)) 'In your words',
    ];
    final shown = state.isEmpty ? 'Hidden' : state.join(', ');
    final quiet = sans(12, color: AppColors.fg2);
    void open() => note
        ? unawaited(writeMessageNote(context, _all, a))
        : item == null
            ? unawaited(_all.preview(context, a))
            : unawaited(openMessageItem(
                context,
                MessageItems(client: _all.client, meta: [item.toJson()]),
                item));
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: kMobile ? 52 : 44),
      child: Row(children: [
        Expanded(
          child: InkWell(
            focusNode: failed && !a.retryable ? _stop(a) : null,
            borderRadius: BorderRadius.circular(8),
            onTap: open,
            child: Row(children: [
              if (a.isImage && !failed && _picture(a) != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image(
                      image: ResizeImage(_picture(a)!, width: 96),
                      width: 32,
                      height: 32,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const SizedBox.square(dimension: 32)),
                )
              else
                SizedBox.square(
                  dimension: 32,
                  child: Center(
                    child: a.uploading
                        ? const Spinner(size: 14)
                        : AppIcon(
                            failed
                                ? 'warn'
                                : item == null
                                    ? 'file'
                                    : messageItemIcon(item),
                            size: 18,
                            color: AppColors.fg2),
                  ),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(kMobile ? 15 : 13, color: AppColors.fg1)),
                    Text(
                        failed
                            ? (a.missing ? 'File not found' : 'Upload failed')
                            : a.uploading
                                ? 'Uploading'
                                : item == null
                                    ? attachmentMetaLine(name: a.name)
                                    : messageItemKind(item),
                        style: failed
                            ? quiet.copyWith(color: AppColors.danger)
                            : quiet),
                  ],
                ),
              ),
            ]),
          ),
        ),
        if (a.retryable)
          TextButton(
              focusNode: _stop(a),
              onPressed: () => _all.retry(a),
              child: const Text('Retry'))
        else if (!failed)
          Builder(
            builder: (anchor) => Semantics(
              button: true,
              label: '${a.name}: $shown. Change how it shows',
              excludeSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => unawaited(_choose(anchor, a)),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      minHeight: kMobile ? 48 : 32, maxWidth: 150),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(
                          child: Text(shown,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: sans(13, color: AppColors.fg2))),
                      const SizedBox(width: 4),
                      AppIcon('down', size: 12, color: AppColors.fg3),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        IconBtn('x',
            tooltip: 'Remove ${a.name}',
            size: kMobile ? 44 : 28,
            iconSize: 14,
            onTap: () => _remove(a)),
      ]),
    );
  }

  ImageProvider? _picture(ComposerAttachment a) => switch (a) {
        ComposerAttachment(:final bytes?) => MemoryImage(bytes),
        ComposerAttachment(:final remotePath?) =>
          _all.client.imageProvider(remotePath),
        _ => null,
      };

  Widget? _hint(List<ComposerAttachment> rows, Set<String> linked) {
    final style = sans(12, height: 16 / 12, color: AppColors.fg2);
    final wanted = rows.where((a) => a.itemId == _linking).firstOrNull;
    if (wanted != null && !linked.contains(_linking)) {
      final range = widget.input.selection;
      final words = range.isValid &&
              !range.isCollapsed &&
              range.end <= widget.input.text.length
          ? range.textInside(widget.input.text).trim()
          : '';
      if (words.isEmpty) {
        return Text('Select the words that open ${wanted.name}.', style: style);
      }
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: AppIcon('link', size: 14, color: AppColors.fg1),
          label: Text('Open ${wanted.name} from here'),
          onPressed: () {
            if (linkSelectedWords(widget.input, wanted.itemId)) {
              setState(() => _linking = null);
            } else {
              _all.onToast('Pick words outside code and other links.');
            }
          },
        ),
      );
    }
    final hidden =
        rows.any((a) => !a.attach && !linked.contains(a.itemId) && !a.failed);
    if (hidden &&
        widget.input.text.trim().isEmpty &&
        !_all.items.any((a) => a.attach || a.pastedText != null)) {
      return Text('Add words or attach an item to send.', style: style);
    }
    return hidden
        ? Text('Hidden is not private. Anyone in this chat can open it.',
            style: style)
        : null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([widget.input, _all]),
        builder: (context, _) {
          final rows = [
            for (final a in _all.items)
              if (a.pastedText == null && !a.voiceNote) a,
          ];
          if (rows.isEmpty) return const SizedBox.shrink();
          final linked = _linked;
          final hint = _hint(rows, linked);
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            decoration: BoxDecoration(
              color: AppColors.surface1,
              borderRadius: BorderRadius.circular(12),
            ),
            constraints: BoxConstraints(
                maxHeight: (MediaQuery.sizeOf(context).height -
                        MediaQuery.viewInsetsOf(context).bottom) *
                    0.4),
            child: Material(
              type: MaterialType.transparency,
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('With this message',
                        style: sans(12, color: AppColors.fg2)),
                    for (final a in rows) _row(a, linked),
                    if (hint != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 4, right: 8),
                          child: hint),
                  ],
                ),
              ),
            ),
          );
        },
      );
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

/// The section and its plus button, for a form with no composer around it.
/// Adding never submits the form.
class MessageItemAdd extends StatelessWidget {
  const MessageItemAdd(
      {super.key,
      required this.attachments,
      required this.input,
      this.busy = false});
  final ComposerAttachmentController attachments;
  final TextEditingController input;
  final bool busy;

  Future<void> _open(BuildContext anchor) async {
    if (kMobile) {
      await attachments.pickFromSheet(anchor, anchor: anchor);
      return;
    }
    final choice = await showAppMenu<String>(anchor, anchor: anchor, items: [
      appMenuItem(value: 'note', label: 'Write a note', icon: 'edit'),
      appMenuItem(value: 'files', label: 'Choose files', icon: 'filetext'),
      appMenuItem(value: 'snippet', label: 'From Snippet', icon: 'artifacts'),
    ]);
    if (anchor.mounted) await attachments.pickAttachChoice(anchor, choice);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: busy,
        child: ListenableBuilder(
          listenable: attachments,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (attachments.isNotEmpty)
                attachments.buildBar(context, input: input),
              Builder(
                builder: (anchor) => IconBtn('plus',
                    tooltip: 'Add to this message',
                    size: kMobile ? 48 : 28,
                    iconSize: 16,
                    onTap: busy ? null : () => unawaited(_open(anchor))),
              ),
            ],
          ),
        ),
      );
}
