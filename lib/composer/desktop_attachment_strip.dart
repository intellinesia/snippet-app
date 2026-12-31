part of 'attachment_tile.dart';

/// Return focus to the editor after the last file is removed.
class AttachmentField extends InheritedWidget {
  const AttachmentField({super.key, required this.focus, required super.child});
  final FocusNode focus;
  @override
  bool updateShouldNotify(AttachmentField oldWidget) =>
      focus != oldWidget.focus;
}

/// Every chip in the row, a picture included, so the remove buttons line up.
const _chipHeight = 32.0;

final _targets = Expando<_DesktopTileState>();
void focusFailedAttachment(Object file) => _targets[file]?.reveal(retry: true);

/// Clips the scrolling row just past the 4px a focus ring reaches outside it,
/// and at the row itself on a side that fades.
class _RingClip extends CustomClipper<Rect> {
  const _RingClip(this.left, this.right);
  final bool left, right;
  @override
  Rect getClip(Size size) => Rect.fromLTRB(
      left ? 0 : -4, -4, size.width + (right ? 0 : 4), size.height + 4);
  @override
  bool shouldReclip(_RingClip old) => left != old.left || right != old.right;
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

  void step(bool forward) => move(scroll.offset +
      scroll.position.viewportDimension * (forward ? .8 : -.8));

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

  /// Fades the files out before an arrow, so none is read through it.
  Widget _faded(Widget row) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (box) {
          final clear = math.min(.5, 36 * scale / math.max(1, box.width));
          final full = math.min(.5, 60 * scale / math.max(1, box.width));
          const seen = Colors.white, gone = Color(0x00ffffff);
          return LinearGradient(
            colors: [
              left ? gone : seen,
              left ? gone : seen,
              seen,
              seen,
              right ? gone : seen,
              right ? gone : seen,
            ],
            stops: [0, clear, full, 1 - full, 1 - clear, 1],
          ).createShader(box);
        },
        child: row,
      );

  Widget edge(bool forward) => Positioned(
        top: (_chipHeight - 28) * scale / 2,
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _edges();
    });
    return FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(),
            child: Stack(clipBehavior: Clip.none, children: [
              ClipRect(
                  clipper: _RingClip(left, right),
                  child: _faded(ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        controller: scroll,
                        primary: false,
                        clipBehavior: Clip.none,
                        child: Row(
                            children: [
                              for (final (i, t) in widget.tiles.indexed) ...[
                                if (i > 0) const SizedBox(width: 8),
                                if (t is ComposerAttachmentTile)
                                  KeyedSubtree(
                                      key: ObjectKey(
                                          t.attachmentId ?? t.key ?? t),
                                      child: t)
                                else
                                  t,
                              ]
                            ]),
                      )))),
              if (left) edge(false),
              if (right) edge(true),
            ]));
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

  String get label => t.pastedText != null
      ? 'Pasted text'
      : t.voiceNote
          ? 'Voice note'
          : t.name;

  double get scale =>
      math.max(1.0, MediaQuery.textScalerOf(context).scale(1));

  Widget _open(Widget child, double radius) => DeskTip(
      title: t.name,
      below: true,
      child: _spoken((said) => DeskPress(
          label: '$label, ${said ?? meta}',
          focusNode: preview,
          onTap: () => t.onOpen?.call(),
          builder: (_, state) => Container(
              foregroundDecoration:
                  deskFocusRing(state.focus, radius),
              child: child))));

  Widget _say(String text, VoidCallback onTap,
          {FocusNode? focus, String? spoken}) =>
      DeskPress(
          label: spoken ?? text,
          focusNode: focus,
          onTap: onTap,
          builder: (_, state) => Container(
              height: 28 * scale,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              foregroundDecoration: deskFocusRing(state.focus, 6),
              child: Text(text,
                  style: sans(13,
                      height: 20 / 13,
                      color:
                          state.hover ? AppColors.fg1 : Desk.listText))));

  Widget _thumb() => Opacity(
      opacity: t.uploading ? .4 : 1,
      child: Container(
          width: 24 * scale,
          height: 24 * scale,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(5)),
          child: DesktopAttachmentContent(tile: t)));

  Widget _file() {
    final bad = t._failed || t.missing;
    final style = sans(13,
        height: 20 / 13, weight: FontWeight.w500, color: Desk.listText);
    final putBack = t.onPutBack;
    return Container(
        height: _chipHeight * scale,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
            color: Desk.secondaryFill, borderRadius: BorderRadius.circular(8)),
        child: Stack(alignment: Alignment.centerLeft, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            _open(
                Container(
                    height: 28 * scale,
                    padding: EdgeInsets.only(left: t._shown ? 2 : 8, right: 4),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (t._shown)
                        _thumb()
                      else
                        AppIcon(attachmentIcon(t),
                            size: 15,
                            color: bad ? AppColors.danger : AppColors.fg2),
                      const SizedBox(width: 7),
                      ExcludeSemantics(
                          child: Text(
                              _shortName(context, label, style, 180 * scale),
                              maxLines: 1,
                              softWrap: false,
                              style: style)),
                      if (t.missing) ...[
                        const SizedBox(width: 8),
                        ExcludeSemantics(
                            child: Text('File not found',
                                style: sans(13,
                                    height: 20 / 13,
                                    color: AppColors.danger))),
                      ],
                    ])),
                6),
            if (t.progress case final p? when t.uploading)
              ExcludeSemantics(
                  child: ValueListenableBuilder(
                      valueListenable: p,
                      builder: (_, sent, __) => sent <= 0
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(right: 2),
                              child: Text(
                                  '${(math.min(sent, .95) * 100).round()}%',
                                  style: sans(13,
                                      height: 20 / 13,
                                      tabular: true,
                                      color: Desk.time))))),
            if (t._failed)
              _say('Retry', t.onRetry!,
                  focus: retry, spoken: 'Retry ${t.name}'),
            if (putBack != null) _say('Put back as text', putBack),
            if (t.state case final state?) state,
            if (bad) ...[
              _say('Remove', remove, spoken: 'Remove ${t.name}'),
              const SizedBox(width: 4),
            ] else
              DeskPress(
                  label: 'Remove ${t.name}',
                  onTap: remove,
                  builder: (_, state) => Container(
                      width: 28 * scale,
                      height: 28 * scale,
                      foregroundDecoration: deskFocusRing(state.focus, 6),
                      alignment: Alignment.center,
                      child: AppIcon('x',
                          size: 14,
                          color: state.hover ? AppColors.fg1 : AppColors.fg2))),
          ]),
          if (t.progress case final p? when t.uploading)
            Positioned(left: 8, right: 8, bottom: 0, child: _UploadLine(p)),
        ]));
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(bindings: {
        const SingleActivator(LogicalKeyboardKey.delete): remove,
        const SingleActivator(LogicalKeyboardKey.backspace): remove
      }, child: _file());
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
