import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../api.dart' show DaemonClient;
import '../canvas/artifact_cards.dart';
import '../canvas/canvas_link.dart';
import '../canvas/canvas_models.dart' show CanvasSnapshot, CanvasFrame;
import '../chat/item_reader.dart';
import '../chat/message_items.dart';
import '../components.dart' show BoneSweep, Skeleton;
import '../dialog_widgets.dart' show AppField, showAppSheet;
import '../app_dialog.dart'
    show AppDialogButton, AppDialogButtons, AppDialogCard;
import '../desk/desk_search_field.dart';
import '../mobile_kit/search.dart' show MkSearchInput;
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

  /// The words that can open an item.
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
          ('Hidden', 'Not shown, but anyone here can open it'),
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
    final fixed = pasted != null || a.voiceNote || a.failed;
    final state = _state(a, linked);
    // Attached is what anyone expects, so a phone says nothing under it and
    // the type in the tile's corner opens the menu.
    final quiet = kMobile && state == 'Attached';
    void choose(BuildContext anchor) => unawaited(_choose(anchor, a));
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
      state: fixed || quiet
          ? null
          : _StateButton(name: a.name, state: state, onTap: choose),
      onType: fixed || !quiet || a.uploading ? null : choose,
      typeLabel: _StateButton.spoken(a.name, state),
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

  /// Picking the words for an item.
  Widget? _hint() {
    final wanted = _all.items.where((a) => a.itemId == _linking).firstOrNull;
    if (wanted == null) return null;
    final range = widget.input!.selection;
    final picked = range.isValid &&
        range.end <= _text.length &&
        range.textInside(_text).trim().isNotEmpty;
    return Row(children: [
      Expanded(
          child: _say(picked
              ? 'These words will open ${wanted.name}.'
              : 'Select the words that open ${wanted.name}.')),
      Btn('Cancel',
          small: true,
          variant: BtnVariant.ghost,
          onTap: () => setState(() => _linking = null)),
      if (picked) ...[
        const SizedBox(width: 8),
        Btn('Link', small: true, variant: BtnVariant.secondary, onTap: () {
          if (!_link(wanted)) {
            _all.onToast('Pick words outside code and other links.');
          }
        }),
      ],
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
              if (_hint() case final hint?) hint,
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

  static String spoken(String name, String state) =>
      '$name: $state. Change how it shows';

  // An attached item needs no word, only the arrow. Under an 84 tile on a
  // phone there is room for two short words.
  Widget _face(Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
        if (state != 'Attached') ...[
          Flexible(
              child: Text(
                  kMobile && state == 'In your words' ? 'In words' : state,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(kMobile ? 12 : 13,
                      height: kMobile ? 16 / 12 : 20 / 13, color: color))),
          const SizedBox(width: 3),
        ],
        AppIcon('down', size: 11, color: color),
      ]);

  @override
  Widget build(BuildContext context) {
    final label = spoken(name, state);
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
        child: SizedBox(
          height: 40,
          // Like the tile it sits under, it never outgrows its place.
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Center(child: _face(AppColors.fg2)),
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
      title: note.title,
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
  final _noteFocus = FocusNode();
  String? _error;

  @override
  void dispose() {
    _noteFocus.dispose();
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  void _refuse(String why) {
    setState(() => _error = why);
    _noteFocus.requestFocus();
  }

  void _save() {
    final md = _note.text;
    if (md.trim().isEmpty) {
      _refuse('Write a note first.');
    } else if (utf8.encode(md).length > maxMessageNoteBytes) {
      _refuse('This note is too long. Keep it under 32 KB.');
    } else {
      final title = _title.text.trim();
      Navigator.pop(
          context, (title: title.isEmpty ? noteTitle(md) : title, md: md));
    }
  }

  @override
  Widget build(BuildContext context) {
    final heading = widget.item == null ? 'Write a note' : 'Edit note';
    final confirm = widget.item == null ? 'Add' : 'Save';
    void cancel() => Navigator.pop(context);
    final fields = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppField(
            label: 'Title',
            hint: 'Optional',
            controller: _title,
            maxLength: 200),
        const SizedBox(height: 12),
        AppField(
            label: 'Note',
            controller: _note,
            focusNode: _noteFocus,
            autofocus: true,
            minLines: 5,
            maxLines: 12,
            keyboardType: TextInputType.multiline,
            error: _error),
      ],
    );
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      constraints: const BoxConstraints(maxWidth: 460),
      child: kMobile
          ? AppDialogCard(
              title: heading,
              middle: fields,
              buttons: AppDialogButtons(
                  cancel: AppDialogButton('Cancel', onTap: cancel),
                  confirm:
                      AppDialogButton(confirm, primary: true, onTap: _save)),
            )
          : Material(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(heading,
                        style: sans(14,
                            weight: FontWeight.w500, color: AppColors.fg1)),
                    const SizedBox(height: 14),
                    fields,
                    const SizedBox(height: 14),
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Btn('Cancel',
                          small: true,
                          variant: BtnVariant.ghost,
                          onTap: cancel),
                      const SizedBox(width: 8),
                      Btn(confirm, small: true, onTap: _save),
                    ]),
                  ],
                ),
              ),
            ),
    );
  }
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
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    if (!kMobile) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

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

  Widget _row(String icon, String title, String detail, VoidCallback onTap) {
    Widget face(Color? fill) => Container(
          constraints: BoxConstraints(minHeight: kMobile ? 56 : 44),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
              color: fill, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            AppIcon(icon, size: kMobile ? 18 : 16, color: AppColors.fg2),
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
        );
    if (!kMobile) {
      return DeskPress(
        label: '$title, $detail',
        onTap: onTap,
        builder: (_, press) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: deskFocusRing(press.focus, 8) ?? const BoxDecoration(),
          child: face(
              press.hover ? AppColors.fg1.withValues(alpha: 0.06) : null),
        ),
      );
    }
    return Semantics(
      button: true,
      child: TapDetector(
          behavior: HitTestBehavior.opaque, onTap: onTap, child: face(null)),
    );
  }

  /// [none] stands in for an empty list and [failed] names what did not load.
  Widget _list<T>(Future<List<T>> load, VoidCallback again, String none,
          String failed, Widget Function(T) row,
          {bool Function(T)? where}) =>
      FutureBuilder(
        future: load,
        builder: (context, read) {
          Widget note(String words) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Text(words,
                    style: sans(kMobile ? 15 : 13,
                        height: 1.4, color: AppColors.fg2)),
              );
          if (read.connectionState != ConnectionState.done) {
            return const _PickerBones();
          }
          if (read.hasError) {
            final plain = plainError(thrownText(read.error!));
            return Row(children: [
              Expanded(
                  child: note(plain == null
                      ? '$failed Try again.'
                      : '${plain.what}. ${plain.next}')),
              Btn('Retry',
                  small: true, variant: BtnVariant.secondary, onTap: again),
            ]);
          }
          final all = read.requireData;
          if (all.isEmpty) return note(none);
          final rows = where == null ? all : all.where(where).toList();
          if (rows.isEmpty) return note('No results for “${_query.trim()}”');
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
            child: Btn(canvas.displayTitle,
                small: true,
                variant: BtnVariant.ghost,
                icon: 'chevron-left',
                onTap: () => setState(() => _canvas = null)),
          ),
          _list<CanvasFrame>(
            _frames!,
            () => setState(() {
                  _frames = _loadFrames(canvas);
                }),
            'This canvas has no screens yet.',
            "The canvas didn't load.",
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
        if (kMobile)
          MkSearchInput(
              controller: _search,
              hint: 'Search Snippet',
              onChanged: (query) => setState(() => _query = query))
        else
          DeskSearchField(
              hint: 'Search Snippet',
              text: _query,
              focusNode: _searchFocus,
              onChanged: (query) => setState(() => _query = query)),
        const SizedBox(height: 8),
        _list<ArtifactCard>(
          _cards,
          () => setState(() {
                _cards = _load();
              }),
          'No artifacts or canvases yet.',
          "Your artifacts didn't load.",
          (c) => _row(
              c.isCanvas ? 'board' : 'artifacts',
              c.displayTitle,
              c.isCanvas ? c.kindLabel : '${c.kindLabel} · Version ${c.rev}',
              () => _choose(c)),
          where: (c) => filterArtifactCards([c], query: _query).isNotEmpty,
        ),
      ],
    );
  }
}

/// Rows the shape of the picker's own while they load.
class _PickerBones extends StatelessWidget {
  const _PickerBones();

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading',
        container: true,
        child: BoneSweep(
          child: Column(children: [
            for (final width in const [180.0, 140.0, 160.0])
              SizedBox(
                height: kMobile ? 56 : 44,
                child: Row(children: [
                  const SizedBox(width: 8),
                  Skeleton(
                      width: 18,
                      height: 18,
                      radius: 5,
                      color: AppColors.surface3),
                  const SizedBox(width: 12),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Skeleton(
                          width: width,
                          height: 9,
                          radius: 4,
                          color: AppColors.surface3),
                      const SizedBox(height: 7),
                      Skeleton(
                          width: width * .5,
                          height: 7,
                          radius: 3,
                          color: AppColors.surface3),
                    ],
                  ),
                ]),
              ),
          ]),
        ),
      );
}
