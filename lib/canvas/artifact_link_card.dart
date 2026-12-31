import 'package:flutter/material.dart';

import '../chat/fold_card.dart' show kCardRadius;
import '../api.dart' show DaemonClient;
import '../media_views.dart' show DaemonScope;
import '../platform.dart';
import '../screens/artifact_placeholder.dart';
import '../screens/artifact_viewer.dart' show openArtifact;
import '../theme.dart';
import '../widgets.dart' show AppIcon, Spinner;
import '../desk/reader/artifact_stack.dart'
    show
        ArtifactStack,
        PhoneArtifactRow,
        StackArtifact,
        canvasStackArtifact,
        stackItemOf;
import '../chat/inline_refs.dart';
import 'artifact_cards.dart';
import 'canvas_link.dart';
import 'canvas_link_card.dart';
import 'canvas_models.dart' show formatCanvasRelativeTime;
import 'canvas_nav.dart';

/// Opens a card in its own home: a canvas as a shell tab, everything else in
/// the existing artifact viewer.
void openArtifactCard(
    BuildContext context, DaemonClient client, ArtifactCard card,
    {int? rev}) {
  if (card.isCanvas) {
    openCanvas(context,
        canvasId: card.id, title: card.displayTitle, client: client);
    return;
  }
  final doc = card.documentRef;
  if (doc == null) return;
  openArtifact(context,
      client: client,
      session: doc.session,
      id: doc.id,
      version: rev,
      title: card.displayTitle);
}

/// What a `canvas:` or `artifact:` link in a message shows: the same large
/// preview as anything else an agent shares, one at full width or several in
/// a stack (desktop) or a row to swipe (phone).
Widget linkCardFor(CanvasMarkdownSegment seg, DaemonClient? client) =>
    linkCardsFor([seg], client);

/// Links that stand one after another in a message, as one stack or row.
Widget linkCardsFor(List<CanvasMarkdownSegment> segs, DaemonClient? client) =>
    LinkedPreviews(
        key: ValueKey('linked ${[for (final s in segs) _hrefOf(s)].join(' ')}'),
        segments: segs,
        daemonClient: client);

String _hrefOf(CanvasMarkdownSegment s) => switch (s) {
      CanvasCardSegment(:final ref) => ref.format(),
      ArtifactCardSegment(:final ref) => ref.format(),
      CanvasTextSegment() => '',
    };

/// The old one-line cards, kept for a link that can't be resolved here.
Widget oldLinkCardFor(CanvasMarkdownSegment seg, DaemonClient? client) =>
    switch (seg) {
      CanvasCardSegment(:final title, :final ref) => CanvasLinkCard(
          title: title,
          canvasRef: ref,
          daemonClient: client,
        ),
      ArtifactCardSegment(:final title, :final ref) => ArtifactLinkCard(
          title: title,
          artifactRef: ref,
          daemonClient: client,
        ),
      CanvasTextSegment() => const SizedBox.shrink(),
    };

typedef ArtifactResolver = Future<ArtifactCard?> Function(String id);

/// Shared links as previews. A canvas needs nothing more to start; an
/// `artifact:` link is looked up first to learn what kind of thing it is.
/// A link that can't be found stays a small chip with its name.
class LinkedPreviews extends StatefulWidget {
  const LinkedPreviews(
      {super.key,
      required this.segments,
      this.daemonClient,
      this.resolver});
  final List<CanvasMarkdownSegment> segments;
  final DaemonClient? daemonClient;

  /// Replaces the daemon lookup of `artifact:` links (tests).
  final ArtifactResolver? resolver;

  @override
  State<LinkedPreviews> createState() => _LinkedPreviewsState();
}

class _LinkedPreviewsState extends State<LinkedPreviews> {
  late Future<List<({StackArtifact? artifact, CanvasMarkdownSegment seg})>>
      _resolved;
  bool _started = false;

  DaemonClient? get _daemon =>
      widget.daemonClient ??
      DaemonScope.maybeOf(context) ??
      DaemonScope.current;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _resolved = _resolve();
  }

  Future<StackArtifact?> _artifactOf(ArtifactCardSegment seg) async {
    final daemon = _daemon;
    ArtifactCard? card;
    try {
      if (widget.resolver != null) {
        card = await widget.resolver!(seg.ref.id);
      } else if (daemon != null) {
        final json = await daemon.resolveArtifactCard(seg.ref.format());
        card = json == null ? null : ArtifactCard.fromJson(json);
      }
    } catch (_) {
      card = null;
    }
    if (card == null) return null;
    final title = seg.title.trim().isNotEmpty ? seg.title.trim() : card.displayTitle;
    if (card.isCanvas) {
      return canvasStackArtifact(
          CanvasRef(canvasId: card.id, rev: seg.ref.rev), card.displayTitle);
    }
    final doc = card.documentRef;
    if (doc == null) return null;
    return (
      session: doc.session,
      id: doc.id,
      version: seg.ref.rev ?? card.rev,
      title: card.title.trim().isNotEmpty ? card.displayTitle : title,
      kind: card.subkind.isNotEmpty ? card.subkind : card.kind,
      caption: '',
    );
  }

  Future<List<({StackArtifact? artifact, CanvasMarkdownSegment seg})>>
      _resolve() => Future.wait([
            for (final seg in widget.segments)
              switch (seg) {
                CanvasCardSegment(:final ref, :final title) => Future.value((
                    artifact: canvasStackArtifact(ref,
                        title.trim().isNotEmpty ? title.trim() : ref.canvasId),
                    seg: seg as CanvasMarkdownSegment
                  )),
                ArtifactCardSegment() => _artifactOf(seg)
                    .then((a) => (artifact: a, seg: seg as CanvasMarkdownSegment)),
                CanvasTextSegment() => Future.value(
                    (artifact: null, seg: seg as CanvasMarkdownSegment)),
              }
          ]);

  /// Before an `artifact:` link is looked up: a quiet tile the size the
  /// preview will likely take.
  Widget _waiting() => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          key: const ValueKey('linked-waiting'),
          width: kMobile ? double.infinity : 360,
          height: kMobile ? 160 : 120,
          decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(kMobile ? 20 : 12)),
          alignment: Alignment.center,
          child: Spinner(size: 16, color: AppColors.fg3),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final daemon = _daemon;
    // A canvas alone needs no lookup, so it never waits on a frame.
    final now = [
      for (final s in widget.segments)
        if (s is CanvasCardSegment)
          (
            artifact: canvasStackArtifact(
                s.ref, s.title.trim().isNotEmpty ? s.title.trim() : s.ref.canvasId),
            seg: s as CanvasMarkdownSegment
          )
    ];
    final ready = now.length == widget.segments.length ? now : null;
    return FutureBuilder(
      future: _resolved,
      initialData: ready,
      builder: (context, snap) {
        final list = snap.data;
        if (list == null || daemon == null) {
          return daemon == null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                      for (final s in widget.segments) oldLinkCardFor(s, null)
                    ])
              : _waiting();
        }
        final found = [
          for (final r in list)
            if (r.artifact != null) r.artifact!
        ];
        final lost = [
          for (final r in list)
            if (r.artifact == null && r.seg is ArtifactCardSegment) r.seg
        ];
        final items = [for (final a in found) stackItemOf(a)];
        final artifacts = {for (final a in found) stackItemOf(a).path: a};
        final shown = found.isEmpty
            ? const SizedBox.shrink()
            : kMobile
                ? PhoneArtifactRow(
                    client: daemon,
                    items: items,
                    artifacts: artifacts,
                    onOpenFile: (_) {})
                : Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: ArtifactStack(
                          client: daemon,
                          items: items,
                          artifacts: artifacts,
                          onOpenFile: (_) {}),
                    ),
                  );
        if (lost.isEmpty) return shown;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (found.isNotEmpty) shown,
            for (final s in lost) ...[
              if (found.isNotEmpty) const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: InlineRefChip(
                  ref: InlineRef(InlineRefKind.artifact,
                      (s as ArtifactCardSegment).ref.id, s.ref.format()),
                  label: s.title.isNotEmpty ? s.title : s.ref.id,
                  info: const RefInfo.missing(),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Compact chat card for an `artifact:<id>` link of any kind.
class ArtifactLinkCard extends StatefulWidget {
  const ArtifactLinkCard({
    super.key,
    required this.title,
    required this.artifactRef,
    this.daemonClient,
    this.resolver,
  });

  final String title;
  final ArtifactRef artifactRef;
  final DaemonClient? daemonClient;

  /// Replaces the daemon lookup (tests).
  final ArtifactResolver? resolver;

  @override
  State<ArtifactLinkCard> createState() => _ArtifactLinkCardState();
}

class _ArtifactLinkCardState extends State<ArtifactLinkCard> {
  ArtifactCard? _card;
  bool _loading = true;
  bool _missing = false;
  bool _started = false;

  DaemonClient? get _daemon =>
      widget.daemonClient ??
      DaemonScope.maybeOf(context) ??
      DaemonScope.current;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    final resolver = widget.resolver;
    final daemon = _daemon;
    try {
      ArtifactCard? card;
      if (resolver != null) {
        card = await resolver(widget.artifactRef.id);
      } else if (daemon != null) {
        final json =
            await daemon.resolveArtifactCard(widget.artifactRef.format());
        card = json == null ? null : ArtifactCard.fromJson(json);
      }
      if (!mounted) return;
      setState(() {
        _card = card;
        _missing = card == null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _missing = true;
        _loading = false;
      });
    }
  }

  void _open() {
    final card = _card;
    final daemon = _daemon;
    if (card == null || daemon == null) return;
    openArtifactCard(context, daemon, card, rev: widget.artifactRef.rev);
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    final title = card?.displayTitle ??
        (widget.title.isNotEmpty ? widget.title : widget.artifactRef.id);
    if (_missing) {
      return Align(
        alignment: Alignment.centerLeft,
        child: InlineRefChip(
          ref: InlineRef(InlineRefKind.artifact, widget.artifactRef.id,
              widget.artifactRef.format()),
          label: title,
          info: const RefInfo.missing(),
        ),
      );
    }
    final label = card == null ? '' : card.kindLabel;
    final rev = widget.artifactRef.rev ?? card?.rev;
    final kind =
        card?.subkind.isNotEmpty == true ? card!.subkind : (card?.kind ?? '');
    final author = card?.author ?? '';
    final fileName = author.contains('/') ? author : (card?.title ?? title);
    final type = artifactTypeLabel(kind, fileName);
    // One quiet line: what it is and when. Rev 1 says nothing, so only a
    // later revision shows.
    final meta = _loading
        ? 'Loading'
        : [
            if (type.isNotEmpty && type != 'FILE')
              type
            else if (label.isNotEmpty)
              label,
            if (rev != null && rev > 1) 'rev $rev',
            if (card?.updatedAt != null)
              formatCanvasRelativeTime(card!.updatedAt!),
          ].join(' · ');
    final url = card?.thumbUrl;
    final daemon = _daemon;
    final media = url != null && daemon != null;
    final video =
        const {'MP4', 'MOV', 'WEBM', 'MKV', 'M4V', 'AVI'}.contains(type) ||
            kind == 'video';
    final radius = BorderRadius.circular(kCardRadius);
    final titleStyle = sans(kMobile ? 15 : 13.5,
        weight: kMobile ? FontWeight.w400 : W.label,
        height: 1.3,
        color: AppColors.fg1);
    final metaStyle =
        sans(kMobile ? 13 : 12, height: 1.35, color: AppColors.fg3);
    Widget words() => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: titleStyle),
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: metaStyle),
            ],
          ],
        );

    // A picture, canvas or video frame leads with the preview itself; any
    // other file is one line beside its type tile. Either way the whole card
    // opens it: no separate Open button.
    final Widget body = media
        ? Column(
            key: const ValueKey('artifact-card-media'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 10,
                child: Stack(fit: StackFit.expand, children: [
                  ColoredBox(color: AppColors.surface2),
                  Image(
                    image: ResizeImage(daemon.canvasImage(url), width: 720),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Center(
                        child: ArtifactPlaceholder(
                            kind: kind.isEmpty ? 'file' : kind,
                            name: fileName,
                            width: 44)),
                  ),
                  if (video)
                    Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            shape: BoxShape.circle),
                        child: const Center(
                            child:
                                AppIcon('play', size: 18, color: Colors.white)),
                      ),
                    ),
                ]),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                    kMobile ? 14 : 12, 10, kMobile ? 14 : 12, 11),
                child: words(),
              ),
            ],
          )
        : Padding(
            key: const ValueKey('artifact-card-file'),
            padding: EdgeInsets.fromLTRB(kMobile ? 10 : 8, kMobile ? 10 : 8,
                kMobile ? 16 : 14, kMobile ? 10 : 8),
            child: Row(children: [
              Container(
                width: kMobile ? 48 : 40,
                height: kMobile ? 48 : 40,
                decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(kMobile ? 12 : 10)),
                alignment: Alignment.center,
                child: ArtifactPlaceholder(
                    kind: kind.isEmpty ? 'file' : kind,
                    name: fileName,
                    width: kMobile ? 34 : 28),
              ),
              SizedBox(width: kMobile ? 12 : 11),
              Flexible(child: words()),
            ]),
          );
    return Semantics(
      button: true,
      label: 'Open ${label.isEmpty ? 'artifact' : label.toLowerCase()} $title',
      child: Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: media ? (kMobile ? 300 : 340) : (kMobile ? 320 : 360)),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.surface1,
              borderRadius: radius,
              border: Border.all(color: AppColors.border),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: card == null ? null : _open, child: body),
            ),
          ),
        ),
      ),
    );
  }
}
