import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../desktop_pick.dart';
import '../drafts.dart';
import '../media_views.dart' show pastedTextBlock;
import '../screens/artifacts_screen.dart' show openArtifactsList;
import '../platform.dart';
import '../widgets.dart';
import 'attachment_preview.dart';
import 'attachment_tile.dart';

typedef PickedAttachment = ({
  String name,
  String? localPath,
  Future<Uint8List> Function() readBytes,
});

class ComposerAttachment {
  final String name;
  final bool isImage;
  final bool isAudio;
  final bool voiceNote;
  final String? localPath;
  String? remotePath;
  bool uploading;

  /// Text pasted into the composer, kept as a card and sent inline.
  String? pastedText;

  ComposerAttachment({
    required this.name,
    required this.isImage,
    required this.isAudio,
    this.voiceNote = false,
    this.localPath,
    this.remotePath,
    this.uploading = true,
    this.pastedText,
  });

  bool get ready => remotePath != null || pastedText != null;

  DraftAttachment toDraft() => DraftAttachment(
        name: name,
        isImage: isImage,
        isAudio: isAudio,
        voiceNote: voiceNote,
        localPath: localPath,
        remotePath: remotePath,
        pastedText: pastedText,
      );
}

/// Manages picked attachments, background uploads, previewing, and marker
/// formatting for chat composers.
class ComposerAttachmentController extends ChangeNotifier {
  ComposerAttachmentController({
    required this.client,
    required this.onToast,
    this.pickFilesOverride,
  });

  final DaemonClient client;
  final void Function(String message, {bool danger}) onToast;
  final Future<List<PickedLocalFile>> Function()? pickFilesOverride;

  final List<ComposerAttachment> items = [];
  int _generation = 0;
  bool _disposed = false;

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;
  bool get isUploading => items.any((a) => a.uploading);
  int get fileCount => items.where((a) => a.pastedText == null).length;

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

  /// Phone: the Quiet anchored attach menu over the "+" ([anchor]); the
  /// Artifacts list is one row in it. Desktop picks files directly.
  Future<void> pickFromSheet(BuildContext context,
      {BuildContext? anchor}) async {
    if (!kMobile) {
      await pickFiles();
      return;
    }
    final choice = await showAttachMenu(context, anchor: anchor ?? context);
    if (choice == 'camera') {
      await _pickCamera();
    } else if (choice == 'photos') {
      await _pickPhotos();
    } else if (choice == 'files') {
      await pickFiles();
    } else if (choice == 'artifacts' && context.mounted) {
      openArtifactsList(context);
    }
  }

  Future<void> _pickPhotos() async {
    final photos = await ImagePicker()
        .pickMultiImage(imageQuality: 85, maxWidth: 2200);
    await ingest([
      for (final x in photos)
        (name: x.name, localPath: x.path, readBytes: x.readAsBytes),
    ]);
  }

  Future<void> _pickCamera() async {
    final x = await ImagePicker().pickImage(
        source: ImageSource.camera, imageQuality: 85, maxWidth: 2200);
    if (x == null) return;
    await ingest([(name: x.name, localPath: x.path, readBytes: x.readAsBytes)]);
  }

  Future<void> pickFiles() async {
    List<PickedLocalFile> files;
    try {
      files = await (pickFilesOverride?.call() ?? pickLocalFiles());
    } catch (e) {
      if (!_disposed) onToast('$e', danger: true);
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
      Future<String> Function(Uint8List, String) upload) => _ingest(
        [(name: name, localPath: null, readBytes: () async => bytes)],
        voiceNote: true,
        upload: upload,
      );

  /// [upload] lets a voice note reuse the upload begun when recording stopped.
  Future<void> ingest(List<PickedAttachment> picked,
      {Future<String> Function(Uint8List bytes, String name)? upload}) =>
      _ingest(picked, upload: upload, voiceNote: false);

  Future<void> _ingest(List<PickedAttachment> picked,
      {required bool voiceNote,
      Future<String> Function(Uint8List bytes, String name)? upload}) async {
    if (_disposed) return;
    final current = fileCount;
    // confirmTake restores the recording on failure instead of discarding it.
    if (voiceNote && current >= maxMessageAttachments) {
      throw StateError('Remove an attachment to add this recording.');
    }
    final count = attachmentSlots(current, picked.length, onToast);
    final entries = picked
        .take(count)
        .map((p) => ComposerAttachment(
              name: p.name,
              isImage: isImageName(p.name),
              isAudio: isAudioAttachmentPath(p.name),
              voiceNote: voiceNote,
              localPath: p.localPath,
            ))
        .toList();
    if (entries.isEmpty) return;
    items.addAll(entries);
    notifyListeners();
    final generation = _generation;
    for (var i = 0; i < entries.length; i++) {
      if (_disposed || generation != _generation) return;
      final p = picked[i];
      final a = entries[i];
      if (!items.contains(a)) continue;
      try {
        final bytes = await p.readBytes();
        if (_disposed || generation != _generation) return;
        if (!items.contains(a)) continue;
        final path = upload != null
            ? await upload(bytes, p.name)
            : await client.uploadFile(bytes, name: p.name);
        if (_disposed || generation != _generation) return;
        a.remotePath = path;
        a.uploading = false;
        notifyListeners();
      } catch (_) {
        if (_disposed || generation != _generation) return;
        if (!items.remove(a)) continue;
        notifyListeners();
        if (voiceNote) rethrow;
        onToast('Upload failed: ${p.name}', danger: true);
      }
    }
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

  /// Brings back a saved draft's attachments; they are uploaded already.
  void restore(List<DraftAttachment> saved) {
    if (saved.isEmpty) return;
    items.addAll(saved.map((d) => ComposerAttachment(
          name: d.name,
          isImage: d.isImage,
          isAudio: d.isAudio,
          voiceNote: d.voiceNote,
          localPath: d.localPath,
          remotePath: d.remotePath,
          pastedText: d.pastedText,
          uploading: false,
        )));
    notifyListeners();
  }

  List<DraftAttachment> readyDrafts() => [
        for (final a in items)
          if (a.ready) a.toDraft()
      ];

  void remove(ComposerAttachment a) {
    items.remove(a);
    notifyListeners();
  }

  void clear() {
    _generation++;
    items.clear();
    notifyListeners();
  }

  List<MessageAttachment> outgoing() => [
        for (final a in items)
          if (a.pastedText == null && a.remotePath != null)
            MessageAttachment.local(a.remotePath!, name: a.name, voiceNote: a.voiceNote),
      ];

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

  Widget buildBar(BuildContext context,
          {void Function(String text)? onInsertText}) =>
      ComposerAttachmentBar(tiles: [
        for (final a in items)
          ComposerAttachmentTile(
            name: a.name,
            isImage: a.isImage,
            isAudio: a.isAudio,
            uploading: a.uploading,
            localPath: a.localPath,
            pastedText: a.pastedText,
            imageProvider: a.remotePath == null
                ? null
                : client.imageProvider(a.remotePath!),
            body: a.pastedText == null
                ? null
                : PastedAttachmentBody(text: a.pastedText!),
            onOpen: () => preview(context, a, onInsertText: onInsertText),
            onRemove: () => remove(a),
          ),
      ]);

  Future<void> preview(BuildContext context, ComposerAttachment a,
      {void Function(String text)? onInsertText}) {
    final pairs = {
      for (final x in items)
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
        if (target != null) remove(target);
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

/// The phone attach menu: the Quiet anchored menu opening up from the
/// composer's "+". [extra] adds a section (the session's voice, canvas and
/// schedule actions); Artifacts sits last as its own row.
Future<String?> showAttachMenu(
  BuildContext context, {
  required BuildContext anchor,
  List<AnchoredMenuItem<String>> extra = const [],
}) {
  tapHaptic();
  return showAnchoredMenu<String>(
    context,
    anchor: anchor,
    below: false,
    alignEnd: false,
    sections: [
      const AnchoredMenuSection(items: [
        AnchoredMenuItem(
            value: 'photos', label: 'Photos', icon: 'image', chevron: true),
        AnchoredMenuItem(
            value: 'camera', label: 'Camera', icon: 'camera', chevron: true),
        AnchoredMenuItem(
            value: 'files', label: 'Files', icon: 'file', chevron: true),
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
