import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../desk_tokens.dart';
import '../text_size.dart';
import '../theme.dart';
import '../platform.dart';
import 'desk_layout.dart';
import 'desk_lights.dart';
import 'desk_regions.dart';
import 'desk_seam.dart';
import 'resize_band.dart';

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
                  color: shape.docked ? Colors.transparent : Desk.ground,
                  child: _inOrder(
                      2,
                      DeskLightsClear(
                          left: deskListLightsClear(shape.railWidth),
                          child: DeskRegion(DeskPlace.list, child: list)))),
            ),
          ),
        ),
      ),
      Positioned(
        left: 0,
        // On a Mac the strip starts under the header row that holds the
        // window buttons, so they sit on the header, not on the strip.
        top: kMacOS ? kDeskHeaderHeight : 0,
        bottom: 0,
        width: shape.railWidth,
        // Glass: a list sliding in from under it shows through, blurred, and
        // a faint light along its edge stands in for a line.
        child: shape.docked
            // Beside the list, the strip is the same glass as the list.
            ? KeyedSubtree(
                key: const ValueKey('desk-rail-column'),
                child: _inOrder(1, DeskRegion(DeskPlace.rail, child: rail)))
            : ClipRRect(
          key: const ValueKey('desk-rail-column'),
          borderRadius: kMacOS
              ? const BorderRadius.only(topRight: Radius.circular(12))
              : BorderRadius.zero,
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: DecoratedBox(
                decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Desk.stripGlassTop,
                          Desk.stripFill.withValues(alpha: 0.86),
                        ]),
                    borderRadius: kMacOS
                        ? const BorderRadius.only(
                            topRight: Radius.circular(12))
                        : null,
                    border: kMacOS
                        ? null
                        : Border(right: BorderSide(color: Desk.stripGlassEdge))),
                child: _inOrder(1, DeskRegion(DeskPlace.rail, child: rail))),
          ),
        ),
      ),
    ]);
  }

  /// The whole strip comes before the list; by position alone they interleave.
  static Widget _inOrder(double at, Widget column) => FocusTraversalOrder(
        order: NumericFocusOrder(at),
        child: Semantics(
          sortKey: OrdinalSortKey(at),
          container: true,
          child: FocusTraversalGroup(child: column),
        ),
      );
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

/// What a Mac shows behind the glass, for pictures taken in tests.
@visibleForTesting
Widget? debugBackdrop;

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

  /// The frame whose stage the seam holds. Two frames can report equal stages.
  static _DeskFrameState? _onStage;

  void _report(DeskStage stage) {
    if (stage == _stage) return;
    _stage = stage;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onStage = this;
      DeskSeam.instance.stage.value = _stage;
    });
  }

  @override
  void dispose() {
    // A reader kept by its key can still listen, and the tree is locked here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_onStage != this) return;
      _onStage = null;
      DeskSeam.instance.stage.value = null;
    });
    _curve.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final textScale = desktopTextScale(context);
    final rail = deskRailWidth(textScale);
    final ground = ColoredBox(
      color: Desk.ground,
      child: LayoutBuilder(builder: (context, box) {
        final narrow = deskNarrow(box.maxWidth, textScale: textScale);
        final list = deskListWidth(box.maxWidth, widget.listChoice, rail: rail);
        final docked = !narrow && !widget.listHidden;
        final left = rail + (docked ? list + kDeskReaderGap : kDeskStripGap);
        // With no list beside it, the reader starts below the window buttons,
        // which reach past the narrow strip.
        final top = kMacOS && !docked && left < kMacLightsRight + kMacLightsGap
            ? kDeskReaderUnderLights
            : kDeskReaderInset;
        _report((
          // A floating list obscures part of the reader while open.
          reader: Rect.fromLTRB(
              narrow && widget.listOver ? rail + list : left,
              top,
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
              top: top,
              right: kDeskReaderInset,
              bottom: kDeskReaderInset,
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(2),
                child: Semantics(
                  sortKey: const OrdinalSortKey(2),
                  container: true,
                  child: FocusTraversalGroup(
                      child: DeskReaderSurface(
                          child: DeskRegion(DeskPlace.reader,
                              child: widget.reader))),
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
                          policy: OrderedTraversalPolicy(),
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
                left: rail + list - ResizeBand.width / 2,
                top: 0,
                bottom: 0,
                child: ResizeBand(
                  key: const ValueKey('sidebar-resize-handle'),
                  clearTop: 44,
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
    final backdrop = debugBackdrop;
    return backdrop == null
        ? ground
        : Stack(children: [Positioned.fill(child: backdrop), Positioned.fill(child: ground)]);
  }
}

/// The one raised surface in the window.
class DeskReaderSurface extends StatelessWidget {
  const DeskReaderSurface({super.key, required this.child});
  final Widget child;

  static const double radius = 14;

  /// Between the chat's card and the side panel's.
  static const double gap = 8;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Rect?>(
        valueListenable: DeskSeam.instance.panel,
        builder: (context, panel, child) => CustomPaint(
          key: const ValueKey('shell-panes'),
          painter: _ReaderCards(
            panel: panel,
            origin: () => _origin(context),
            fill: AppColors.surface1,
            ring: Desk.readerRing,
          ),
          child: ClipPath(
              clipper: _ReaderClip(panel, () => _origin(context)),
              child: child),
        ),
        child: child,
      );

  static Offset? _origin(BuildContext context) {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize && box.attached
        ? box.localToGlobal(Offset.zero)
        : null;
  }
}

/// The chat's card, and the side panel's beside it when one is open: one
/// shape, cut by [DeskReaderSurface.gap] down the panel's left edge.
Path _readerShape(Size size, Rect? panel, Offset? origin) {
  const r = Radius.circular(DeskReaderSurface.radius);
  final whole = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, r));
  if (panel == null || origin == null) return whole;
  final p = panel.shift(-origin);
  // Only a panel along the reader's right edge splits it.
  if ((p.right - size.width).abs() > 2 ||
      p.left <= 40 ||
      p.top >= size.height - 40) {
    return whole;
  }
  const gap = DeskReaderSurface.gap;
  final top = p.top.clamp(0.0, size.height);
  final shape = Path()
    ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTRB(0, 0, p.left - gap, size.height), r))
    ..addRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(p.left, top, size.width, size.height), r));
  if (top <= 0) return shape;
  // What sits above the panel, like the tabs, spans both.
  final band = Path()
    ..addRRect(RRect.fromRectAndCorners(
        Rect.fromLTRB(0, 0, size.width, top + DeskReaderSurface.radius),
        topLeft: r,
        topRight: r));
  return Path.combine(PathOperation.union, shape, band);
}

class _ReaderCards extends CustomPainter {
  _ReaderCards(
      {required this.panel,
      required this.origin,
      required this.fill,
      required this.ring});
  final Rect? panel;
  final Offset? Function() origin;
  final Color fill, ring;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _readerShape(size, panel, origin());
    for (final s in Desk.readerShadow) {
      canvas.drawPath(shape.shift(s.offset), s.toPaint());
    }
    canvas.drawPath(shape, Paint()..color = fill);
    canvas.drawPath(
        shape,
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_ReaderCards old) => true;
}

class _ReaderClip extends CustomClipper<Path> {
  _ReaderClip(this.panel, this.origin);
  final Rect? panel;
  final Offset? Function() origin;

  @override
  Path getClip(Size size) => _readerShape(size, panel, origin());

  @override
  bool shouldReclip(_ReaderClip old) => true;
}
