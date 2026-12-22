import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../desk_tokens.dart';
import '../text_size.dart';
import '../theme.dart';
import 'desk_layout.dart';
import 'desk_seam.dart';

/// How long the list takes to slide over the reader in a narrow window.
const Duration kDeskListSlide = Duration(milliseconds: 160);

/// Where the rail and list stand in the window right now.
class DeskShape {
  const DeskShape({
    required this.railWidth,
    required this.listWidth,
    required this.listShown,
    required this.docked,
  });

  final double railWidth;
  final double listWidth;

  /// 0 hidden to 1 fully in place.
  final double listShown;

  /// The list has its own column. Otherwise it is hidden or over the reader.
  final bool docked;
}

/// Lays the rail and list out for a [DeskShape]. The list stays mounted while
/// hidden, so its scroll and filters survive.
class DeskNavLayout extends StatelessWidget {
  const DeskNavLayout(
      {super.key, required this.shape, required this.rail, required this.list});

  final DeskShape shape;
  final Widget rail;
  final Widget list;

  @override
  Widget build(BuildContext context) {
    final hidden = shape.listShown == 0;
    return Stack(children: [
      Positioned(
        left: shape.railWidth - shape.listWidth * (1 - shape.listShown),
        top: 0,
        bottom: 0,
        width: shape.listWidth,
        child: Offstage(
          offstage: hidden,
          child: TickerMode(
            enabled: !hidden,
            child: ExcludeFocus(
              excluding: hidden,
              child: ColoredBox(
                  key: const ValueKey('desk-list-column'),
                  // Docked, a fill would paint over the reader's edge.
                  color: shape.docked
                      ? Colors.transparent
                      : AppColors.windowChrome,
                  child: list),
            ),
          ),
        ),
      ),
      Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: shape.railWidth,
        child: DecoratedBox(
            key: const ValueKey('desk-rail-column'),
            decoration: BoxDecoration(
                color: Desk.stripFill,
                border: Border(right: BorderSide(color: Desk.stripEdge))),
            child: rail),
      ),
    ]);
  }
}

/// The desktop window: rail and list on the ground, the reader raised beside
/// them. In a narrow window the list slides over the reader.
class DeskFrame extends StatefulWidget {
  const DeskFrame({
    super.key,
    required this.nav,
    required this.reader,
    this.listHidden = false,
    this.listOver = false,
    this.toolOpen = false,
    required this.onCloseList,
    this.listChoice,
    this.onListWidth,
    this.onListWidthEnd,
    this.onListWidthReset,
  });

  final Widget Function(BuildContext context, DeskShape shape) nav;
  final Widget reader;

  /// The user hid the docked list.
  final bool listHidden;

  /// Narrow window: the list is open over the reader.
  final bool listOver;

  /// A rail tool's page is open instead of a chat or session.
  final bool toolOpen;
  final VoidCallback onCloseList;

  /// The width the user dragged to, if any.
  final double? listChoice;
  final ValueChanged<double>? onListWidth;
  final VoidCallback? onListWidthEnd;
  final VoidCallback? onListWidthReset;

  @override
  State<DeskFrame> createState() => _DeskFrameState();
}

class _DeskFrameState extends State<DeskFrame>
    with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(
      vsync: this, duration: kDeskListSlide, value: widget.listOver ? 1 : 0);
  late final _curve = CurvedAnimation(
      parent: _slide, curve: Motion.enter, reverseCurve: Motion.reverse);

  @override
  void didUpdateWidget(DeskFrame old) {
    super.didUpdateWidget(old);
    if (old.listOver == widget.listOver) return;
    if (reduceMotion(context)) {
      _slide.value = widget.listOver ? 1 : 0;
    } else {
      widget.listOver ? _slide.forward() : _slide.reverse();
    }
  }

  DeskStage? _stage;

  void _report(DeskStage stage) {
    if (stage == _stage) return;
    _stage = stage;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) DeskSeam.instance.stage.value = _stage;
    });
  }

  @override
  void dispose() {
    if (DeskSeam.instance.stage.value == _stage) {
      DeskSeam.instance.stage.value = null;
    }
    _curve.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final textScale = desktopTextScale(context);
    final rail = deskRailWidth(textScale);
    return ColoredBox(
      color: AppColors.windowChrome,
      child: LayoutBuilder(builder: (context, box) {
        final narrow = deskNarrow(box.maxWidth, textScale: textScale);
        final list = deskListWidth(box.maxWidth, widget.listChoice, rail: rail);
        final docked = !narrow && !widget.listHidden;
        final left = rail + (docked ? list + kDeskReaderGap : kDeskStripGap);
        _report((
          reader: Rect.fromLTRB(
              left,
              kDeskReaderInset,
              box.maxWidth - kDeskReaderInset,
              box.maxHeight - kDeskReaderInset),
          listShown: docked || (narrow && widget.listOver),
          toolOpen: widget.toolOpen,
        ));
        return FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Stack(children: [
            Positioned(
              left: left,
              top: kDeskReaderInset,
              right: kDeskReaderInset,
              bottom: kDeskReaderInset,
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(2),
                child: Semantics(
                  sortKey: const OrdinalSortKey(2),
                  container: true,
                  child: FocusTraversalGroup(
                      child: DeskReaderSurface(child: widget.reader)),
                ),
              ),
            ),
            if (narrow && widget.listOver)
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey('desk-list-barrier'),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: widget.onCloseList,
                ),
              ),
            AnimatedBuilder(
              animation: _curve,
              builder: (context, _) {
                final shown = docked
                    ? 1.0
                    : (narrow ? _curve.value.clamp(0.0, 1.0) : 0.0);
                return Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: rail + (shown > 0 ? list : 0),
                  child: FocusTraversalOrder(
                    order: const NumericFocusOrder(1),
                    child: Semantics(
                      sortKey: const OrdinalSortKey(1),
                      container: true,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                            boxShadow: narrow && shown > 0
                                ? Desk.readerShadow
                                : const []),
                        child: FocusTraversalGroup(
                          child: widget.nav(
                              context,
                              DeskShape(
                                  railWidth: rail,
                                  listWidth: list,
                                  listShown: shown,
                                  docked: docked)),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            if (docked)
              Positioned(
                left: rail + list - 4,
                top: 0,
                bottom: 0,
                width: 8,
                child: _ListResizeHandle(
                  key: const ValueKey('sidebar-resize-handle'),
                  onDrag: widget.onListWidth == null
                      ? null
                      : (dx) => widget.onListWidth!(deskListChoice(
                          box.maxWidth,
                          (list + dx)
                              .clamp(kDeskListMinWidth, kDeskListMaxWidth))),
                  onEnd: widget.onListWidthEnd,
                  onReset: widget.onListWidthReset,
                ),
              ),
          ]),
        );
      }),
    );
  }
}

/// The one raised surface in the window.
class DeskReaderSurface extends StatelessWidget {
  const DeskReaderSurface({super.key, required this.child});
  final Widget child;

  static const double radius = 14;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        key: const ValueKey('shell-panes'),
        decoration: BoxDecoration(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            ...Desk.readerShadow,
            BoxShadow(color: Desk.readerRing, spreadRadius: 1),
          ],
        ),
        child: ClipRRect(
            borderRadius: BorderRadius.circular(radius), child: child),
      );
}

class _ListResizeHandle extends StatefulWidget {
  const _ListResizeHandle({super.key, this.onDrag, this.onEnd, this.onReset});

  /// Pointer travel since the drag began.
  final ValueChanged<double>? onDrag;
  final VoidCallback? onEnd;
  final VoidCallback? onReset;

  @override
  State<_ListResizeHandle> createState() => _ListResizeHandleState();
}

class _ListResizeHandleState extends State<_ListResizeHandle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragUpdate:
              widget.onDrag == null ? null : (d) => widget.onDrag!(d.delta.dx),
          onHorizontalDragEnd:
              widget.onEnd == null ? null : (_) => widget.onEnd!(),
          onHorizontalDragCancel: widget.onEnd,
          onDoubleTap: widget.onReset,
          child: Center(
            child: SizedBox(
              width: 2,
              height: double.infinity,
              child: ColoredBox(
                  color: _hover ? AppColors.border2 : Colors.transparent),
            ),
          ),
        ),
      );
}
