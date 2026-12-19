import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../canvas/artifact_cards.dart';
import '../canvas/canvas_models.dart' show formatCanvasRelativeTime;
import '../theme.dart';
import '../widgets.dart';
import 'artifact_placeholder.dart';
import 'artifact_viewer.dart' show ArtifactImage;

/// Opens (or focuses) the Lead tab on desktop; the shell sets it.
VoidCallback? openLeadInTab;

/// What the create box can make.
enum MakeKind {
  document('Document', 'filetext'),
  page('Web page', 'web'),
  canvas('Canvas', 'grid');

  const MakeKind(this.label, this.icon);
  final String label;
  final String icon;
}

/// Desktop Artifacts home: a create box on top, then recent work as a grid
/// of thumbnails or a list. Choosing an item hands it back through [onOpen],
/// where the page shows it beside the list.
class ArtifactsMakeHome extends StatefulWidget {
  const ArtifactsMakeHome({
    super.key,
    required this.client,
    required this.cards,
    required this.total,
    required this.grid,
    required this.onOpen,
    required this.onNewCanvas,
    required this.list,
  });

  final DaemonClient client;

  /// The recent items after the header's search and kind filters.
  final List<ArtifactCard> cards;

  /// Every item, before filters, so an empty library reads differently from
  /// a search with no match.
  final int total;
  final bool grid;
  final ValueChanged<ArtifactCard> onOpen;
  final Future<void> Function(String title) onNewCanvas;

  /// The list view, shown in place of the grid.
  final Widget list;

  @override
  State<ArtifactsMakeHome> createState() => _ArtifactsMakeHomeState();
}

class _ArtifactsMakeHomeState extends State<ArtifactsMakeHome> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'make-box');
  MakeKind _kind = MakeKind.document;
  bool _sending = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _pickKind(BuildContext anchor) async {
    final pick = await showAppMenu<MakeKind>(anchor,
        anchor: anchor,
        below: true,
        minWidth: 180,
        items: [
          for (final k in MakeKind.values)
            appMenuItem(
                value: k, icon: k.icon, label: k.label, selected: k == _kind),
        ]);
    if (pick != null) setState(() => _kind = pick);
  }

  /// A canvas is made here and opened; anything else goes to Lead as one
  /// message, and the Lead tab opens so the work can be followed.
  Future<void> _make() async {
    final ask = _text.text.trim();
    if (ask.isEmpty || _sending) return;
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
      _text.clear();
    } catch (e) {
      if (mounted) toast(context, '$e', danger: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _createBox() => Container(
        key: const ValueKey('artifacts-make'),
        padding: const EdgeInsets.fromLTRB(32, 30, 32, 32),
        decoration: BoxDecoration(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(R.of(14)),
        ),
        child: Column(children: [
          Text('Make something',
              style: sans(20, weight: W.title, color: AppColors.fg1)),
          const SizedBox(height: 6),
          Text('Describe it, and Lead hands it to the right agent.',
              style: sans(13, color: AppColors.fg3)),
          const SizedBox(height: 20),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Container(
              height: 48,
              padding: const EdgeInsets.only(left: 8, right: 6),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(children: [
                Builder(
                  builder: (anchor) => _KindChip(
                      kind: _kind, onTap: () => _pickKind(anchor)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    key: const ValueKey('artifacts-make-field'),
                    controller: _text,
                    focusNode: _focus,
                    onSubmitted: (_) => unawaited(_make()),
                    onChanged: (_) => setState(() {}),
                    style: sans(14, color: AppColors.fg1),
                    cursorColor: AppColors.fg1,
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: _kind == MakeKind.canvas
                          ? 'Name the canvas'
                          : 'Describe what to make',
                      hintStyle: sans(14, color: AppColors.fg3),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _SendButton(
                  enabled: _text.text.trim().isNotEmpty && !_sending,
                  onTap: () => unawaited(_make()),
                ),
              ]),
            ),
          ),
        ]),
      );

  Widget _grid() {
    final cards = widget.cards;
    if (cards.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Text(
              widget.total == 0
                  ? 'Nothing made yet. What you and your agents make shows up here.'
                  : 'Nothing matches your search.',
              style: sans(13, color: AppColors.fg3)),
        ),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      const gap = 16.0;
      final cols = (box.maxWidth / 230).floor().clamp(2, 6);
      final w = (box.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(spacing: gap, runSpacing: 20, children: [
        for (final c in cards)
          SizedBox(
            width: w,
            child: _Thumb(
                client: widget.client, card: c, onTap: () => widget.onOpen(c)),
          ),
      ]);
    });
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          sliver: SliverToBoxAdapter(child: _createBox()),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 12),
          sliver: SliverToBoxAdapter(
            child: Text('Recent',
                style: sans(14, weight: W.title, color: AppColors.fg1)),
          ),
        ),
        if (widget.grid)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
            sliver: SliverToBoxAdapter(child: _grid()),
          )
        else
          SliverFillRemaining(hasScrollBody: true, child: widget.list),
      ]);
}

class _KindChip extends StatefulWidget {
  const _KindChip({required this.kind, required this.onTap});
  final MakeKind kind;
  final VoidCallback onTap;

  @override
  State<_KindChip> createState() => _KindChipState();
}

class _KindChipState extends State<_KindChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Make a ${widget.kind.label}, change kind',
        excludeSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: Motion.quick,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: _hover ? AppColors.surface3 : AppColors.surface1,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                AppIcon(widget.kind.icon, size: 14, color: AppColors.fg2),
                const SizedBox(width: 6),
                Text(widget.kind.label,
                    style: sans(13, weight: W.label, color: AppColors.fg1)),
                const SizedBox(width: 4),
                AppIcon('chevron-down', size: 11, color: AppColors.fg3),
              ]),
            ),
          ),
        ),
      );
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.enabled, required this.onTap});
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: enabled,
        label: 'Make it',
        excludeSemantics: true,
        child: MouseRegion(
          cursor:
              enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            onTap: enabled ? onTap : null,
            child: AnimatedContainer(
              duration: Motion.quick,
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: enabled ? AppColors.fg1 : AppColors.surface3,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: AppIcon('arrow-up',
                    size: 16,
                    color: enabled ? AppColors.bg : AppColors.fg3),
              ),
            ),
          ),
        ),
      );
}

/// One recent item: a thumbnail (the image itself for images, the kind's
/// mark for the rest), its title, then kind and age.
class _Thumb extends StatefulWidget {
  const _Thumb({required this.client, required this.card, required this.onTap});
  final DaemonClient client;
  final ArtifactCard card;
  final VoidCallback onTap;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.card;
    final placeholder = Center(
        child: ArtifactPlaceholder(kind: c.kind, name: c.title, width: 44));
    final thumb = c.kind == 'image' && (c.thumbUrl ?? '').isNotEmpty
        ? ArtifactImage(
            client: widget.client,
            url: c.thumbUrl!,
            alignment: Alignment.topCenter,
            fallback: placeholder)
        : placeholder;
    final when = c.updatedAt == null
        ? ''
        : formatCanvasRelativeTime(c.updatedAt!);
    return Semantics(
      button: true,
      label: '${c.kindLabel} ${c.displayTitle}',
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 10,
                  child: AnimatedContainer(
                    duration: Motion.quick,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: _hover ? AppColors.surface2 : AppColors.surface1,
                      borderRadius: BorderRadius.circular(R.of(10)),
                    ),
                    child: thumb,
                  ),
                ),
                const SizedBox(height: 8),
                Text(c.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13, weight: W.label, color: AppColors.fg1)),
                const SizedBox(height: 2),
                Text(when.isEmpty ? c.kindLabel : '${c.kindLabel} · $when',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12, color: AppColors.fg3, tabular: true)),
              ]),
        ),
      ),
    );
  }
}
