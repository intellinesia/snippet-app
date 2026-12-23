part of 'attachment_tile.dart';

/// Return focus to the editor after the last file is removed.
class AttachmentField extends InheritedWidget {
  const AttachmentField({super.key, required this.focus, required super.child});
  final FocusNode focus;
  @override
  bool updateShouldNotify(AttachmentField oldWidget) =>
      focus != oldWidget.focus;
}

final _targets = Expando<_DesktopTileState>();
void focusFailedAttachment(Object file) => _targets[file]?.reveal(retry: true);

/// Clips the scrolling row just past the 4px a focus ring reaches outside it.
class _RingClip extends CustomClipper<Rect> {
  const _RingClip();
  @override
  Rect getClip(Size size) => (Offset.zero & size).inflate(4);
  @override
  bool shouldReclip(_RingClip old) => false;
}

class _AttachmentStrip extends StatefulWidget {
  const _AttachmentStrip({required this.tiles});
  final List<Widget> tiles;
  @override
  State<_AttachmentStrip> createState() => _AttachmentStripState();
}

class _AttachmentStripState extends State<_AttachmentStrip> {
  final scroll = ScrollController();
  bool left = false, right = false;
  double get scale => math.max(1, MediaQuery.textScalerOf(context).scale(1));
  List<ComposerAttachmentTile> get files =>
      widget.tiles.whereType<ComposerAttachmentTile>().toList();
  double width(ComposerAttachmentTile t) =>
      (t.name.toLowerCase().endsWith('.pdf') ? 148 : 172) * scale;
  double _previewHeight() {
    final labels = files.any((t) => t._failed) ? 77 : 45;
    return (ReaderBox.heightOf(context) * .4 - labels * scale - 12)
        .clamp(72.0, 110 * scale);
  }

  late double previewHeight;

  @override
  void initState() {
    super.initState();
    scroll.addListener(_edges);
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void _edges() {
    if (!mounted ||
        !scroll.hasClients ||
        !scroll.position.hasContentDimensions) {
      return;
    }
    final l = scroll.position.extentBefore > .5,
        r = scroll.position.extentAfter > .5;
    if (l != left || r != right) {
      setState(() {
        left = l;
        right = r;
      });
    }
  }

  void move(double x) {
    if (!mounted || !scroll.hasClients) return;
    final target = x.clamp(0.0, scroll.position.maxScrollExtent);
    if (reduceMotion(context)) {
      scroll.jumpTo(target);
    } else {
      scroll.animateTo(target, duration: Motion.base, curve: Motion.enter);
    }
  }

  void step(bool forward) {
    var x = 0.0;
    for (final file in files) {
      final end = x + width(file) + 12 * scale;
      if (forward && end > scroll.offset + .5) {
        move(end);
        return;
      }
      if (!forward && end >= scroll.offset - .5) {
        move(x);
        return;
      }
      x = end;
    }
  }

  void remove(ComposerAttachmentTile t) {
    final all = files;
    final i = all.indexOf(t);
    final next = i < 0 || all.length == 1
        ? null
        : all[i + 1 < all.length ? i + 1 : i - 1];
    final editor =
        context.getInheritedWidgetOfExactType<AttachmentField>()?.focus;
    final nextState = next == null ? null : _targets[next.attachmentId ?? next];
    t.onRemove();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (nextState?.mounted == true) {
        nextState!.reveal();
      } else if (editor?.context != null) {
        editor!.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(_AttachmentStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tiles.length > oldWidget.tiles.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) move(scroll.position.maxScrollExtent);
      });
    }
  }

  Widget edge(bool forward) => Positioned(
        top: (previewHeight - 28 * scale) / 2,
        left: forward ? null : 6,
        right: forward ? 6 : null,
        child: DeskPress(
            label: forward ? 'Next attachment' : 'Previous attachment',
            onTap: () => step(forward),
            builder: (_, state) => Container(
                width: 28 * scale,
                height: 28 * scale,
                decoration: BoxDecoration(
                    color: Desk.secondaryFill,
                    shape: BoxShape.circle,
                    // The files under it are as grey as the button itself.
                    border: Border.all(
                        color: state.lit ? Desk.listText : AppColors.fg3)),
                child: Center(
                    child: AppIcon(forward ? 'chevron-right' : 'chevron-left',
                        size: 16, color: Desk.listText)))),
      );
  @override
  Widget build(BuildContext context) {
    previewHeight = _previewHeight();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _edges();
    });
    return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(),
            child: Stack(clipBehavior: Clip.none, children: [
              ClipRect(
                  clipper: const _RingClip(),
                  child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        controller: scroll,
                        primary: false,
                        clipBehavior: Clip.none,
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final (i, t) in widget.tiles.indexed) ...[
                                if (i > 0) SizedBox(width: 12 * scale),
                                if (t is ComposerAttachmentTile)
                                  SizedBox(
                                      key: ObjectKey(
                                          t.attachmentId ?? t.key ?? t),
                                      width: width(t),
                                      child: t)
                                else
                                  t,
                              ]
                            ]),
                      ))),
              if (left) edge(false),
              if (right) edge(true),
            ])));
  }
}

class _DesktopTile extends StatefulWidget {
  const _DesktopTile({required this.tile});
  final ComposerAttachmentTile tile;
  @override
  State<_DesktopTile> createState() => _DesktopTileState();
}

class _DesktopTileState extends State<_DesktopTile> {
  final preview = FocusNode(), retry = FocusNode();
  Duration? _duration;
  void _setDuration(Duration duration) {
    if (mounted && duration > Duration.zero && _duration != duration) {
      setState(() => _duration = duration);
    }
  }

  ComposerAttachmentTile get t => widget.tile;
  _AttachmentStripState? get strip =>
      context.findAncestorStateOfType<_AttachmentStripState>();
  void announce(String text) {
    final view = View.of(context);
    final direction = Directionality.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.sendAnnouncement(view, text, direction);
    });
  }

  @override
  void initState() {
    super.initState();
    _targets[t.attachmentId ?? t] = this;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_announced) {
      _announced = true;
      announce('Added ${t.name}');
    }
  }

  bool _announced = false;
  @override
  void didUpdateWidget(_DesktopTile old) {
    super.didUpdateWidget(old);
    _targets[t.attachmentId ?? t] = this;
    if (!old.tile._failed && t._failed) announce('Upload failed: ${t.name}');
  }

  @override
  void dispose() {
    final key = t.attachmentId ?? t;
    if (_targets[key] == this) _targets[key] = null;
    preview.dispose();
    retry.dispose();
    super.dispose();
  }

  void reveal({bool retry = false}) {
    if (!mounted) return;
    (retry && t._failed ? this.retry : preview).requestFocus();
    Scrollable.ensureVisible(context, alignment: .5, duration: Duration.zero);
  }

  void remove() {
    announce('Removed ${t.name}');
    final owner = strip;
    if (owner == null) {
      t.onRemove();
    } else {
      owner.remove(t);
    }
  }

  String get meta {
    if (t.uploading) return 'Uploading';
    if (t.missing) return 'File not found';
    if (t._failed) return 'Upload failed';
    if (t.pastedText case final text?) {
      final lines = '\n'.allMatches(text.trimRight()).length + 1;
      return '$lines ${lines == 1 ? 'line' : 'lines'}';
    }
    if (_duration case final d?) {
      return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    }
    final ext =
        t.name.contains('.') ? t.name.split('.').last.toUpperCase() : 'File';
    final n = t.sizeBytes ?? t.bytes?.length ?? t._effectiveSizeBytes;
    return n == null ? ext : '$ext, ${ComposerAttachmentTile._bytes(n)}';
  }

  /// Builds with "Uploading, 60 percent" while that is known, else null.
  Widget _spoken(Widget Function(String? said) build) {
    final progress = t.progress;
    if (!t.uploading || progress == null) return build(null);
    return ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (_, sent, __) => build(sent <= 0
            ? null
            : 'Uploading, ${(math.min(sent, .95) * 100).round()} percent'));
  }

  @override
  Widget build(BuildContext context) {
    final s = math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
    final h = strip?.previewHeight ?? 110 * s;
    final label = t.pastedText != null
        ? 'Pasted text'
        : t.voiceNote
            ? 'Voice note'
            : t.name;
    final state = meta;
    final radius = BorderRadius.circular(12 * s);
    final nameStyle = sans(13.5,
        height: 20 / 13.5, weight: FontWeight.w500, color: Desk.listText);
    final edge = Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : Colors.black;
    return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.delete): remove,
          const SingleActivator(LogicalKeyboardKey.backspace): remove
        },
        child: Stack(clipBehavior: Clip.none, children: [
          Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DeskTip(
                    title: t.name,
                    below: true,
                    child: _spoken((said) => DeskPress(
                        label: '$label, ${said ?? state}',
                        focusNode: preview,
                        onTap: () => t.onOpen?.call(),
                        builder: (context, interaction) =>
                            Stack(clipBehavior: Clip.none, children: [
                              if (interaction.lit)
                                Positioned.fill(
                                    left: -4,
                                    right: -4,
                                    top: -4,
                                    bottom: -4,
                                    child: DecoratedBox(
                                        decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                                12 * s + 4),
                                            border: Border.all(
                                                width: 2,
                                                color: Desk.focusRing)))),
                              Container(
                                  width: double.infinity,
                                  height: h,
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                      color: Desk.secondaryFill,
                                      borderRadius: radius),
                                  foregroundDecoration: BoxDecoration(
                                      borderRadius: radius,
                                      border: Border.all(
                                          color: edge.withValues(alpha: .12))),
                                  child: Stack(fit: StackFit.expand, children: [
                                    Opacity(
                                        opacity: t.uploading ? .4 : 1,
                                        child: DesktopAttachmentContent(
                                            tile: t, onDuration: _setDuration)),
                                  ])),
                            ])))),
                SizedBox(
                    height: 7 * s,
                    width: double.infinity,
                    child: switch (t.progress) {
                      final p? when t.uploading => _UploadLine(p),
                      _ => null,
                    }),
                ExcludeSemantics(
                    child: LayoutBuilder(
                        builder: (context, box) => Text(
                            _shortName(context, label, nameStyle, box.maxWidth),
                            style: nameStyle,
                            maxLines: 1,
                            softWrap: false))),
                ExcludeSemantics(
                    child: Text(state,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(13,
                            height: 18 / 13,
                            color: t.missing || t._failed
                                ? Desk.linesRemoved
                                : Desk.railText))),
                if (t._failed) ...[
                  SizedBox(height: 4 * s),
                  DeskPress(
                      label: 'Retry ${t.name}',
                      focusNode: retry,
                      onTap: t.onRetry!,
                      builder: (_, interaction) => Container(
                          height: 28 * s,
                          padding: EdgeInsets.symmetric(horizontal: 12 * s),
                          decoration: BoxDecoration(
                              color: Desk.secondaryFill,
                              borderRadius: BorderRadius.circular(8 * s),
                              border: Border.all(
                                  color: interaction.lit
                                      ? Desk.focusRing
                                      : Desk.switchOutline)),
                          child: Align(
                              widthFactor: 1,
                              child: Text('Retry',
                                  style: sans(13,
                                      weight: FontWeight.w600,
                                      color: Desk.listText))))),
                ],
              ]),
          Positioned(
              right: 0,
              top: 0,
              child: DeskPress(
                  label: 'Remove ${t.name}',
                  onTap: remove,
                  builder: (_, interaction) => SizedBox.square(
                      dimension: 28 * s,
                      child: Center(
                          child: Container(
                              width: 20 * s,
                              height: 20 * s,
                              decoration: BoxDecoration(
                                  color: const Color(0xff1d1d21),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                      color: Colors.white.withValues(
                                          alpha: interaction.lit ? 1 : .35),
                                      width: interaction.lit ? 2 : 1)),
                              alignment: Alignment.center,
                              child: AppIcon('x',
                                  size: 11,
                                  color: const Color(0xfffefefe))))))),
        ]));
  }
}

String _shortName(
    BuildContext context, String text, TextStyle style, double width) {
  final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1);
  bool fits(String label) {
    painter.text = TextSpan(text: label, style: style);
    painter.layout();
    return painter.width <= width;
  }

  try {
    if (fits(text)) return text;
    final chars = text.characters;
    String cut(int n) =>
        '${chars.take((n + 1) ~/ 2)}…${chars.takeLast(n ~/ 2)}';
    var lo = 0, hi = chars.length;
    while (lo + 1 < hi) {
      final mid = (lo + hi) ~/ 2;
      if (fits(cut(mid))) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return cut(lo);
  } finally {
    painter.dispose();
  }
}

/// How much of an upload has gone, as a 2px line under its preview. Nothing
/// until the first count, so an unknown amount is never shown.
class _UploadLine extends StatelessWidget {
  const _UploadLine(this.progress);
  final ValueListenable<double> progress;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (context, sent, _) => sent <= 0
            ? const SizedBox.shrink()
            : Align(
                alignment: const Alignment(0, .2),
                child: Container(
                  height: 2,
                  width: double.infinity,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                      color: Desk.uploadTrack,
                      borderRadius: BorderRadius.circular(1)),
                  child: AnimatedFractionallySizedBox(
                    duration: reduceMotion(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 100),
                    alignment: Alignment.centerLeft,
                    // The last step waits for the server to confirm the file.
                    widthFactor: math.min(sent, .95),
                    child: ColoredBox(color: Desk.uploadFill),
                  ),
                ),
              ),
      );
}
