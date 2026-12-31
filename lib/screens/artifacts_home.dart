import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../canvas/artifact_cards.dart';
import '../canvas/canvas_models.dart' show formatCanvasRelativeTime;
import '../desk/artifacts/artifact_model.dart';
import '../desk/desk_press.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../desk/reader/reader_header.dart';
import '../desk/reader/reader_markdown.dart' show readerStrong;
import '../desk_tokens.dart';
import '../composer/desktop_composer.dart' show DeskComposerCard, DeskSendButton;
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';

/// Opens (or focuses) the Lead tab on desktop; the shell sets it.
VoidCallback? openLeadInTab;

/// What the make box can make.
enum MakeKind {
  document('Document', 'filetext'),
  page('Web page', 'web'),
  canvas('Canvas', 'grid');

  const MakeKind(this.label, this.icon);
  final String label;
  final String icon;
}

/// What is typed in the make box, kept while an artifact is open.
class MakeDraft {
  final text = TextEditingController();
  MakeKind kind = MakeKind.document;
  void dispose() => text.dispose();
}

/// The desktop gallery: a make box, then recent work as cards or as a list.
class ArtifactGallery extends StatelessWidget {
  const ArtifactGallery({
    super.key,
    required this.client,
    required this.previews,
    required this.cards,
    required this.grid,
    required this.draft,
    required this.onOpen,
    required this.onMenu,
    required this.onNewCanvas,
    required this.row,
    this.note,
  });

  final DaemonClient client;
  final ArtifactPreviews previews;

  /// The items the header's search and tabs leave.
  final List<ArtifactCard> cards;
  final bool grid;
  final MakeDraft draft;
  final ValueChanged<ArtifactCard> onOpen;
  final void Function(ArtifactCard card, Offset point) onMenu;
  final Future<void> Function(String title) onNewCanvas;

  /// One item of the list view.
  final Widget Function(ArtifactCard card) row;

  /// In place of the items: loading, an error, or nothing to show.
  final Widget? note;

  static const double _side = 24;
  static const double _preview = 172;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final columns = artifactColumns(MediaQuery.sizeOf(context).width);
    return CustomScrollView(
      key: const PageStorageKey('artifacts-gallery'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(_side, 25, _side, 0),
          sliver: SliverToBoxAdapter(
            child: _column(_MakeBox(
                client: client, draft: draft, onNewCanvas: onNewCanvas)),
          ),
        ),
        if (note != null)
          SliverFillRemaining(hasScrollBody: false, child: note)
        else ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(_side, 24, _side, 11),
            sliver: SliverToBoxAdapter(
              child: _column(
                Semantics(
                    header: true,
                    child: Text('Recent',
                        style: readerStrong(13, height: 18 / 13))),
                wide: grid,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(_side, 0, _side, 40),
            sliver: grid
                ? SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 20,
                      mainAxisSpacing: 24,
                      mainAxisExtent: (_preview +
                              10 +
                              scaler.scale(14.5) * 20 / 14.5 +
                              scaler.scale(13) * 18 / 13)
                          .ceilToDouble(),
                    ),
                    itemCount: cards.length,
                    itemBuilder: (_, i) => _GalleryCard(
                      key: ValueKey('artifact-card-${cards[i].id}'),
                      client: client,
                      previews: previews,
                      card: cards[i],
                      height: _preview,
                      onTap: () => onOpen(cards[i]),
                      onMenu: (p) => onMenu(cards[i], p),
                    ),
                  )
                : SliverList.builder(
                    itemCount: cards.length,
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.only(bottom: 1),
                      child: _column(row(cards[i])),
                    ),
                  ),
          ),
        ],
      ],
    );
  }

  static Widget _column(Widget child, {bool wide = false}) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? double.infinity : 704),
          child: SizedBox(width: double.infinity, child: child),
        ),
      );
}

class _MakeBox extends StatefulWidget {
  const _MakeBox(
      {required this.client, required this.draft, required this.onNewCanvas});
  final DaemonClient client;
  final MakeDraft draft;
  final Future<void> Function(String title) onNewCanvas;

  @override
  State<_MakeBox> createState() => _MakeBoxState();
}

class _MakeBoxState extends State<_MakeBox> {
  final _focus = FocusNode(debugLabel: 'make-box');
  bool _sending = false;

  MakeKind get _kind => widget.draft.kind;
  TextEditingController get _text => widget.draft.text;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _pickKind(BuildContext anchor) async {
    final pick = await showAppMenu<MakeKind>(anchor,
        anchor: anchor,
        below: true,
        items: [
          for (final k in MakeKind.values)
            appMenuItem(
                value: k, icon: k.icon, label: k.label, selected: k == _kind),
        ]);
    if (pick != null && mounted) setState(() => widget.draft.kind = pick);
  }

  /// A canvas is made here and opened; anything else goes to Lead as one
  /// message, and the Lead tab opens so the work can be followed.
  Future<void> _make() async {
    final ask = _text.text.trim();
    if (ask.isEmpty) return _focus.requestFocus();
    if (_sending) return;
    setState(() => _sending = true);
    try {
      if (_kind == MakeKind.canvas) {
        await widget.onNewCanvas(ask);
      } else {
        await widget.client.sendAgentMessage(
          toAgentId: 'lead',
          body: 'Please make a ${_kind.label.toLowerCase()}: $ask',
          idempotencyKey: 'make-${DateTime.now().microsecondsSinceEpoch}',
        );
        if (!mounted) return;
        toast(context, 'Sent to Lead');
        openLeadInTab?.call();
      }
      if (mounted) _text.clear();
    } catch (_) {
      if (mounted) {
        toast(context, "Couldn't send that. Try again.", danger: true);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(_typed);
  }

  void _typed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(_MakeBox old) {
    super.didUpdateWidget(old);
    if (old.draft.text != _text) {
      old.draft.text.removeListener(_typed);
      _text.addListener(_typed);
    }
  }

  // The chat box's own pieces: its pill, its edge and fill, its send.
  @override
  Widget build(BuildContext context) {
    final empty = _text.text.trim().isEmpty;
    final row = scaledChrome(context, 30);
    Widget slot(Widget w) =>
        SizedBox(height: row, child: Center(widthFactor: 1, child: w));
    final style = sans(14, height: 20 / 14, color: AppColors.fg1);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          key: const ValueKey('artifacts-make'),
          // A 30 row in 4 of padding and the edge makes a 40 box.
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          decoration: DeskComposerCard.surface,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            slot(Builder(
              builder: (anchor) => _KindLabel(
                _kind.label,
                icon: _kind.icon,
                spoken: 'Make a ${_kind.label}, change type',
                onTap: () => _pickKind(anchor),
              ),
            )),
            const SizedBox(width: 6),
            Expanded(
              child: Padding(
                // Centred on the row while one line; it grows from there.
                padding: EdgeInsets.symmetric(vertical: (row - 20) / 2),
                child: TextField(
                  key: const ValueKey('artifacts-make-field'),
                  controller: _text,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 6,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => unawaited(_make()),
                  style: style,
                  cursorColor: AppColors.fg1,
                  cursorWidth: 1.5,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    border: InputBorder.none,
                    hintText: _kind == MakeKind.canvas
                        ? 'Name the canvas'
                        : 'Describe what to make',
                    hintMaxLines: 1,
                    hintStyle: style.copyWith(
                        color: DeskComposerCard.hintColor,
                        overflow: TextOverflow.ellipsis),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            // Dim until there is something to make, as in the chat.
            slot(AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: empty && !_sending ? 0.4 : 1,
              child: DeskSendButton(
                busy: _sending,
                onTap: empty ? null : () => unawaited(_make()),
              ),
            )),
          ]),
        ),
      ),
    );
  }
}

/// The kind to make: a quiet label with its icon and arrow, filled only on
/// hover.
class _KindLabel extends StatelessWidget {
  const _KindLabel(this.label,
      {required this.icon, required this.spoken, required this.onTap});
  final String label;
  final String icon;
  final String spoken;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: spoken,
        onTap: onTap,
        radius: 15,
        fill: Colors.transparent,
        hoverFill: Desk.secondaryFill,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(icon, size: 15, color: AppColors.fg2),
            const SizedBox(width: 6),
            Text(label,
                maxLines: 1,
                softWrap: false,
                style: sans(13.5, height: 20 / 13.5, color: AppColors.fg2)),
            const SizedBox(width: 4),
            AppIcon('chevron-down', size: 13, color: AppColors.fg3),
          ]),
        ),
      );
}

/// A filled button that opens a menu: "Document", "Version 3".
class ArtifactMenuButton extends StatelessWidget {
  const ArtifactMenuButton(this.label,
      {super.key,
      this.icon,
      this.spoken,
      this.minHeight = 32,
      required this.onTap});
  final String label;
  final String? icon;
  final String? spoken;
  final double minHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: spoken ?? label,
        onTap: onTap,
        radius: 9,
        fill: Desk.secondaryFill,
        outlined: true,
        hoverFill: Desk.tabSelected,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[
                AppIcon(icon!, size: 16, color: AppColors.fg1),
                const SizedBox(width: 8),
              ],
              Text(label,
                  maxLines: 1,
                  softWrap: false,
                  style: sans(icon == null ? 13.5 : 14,
                      height: 20 / (icon == null ? 13.5 : 14),
                      weight: FontWeight.w500,
                      color: AppColors.fg1)),
              const SizedBox(width: 7),
              AppIcon('chevron-down', size: 14, color: AppColors.fg1),
            ]),
          ),
        ),
      );
}

/// A recent item: its own content in a frame, its title, then type and age.
class _GalleryCard extends StatelessWidget {
  const _GalleryCard({
    super.key,
    required this.client,
    required this.previews,
    required this.card,
    required this.height,
    required this.onTap,
    required this.onMenu,
  });
  final DaemonClient client;
  final ArtifactPreviews previews;
  final ArtifactCard card;
  final double height;
  final VoidCallback onTap;
  final void Function(Offset point) onMenu;

  @override
  Widget build(BuildContext context) {
    final meta = [
      card.kindLabel,
      if (card.updatedAt != null) formatCanvasRelativeTime(card.updatedAt!),
    ].join(', ');
    return DeskPress(
      label: '${card.displayTitle}, $meta',
      onTap: onTap,
      onMenu: onMenu,
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedContainer(
            duration: deskFade(context),
            height: height,
            // A fill and no outline, as cards are now; hover lifts the fill.
            decoration: BoxDecoration(
              color: state.hover
                  ? Color.alphaBlend(
                      AppColors.fg1.withValues(alpha: 0.05), Desk.yourFill)
                  : Desk.yourFill,
              borderRadius: BorderRadius.circular(12),
            ),
            foregroundDecoration: deskFocusRing(state.focus, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: _Preview(client: client, previews: previews, card: card),
            ),
          ),
          const SizedBox(height: 8),
          Text(card.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(13,
                  height: 18 / 13, weight: W.label, color: AppColors.fg1)),
          Text(meta,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(12, height: 17 / 12, color: Desk.secondText)),
        ],
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview(
      {required this.client, required this.previews, required this.card});
  final DaemonClient client;
  final ArtifactPreviews previews;
  final ArtifactCard card;

  Widget _type() {
    final type = artifactType(card);
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // The line under the card names the type.
        AppIcon(type.icon, size: 30, color: Desk.secondText),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final thumb = card.thumbUrl ?? '';
    if (thumb.isNotEmpty) {
      return Image(
        image: ResizeImage(client.canvasImage(thumb, rev: card.rev),
            width: (320 * MediaQuery.devicePixelRatioOf(context)).round(),
            policy: ResizeImagePolicy.fit),
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        frameBuilder: (_, child, frame, sync) =>
            sync || frame != null ? child : _type(),
        errorBuilder: (_, __, ___) => _type(),
      );
    }
    if (card.kind != 'document') return _type();
    return FutureBuilder<ArtifactWords?>(
      future: previews.words(card),
      builder: (context, snap) =>
          snap.data == null ? _type() : _words(snap.data!),
    );
  }

  Widget _words(ArtifactWords words) => ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          maxHeight: double.infinity,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 21, 22, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, l) in words.lines.indexed) ...[
                  if (i > 0 && !words.code) const SizedBox(height: 6),
                  if (words.code)
                    Text(l.text,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.clip,
                        style:
                            mono(12, height: 18 / 12, color: Desk.messageBody))
                  else
                    Text(l.text,
                        style: l.heading
                            ? readerStrong(14.5, height: 20 / 14.5)
                            : sans(13,
                                height: 18 / 13, color: Desk.messageBody)),
                ],
              ],
            ),
          ),
        ),
      );
}
