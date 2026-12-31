import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'density.dart' show CentredPiece, TranscriptGrid, kInlineIconGap;
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../media_views.dart';
import '../../tap_detector.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../../desk_tokens.dart';

/// The tallest a picture stands in the chat, so the conversation keeps most
/// of the room: about two lines of messages shorter than the old cards.
const double kStackMaxHeight = 308;
const double kStackMaxWidth = 500;

/// The card size several previews share: about 400 by 308 points.
const double kStackCardWidth = 400;
const double kStackCardShape = 1.3;

/// A card with no preview: about the size of its name and kind.
const double kStackPlainWidth = 360;
const double kStackPlainHeight = 60;

/// A picture sits in a light print frame; a page, a document or a video is
/// the preview alone, with rounded corners and one thin outline.

/// One thing an agent showed: a picture, a page or any other file.
typedef StackItem = ({String path, String caption});

/// What an agent showed, as one stack in the middle of the chat: the front
/// picture large, the next two peeking out behind, arrows, a grid button
/// and "1 of 10" under it. A click opens the front one at full size; the
/// grid spreads everything out; flipping sends the front one to the back.
class PictureStack extends StatefulWidget implements CentredPiece {
  const PictureStack({
    super.key,
    required this.client,
    required this.items,
    required this.onOpen,
    this.onDownload,
    this.cover,
    this.meta,
    this.plain,
    this.picture,
    this.framed,
  });

  final DaemonClient client;
  final List<StackItem> items;
  final void Function(StackItem item) onOpen;
  final void Function(StackItem item)? onDownload;

  /// The front of a card that is not a file on the machine, such as an
  /// artifact: its own preview, or a plain sheet with its name. Null for a
  /// file, which shows the picture or a cover.
  /// [onSize] takes the preview's own size, such as a picture's, once it
  /// is known, so the card takes its shape.
  final Widget? Function(StackItem item, bool small, ValueChanged<Size> onSize)?
      cover;

  /// Quiet words after the name under the stack, such as "Web page · v2".
  final String Function(StackItem item)? meta;

  /// Items with no preview: a small card that shows its own name and kind,
  /// with no frame and no name line under it.
  final bool Function(StackItem item)? plain;

  /// Whether an item shows its content, so no name goes under it: what it
  /// shows says what it is. Defaults to picture files on the machine.
  final bool Function(StackItem item)? picture;

  /// Whether an item is a picture, in a light print frame. Defaults to
  /// picture files on the machine.
  final bool Function(StackItem item)? framed;

  @override
  State<PictureStack> createState() => _PictureStackState();
}

class _PictureStackState extends State<PictureStack>
    with TickerProviderStateMixin {
  int _front = 0;

  /// +1 flipping forward, -1 back, while [_flip] runs.
  int _way = 0;
  AnimationController? _flip;
  AnimationController? _spread;
  bool _grid = false;
  bool _hover = false;
  final _focus = FocusNode(debugLabel: 'pictures');
  final _sizes = <String, Size>{};
  final _failed = <String>{};

  List<StackItem> get _items => widget.items;
  bool get _many => _items.length > 1;

  /// Small cards only when every one is: in a stack with previews, a card
  /// with none takes the stack's size and its name goes under it.
  bool _isPlain(StackItem i) =>
      widget.plain != null && _items.every(widget.plain!);

  void _sized(StackItem item, Size s) {
    if (_sizes[item.path] == s) return;
    // A picture already in memory can say its size outside a frame: ask
    // for one, so the card takes its shape at once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _sizes[item.path] = s);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void dispose() {
    _flip?.dispose();
    _spread?.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _go(int by) {
    if (!_many || _grid) return;
    // The first has none before it and the last none after, as the dimmed
    // arrows show.
    final to = _front + by;
    if (to < 0 || to >= _items.length) return;
    if (_flip != null) {
      // Halfway through one flip: land it, then start the next.
      _land();
    }
    if (_still) {
      setState(() => _front = (_front + by) % _items.length);
      return;
    }
    _way = by;
    final c = _flip = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 300));
    c.addListener(() => setState(() {}));
    c.forward().whenComplete(() {
      if (_flip == c) _land();
    });
    setState(() {});
  }

  void _land() {
    final c = _flip;
    _flip = null;
    c?.dispose();
    if (!mounted) return;
    setState(() {
      _front = (_front + _way) % _items.length;
      if (_front < 0) _front += _items.length;
      _way = 0;
    });
  }

  void _toggleGrid([int? pick]) {
    final opening = !_grid;
    if (_still) {
      setState(() {
        _grid = opening;
        if (pick != null) _front = pick;
      });
      return;
    }
    final c = _spread ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 280),
        value: _grid ? 1 : 0)
      ..addListener(() => setState(() {}));
    setState(() {
      _grid = opening;
      if (pick != null) _front = pick;
    });
    (opening ? c.forward() : c.reverse()).whenComplete(() {
      if (!mounted || _spread != c || c.isAnimating) return;
      if (c.value == 0) {
        c.dispose();
        _spread = null;
        setState(() {});
      }
    });
  }

  /// The front card's size: the picture's own shape, within the limits.
  Size _box(double maxW, [int? index]) {
    final w = math.min(maxW, kStackMaxWidth);
    final item = _items[index ?? _front];
    if (_isPlain(item))
      return Size(math.min(w, kStackPlainWidth), kStackPlainHeight);
    // Several share one card size, fanned out behind each other, each
    // filled edge to edge with what it shows: the first one's own shape,
    // so a stack of screenshots shows each whole.
    if (_many && !_items.every(_isPlain)) {
      final cw = math.min(w, kStackCardWidth);
      final first = _sizes[_items.first.path];
      if (first == null || first.isEmpty || _isPlain(_items.first)) {
        return Size(cw, cw / kStackCardShape);
      }
      final k = math.min(cw / first.width, kStackMaxHeight / first.height);
      return Size(first.width * k, first.height * k);
    }
    final s = _sizes[item.path];
    if (s == null || s.isEmpty) {
      return Size(math.min(w, 420), math.min(kStackMaxHeight, 420 * .62));
    }
    final k = math.min(w / s.width, kStackMaxHeight / s.height);
    return Size(s.width * math.min(k, 1.6), s.height * math.min(k, 1.6));
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowRight) {
      _go(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft) {
      _go(-1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.space) {
      widget.onOpen(_items[_front]);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyG && _many) {
      _toggleGrid();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// A lone picture that could not load: the small line, as before.
  ///
  /// The stack starts on the text line, so the line steps back to put its
  /// icon on the icon line and its words on the text line, as a note's.
  Widget _failedLine() => Transform.translate(
      offset: Offset(-(TranscriptGrid.of(context).card - TranscriptGrid.of(context).iconLeft), 0),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
            width: 16,
            child: Center(
                child: AppIcon('image', size: 12, color: AppColors.fg3))),
        const SizedBox(width: kInlineIconGap),
        Text('Couldn\u2019t load the picture',
            style: sans(12, height: 18 / 12, color: AppColors.fg3)),
        const SizedBox(width: 10),
        TapDetector(
          onTap: () {
            imageCache.evict(widget.client.imageProvider(_items.first.path));
            setState(_failed.clear);
          },
          child: Text('Try again',
              style: sans(12, height: 18 / 12, color: AppColors.fg1)),
        ),
      ]));

  @override
  Widget build(BuildContext context) {
    if (!_many && _failed.contains(_items.first.path)) {
      return Align(alignment: Alignment.centerLeft, child: _failedLine());
    }
    return LayoutBuilder(builder: (context, c) {
      final box = _box(c.maxWidth);
      final spread = _spread?.value ?? (_grid ? 1.0 : 0.0);
      final cols = math.max(2, math.min(4, (c.maxWidth / 132).floor()));
      final cell = Size(
          (math.min(c.maxWidth, kStackMaxWidth + 60) - 8 * (cols - 1)) / cols,
          82);
      final rows = (_items.length / cols).ceil();
      final gridH = rows * cell.height + (rows - 1) * 8;
      // Room for the cards peeking out behind the front one.
      // Many of mixed shapes: the stage keeps the tallest one's height, so
      // flipping never moves the chat under it.
      var tallest = box.height;
      if (_many) {
        for (var i = 0; i < _items.length; i++) {
          tallest = math.max(tallest, _box(c.maxWidth, i).height);
        }
      }
      final stackH = tallest + (_many ? 14 : 0);
      final h =
          ui.lerpDouble(stackH, gridH, Curves.easeOutCubic.transform(spread))!;
      final gridW = cols * cell.width + (cols - 1) * 8;
      // A preview sits in the middle of the column, one or several, with
      // the others fanned out behind it; small cards with no preview line
      // up with the text.
      // Centred on the chat column, not on the room left after a face.
      final shift = StackOffset.of(context);
      final lead = _items.every(_isPlain)
          ? 0.0
          : math.max(0.0, (c.maxWidth - shift - box.width) / 2);
      final stage = SizedBox(
        width: c.maxWidth,
        height: h,
        child: Stack(
            clipBehavior: Clip.none,
            children: _cards(box, c.maxWidth, spread, cell, cols, gridW, lead)),
      );
      return Focus(
        focusNode: _focus,
        onKeyEvent: _key,
        child: Semantics(
          container: true,
          label: _many
              ? '${_items.length} pictures and files, '
                  '${_front + 1} of ${_items.length}: ${_name(_items[_front])}'
              : _name(_items[_front]),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MouseRegion(
                  onEnter: (_) => setState(() => _hover = true),
                  onExit: (_) => setState(() => _hover = false),
                  child: stage,
                ),
                // No name under the cards: the card shows what it is. Only
                // the arrows and the count, under the front card, centred.
                // They take their own width, centred under the front card
                // (or the grid), and never squeeze to a narrow card's width.
                if (_many)
                  _CentreOn(
                    key: const ValueKey('stack-controls'),
                    x: _grid ? c.maxWidth / 2 : lead + box.width / 2,
                    child: _controls(),
                  ),
              ]),
        ),
      );
    });
  }

  String _name(StackItem i) =>
      i.caption.trim().isNotEmpty ? i.caption.trim() : baseName(i.path);

  /// Where card [slot] sits in the stack: 0 in front, 1 to 3 behind, 4
  /// hidden behind those.
  ({Offset at, double turn, double scale, double fade}) _slot(double s) {
    // Fanned out to the right behind the front one, a little more each.
    const at = [
      Offset.zero,
      Offset(10, 2),
      Offset(20, 4),
      Offset(30, 7),
      Offset(34, 9)
    ];
    const turn = [0.0, .022, .042, .062, .07];
    const scale = [1.0, .986, .972, .958, .944];
    const fade = [1.0, 1.0, 1.0, 1.0, 0.0];
    final i = s.floor().clamp(0, 3);
    final f = (s - i).clamp(0.0, 1.0);
    return (
      at: Offset.lerp(at[i], at[i + 1], f)!,
      turn: ui.lerpDouble(turn[i], turn[i + 1], f)!,
      scale: ui.lerpDouble(scale[i], scale[i + 1], f)!,
      fade: ui.lerpDouble(fade[i], fade[i + 1], f)!,
    );
  }

  List<Widget> _cards(Size box, double width, double spread, Size cell,
      int cols, double gridW, double left) {
    final n = _items.length;
    final t = Curves.easeInOutCubic.transform(_flip?.value ?? 0);
    // The front one and up to three behind it.
    final show = math.min(n, 5);
    final out = <(double z, Widget w)>[];
    final gridLeft = math.max(0.0, (width - gridW) / 2);
    final g = Curves.easeOutCubic.transform(spread);
    for (var k = 0; k < (spread > 0 ? n : show); k++) {
      final idx = (_front + k) % n;
      // Its place in the stack as the flip moves it along.
      double s = k.toDouble();
      var leaving = false;
      if (_way > 0) {
        if (k == 0) {
          leaving = true;
          s = 0;
        } else {
          s = k - t;
        }
      } else if (_way < 0) {
        s = k + t;
      }
      var slot = _slot(s.clamp(0, 4));
      var z = -s;
      var at = slot.at;
      var turn = slot.turn;
      var scale = slot.scale;
      if (leaving) {
        // The front one slides out to the right, then tucks in behind.
        final out1 = math.sin(t * math.pi);
        at = Offset(box.width * .42 * out1, 10 * t);
        turn = .05 * out1;
        scale = 1 - .06 * t;
        z = t < .5 ? 1 : -3.5;
      }
      if (_way < 0 && k == n - 1 || (_way < 0 && k == show - 1 && n > show)) {
        // Going back, the hindmost one comes out and over to the front.
      }
      var rect = Rect.fromLTWH(left + at.dx, at.dy, box.width, box.height);
      var fade = leaving ? 1.0 : slot.fade;
      if (k >= show) fade = 0;
      if (g > 0) {
        final r = k ~/ cols, col = k % cols;
        final cellRect = Rect.fromLTWH(gridLeft + col * (cell.width + 8),
            r * (cell.height + 8), cell.width, cell.height);
        // Each one from where it sits in the stack to its place in the grid.
        final from = k < show
            ? rect
            : Rect.fromCenter(
                center: rect.center,
                width: box.width * .9,
                height: box.height * .9);
        rect = Rect.lerp(from, cellRect, g)!;
        turn = ui.lerpDouble(turn, 0, g)!;
        scale = ui.lerpDouble(scale, 1, g)!;
        fade = ui.lerpDouble(fade, 1, math.min(1, g * 1.5))!;
        z = -k.toDouble();
      }
      if (fade <= 0) continue;
      final front = k == 0 && _way == 0 && g == 0;
      out.add((
        z,
        Positioned.fromRect(
          key: ValueKey(_items[idx].path),
          rect: rect,
          child: Opacity(
            opacity: fade,
            child: Transform.rotate(
              angle: turn,
              child: Transform.scale(
                scale: scale,
                child: _card(idx,
                    front: front,
                    small: g > .5,
                    depth: (leaving ? t * t * 3 : s.clamp(0, 3)) * (1 - g)),
              ),
            ),
          ),
        )
      ));
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final e in out) e.$2];
  }

  Widget _card(int idx,
      {required bool front, required bool small, double depth = 0}) {
    final item = _items[idx];
    final dark = Theme.of(context).brightness == Brightness.dark;
    // A soft grey print in front; each one further back is dimmer, so the
    // stack reads as depth and not as empty outlines.
    final far = (depth / 2).clamp(0.0, 1.0);
    final frame = dark
        ? Color.lerp(const Color(0xFFDCDDE0), const Color(0xFF7A7C82), far)!
        : Color.lerp(const Color(0xFFF7F7F8), const Color(0xFFCDCFD4), far)!;
    // The ones behind are dimmed well down, so a bright page there doesn't
    // outshine the one in front.
    final back = depth.clamp(0.0, 1.0), further = (depth - 1).clamp(0.0, 1.0);
    final dim = (dark ? AppColors.pageCanvas : Colors.white).withValues(
        alpha: (dark ? .3 : .22) * back + (dark ? .12 : .1) * further);
    final own = widget.cover?.call(item, small, (s) => _sized(item, s));
    final framed = !_isPlain(item) &&
        (widget.framed?.call(item) ??
            mediaKindOf(item.path) == MediaKind.image);
    final pic = own ??
        (mediaKindOf(item.path) == MediaKind.image
            ? _Pic(
                key: ValueKey('pic ${item.path}'),
                client: widget.client,
                path: item.path,
                onSize: (s) => _sized(item, s),
                onFailed: () => setState(() => _failed.add(item.path)))
            : _Page(item: item, small: small));
    final radius = BorderRadius.circular(framed ? 6 : 12);
    Widget card = DecoratedBox(
      // One thin outline, the same on every preview, over its edge.
      position: DecorationPosition.foreground,
      decoration: framed
          ? const BoxDecoration()
          : BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                  color: AppColors.fg1.withValues(alpha: dark ? .12 : .10))),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: framed ? frame : Desk.cardFill,
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: dark ? .45 : .12),
                blurRadius: front ? (framed ? 18 : 10) : 8,
                offset: Offset(0, framed ? 4 : 2)),
          ],
        ),
        child: Padding(
          padding: EdgeInsets.all(framed && !small ? 4 : 0),
          child: ClipRRect(
              borderRadius: BorderRadius.circular(framed ? 2.5 : 12),
              child: SizedBox.expand(child: pic)),
        ),
      ),
    );
    if (depth > 0) {
      card = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(color: dim, borderRadius: radius),
        child: card,
      );
    }
    if (_spread != null || _grid) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: TapDetector(onTap: () => _toggleGrid(idx), child: card),
      );
    }
    if (!front) return card;
    if (_isPlain(item)) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: TapDetector(onTap: () => widget.onOpen(item), child: card),
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Stack(fit: StackFit.expand, children: [
        TapDetector(onTap: () => widget.onOpen(item), child: card),
        // A small control on hover: open and download, together.
        Positioned(
          top: 10,
          right: 10,
          child: AnimatedOpacity(
            opacity: _hover ? 1 : 0,
            duration: const Duration(milliseconds: 120),
            child: _HoverControl(
              onOpen: () => widget.onOpen(item),
              onDownload: widget.onDownload == null
                  ? null
                  : () => widget.onDownload!(item),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _controls() {
    final quiet =
        sans(13, height: 18 / 13, color: AppColors.fg2, tabular: true);
    Widget button(String icon, String tip, VoidCallback? onTap,
            {bool on = false}) =>
        DeskTipButton(icon: icon, tip: tip, onTap: onTap, on: on);
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        button('chevron-left', 'Previous',
            _grid || _front == 0 ? null : () => _go(-1)),
        const SizedBox(width: 10),
        button('grid', _grid ? 'Back to the stack' : 'Show all',
            () => _toggleGrid(),
            on: _grid),
        const SizedBox(width: 6),
        Text('${_front + 1} of ${_items.length}', style: quiet),
        const SizedBox(width: 10),
        button('chevron-right', 'Next',
            _grid || _front == _items.length - 1 ? null : () => _go(1)),
      ]),
    );
  }
}

/// A quiet round button with a tooltip, for the stack's controls.
class DeskTipButton extends StatefulWidget {
  const DeskTipButton(
      {super.key,
      required this.icon,
      required this.tip,
      required this.onTap,
      this.on = false});
  final String icon;
  final String tip;
  final VoidCallback? onTap;
  final bool on;

  @override
  State<DeskTipButton> createState() => _DeskTipButtonState();
}

class _DeskTipButtonState extends State<DeskTipButton> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final off = widget.onTap == null;
    return Tooltip(
      message: widget.tip,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        button: true,
        enabled: !off,
        label: widget.tip,
        child: MouseRegion(
          cursor: off ? MouseCursor.defer : SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: TapDetector(
            onTap: widget.onTap,
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (_hover && !off) || widget.on
                    ? Desk.hoverFill
                    : Colors.transparent,
              ),
              alignment: Alignment.center,
              child: AppIcon(widget.icon,
                  size: 15,
                  color: off
                      ? AppColors.fg3.withValues(alpha: .45)
                      : AppColors.fg2),
            ),
          ),
        ),
      ),
    );
  }
}

class _HoverControl extends StatelessWidget {
  const _HoverControl({required this.onOpen, this.onDownload});
  final VoidCallback onOpen;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .55),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _icon('expand', 'Open', onOpen),
          if (onDownload != null) _icon('download', 'Download', onDownload!),
        ]),
      );

  Widget _icon(String icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: TapDetector(
            onTap: onTap,
            child: SizedBox(
              width: 30,
              height: 28,
              child:
                  Center(child: AppIcon(icon, size: 14, color: Colors.white)),
            ),
          ),
        ),
      );
}

/// A file that is not a picture: its kind, name and caption, like a cover.
class _Page extends StatelessWidget {
  const _Page({required this.item, required this.small});
  final StackItem item;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final name = baseName(item.path);
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 ? name.substring(dot + 1).toUpperCase() : 'FILE';
    return ColoredBox(
      // A cover of its own: solid, so a frame never shows through it.
      color: AppColors.surface2,
      child: Padding(
        padding: EdgeInsets.all(small ? 8 : 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ext,
                style: sans(small ? 10 : 11,
                    height: 1.2, color: AppColors.fg3, tabular: true)),
            const Spacer(),
            Text(name,
                maxLines: small ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style:
                    sans(small ? 11 : 15, height: 1.3, color: AppColors.fg1)),
            if (!small && item.caption.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(item.caption.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, height: 1.35, color: AppColors.fg2)),
            ],
          ],
        ),
      ),
    );
  }
}

/// A picture that fills its card, telling its own size once it knows it.
class _Pic extends StatefulWidget {
  const _Pic(
      {super.key,
      required this.client,
      required this.path,
      required this.onSize,
      required this.onFailed});
  final DaemonClient client;
  final String path;
  final ValueChanged<Size> onSize;
  final VoidCallback onFailed;

  @override
  State<_Pic> createState() => _PicState();
}

class _PicState extends State<_Pic> {
  bool _failed = false;
  ImageProvider? _provider;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final p = ResizeImage.resizeIfNeeded((kStackMaxWidth * dpr).round(), null,
        widget.client.imageProvider(widget.path));
    if (p == _provider) return;
    _provider = p;
    _unlisten();
    final stream = p.resolve(createLocalImageConfiguration(context));
    final l = ImageStreamListener((info, _) {
      widget.onSize(
          Size(info.image.width.toDouble(), info.image.height.toDouble()));
      info.dispose();
    }, onError: (_, __) {
      if (!mounted) return;
      setState(() => _failed = true);
      widget.onFailed();
    });
    _stream = stream..addListener(l);
    _listener = l;
  }

  void _unlisten() {
    final l = _listener;
    if (l != null) _stream?.removeListener(l);
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _unlisten();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return ColoredBox(
        color: Desk.cardFill,
        child: Center(child: AppIcon('image', size: 18, color: AppColors.fg3)),
      );
    }
    return Image(
      image: _provider!,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, _) =>
          frame == null ? ColoredBox(color: Desk.cardFill) : child,
      errorBuilder: (_, __, ___) => ColoredBox(color: Desk.cardFill),
    );
  }
}

/// How far a preview's box starts in from the chat column's left edge, as
/// after a face, so a stack can still centre its front card on the column.
class StackOffset extends InheritedWidget {
  const StackOffset({super.key, required this.left, required super.child});
  final double left;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StackOffset>()?.left ?? 0;

  @override
  bool updateShouldNotify(StackOffset old) => old.left != left;
}


/// Lays its child out at its own width and centres it on [x], kept inside
/// the row where the row is wide enough. As wide as the row, as tall as the
/// child.
class _CentreOn extends SingleChildRenderObjectWidget {
  const _CentreOn({super.key, required this.x, required super.child});
  final double x;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCentreOn(x);

  @override
  void updateRenderObject(BuildContext context, _RenderCentreOn r) => r.x = x;
}

class _RenderCentreOn extends RenderShiftedBox {
  _RenderCentreOn(this._x) : super(null);
  double _x;
  set x(double v) {
    if (v == _x) return;
    _x = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.constrain(Size(constraints.maxWidth, 0));
      return;
    }
    c.layout(const BoxConstraints(), parentUsesSize: true);
    size = constraints.constrain(Size(constraints.maxWidth, c.size.height));
    final left = (_x - c.size.width / 2)
        .clamp(0.0, math.max(0.0, size.width - c.size.width));
    (c.parentData! as BoxParentData).offset = Offset(left.toDouble(), 0);
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      child?.getMinIntrinsicHeight(double.infinity) ?? 0;
  @override
  double computeMaxIntrinsicHeight(double width) =>
      child?.getMaxIntrinsicHeight(double.infinity) ?? 0;
}
