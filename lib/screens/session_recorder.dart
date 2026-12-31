part of 'session.dart';

extension _SessionScreenRecorderExt on _SessionScreenState {
  /// Phone: the Quiet anchored attach menu over the "+"; Artifacts is a row
  /// in it, not the page.
  Future<void> _onAttachTap({BuildContext? anchor}) async {
    if (!kMobile) {
      _pickFiles();
      return;
    }
    final pick =
        await showAttachMenu(context,
        anchor: anchor ?? context, items: true, extra: const [
      AnchoredMenuItem(value: 'voice', label: 'Voice', icon: 'audio-lines'),
      AnchoredMenuItem(value: 'canvas', label: 'Canvas', icon: 'columns-3'),
      AnchoredMenuItem(value: 'schedule', label: 'Schedule', icon: 'clock'),
    ]);
    if (!mounted) return;
    switch (pick) {
      case 'note' || 'snippet':
        await _attachments.pickAttachChoice(context, pick);
      case 'photos':
        await _pickPhotos();
      case 'camera':
        await _pickCamera();
      case 'files':
        await _pickFiles();
      case 'voice':
        _voice.start();
      case 'canvas':
        await _newCanvasFromComposer();
      case 'schedule':
        _openWakes();
      case 'artifacts':
        openArtifactsList(context);
    }
  }

  /// The board's "+" grid, shared by the Lead sheet and the session tray.
  /// Large text stacks each tile's icon above its label, like the New sheet,
  /// so no action name is cut short.
  Widget _plusTiles(void Function(VoidCallback) run) {
    const entries = [
      ('image', 'Photos'),
      ('camera', 'Camera'),
      ('file', 'Files'),
      ('audio-lines', 'Voice'),
      ('columns-3', 'Canvas'),
      ('clock', 'Schedule'),
    ];
    VoidCallback pick(int i) => switch (i) {
          0 => () => run(_pickPhotos),
          1 => () => run(_pickCamera),
          2 => () => run(_pickFiles),
          3 => () => run(() => _voice.start()),
          4 => () => run(_newCanvasFromComposer),
          _ => () => run(_openWakes),
        };
    return LayoutBuilder(builder: (context, c) {
      final tileW = (c.maxWidth - 8) / 2;
      final scaler = MediaQuery.textScalerOf(context);
      double widest(String l) => (TextPainter(
            text: TextSpan(text: l, style: MkSheetTile.labelStyle),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout())
              .width;
      final stacked =
          entries.any((e) => widest(e.$2) > tileW - MkSheetTile.inlineChrome);
      return MkTileGrid(tiles: [
        for (var i = 0; i < entries.length; i++)
          MkSheetTile(
              key: ValueKey('plus-tile-$i'),
              icon: entries[i].$1,
              label: entries[i].$2,
              wrap: true,
              stacked: stacked,
              onTap: pick(i)),
      ]);
    });
  }

  Future<void> _attachVoiceTake(Uint8List bytes, String name) =>
      _attachments.attachRecordedTake(bytes, name, _voice.uploadTake);

  Future<void> _pickDesktopPhoto() => _pickFiles(imagesOnly: true);

  Future<void> _newCanvasFromComposer() async {
    final draft = _input.text.trim();
    final title = draft.isEmpty ? 'Untitled canvas' : draft;
    try {
      final canvas = await widget.client.postCanvas(title);
      final id = canvas['canvas_id'] as String?;
      if (!mounted) return;
      openCanvas(context, canvasId: id, title: title);
    } catch (e) {
      if (mounted) _toast('canvas failed: ${thrownText(e)}');
    }
  }

  Future<void> _pickFiles({bool imagesOnly = false}) async {
    List<PickedLocalFile> files;
    try {
      files = await pickLocalFiles(imagesOnly: imagesOnly);
    } catch (e) {
      _toast(thrownText(e));
      return;
    }
    if (files.isEmpty) return;
    await _ingest(files
        .map((f) => (
              name: f.name,
              localPath: f.path,
              readBytes: f.readAsBytes,
            ))
        .toList());
  }

  /// Images and files on the system clipboard (desktop). Returns false when
  /// the clipboard holds neither, so the caller falls back to a text paste.
  Future<bool> _pasteMedia() async {
    if (kMobile) return false;
    try {
      final files = await Pasteboard.files();
      if (files.isNotEmpty) {
        await _ingest([
          for (final path in files)
            (
              name: path.split(RegExp(r'[\\/]')).last,
              localPath: path,
              readBytes: () => File(path).readAsBytes(),
            )
        ]);
        return true;
      }
      final image = await Pasteboard.image;
      if (image != null && image.isNotEmpty) {
        final name = 'pasted-${DateTime.now().millisecondsSinceEpoch}.png';
        await _ingest(
            [(name: name, localPath: null, readBytes: () async => image)]);
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _pasteFromShortcut() async {
    if (await _pasteMedia()) return;
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.isEmpty || !mounted) return;
    final v = _input.value;
    final sel = v.selection;
    final start = sel.isValid ? sel.start : v.text.length;
    final end = sel.isValid ? sel.end : v.text.length;
    _input.value = v.copyWith(
        text: v.text.replaceRange(start, end, text),
        selection: TextSelection.collapsed(offset: start + text.length));
  }

  /// Images from the Android keyboard (Gboard's clipboard and screenshot
  /// suggestions, stickers, GIFs).
  ContentInsertionConfiguration get _keyboardContent =>
      ContentInsertionConfiguration(
        allowedMimeTypes: const [
          'image/png',
          'image/jpeg',
          'image/gif',
          'image/webp',
        ],
        onContentInserted: (content) async {
          final data = content.data;
          if (data == null || data.isEmpty) return;
          final ext = switch (content.mimeType) {
            'image/jpeg' => 'jpg',
            'image/gif' => 'gif',
            'image/webp' => 'webp',
            _ => 'png',
          };
          await _ingest([
            (
              name: 'keyboard-${DateTime.now().millisecondsSinceEpoch}.$ext',
              localPath: null,
              readBytes: () async => data,
            )
          ]);
        },
      );

  Future<void> _pickPhotos() async {
    final photos = await guardedPick(
        context,
        () => ImagePicker()
            .pickMultiImage(imageQuality: 85, maxWidth: 2200),
        retry: () {
      if (mounted) _pickPhotos();
    });
    if (photos == null || photos.isEmpty || !mounted) return;
    await _ingest([
      for (final x in photos)
        (name: x.name, localPath: x.path, readBytes: x.readAsBytes),
    ]);
  }

  Future<void> _pickCamera() async {
    final x = await guardedPick(
        context,
        () => ImagePicker().pickImage(
            source: ImageSource.camera, imageQuality: 85, maxWidth: 2200),
        retry: () {
      if (mounted) _pickCamera();
    });
    if (x == null || !mounted) return;
    await _ingest(
        [(name: x.name, localPath: x.path, readBytes: x.readAsBytes)]);
  }

  Future<void> _ingest(List<PickedAttachment> picked,
      {Set<String> voicePaths = const {}}) {
    // An open recording already holds one of the eight places.
    _attachments.reservedFileSlots = _voice.isActive ? 1 : 0;
    return _attachments.ingest(picked, voicePaths: voicePaths);
  }

  Future<void> _consumeInboundShare(SharedInbound share) async {
    if (_consumedShare == share || share.isEmpty) return;
    _consumedShare = share;
    final into = _attachments;
    // Drop it at the source immediately: mobile destroys non-active session
    // states, and a fresh state re-runs initState → consume → resend.
    widget.onShareConsumed?.call();
    // Stage the share in the composer — text pre-filled, attachments attached
    // — but never auto-send. The user writes their message around it and sends
    // like they normally would.
    if (share.text.trim().isNotEmpty) {
      final existing = _input.text;
      _input.text = existing.isEmpty
          ? share.text.trim()
          : '${existing.trim()}\n\n${share.text.trim()}';
      _input.selection = TextSelection.collapsed(offset: _input.text.length);
    }
    if (share.paths.isNotEmpty) {
      await _ingest([
        for (var i = 0; i < share.paths.length; i++)
          (
            name: i < share.names.length && share.names[i].isNotEmpty
                ? share.names[i]
                : share.paths[i].split('/').last,
            localPath: share.paths[i],
            readBytes: () => File(share.paths[i]).readAsBytes(),
          ),
      ], voicePaths: share.recordedPaths);
    }
    if (share.send) {
      for (var i = 0; i < 50 && mounted && _channel == null; i++) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
      // An automatic send must carry every shared file. If one overflowed,
      // was removed, or failed, leave the draft for review instead of sending
      // a deceptively partial message.
      final complete = share.paths.every((path) =>
          into.items.any((a) => a.localPath == path && a.remotePath != null));
      if (mounted && identical(into, _attachments) && complete) {
        await _sendMessage();
      }
    }
  }
}
