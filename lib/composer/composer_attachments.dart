import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api.dart';
import '../chat/item_reader.dart' show messageItemTitle;
import '../chat/message_items.dart';
import '../open_threads/open_thread.dart' show newRequestKey;
import '../desktop_pick.dart';
import '../drafts.dart';
import '../media_views.dart' show pastedTextBlock;
import '../plain_error.dart';
import '../platform.dart';
import '../screens/artifacts_screen.dart' show openArtifactsList;
import '../widgets.dart';
import 'attachment_preview.dart';
import 'attachment_tile.dart';
import 'message_item_strip.dart';

typedef PickedAttachment = ({
  String name,
  String? localPath,
  Future<Uint8List> Function() readBytes,
});

class ComposerAttachment {
  final String itemId;

  /// Shows as a tile, unless the words open it. Files start attached, notes and things from Snippet
  /// start hidden; a voice note is the message itself, so it always shows.
  bool attach;

  /// A note or something already in Snippet; null for a file.
  MessageItem? item;
  String name;
  final bool isImage;
  final bool isAudio;
  final bool voiceNote;
  final String? localPath;
  String? remotePath;

  /// The service's name for the uploaded file. [remotePath] only previews it.
  String? uploadRef;
  bool uploading;

  /// How much of the upload has gone, 0 to 1.
  final progress = ValueNotifier<double>(0);
  bool failed;
  bool removed = false;

  /// Bytes kept only for attachments with no file to read again, such as a
  /// clipboard image. Disk files are reread on Retry so a deleted source is
  /// detected instead of silently sending stale bytes.
  Uint8List? bytes;
  Future<Uint8List> Function()? readBytes;
  Future<MessageUpload> Function(Uint8List bytes, String name)? uploadOverride;

  /// Text pasted into the composer, kept as a card and sent inline.
  String? pastedText;

  ComposerAttachment({
    required this.name,
    String? itemId,
    bool? attach,
    this.item,
    required this.isImage,
    required this.isAudio,
    this.voiceNote = false,
    this.localPath,
    this.remotePath,
    this.uploadRef,
    this.uploading = true,
    this.failed = false,
    this.bytes,
    this.readBytes,
    this.uploadOverride,
    this.pastedText,
  })  : itemId = itemId ?? item?.id ?? newRequestKey().substring(3),
        attach = voiceNote || (attach ?? item?.attach ?? true);

  bool get ready => item != null || remotePath != null || pastedText != null;

  void uploaded(MessageUpload file) {
    remotePath = file.path;
    uploadRef = file.ref;
    uploading = false;
    failed = false;
  }

  /// A failed file whose original source can no longer be read. Failed files
  /// held only in memory are intentionally not saved, so this state normally
  /// appears after restoring a draft whose file was deleted.
  bool get missing {
    if (!failed || pastedText != null) return false;
    final path = localPath;
    if (path == null) return bytes == null && readBytes == null;
    try {
      return !File(path).existsSync();
    } catch (_) {
      return true;
    }
  }

  bool get retryable => failed && !missing;

  /// Failed memory-only attachments cannot survive restart; everything else
  /// that is either sendable or awaiting Retry belongs in the draft.
  bool get draftable => ready || (failed && localPath != null);

  MessageItem messageItem({required bool attach}) {
    final item = this.item;
    if (item == null) {
      return uploadItem(itemId, uploadRef!, name, attach: attach);
    }
    return MessageItem(
        id: item.id,
        title: item.title,
        ref: item.ref,
        md: item.md,
        attach: attach,
        extra: item.extra);
  }

  DraftAttachment toDraft() => DraftAttachment(
        itemId: itemId,
        attach: attach,
        item: item == null ? null : messageItem(attach: attach).toJson(),
        uploadRef: uploadRef,
        name: name,
        isImage: isImage,
        isAudio: isAudio,
        voiceNote: voiceNote,
        failed: failed,
        localPath: localPath,
        remotePath: remotePath,
        pastedText: pastedText,
      );
}

const failedFileNotice = 'Upload failed. Retry or remove the file.';
const missingFileNotice = 'File not found. Remove it to send.';

/// Manages picked attachments, background uploads, previewing, and marker
/// formatting for chat composers.
class ComposerAttachmentController extends ChangeNotifier {
  ComposerAttachmentController({
    required this.client,
    required this.onToast,
    this.pickFilesOverride,
    this.takesItems = false,
  });

  /// Whether the service takes items here. Elsewhere files travel as before
  /// and the plus button offers nothing it would lose.
  final bool takesItems;

  DaemonClient client;
  final void Function(String message, {bool danger}) onToast;
  final Future<List<PickedLocalFile>> Function()? pickFilesOverride;

  final List<ComposerAttachment> items = [];
  int _generation = 0;
  bool _disposed = false;
  bool _backgroundOnly = false;
  int _reservedFileSlots = 0;

  /// The draft uploads join when their composer is closed mid-flight. The
  /// thread composer kit owns the key; setting it here keeps upload completion
  /// independent of the widget lifecycle.
  String? draftKey;

  /// Slots held by an open voice recording. The recording itself ignores this
  /// reserve when it is attached, so it can fill the slot it was holding.
  int get reservedFileSlots => _reservedFileSlots;
  set reservedFileSlots(int value) {
    _reservedFileSlots = value.clamp(0, maxMessageAttachments).toInt();
  }

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;
  bool get isUploading => items.any((a) => a.uploading);
  int get fileCount => items.where((a) => a.pastedText == null).length;

  /// Why the message cannot be sent with these files, in one line.
  String? get problem => firstMissing != null
      ? missingFileNotice
      : firstFailed != null
          ? failedFileNotice
          : null;

  List<ComposerAttachment> get failedItems => [
        for (final a in items)
          if (a.failed) a,
      ];

  ComposerAttachment? get firstFailed =>
      failedItems.isEmpty ? null : failedItems.first;

  ComposerAttachment? get firstMissing {
    for (final a in failedItems) {
      if (a.missing) return a;
    }
    return null;
  }

  /// Validate the attachment state shared by every send path and every
  /// shortcut. Uploading is checked before a recording is stopped or attached;
  /// a failure is focused rather than dropping it from the message.
  bool checkSendable({bool focusFailure = true}) {
    if (isUploading) {
      onToast('Please wait for attachments to upload');
      return false;
    }
    final failed = firstFailed;
    if (failed == null) return true;
    final missing = firstMissing;
    final target = missing ?? failed;
    onToast(missing != null
        ? 'Remove missing files before sending.'
        : 'Retry or remove failed uploads before sending.');
    if (focusFailure) focusFailedAttachment(target);
    return false;
  }

  /// Mark uploads as owned by their draft because the composer is going away.
  /// Completion after this point is appended even if it races disposal.
  void beginBackgroundUploads(String key) {
    draftKey = key;
    _backgroundOnly = true;
  }

  // A late voice upload can join an already full draft after leaving a chat.
  bool checkSendLimit() {
    if (fileCount <= maxMessageAttachments) return true;
    onToast('Keep up to $maxMessageAttachments attachments before sending.');
    return false;
  }

  static bool isImageName(String name) {
    final l = name.toLowerCase();
    return const [
      '.png',
      '.jpg',
      '.jpeg',
      '.gif',
      '.webp',
      '.bmp',
      '.heic',
      '.heif',
    ].any(l.endsWith);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void debugSeed(String name) {
    items.add(ComposerAttachment(
      name: name,
      isImage: false,
      isAudio: false,
      uploading: false,
    ));
    notifyListeners();
  }

  /// Phone: the Quiet anchored attach menu over the "+" ([anchor]). Desktop
  /// picks files directly; its own menu has the rest.
  Future<void> pickFromSheet(BuildContext context,
      {BuildContext? anchor}) async {
    if (!kMobile) {
      await pickFiles();
      return;
    }
    final choice = await showAttachMenu(context,
        anchor: anchor ?? context, items: takesItems);
    if (!context.mounted) return;
    await pickAttachChoice(context, choice);
  }

  /// Runs one row of [showAttachMenu].
  Future<void> pickAttachChoice(BuildContext context, String? choice) async {
    switch (choice) {
      case 'note':
        await writeMessageNote(context, this);
      case 'snippet':
        await pickMessageItem(context, this);
      case 'camera':
        await _pickCamera(context);
      case 'photos':
        await _pickPhotos(context);
      case 'files':
        await pickFiles();
      case 'artifacts':
        openArtifactsList(context);
    }
  }

  Future<void> _pickPhotos(BuildContext context) async {
    final photos = await guardedPick(
        context,
        () => ImagePicker()
            .pickMultiImage(imageQuality: 85, maxWidth: 2200));
    if (photos == null) return;
    await ingest([
      for (final x in photos)
        (name: x.name, localPath: x.path, readBytes: x.readAsBytes),
    ]);
  }

  Future<void> _pickCamera(BuildContext context) async {
    final x = await guardedPick(
        context,
        () => ImagePicker().pickImage(
            source: ImageSource.camera, imageQuality: 85, maxWidth: 2200));
    if (x == null) return;
    await ingest([(name: x.name, localPath: x.path, readBytes: x.readAsBytes)]);
  }

  Future<void> pickFiles({bool imagesOnly = false}) async {
    List<PickedLocalFile> files;
    try {
      files = await (pickFilesOverride?.call() ??
          pickLocalFiles(imagesOnly: imagesOnly));
    } catch (e) {
      if (!_disposed) onToast(thrownText(e), danger: true);
      return;
    }
    if (files.isEmpty) return;
    await ingest(files
        .map((f) => (
              name: f.name,
              localPath: f.path,
              readBytes: f.readAsBytes,
            ))
        .toList());
  }

  /// Only the chat recorder calls this. A file pick stays an ordinary audio
  /// attachment, even if its filename or content matches a recorded take.
  Future<void> attachRecordedTake(Uint8List bytes, String name,
          Future<MessageUpload> Function(Uint8List, String) upload) =>
      _ingest(
        [(name: name, localPath: null, readBytes: () async => bytes)],
        voiceNote: true,
        upload: upload,
      );

  /// [upload] lets a voice note reuse the upload begun when recording stopped.
  /// [voicePaths] are shared files that were recorded, not picked.
  Future<void> ingest(List<PickedAttachment> picked,
          {Set<String> voicePaths = const {},
          Future<MessageUpload> Function(Uint8List bytes, String name)?
              upload}) =>
      _ingest(picked,
          upload: upload, voiceNote: false, voicePaths: voicePaths);

  Future<void> _ingest(List<PickedAttachment> picked,
      {required bool voiceNote,
      Set<String> voicePaths = const {},
      Future<MessageUpload> Function(Uint8List bytes, String name)?
          upload}) async {
    if (_disposed) return;
    // An open recorder holds one slot for ordinary picks. The take itself is
    // exempt: when it is confirmed it fills the slot it had been holding.
    final current = fileCount + (voiceNote ? 0 : reservedFileSlots);
    // confirmTake restores the recording on failure instead of discarding it.
    if (voiceNote && fileCount >= maxMessageAttachments) {
      throw SaidError('Remove an attachment to add this recording.');
    }
    final count = attachmentSlots(current, picked.length, onToast);
    final entries = picked
        .take(count)
        .map((p) => ComposerAttachment(
              name: p.name,
              isImage: isImageName(p.name),
              isAudio: isAudioAttachmentPath(p.name),
              voiceNote: voiceNote || voicePaths.contains(p.localPath),
              localPath: p.localPath,
              readBytes: p.readBytes,
              uploadOverride: upload,
            ))
        .toList();
    if (entries.isEmpty) return;
    items.addAll(entries);
    notifyListeners();
    final generation = _generation;
    for (final a in entries) {
      // Clearing the composer cancels queued uploads. Closing it does not:
      // this async batch continues and each result joins the chat's draft.
      if (generation != _generation) return;
      if (!items.contains(a)) continue;
      await _uploadOne(a, generation: generation, voiceNote: voiceNote);
    }
  }

  bool _activeAttachment(ComposerAttachment a, int generation) =>
      !_disposed &&
      !_backgroundOnly &&
      generation == _generation &&
      items.contains(a);

  void _saveBackground(ComposerAttachment a, String? key) {
    if (key == null || !a.draftable) return;
    Drafts.instance.addAttachment(key, a.toDraft());
  }

  Future<Uint8List> _readBytes(ComposerAttachment a) {
    if (a.localPath == null && a.bytes != null) {
      return Future.value(a.bytes!);
    }
    final custom = a.readBytes;
    if (custom != null) return custom();
    final path = a.localPath;
    if (path != null) return File(path).readAsBytes();
    throw SaidError('File not found');
  }

  /// Upload one entry without moving it. Ordinary failures stay in place for
  /// Retry; a recorded take is removed and rethrown so the recorder restores
  /// it, because recordings never become failed file tiles.
  Future<void> _uploadOne(ComposerAttachment a,
      {required int generation, required bool voiceNote}) async {
    final boundDraftKey = draftKey;
    final MessageUpload file;
    try {
      if (a.removed) return;
      final bytes = await _readBytes(a);
      if (a.localPath == null) a.bytes = bytes;
      if (a.removed) return;
      final upload = a.uploadOverride;
      file = upload != null
          ? await upload(bytes, a.name)
          : await client.uploadMessageFile(bytes,
              name: a.name, onProgress: (sent) => a.progress.value = sent);
      if (takesItems && file.ref == null) {
        throw SaidError('Update Snippet on this machine to send files.');
      }
    } catch (e) {
      if (a.removed) return;
      a.uploading = false;
      if (e is SaidError && !_disposed) onToast(thrownText(e), danger: true);
      final active = _activeAttachment(a, generation);
      if (voiceNote) {
        if (active) {
          items.remove(a);
          a.removed = true;
          notifyListeners();
        }
        rethrow;
      }
      a.failed = true;
      if (!active) {
        if (_disposed || _backgroundOnly) _saveBackground(a, boundDraftKey);
        return;
      }
      notifyListeners();
      return;
    }
    if (a.removed) return;
    a.uploaded(file);
    if (!_activeAttachment(a, generation)) {
      if (_disposed || _backgroundOnly) _saveBackground(a, boundDraftKey);
      return;
    }
    notifyListeners();
  }

  /// Retry the same file in its existing position. Disk files are reread so
  /// deletion turns the tile into the unretryable missing state.
  void retry(ComposerAttachment a) {
    if (!items.contains(a) || !a.retryable || a.uploading) return;
    a.failed = false;
    a.uploading = true;
    a.progress.value = 0;
    notifyListeners();
    unawaited(
        _uploadOne(a, generation: _generation, voiceNote: a.voiceNote));
  }

  void addPasted(String text, String name) {
    items.add(ComposerAttachment(
      name: name,
      isImage: false,
      isAudio: false,
      uploading: false,
      pastedText: text,
    ));
    notifyListeners();
  }

  /// Brings back a saved draft. Finished uploads are ready; failed disk
  /// files wait for Retry and never resume by themselves.
  void restore(List<DraftAttachment> saved) {
    if (saved.isEmpty) return;
    items.addAll(saved.map((d) {
      MessageItem? item;
      try {
        if (d.item != null) item = MessageItem.fromJson(d.item);
      } on FormatException {
        // An unreadable item stays in place as one that cannot be sent.
      }
      final remote = d.remotePath;
      // The service still has a file whose copy here is gone.
      final local = d.localPath != null &&
              (remote == null || File(d.localPath!).existsSync())
          ? d.localPath
          : null;
      return ComposerAttachment(
        name: d.name,
        itemId: d.itemId,
        attach: d.attach,
        item: item,
        isImage: d.isImage,
        isAudio: d.isAudio,
        voiceNote: d.voiceNote,
        localPath: local,
        remotePath: remote,
        uploadRef: d.uploadRef,
        // A file saved before uploads had a name has to be uploaded again.
        failed: d.failed ||
            takesItems &&
                item == null &&
                d.uploadRef == null &&
                d.pastedText == null,
        readBytes: local != null
            ? () => File(local).readAsBytes()
            : remote != null
                ? () => client.downloadFile(remote)
                : null,
        pastedText: d.pastedText,
        uploading: false,
      );
    }));
    notifyListeners();
  }

  /// Puts what [sent] carried back beside anything added since, and returns
  /// its words. An item whose id is taken by now gets another.
  String takeBack(Draft sent) {
    var text = sent.text;
    var back = sent.attachments;
    for (final a in sent.attachments) {
      final id = a.itemId;
      if (id == null || !items.any((x) => x.itemId == id)) continue;
      final to = newItemId([for (final b in back) b.itemId]);
      text = relinkMessageItem(text, id, to);
      back = [for (final b in back) b.renamed(id, to)];
    }
    restore(back);
    return text;
  }

  List<DraftAttachment> readyDrafts() => [
        for (final a in items)
          if (a.draftable) a.toDraft()
      ];

  void remove(ComposerAttachment a) {
    if (!items.remove(a)) return;
    a.removed = true;
    notifyListeners();
  }

  void clear() {
    _generation++;
    for (final a in items) {
      a.removed = true;
    }
    items.clear();
    notifyListeners();
  }

  /// [body] opens an item from its words, and then it has no tile. The tile
  /// comes back by itself when those words go.
  List<MessageAttachment> outgoing([String body = '']) {
    final linked = {for (final link in messageItemLinks(body)) link.id};
    return [
      for (final a in items)
        if (a.pastedText != null)
          ...const <MessageAttachment>[]
        else if (takesItems) ...[
          if (a.item != null || a.uploadRef != null)
            MessageAttachment.of(
                a.messageItem(attach: a.attach && !linked.contains(a.itemId)),
                path: a.remotePath,
                name: a.name,
                voiceNote: a.voiceNote)
        ] else if (a.remotePath case final path?)
          MessageAttachment.local(path, name: a.name, voiceNote: a.voiceNote),
    ];
  }

  /// Whether [body] and the items can go as one message; says why not.
  /// [optional] lets nothing at all through, and [voiceNotes] is off where the
  /// service takes none.
  bool checkMessage(String body,
      {bool optional = false, bool voiceNotes = true}) {
    if (!checkSendable() || !checkSendLimit()) return false;
    if (!voiceNotes && items.any((a) => a.voiceNote)) {
      onToast('A voice note cannot go here. Remove it to send.');
      return false;
    }
    try {
      if (takesItems && !(optional && items.isEmpty)) {
        validateMessageItems(body, [for (final a in outgoing(body)) a.item!]);
      }
      return true;
    } on FormatException catch (e) {
      onToast(messageItemProblem(e));
      return false;
    }
  }

  bool get full => fileCount + reservedFileSlots >= maxMessageAttachments;

  /// Adds a note or something from Snippet.
  bool addItem(MessageItem item) {
    if (attachmentSlots(fileCount + reservedFileSlots, 1, onToast) == 0) {
      return false;
    }
    items.add(ComposerAttachment(
      name: messageItemTitle(item),
      item: item,
      isImage: false,
      isAudio: false,
      uploading: false,
    ));
    notifyListeners();
    return true;
  }

  /// Short, so the link stays readable where it is shown as written.
  String newItemId([Iterable<String?> taken = const []]) {
    final used = {for (final a in items) a.itemId, ...taken};
    var n = 1;
    while (used.contains('item$n')) {
      n++;
    }
    return 'item$n';
  }

  void changed() => notifyListeners();

  /// [text] with pasted blocks inline; files ride [outgoing], not the body.
  String bodyWith(String text) {
    final trimmed = text.trim();
    final pasted = [
      for (final a in items)
        if (a.pastedText case final p?) pastedTextBlock(p),
    ];
    if (pasted.isEmpty) return trimmed;
    final joined = pasted.join('\n\n');
    return trimmed.isEmpty ? joined : '$trimmed\n\n$joined';
  }

  /// Above the input: everything that goes with the message, in one strip.
  Widget buildBar(BuildContext context,
          {TextEditingController? input,
          void Function(String text)? onInsertText}) =>
      MessageItemStrip(
          attachments: this, input: input, onInsertText: onInsertText);

  Future<void> preview(BuildContext context, ComposerAttachment a,
      {void Function(String text)? onInsertText,
      required void Function(ComposerAttachment a) onRemove}) {
    final pairs = {
      for (final x in items.where((x) => x.item == null))
        PreviewAttachment(
          name: x.name,
          isImage: x.isImage,
          isAudio: x.isAudio,
          localPath: x.localPath,
          pastedText: x.pastedText,
          imageProvider:
              x.remotePath == null ? null : client.imageProvider(x.remotePath!),
          remotePath: x.remotePath,
        ): x,
    };
    return showAttachmentPreview(
      context,
      pairs.keys.toList(),
      pairs.values.toList().indexOf(a),
      onRemove: (p) {
        final target = pairs[p];
        if (target != null) onRemove(target);
      },
      onEditText: (p, text) {
        final t = pairs[p];
        if (t == null) return;
        if (text.trim().isEmpty) {
          remove(t);
        } else {
          t.pastedText = text;
          notifyListeners();
        }
      },
      onInsertText: onInsertText == null
          ? null
          : (p, text) {
              final t = pairs[p];
              if (t != null) remove(t);
              onInsertText(text);
            },
    );
  }
}

/// Appends [text] to [input] on a new line, caret at the end.
void appendToInput(TextEditingController input, String text) {
  final current = input.text;
  final joined = current.trim().isEmpty ? text : '$current\n$text';
  input.value = TextEditingValue(
    text: joined,
    selection: TextSelection.collapsed(offset: joined.length),
  );
}

/// Runs a system photo or camera pick. A refusal or failure says so and offers
/// the way back; null then, the draft untouched.
Future<T?> guardedPick<T>(BuildContext context, Future<T> Function() pick,
    {void Function()? retry}) async {
  try {
    return await pick();
  } on PlatformException catch (e) {
    if (!context.mounted) return null;
    final refused = e.code.contains('access_');
    toast(context,
        refused ? 'Allow access in Settings to add this.' : thrownText(e),
        danger: true,
        actionLabel: refused
            ? 'Settings'
            : retry == null
                ? null
                : 'Retry',
        onAction: refused ? openAppSettings : retry);
    return null;
  }
}

/// The phone attach menu: the Quiet anchored menu opening up from the
/// composer's "+". [items] offers a note or something from Snippet, where the
/// service takes them. [extra] adds a section (the session's voice, canvas and
/// schedule actions). Artifacts sits last where From Snippet is not offered.
Future<String?> showAttachMenu(
  BuildContext context, {
  required BuildContext anchor,
  bool items = false,
  List<AnchoredMenuItem<String>> extra = const [],
}) {
  tapHaptic();
  return showAnchoredMenu<String>(
    context,
    anchor: anchor,
    below: false,
    alignEnd: false,
    sections: [
      AnchoredMenuSection(items: [
        if (items)
          const AnchoredMenuItem(
              value: 'note',
              label: 'Write a note',
              icon: 'edit',
              chevron: true),
        const AnchoredMenuItem(
            value: 'photos', label: 'Photos', icon: 'image', chevron: true),
        const AnchoredMenuItem(
            value: 'camera', label: 'Camera', icon: 'camera', chevron: true),
        AnchoredMenuItem(
            value: 'files',
            label: items ? 'Choose files' : 'Files',
            icon: 'file',
            chevron: true),
        if (items)
          const AnchoredMenuItem(
              value: 'snippet',
              label: 'From Snippet',
              icon: 'artifacts',
              chevron: true),
      ]),
      if (extra.isNotEmpty)
        AnchoredMenuSection(items: [
          for (final e in extra)
            AnchoredMenuItem(
              value: e.value,
              label: e.label,
              icon: e.icon,
              leading: e.leading,
              detail: e.detail,
              danger: e.danger,
              enabled: e.enabled,
              chevron: true,
            ),
        ]),
      if (!items)
        const AnchoredMenuSection(items: [
          AnchoredMenuItem(
              value: 'artifacts',
              label: 'Artifacts',
              icon: 'artifacts',
              chevron: true),
        ]),
    ],
  );
}
