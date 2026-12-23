import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_popover.dart';
import '../desk/desk_button.dart';
import '../desk/reader/reader_header.dart';
import '../desk_tokens.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';
import 'canvas_minimap.dart';
import 'canvas_models.dart';
import 'canvas_panels.dart' show CanvasPinFilter;
import 'canvas_viewport.dart';

/// The desktop canvas around the frames: header, menus, map, notes and the
/// Pins and Steps panel. Phones have their own in canvas_chrome.dart.

enum CanvasTool { select, pin, hand }

const double kCanvasPanelWidth = 340;

TextStyle _text(double size,
        {double line = 20, bool strong = false, Color? color}) =>
    sans(size,
        height: line / size,
        weight: strong ? W.label : W.body,
        color: color ?? AppColors.fg1);

BoxDecoration _raised({double shadow = 0.18}) => BoxDecoration(
      color: AppColors.surface2,
      borderRadius: BorderRadius.circular(12),
      boxShadow: [
        BoxShadow(
            color: Colors.black.withValues(alpha: shadow),
            offset: const Offset(0, 8),
            blurRadius: 22),
        BoxShadow(color: AppColors.border2, spreadRadius: 1),
      ],
    );

String _capital(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// One 48px row at every width. Tools are icons; words open things.
class CanvasHeader extends StatelessWidget {
  const CanvasHeader({
    super.key,
    required this.title,
    required this.frameCount,
    required this.zoom,
    required this.openPins,
    required this.tool,
    required this.onTool,
    required this.onFrames,
    required this.onZoom,
    required this.onMore,
    required this.onPins,
    required this.onSteps,
    required this.onShare,
    this.notice,
    this.onRetry,
    this.onBack,
    this.framesKey,
    this.zoomKey,
    this.moreKey,
    this.open,
  });

  final String title;
  final int frameCount;
  final double zoom;
  final int openPins;
  final CanvasTool tool;
  final ValueChanged<CanvasTool> onTool;
  final VoidCallback onFrames, onZoom, onMore, onPins, onSteps, onShare;

  /// Loading or offline, in place of the frame count.
  final String? notice;
  final VoidCallback? onRetry;
  final VoidCallback? onBack;
  final Key? framesKey, zoomKey, moreKey;

  /// What is open: frames, zoom, more, pins or steps.
  final String? open;

  static const double height = 48;

  /// Pins and Steps move into More.
  static bool folds(double width) => width < 640;

  /// Too narrow for the frame count as well.
  static bool tight(double width) => width < 480;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width = box.maxWidth / desktopTextScale(context);
        Widget tool(CanvasTool t, String icon, String name, String key) =>
            ReaderIconButton(icon,
                tooltip: name,
                shortcut: key,
                selected: this.tool == t,
                onTap: () => onTool(t));
        return Container(
          constraints:
              BoxConstraints(minHeight: scaledChrome(context, height)),
          padding: EdgeInsets.only(left: onBack == null ? 24 : 12, right: 12),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Row(children: [
            if (onBack != null) ...[
              ReaderIconButton('back', tooltip: 'Back', onTap: onBack),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Row(children: [
                Flexible(
                  child: Semantics(
                    header: true,
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _text(15.5, strong: true)
                            .copyWith(letterSpacing: -0.19)),
                  ),
                ),
                if (notice != null) ...[
                  Flexible(
                    flex: 2,
                    child: Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 14, right: 10),
                        child: Text(notice!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _text(13.5, color: AppColors.fg3)),
                      ),
                    ),
                  ),
                  if (onRetry != null) _Word('Retry', onTap: onRetry!),
                ] else if (!tight(width) && frameCount > 0) ...[
                  const SizedBox(width: 4),
                  _Word(frameCount == 1 ? '1 frame' : '$frameCount frames',
                      key: framesKey,
                      quiet: true,
                      menu: true,
                      active: open == 'frames',
                      tooltip: 'Frames',
                      shortcut: '/',
                      onTap: onFrames),
                ],
              ]),
            ),
            const SizedBox(width: 8),
            tool(CanvasTool.select, 'select', 'Select', 'V'),
            const SizedBox(width: 2),
            tool(CanvasTool.pin, 'pin', 'Pin', 'P'),
            const SizedBox(width: 2),
            tool(CanvasTool.hand, 'hand', 'Hand', 'H'),
            if (width >= 400) ...[
              const SizedBox(width: 10),
              _Word('${(zoom * 100).round()}%',
                  key: zoomKey,
                  menu: true,
                  active: open == 'zoom',
                  spoken: 'Zoom, ${(zoom * 100).round()}%',
                  onTap: onZoom),
            ],
            if (folds(width))
              ReaderIconButton('more-horizontal',
                  key: moreKey,
                  tooltip: 'More',
                  selected: open == 'more',
                  onTap: onMore)
            else ...[
              const SizedBox(width: 6),
              _Word(openPins == 0 ? 'Pins' : 'Pins $openPins',
                  active: open == 'pins', onTap: onPins),
              _Word('Steps', active: open == 'steps', onTap: onSteps),
            ],
            const SizedBox(width: 10),
            DeskButton('Share', onTap: onShare),
          ]),
        );
      });
}

class _Word extends StatelessWidget {
  const _Word(this.label,
      {super.key,
      required this.onTap,
      this.active = false,
      this.quiet = false,
      this.menu = false,
      this.spoken,
      this.tooltip,
      this.shortcut});
  final String label;
  final VoidCallback onTap;
  final bool active, quiet, menu;
  final String? spoken, tooltip, shortcut;

  @override
  Widget build(BuildContext context) {
    final ink = active
        ? Desk.onSelected
        : quiet
            ? AppColors.fg3
            : Desk.readerIcon;
    return ReaderPressable(
      label: spoken ?? label,
      tooltip: tooltip,
      shortcut: shortcut,
      selected: active,
      onTap: onTap,
      radius: 10,
      fill: active ? Desk.selectedFill : null,
      hoverFill: active ? Desk.selectedFill : AppColors.surface3,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: scaledChrome(context, 34)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label,
                maxLines: 1,
                softWrap: false,
                style: _text(13.5, strong: !quiet, color: ink)),
            if (menu) ...[
              const SizedBox(width: 5),
              AppIcon('chevron-down', size: 12, color: ink),
            ],
          ]),
        ),
      ),
    );
  }
}

class CanvasMenuItem<T> {
  const CanvasMenuItem(this.value, this.label,
      {this.note, this.icon, this.selected = false, this.footer = false});
  final T value;
  final String label;
  final String? note;
  final String? icon;
  final bool selected;

  /// Below the line, and never filtered out.
  final bool footer;
}

/// A menu 4px under the header, by the button that opened it.
Future<T?> showCanvasMenu<T>(
  BuildContext context, {
  required Rect button,
  required double headerBottom,
  required double width,
  required List<CanvasMenuItem<T>> items,
  String? search,
  bool alignEnd = false,
}) {
  final w = scaledChrome(context, width);
  return showAnchoredPopover<T>(
    context,
    anchor: AppPopoverAnchor(
      control: button,
      // The popover keeps 6px; this menu sits 4px under the header.
      vertical: Rect.fromLTRB(
          button.left, button.top, button.right, headerBottom - 2),
      below: true,
      alignEnd: alignEnd,
    ),
    minWidth: w,
    maxWidth: w,
    child: SizedBox(width: w, child: _CanvasMenu<T>(items, search: search)),
  );
}

class _CanvasMenu<T> extends StatefulWidget {
  const _CanvasMenu(this.items, {this.search});
  final List<CanvasMenuItem<T>> items;
  final String? search;

  @override
  State<_CanvasMenu<T>> createState() => _CanvasMenuState<T>();
}

class _CanvasMenuState<T> extends State<_CanvasMenu<T>> {
  final _scroll = ScrollController();
  String _query = '';
  late int _at = widget.items.indexWhere((i) => i.selected);

  List<CanvasMenuItem<T>> get _found {
    final q = _query.trim().toLowerCase();
    return [
      for (final i in widget.items)
        if (!i.footer && i.label.toLowerCase().contains(q)) i,
    ];
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _pick(CanvasMenuItem<T> item) => Navigator.of(context).pop(item.value);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final rows = [..._found, ...widget.items.where((i) => i.footer)];
    if (rows.isEmpty) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      setState(() => _at = _at < 0
          ? (step > 0 ? 0 : rows.length - 1)
          : (_at + step) % rows.length);
      if (_scroll.hasClients && _at < _found.length) {
        final row = scaledChrome(context, 34);
        final p = _scroll.position;
        final least = math.max(0.0, (_at + 1) * row - p.viewportDimension);
        _scroll.jumpTo(p.pixels.clamp(least, math.max(least, _at * row)));
      }
      return KeyEventResult.handled;
    }
    final typing = widget.search != null;
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        _at >= 0 &&
        _at < rows.length &&
        (typing || primaryFocus == node)) {
      _pick(rows[_at]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _row(CanvasMenuItem<T> item, int i) {
    final on = i == _at;
    final ink = on ? Desk.onSelected : AppColors.fg1;
    return ReaderPressable(
      label: item.note == null ? item.label : '${item.label}, ${item.note}',
      selected: item.selected,
      onTap: () => _pick(item),
      radius: 8,
      fill: on ? Desk.selectedFill : null,
      hoverFill: on ? Desk.selectedFill : AppColors.surface3,
      child: SizedBox(
        height: scaledChrome(context, 34),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [
            Expanded(
              child: Text(item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _text(13.5, color: ink)),
            ),
            if (item.note != null)
              Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Text(item.note!,
                    style: _text(13, color: on ? ink : AppColors.fg3)),
              ),
            if (item.icon != null) AppIcon(item.icon!, size: 16, color: ink),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final footer = [for (final i in widget.items) if (i.footer) i];
    final row = scaledChrome(context, 34);
    return Focus(
      autofocus: widget.search == null,
      onKeyEvent: _onKey,
      child: DecoratedBox(
        decoration: _raised(),
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.search != null) ...[
                  Container(
                    height: scaledChrome(context, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                        color: Desk.searchFill,
                        borderRadius: BorderRadius.circular(8)),
                    child: Row(children: [
                      AppIcon('search', size: 16, color: Desk.secondText),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _PlainField(
                          hint: widget.search!,
                          onChanged: (v) => setState(() {
                            _query = v;
                            _at = _found.isEmpty ? -1 : 0;
                          }),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 5),
                ],
                if (found.isEmpty && widget.search != null)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    child: Text('No frame has that name',
                        style: _text(13.5, color: AppColors.fg3)),
                  ),
                if (found.isNotEmpty)
                  Flexible(
                    child: SizedBox(
                      height: found.length * row,
                      child: ListView.builder(
                        controller: _scroll,
                        padding: EdgeInsets.zero,
                        itemExtent: row,
                        itemCount: found.length,
                        itemBuilder: (_, i) => _row(found[i], i),
                      ),
                    ),
                  ),
                if (footer.isNotEmpty) ...[
                  Container(
                      height: 1,
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      color: AppColors.border2),
                  for (final (i, item) in footer.indexed)
                    _row(item, found.length + i),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlainField extends StatelessWidget {
  const _PlainField(
      {required this.hint, this.controller, this.onChanged, this.lines = 1});
  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final int lines;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        autofocus: true,
        minLines: lines,
        maxLines: lines == 1 ? 1 : 6,
        onChanged: onChanged,
        style: _text(13.5),
        cursorWidth: 1.5,
        cursorColor: AppColors.fg1,
        decoration: InputDecoration(
          isCollapsed: true,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          hintText: hint,
          hintMaxLines: 1,
          hintStyle: _text(13.5, color: Desk.secondText),
        ),
      );
}

/// The map, and arrows that go frame by frame.
class CanvasMapDock extends StatelessWidget {
  const CanvasMapDock({
    super.key,
    required this.frames,
    required this.contentBounds,
    required this.viewport,
    required this.viewportSize,
    required this.current,
    required this.onStep,
  });

  final List<CanvasFrame> frames;
  final Rect? contentBounds;
  final CanvasViewportController viewport;
  final Size viewportSize;

  /// Index of the frame on show, or -1 when it is none of them.
  final int current;
  final ValueChanged<int> onStep;

  static const double width = 224;

  @override
  Widget build(BuildContext context) {
    final frame = current < 0 ? null : frames[current];
    return Container(
      width: width,
      decoration: _raised(shadow: 0.12),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: CanvasMinimap(
            frames: frames,
            contentBounds: contentBounds,
            viewport: viewport,
            viewportSize: viewportSize,
            selectedFrameId: frame?.id,
            size: const Size(width - 16, 96),
          ),
        ),
        Container(
          constraints: BoxConstraints(minHeight: scaledChrome(context, 40)),
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Row(children: [
            ReaderIconButton('chevron-left',
                tooltip: 'Previous frame',
                iconSize: 16,
                onTap: current > 0 ? () => onStep(-1) : null),
            Expanded(
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(
                  child: Text(
                      frame == null
                          ? 'All frames'
                          : frame.title.isEmpty
                              ? frame.id
                              : frame.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text(13)),
                ),
                if (frame != null) ...[
                  const SizedBox(width: 6),
                  Text('${current + 1} of ${frames.length}',
                      style: _text(12, color: AppColors.fg3)),
                ],
              ]),
            ),
            ReaderIconButton('right',
                tooltip: 'Next frame',
                iconSize: 16,
                onTap: current < frames.length - 1 ? () => onStep(1) : null),
          ]),
        ),
      ]),
    );
  }
}

/// One line over the canvas: what to do next, or what just happened.
class CanvasLine extends StatelessWidget {
  const CanvasLine(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          constraints: BoxConstraints(
              minHeight: scaledChrome(context, 36), maxWidth: 620),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: _raised(shadow: 0.14),
          child: Text(text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _text(13.5)),
        ),
      );
}

/// Shown while an older step is on the canvas.
class CanvasStepBanner extends StatelessWidget {
  const CanvasStepBanner(
      {super.key,
      required this.step,
      required this.latest,
      required this.onRestore,
      required this.onLatest});
  final int step, latest;
  final VoidCallback? onRestore;
  final VoidCallback onLatest;

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(minHeight: scaledChrome(context, 44)),
        padding: const EdgeInsets.only(left: 14, right: 6),
        decoration: _raised(shadow: 0.14),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text('Viewing step $step of $latest',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _text(13.5)),
          ),
          const SizedBox(width: 16),
          DeskButton('Restore', onTap: onRestore),
          const SizedBox(width: 8),
          DeskButton('Back to latest', primary: true, onTap: onLatest),
        ]),
      );
}

/// A pin as it looks on the canvas and in the list.
class CanvasPinDot extends StatelessWidget {
  const CanvasPinDot(this.number,
      {super.key, this.current = false, this.resolved = false});
  final int number;
  final bool current, resolved;

  static const double size = 24;

  @override
  Widget build(BuildContext context) {
    final ink = current
        ? AppColors.surface1
        : resolved
            ? AppColors.fg3
            : AppColors.fg1;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: current ? AppColors.fg1 : AppColors.surface2,
        border: Border.all(
            color: Desk.focusRing,
            width: 1.5,
            strokeAlign: BorderSide.strokeAlignOutside),
      ),
      child: resolved
          ? AppIcon('check', size: 12, color: ink)
          : Text('$number',
              textScaler: TextScaler.noScaling,
              style: _text(12, line: 16, strong: true, color: ink)),
    );
  }
}

/// Words for a pin: the note itself, or a reply to it. Enter sends.
class CanvasNoteField extends StatefulWidget {
  const CanvasNoteField(
      {super.key,
      required this.hint,
      required this.action,
      required this.onCancel,
      required this.onSubmit});
  final String hint, action;
  final VoidCallback onCancel;

  /// False keeps what was typed.
  final Future<bool> Function(String text) onSubmit;

  @override
  State<CanvasNoteField> createState() => _CanvasNoteFieldState();
}

class _CanvasNoteFieldState extends State<CanvasNoteField> {
  final _text = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final sent = await widget.onSubmit(text);
    if (!mounted) return;
    if (sent) _text.clear();
    setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          final enter = event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter;
          if (!enter ||
              event is! KeyDownEvent ||
              HardwareKeyboard.instance.isShiftPressed ||
              _text.value.composing.isValid ||
              primaryFocus?.context
                      ?.findAncestorWidgetOfExactType<EditableText>() ==
                  null) {
            return KeyEventResult.ignored;
          }
          _send();
          return KeyEventResult.handled;
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PlainField(hint: widget.hint, controller: _text, lines: 2),
            const SizedBox(height: 16),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              DeskButton('Cancel', onTap: _sending ? null : widget.onCancel),
              const SizedBox(width: 8),
              ListenableBuilder(
                listenable: _text,
                builder: (_, __) => DeskButton(widget.action,
                    primary: true,
                    onTap: _sending || _text.text.trim().isEmpty
                        ? null
                        : _send),
              ),
            ]),
          ],
        ),
      );
}

/// The note opens where the pin goes, on the side with room.
class CanvasPinNote extends StatelessWidget {
  const CanvasPinNote(
      {super.key,
      required this.at,
      required this.number,
      required this.onCancel,
      required this.onSubmit});

  /// The pin's place in the canvas area.
  final Offset at;
  final int number;
  final VoidCallback onCancel;
  final Future<bool> Function(String text) onSubmit;

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned(
          left: at.dx - CanvasPinDot.size / 2,
          top: at.dy - CanvasPinDot.size / 2,
          child: IgnorePointer(child: CanvasPinDot(number, current: true)),
        ),
        Positioned.fill(
          child: CustomSingleChildLayout(
            delegate: _ByPin(at),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: _raised(),
              child: Material(
                type: MaterialType.transparency,
                child: CanvasNoteField(
                    hint: 'Write a note',
                    action: 'Add pin',
                    onCancel: onCancel,
                    onSubmit: onSubmit),
              ),
            ),
          ),
        ),
      ]);
}

class _ByPin extends SingleChildLayoutDelegate {
  const _ByPin(this.at);
  final Offset at;
  static const _edge = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) => BoxConstraints(
      minWidth: math.min(300, math.max(0, box.maxWidth - 2 * _edge)),
      maxWidth: math.min(300, math.max(0, box.maxWidth - 2 * _edge)),
      maxHeight: math.max(0, box.maxHeight - 2 * _edge));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final right = at.dx + 24;
    final left = at.dx - 24 - child.width;
    final x = right + child.width + _edge <= size.width || left < _edge
        ? right
        : left;
    double keep(double v, double room) =>
        v.clamp(_edge, math.max(_edge, room - _edge));
    return Offset(keep(x, size.width - child.width),
        keep(at.dy - 68, size.height - child.height));
  }

  @override
  bool shouldRelayout(_ByPin old) => old.at != at;
}

/// Pins or Steps, beside the canvas or over it when [over].
class CanvasPanel extends StatelessWidget {
  const CanvasPanel(
      {super.key,
      required this.title,
      required this.onClose,
      required this.child,
      this.over = false});
  final String title;
  final VoidCallback onClose;
  final Widget child;
  final bool over;

  @override
  Widget build(BuildContext context) => Container(
        width: kCanvasPanelWidth,
        decoration: BoxDecoration(
          color: AppColors.surface1,
          border: Border(left: BorderSide(color: AppColors.border2)),
          boxShadow: over
              ? const [
                  BoxShadow(
                      color: Color(0x38000000),
                      offset: Offset(-10, 0),
                      blurRadius: 28)
                ]
              : null,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            constraints: BoxConstraints(minHeight: scaledChrome(context, 48)),
            padding: const EdgeInsets.only(left: 16, right: 7),
            child: Row(children: [
              Expanded(
                child: Semantics(
                    header: true,
                    child: Text(title, style: _text(13.5, strong: true))),
              ),
              ReaderIconButton('x',
                  tooltip: 'Close', iconSize: 16, onTap: onClose),
            ]),
          ),
          Expanded(child: child),
        ]),
      );
}

/// A row of a panel: pressing it picks it, its own links do more.
class _PanelRow extends StatelessWidget {
  const _PanelRow(
      {super.key,
      required this.label,
      required this.selected,
      required this.onTap,
      required this.child,
      this.gap = 10});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double gap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Material(
          color: selected ? Desk.selectedFill : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: Semantics(
            button: true,
            selected: selected,
            label: label,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(10),
              hoverColor: selected ? Colors.transparent : Desk.hoverFill,
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: gap),
                child: child,
              ),
            ),
          ),
        ),
      );
}

class _Link extends StatelessWidget {
  const _Link(this.label, {required this.onTap, this.spoken});
  final String label;
  final VoidCallback? onTap;
  final String? spoken;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: spoken ?? label,
        onTap: onTap,
        radius: 4,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(label,
              style: _text(13, strong: true).copyWith(
                  decoration: TextDecoration.underline,
                  decorationColor: Desk.linkUnderline)),
        ),
      );
}

class CanvasPinsList extends StatefulWidget {
  const CanvasPinsList(
      {super.key,
      required this.pins,
      required this.frameTitles,
      required this.selectedPinId,
      required this.filter,
      required this.onFilter,
      required this.onSelect,
      required this.onToggleResolve,
      required this.onReply});
  final List<CanvasPin> pins;
  final Map<String, String> frameTitles;
  final String? selectedPinId;
  final CanvasPinFilter filter;
  final ValueChanged<CanvasPinFilter> onFilter;
  final ValueChanged<CanvasPin> onSelect;
  final ValueChanged<CanvasPin> onToggleResolve;
  final Future<bool> Function(CanvasPin pin, String text) onReply;

  @override
  State<CanvasPinsList> createState() => _CanvasPinsListState();
}

class _CanvasPinsListState extends State<CanvasPinsList> {
  final _picked = GlobalKey();
  String? _replyingTo;

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(CanvasPinsList old) {
    super.didUpdateWidget(old);
    if (old.selectedPinId != widget.selectedPinId) {
      _replyingTo = null;
      _reveal();
    }
  }

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final row = _picked.currentContext;
        if (row == null || !row.mounted) return;
        for (final edge in const [
          ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ]) {
          Scrollable.ensureVisible(row, alignmentPolicy: edge);
        }
      });

  bool _shows(CanvasPin p) => switch (widget.filter) {
        CanvasPinFilter.open => !p.isResolved,
        CanvasPinFilter.resolved => p.isResolved,
        CanvasPinFilter.all => true,
      };

  Widget _filter(CanvasPinFilter f, String label) {
    final on = widget.filter == f;
    return ReaderPressable(
      label: '$label pins',
      selected: on,
      onTap: () => widget.onFilter(f),
      radius: 8,
      fill: on ? Desk.selectedFill : null,
      hoverFill: on ? Desk.selectedFill : AppColors.surface3,
      child: Container(
        constraints: BoxConstraints(minHeight: scaledChrome(context, 30)),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label,
              style: _text(13,
                  strong: on, color: on ? Desk.onSelected : AppColors.fg2)),
        ]),
      ),
    );
  }

  Widget _row(int number, CanvasPin pin) {
    final on = pin.id == widget.selectedPinId;
    final frame = widget.frameTitles[pin.frameId] ?? '';
    final reply = pin.reply?.trim() ?? '';
    final at = pin.createdAt;
    return _PanelRow(
      key: on ? _picked : ValueKey(pin.id),
      label: 'Pin $number',
      selected: on,
      onTap: () => widget.onSelect(pin),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CanvasPinDot(number, current: on, resolved: pin.isResolved),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(frame.isEmpty ? 'Frame' : frame,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _text(13, strong: true)),
              ),
              if (at != null)
                Text(relativeTime(at.millisecondsSinceEpoch ~/ 1000),
                    style: _text(12,
                        line: 16, color: on ? AppColors.fg2 : AppColors.fg3)),
            ]),
            Text(pin.text, style: _text(13)),
            if (reply.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                // The canvas does not say which agent replied.
                child: Text(reply.startsWith('You: ') ? reply : 'Agent: $reply',
                    style: _text(13, color: AppColors.fg2)),
              ),
            if (on && _replyingTo == pin.id)
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 2),
                child: CanvasNoteField(
                  hint: 'Write a reply',
                  action: 'Reply',
                  onCancel: () => setState(() => _replyingTo = null),
                  onSubmit: (text) async {
                    final sent = await widget.onReply(pin, text);
                    if (sent && mounted) setState(() => _replyingTo = null);
                    return sent;
                  },
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  _Link(pin.isResolved ? 'Reopen' : 'Resolve',
                      spoken:
                          '${pin.isResolved ? 'Reopen' : 'Resolve'} pin $number',
                      onTap: () => widget.onToggleResolve(pin)),
                  if (on) ...[
                    const SizedBox(width: 16),
                    _Link('Reply',
                        spoken: 'Reply to pin $number',
                        onTap: () => setState(() => _replyingTo = pin.id)),
                  ],
                ]),
              ),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.pins.where((p) => !p.isResolved).length;
    final rows = [
      for (final (i, p) in widget.pins.indexed)
        if (_shows(p)) _row(i + 1, p),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        child: Wrap(spacing: 2, runSpacing: 2, children: [
          _filter(CanvasPinFilter.open, 'Open $open'),
          _filter(CanvasPinFilter.resolved,
              'Resolved ${widget.pins.length - open}'),
          _filter(CanvasPinFilter.all, 'All ${widget.pins.length}'),
        ]),
      ),
      Expanded(
        child: rows.isEmpty
            ? _Empty(widget.pins.isEmpty
                ? 'No pins yet. Choose Pin, then click where it should go.'
                : 'No ${widget.filter.name} pins.')
            : SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rows),
              ),
      ),
    ]);
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Text(text, style: _text(13, color: AppColors.fg3)),
      );
}

class CanvasStepsList extends StatelessWidget {
  const CanvasStepsList(
      {super.key,
      required this.steps,
      required this.latest,
      required this.selectedId,
      required this.undoingId,
      required this.onSelect,
      required this.onUndo});
  final List<CanvasOpBatch> steps;
  final int latest;
  final String? selectedId;

  /// The step being undone; no other can start meanwhile.
  final String? undoingId;
  final ValueChanged<CanvasOpBatch> onSelect;
  final ValueChanged<CanvasOpBatch> onUndo;

  @override
  Widget build(BuildContext context) {
    if (steps.isEmpty) return const _Empty('No recorded steps yet.');
    final rows = [...steps]..sort((a, b) => b.rev.compareTo(a.rev));
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 8),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final step = rows[i];
        final on = step.batchId == selectedId;
        final title = step.label.isEmpty ? 'Untitled step' : step.label;
        final second = on ? AppColors.fg2 : AppColors.fg3;
        return _PanelRow(
          key: ValueKey(step.batchId),
          label: 'Step ${step.rev}',
          selected: on,
          gap: 8,
          onTap: () => onSelect(step),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              constraints: const BoxConstraints(minWidth: 20),
              padding: const EdgeInsets.only(top: 2),
              alignment: Alignment.topRight,
              child: Text('${step.rev}',
                  style: _text(on ? 13 : 12,
                      line: 16, color: on ? AppColors.fg1 : second)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: _text(13)),
                    Text(
                        [
                          if (step.author.isNotEmpty) _capital(step.author),
                          formatCanvasRelativeTime(step.ts),
                          if (step.rev == latest) 'latest',
                        ].join(', '),
                        style: _text(12, line: 16, color: second)),
                    if (on)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: _Link(
                            undoingId == step.batchId
                                ? 'Undoing this step'
                                : 'Undo this step',
                            onTap:
                                undoingId == null ? () => onUndo(step) : null),
                      ),
                  ]),
            ),
          ]),
        );
      },
    );
  }
}
