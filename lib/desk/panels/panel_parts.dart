import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../desk_tokens.dart';
import '../../keyboard_moves.dart';
import '../../text_size.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_press.dart';
import '../desk_rail.dart' show deskFocusRing;
import '../reader/reader_header.dart' show ReaderHeader, ReaderIconButton;
import '../reader/reader_markdown.dart' show readerStrong;
import '../../fill_decoration.dart';

/// Text starts this far inside the panel.
const double kPanelSide = 16;

/// A row's hover fill reaches this far past its text, so rows sit in a column
/// padded by [kPanelRowSide] and everything else by [kPanelSide].
const double kPanelBleed = 10;
const double kPanelRowSide = kPanelSide - kPanelBleed;

/// Panel text. Geist's tabular figures also widen the hyphen, which spaces out
/// names like swe-2.1, so they stay off.
TextStyle panelInk(double size, double line,
        {Color? color, FontWeight? weight}) =>
    sans(size,
            height: line / size,
            weight: weight,
            spacing: -0.006 * size,
            color: color ?? AppColors.fg1)
        .copyWith(fontFeatures: const []);

TextStyle panelText({Color? color, FontWeight? weight}) =>
    panelInk(13, 20, color: color, weight: weight);

TextStyle panelNote({double size = 13, Color? color, FontWeight? weight}) =>
    panelInk(size, 18, color: color ?? AppColors.fg3, weight: weight);

/// One open page of a side panel.
class DeskPanelTab {
  const DeskPanelTab({
    this.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.onClose,
  });

  final Key? key;
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onClose;
}

/// The one header of a side panel: what it shows, with Back below the first
/// page, More and Hide. Its views get a strip of tabs only when there are two.
class PanelTitleBar extends StatelessWidget {
  const PanelTitleBar({
    super.key,
    required this.title,
    this.tabs = const [],
    this.actions = const [],
    this.onBack,
    this.onMore,
    this.onClose,
  });

  final String title;
  final List<DeskPanelTab> tabs;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final void Function(BuildContext anchor)? onMore;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final head = Container(
      constraints: const BoxConstraints(minHeight: ReaderHeader.height),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: Row(children: [
        if (onBack != null)
          ReaderIconButton('back', iconSize: 16, tooltip: 'Back', onTap: onBack)
        else
          const SizedBox(width: kPanelSide - 7),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: panelInk(15, 20, weight: W.label)),
          ),
        ),
        ...actions,
        if (onMore != null)
          Builder(
            builder: (anchor) => ReaderIconButton('more-horizontal',
                iconSize: 16, tooltip: 'More', onTap: () => onMore!(anchor)),
          ),
        if (onClose != null)
          ReaderIconButton('x',
              iconSize: 16, tooltip: 'Hide side panel', onTap: onClose),
      ]),
    );
    if (tabs.length < 2) return head;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        Container(
          padding: const EdgeInsets.symmetric(horizontal: kPanelSide),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.border))),
          child: _TabRow(tabs),
        ),
      ],
    );
  }
}

/// The pages open under a panel's first one, so the panel's own header can name
/// the top one and go back.
class PanelStack extends ChangeNotifier {
  final _pages = <({String title, List<Widget> actions})>[];

  /// Closes the top page.
  VoidCallback? pop;

  String? get title => _pages.lastOrNull?.title;
  List<Widget> get actions => _pages.lastOrNull?.actions ?? const [];
  bool get isEmpty => _pages.isEmpty;

  void open(String title, List<Widget> actions, Future<void> closed) {
    final page = (title: title, actions: actions);
    _pages.add(page);
    notifyListeners();
    closed.whenComplete(() {
      if (_pages.remove(page)) notifyListeners();
    });
  }

  /// The pages went away with the panel that held them.
  void forget() => _pages.clear();
}

/// The open pages in a row. The selected one is always whole, and an edge with
/// more behind it fades.
class _TabRow extends StatefulWidget {
  const _TabRow(this.tabs);
  final List<DeskPanelTab> tabs;

  @override
  State<_TabRow> createState() => _TabRowState();
}

class _TabRowState extends State<_TabRow> {
  static const _fade = 24.0;
  final _scroll = ScrollController();
  BuildContext? _openTab;
  double? _width;
  bool _before = false;
  bool _after = false;

  static (int, String) _open(List<DeskPanelTab> tabs) {
    final at = tabs.indexWhere((t) => t.selected);
    return (at, at < 0 ? '' : tabs[at].label);
  }

  @override
  void didUpdateWidget(_TabRow old) {
    super.didUpdateWidget(old);
    if (_open(old.tabs) != _open(widget.tabs) ||
        old.tabs.length != widget.tabs.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal({bool jump = false}) {
    final open = _openTab;
    if (!mounted || open == null || !open.mounted || !_scroll.hasClients) {
      return;
    }
    final tab = open.findRenderObject()!;
    final at = _scroll.position;
    final view = RenderAbstractViewport.of(tab);
    // Clear of the fade as well as inside the row.
    final start = view.getOffsetToReveal(tab, 0).offset - _fade;
    final end = view.getOffsetToReveal(tab, 1).offset + _fade;
    var to = at.pixels;
    if (to < end) to = end;
    if (to > start) to = start;
    to = to.clamp(at.minScrollExtent, at.maxScrollExtent);
    if (to == at.pixels) return;
    if (jump || reduceMotion(context)) {
      at.jumpTo(to);
    } else {
      at.animateTo(to, duration: Motion.quick, curve: Curves.easeOut);
    }
  }

  bool _measured(ScrollMetrics m) {
    if (m.viewportDimension != _width) {
      final first = _width == null;
      _width = m.viewportDimension;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _reveal(jump: first));
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    final before = m.extentBefore > 0.5, after = m.extentAfter > 0.5;
    if (before != _before || after != _after) {
      setState(() {
        _before = before;
        _after = after;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _measured(n.metrics),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => _measured(n.metrics),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (box) {
              final part = box.width <= 0
                  ? 0.0
                  : (_fade / box.width).clamp(0.0, 0.5).toDouble();
              return LinearGradient(colors: [
                _before ? Colors.transparent : Colors.black,
                Colors.black,
                Colors.black,
                _after ? Colors.transparent : Colors.black,
              ], stops: [
                0,
                part,
                1 - part,
                1
              ]).createShader(box);
            },
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final (i, t) in widget.tabs.indexed) ...[
                  if (i > 0) const SizedBox(width: 20),
                  Builder(
                    key: t.key,
                    builder: (context) {
                      if (t.selected) _openTab = context;
                      return _Tab(t);
                    },
                  ),
                ],
              ]),
            ),
          ),
        ),
      );
}

class _Tab extends StatefulWidget {
  const _Tab(this.tab);
  final DeskPanelTab tab;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> with KeyFocusMark {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    final on = tab.selected;
    final pill = DeskPress(
      label: tab.label,
      selected: on,
      onTap: tab.onTap ?? () {},
      onMiddle: tab.onClose,
      builder: (context, state) => Container(
        constraints: const BoxConstraints(minHeight: 30),
        decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(
                    width: 2,
                    color: on ? AppColors.fg1 : Colors.transparent))),
        foregroundDecoration: deskFocusRing(state.focus, 2),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: scaledChrome(context, 140)),
            child: Text(tab.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: panelInk(13, 20,
                    weight: on ? W.label : null,
                    color: on || state.hover ? AppColors.fg1 : AppColors.fg2)),
          ),
        ),
      ),
    );
    if (tab.onClose == null) return pill;
    // Close lies over the label's end, so a tab is no wider than its name.
    final show = _hover || keyFocus;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: focusChanged,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Stack(alignment: Alignment.centerRight, children: [
          pill,
          IgnorePointer(
            ignoring: !show,
            child: Opacity(
              opacity: show ? 1 : 0,
              alwaysIncludeSemantics: true,
              child: DecoratedBox(
                decoration: BoxDecoration(
                    color: AppColors.surface1,
                    borderRadius: BorderRadius.circular(6)),
                child: ReaderIconButton('x',
                    size: 28,
                    iconSize: 12,
                    tooltip: 'Close ${tab.label}',
                    onTap: tab.onClose),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// A section's label over its rows.
class DeskPanelLabel extends StatelessWidget {
  const DeskPanelLabel(this.text,
      {super.key, this.top = 12, this.trailing, this.count});

  final String text;
  final double top;
  final Widget? trailing;

  /// How many there are, set a little lighter after the name, as the list's
  /// filters show theirs ("Artifacts 8").
  final int? count;

  @override
  Widget build(BuildContext context) {
    final n = count;
    final label = Semantics(
        header: true,
        label: n == null ? null : '$text, $n',
        excludeSemantics: n != null,
        child: n == null
            ? Text(text, style: panelNote(size: 12))
            : Text.rich(TextSpan(children: [
                TextSpan(text: text),
                const TextSpan(text: '  '),
                TextSpan(
                    text: '$n',
                    style: TextStyle(
                        color: AppColors.fg3.withValues(alpha: 0.75),
                        fontFeatures: const [FontFeature.tabularFigures()])),
              ]), style: panelNote(size: 12)));
    return Padding(
      padding: EdgeInsets.fromLTRB(kPanelBleed, top + 6, kPanelBleed, 4),
      child: trailing == null
          ? label
          : Row(children: [Expanded(child: label), trailing!]),
    );
  }
}

/// One row of a side panel. No box: only hover and focus draw a fill.
class DeskPanelRow extends StatelessWidget {
  const DeskPanelRow({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.gap = 10,
    this.sub,
    this.value,
    this.trailing,
    this.chevron = false,
    this.danger = false,
    this.minHeight = 32,
    this.maxLines = 1,
    this.labelStyle,
    this.spoken,
    this.toggled,
    this.onTap,
  });

  final String label;
  final String? icon;

  /// Replaces the icon: a face, an arc or a radio.
  final Widget? leading;
  final double gap;
  final String? sub;
  final String? value;
  final Widget? trailing;
  final bool chevron;
  final bool danger;
  final double minHeight;

  /// Null shows the label in full.
  final int? maxLines;
  final TextStyle? labelStyle;

  /// Spoken in place of the row's own text.
  final String? spoken;

  /// Set on a row that is itself a switch.
  final bool? toggled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ink = danger ? AppColors.danger : null;
    // Enlarged text wraps rather than losing the end of a one-line label.
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final lines = maxLines == 1 && large ? 3 : maxLines;
    final value = (this.value ?? '').isEmpty
        ? null
        : Text(this.value!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: panelNote(size: 12));
    final body = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: kPanelBleed, vertical: 4),
        child: Row(children: [
          if (leading != null || icon != null) ...[
            leading ?? AppIcon(icon!, size: 16, color: ink ?? AppColors.fg2),
            SizedBox(width: gap),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    maxLines: lines,
                    overflow: lines == null ? null : TextOverflow.ellipsis,
                    style: labelStyle ?? panelText(color: ink)),
                if ((sub ?? '').isNotEmpty) Text(sub!, style: panelNote()),
                if (value != null && large) value,
              ],
            ),
          ),
          if (value != null && !large) ...[
            const SizedBox(width: 10),
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140), child: value),
          ],
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
          if (chevron) ...[
            const SizedBox(width: 10),
            AppIcon('chevron-right', size: 13, color: AppColors.fg2),
          ],
        ]),
      ),
    );
    if (onTap == null) return body;
    return Semantics(
      toggled: toggled,
      child: DeskPress(
        label: spoken,
        onTap: onTap!,
        builder: (context, state) =>
            DeskPanelFill(hover: state.hover, focus: state.focus, child: body),
      ),
    );
  }
}

/// The hover fill and focus mark behind a row.
class DeskPanelFill extends StatelessWidget {
  const DeskPanelFill(
      {super.key,
      required this.hover,
      this.focus = false,
      required this.child});

  final bool hover;
  final bool focus;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(children: [
        AnimatedContainer(
          duration: deskFade(context),
          decoration: FillDecoration(
              color: hover || focus ? Desk.hoverFill : AppColors.surface1,
              borderRadius: BorderRadius.circular(6)),
          child: child,
        ),
        if (focus)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: Desk.focusFill,
                      borderRadius: BorderRadius.circular(8))),
            ),
          ),
      ]);
}

/// Who or what the panel is about: a face, a name, one line under it, More.
class DeskPanelHero extends StatelessWidget {
  const DeskPanelHero({
    super.key,
    required this.face,
    required this.name,
    required this.sub,
    this.gap = 14,
    this.top = 10,
    this.trailing,
    this.onMore,
    this.onCopy,
  });

  final Widget face;
  final String name;
  final Widget sub;
  final double gap;
  final double top;
  final Widget? trailing;
  final void Function(BuildContext anchor)? onMore;

  /// A long press copies the id, for scripts and the CLI.
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name,
            style: readerStrong(17, height: 23 / 17, spacing: -0.012 * 17)
                .copyWith(fontFeatures: const [])),
        const SizedBox(height: 2),
        sub,
      ],
    );
    final ends = [
      if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      if (onMore != null) ...[
        const SizedBox(width: 8),
        Builder(
          builder: (anchor) => ReaderIconButton('more-horizontal',
              tooltip: 'More', onTap: () => onMore!(anchor)),
        ),
      ],
    ];
    // Large text needs the panel's full width, or a long word breaks in two.
    final stack = desktopTextScale(context) > 1.3;
    return GestureDetector(
      onLongPress: onCopy,
      child: Padding(
        padding: EdgeInsets.fromLTRB(kPanelBleed, top, kPanelBleed, 5),
        child: stack
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [face, const Spacer(), ...ends]),
                  const SizedBox(height: 8),
                  words,
                ],
              )
            : Row(children: [
                face,
                SizedBox(width: gap),
                Expanded(child: words),
                ...ends,
              ]),
      ),
    );
  }
}

/// A label, its percent and a 4px bar.
class DeskPanelMeter extends StatelessWidget {
  const DeskPanelMeter(
      {super.key,
      required this.label,
      required this.value,
      required this.fraction});

  final String label;
  final String value;
  final double fraction;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: Text(label, style: panelNote())),
              const SizedBox(width: 8),
              Text(value, style: panelNote(color: AppColors.fg1)),
            ]),
            const SizedBox(height: 3),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: ColoredBox(
                color: Desk.secondaryFill,
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: FractionallySizedBox(
                    widthFactor: fraction.clamp(0.0, 1.0),
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(
                          color: Desk.readerIcon,
                          borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

/// The look of a switch, 36 x 22. The row around it is the target.
class DeskPanelSwitch extends StatelessWidget {
  const DeskPanelSwitch({super.key, required this.value});
  final bool value;

  @override
  Widget build(BuildContext context) {
    final knob = scaledChrome(context, 14);
    return AnimatedContainer(
      duration: deskFade(context),
      width: scaledChrome(context, 36),
      height: scaledChrome(context, 22),
      padding: EdgeInsets.all(scaledChrome(context, 4) - 1),
      alignment: value ? Alignment.centerRight : Alignment.centerLeft,
      decoration: FillDecoration(
        color: value ? AppColors.accent : Desk.secondaryFill,
        borderRadius: BorderRadius.circular(scaledChrome(context, 11)),
        border:
            Border.all(color: value ? AppColors.accent : Desk.switchOutline),
      ),
      child: Container(
        width: knob,
        height: knob,
        decoration: BoxDecoration(
            color: value ? AppColors.accentFg : Desk.readerIcon,
            shape: BoxShape.circle),
      ),
    );
  }
}

/// A search field, 36 high.
class DeskPanelSearch extends StatelessWidget {
  const DeskPanelSearch({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.only(left: 11, right: 4),
        decoration: BoxDecoration(
            color: Desk.yourFill, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          AppIcon('search', size: 16, color: Desk.readerIcon),
          const SizedBox(width: 9),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              textInputAction: TextInputAction.search,
              cursorColor: AppColors.accent,
              style: panelInk(14, 20),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: panelInk(14, 20, color: AppColors.fg3),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (_, __) => controller.text.isEmpty
                ? const SizedBox.shrink()
                : ReaderIconButton('x',
                    size: 28, iconSize: 12, tooltip: 'Clear search', onTap: () {
                    controller.clear();
                    onChanged('');
                  }),
          ),
        ]),
      );
}

/// A 30 high filter in a panel's filter row.
class DeskPanelFilter extends StatelessWidget {
  const DeskPanelFilter({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) =>
      _Tab(DeskPanelTab(label: label, selected: selected, onTap: onTap));
}

/// The plus over a minus that stands for diffs, drawn to the icon set's line.
class DeskDiffGlyph extends StatelessWidget {
  const DeskDiffGlyph({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size.square(scaledChrome(context, 18)),
      painter: _DiffGlyph(Desk.readerIcon));
}

class _DiffGlyph extends CustomPainter {
  const _DiffGlyph(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 18);
    final line = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(const Offset(9, 3), const Offset(9, 10), line)
      ..drawLine(const Offset(5.5, 6.5), const Offset(12.5, 6.5), line)
      ..drawLine(const Offset(5.5, 14), const Offset(12.5, 14), line);
  }

  @override
  bool shouldRepaint(_DiffGlyph old) => old.color != color;
}
