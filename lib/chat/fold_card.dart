import '../desk/reader/density.dart' show kQuietPhoneRow, kQuietTapPad;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../desk/desk_lines.dart' show DeskAct;
import '../desk/desk_press.dart';
import '../desk_tokens.dart';
import '../markdown_preview.dart';
import '../mochi.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'event_line.dart';
import 'open_cards.dart';
import '../fill_decoration.dart';

/// The corner of every transcript card.
const double kCardRadius = 10;

/// The first line of a message as plain text, for a closed card.
String firstWords(String raw) {
  for (final line in plainMultilineMarkdown(raw).split('\n')) {
    final text = line.replaceFirst(RegExp(r'^\u2022\s*'), '').trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

final _onlyInBody = RegExp(r'\]\(|https?://|```|~~~|\[\[');

/// Whether a message holds more than [firstWords] can show: further lines, or
/// a link the closed line cannot offer.
bool moreThanFirstWords(String raw) =>
    raw.trim().split('\n').where((l) => l.trim().isNotEmpty).length > 1 ||
    _onlyInBody.hasMatch(raw);

/// A button on the closed line, beside the arrow.
class FoldAction {
  const FoldAction(this.icon, this.label, this.onTap, {this.quiet = false});
  final String icon;
  final String label;
  final VoidCallback onTap;

  /// The icon alone, on desktop too.
  final bool quiet;
}

/// A card that informs: one line until opened. The arrow points down when it
/// opens here and right when it goes to another screen. There is no arrow when
/// the line already shows everything.
class FoldCard extends StatefulWidget {
  const FoldCard({
    super.key,
    this.id,
    this.icon,
    this.agentId,
    this.lead,
    this.leadWidth = 20,
    this.name = '',
    this.kind = '',
    this.phoneKind,
    this.status = '',
    this.alarm = false,
    this.replyExpected = false,
    this.title = '',
    this.text = '',
    this.files = 0,
    this.time = '',
    this.actions = const [],
    this.openActions = const [],
    this.body,
    this.more = true,
    this.pinned = false,
    this.edgeToEdge = false,
    this.onGo,
    this.onCopy,
    this.top,
    this.openText,
    this.folds = false,
    this.tonal = false,
  });

  /// What the open state is remembered under; the words on the line if unset.
  final Object? id;

  final String? icon;
  final String? agentId;
  final Widget? lead;
  final double leadWidth;

  /// Who sent it, or what it is called. Never cut on a card that opens here.
  final String name;

  /// "Message", "in Harness": left off the phone's line, first when open.
  final String kind;

  /// Shown on the phone's line in place of leaving [kind] off.
  final String? phoneKind;
  final String status;

  /// Blocked, failed, urgent: the status takes the danger colour.
  final bool alarm;
  final bool replyExpected;

  /// Kept, and shown in full, once the card is open.
  final String title;

  /// The first words. They go once the body below shows them.
  final String text;
  final int files;
  final String time;
  final List<FoldAction> actions;

  /// Before [actions], and only while open.
  final List<FoldAction> openActions;
  final WidgetBuilder? body;

  /// Whether [body] holds anything the line cannot show.
  final bool more;

  /// Always open, with no arrow: a live control inside, or too short to close.
  final bool pinned;

  /// The body runs to the card's edges under a line, for code.
  final bool edgeToEdge;

  /// Goes to another screen instead of opening.
  final VoidCallback? onGo;
  final VoidCallback? onCopy;

  /// Above the line, inside the same card: a voice note's player.
  final Widget? top;

  /// Replaces [text] while open.
  final String? openText;

  /// Desktop outside a chat, where a long history stays closed.
  final bool folds;

  /// Desktop: set apart by its fill alone, with no edge.
  final bool tonal;

  /// Reading text inside an open card.
  static TextStyle get bodyStyle =>
      kMobile ? sans(14.5, height: 22 / 14.5, color: AppColors.fg2) : eventBodyStyle;

  @override
  State<FoldCard> createState() => _FoldCardState();
}

class _FoldCardState extends State<FoldCard> {
  OpenCardsState? _cards;
  int _visit = 0;
  bool _open = false;
  bool _started = false;
  bool _hover = false;
  bool _down = false;
  bool _moving = false;
  bool _tall = false;

  Object get _id =>
      widget.id ??
      Object.hash(widget.name, widget.kind, widget.title, widget.text);

  bool get _folds => kMobile || widget.folds;

  bool get _hasLead =>
      widget.lead != null || widget.agentId != null || widget.icon != null;

  bool get _foldable =>
      _folds && widget.body != null && widget.onGo == null && !widget.pinned;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final cards = _cards = OpenCards.maybeOf(context);
    if (!_started) {
      _started = true;
      _visit = cards?.visit ?? 0;
      _open = cards?.isOpen(_id) ?? false;
    } else if (cards != null && cards.visit != _visit) {
      _visit = cards.visit;
      _open = false;
    }
    final jump = CardJump.of(context);
    final hides = widget.more || widget.title.length + widget.text.length > 60;
    if (jump != null && hides && (cards?.takeJump(jump, _id) ?? false)) {
      _open = true;
      cards!.remember(_id, true);
    }
    if (_open) _measure();
  }

  @override
  void didUpdateWidget(FoldCard old) {
    super.didUpdateWidget(old);
    if (_open) _cards?.remember(_id, true);
  }

  @override
  void dispose() {
    _setMoving(false);
    super.dispose();
  }

  void _setMoving(bool now) {
    if (_moving == now) return;
    _moving = now;
    _cards?.moving(now);
  }

  void _toggle() {
    tapHaptic();
    if (_open) _bringTopBack();
    _setMoving(true);
    setState(() => _open = !_open);
    _cards?.remember(_id, _open);
    if (_open) _measure();
  }

  /// Closing from the end of a long card returns to its line.
  void _bringTopBack() {
    final box = context.findRenderObject();
    final viewport = RenderAbstractViewport.maybeOf(box);
    final position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (box is! RenderBox || viewport == null || position == null) return;
    final top =
        MatrixUtils.transformPoint(box.getTransformTo(viewport), Offset.zero)
            .dy;
    if (top >= 0) return;
    // Clear of a header drawn over the list.
    final by = 72 - top;
    final to = position.pixels +
        (axisDirectionIsReversed(position.axisDirection) ? by : -by);
    position.jumpTo(
        to.clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  void _measure() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = mounted ? context.findRenderObject() : null;
        if (box is! RenderBox || !box.hasSize) return;
        final tall = box.size.height > MediaQuery.sizeOf(context).height;
        if (tall != _tall) setState(() => _tall = tall);
      });

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final body = widget.body;
    if (!_folds && widget.top == null && !widget.edgeToEdge) return _event();
    final open = widget.pinned ||
        (_foldable && _open) ||
        (!_folds && body != null && widget.onGo == null);
    final desk = !kMobile;
    final flat = InBubble.of(context);
    final radius = BorderRadius.circular(flat ? 0 : kCardRadius);
    final lit = open || (desk ? _hover : _down);
    final shown = body == null || !open && !_moving ? null : _body(body);
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        if (_open) _measure();
        return false;
      },
      child: AnimatedContainer(
        duration: desk ? deskFade(context) : Duration.zero,
        clipBehavior: Clip.antiAlias,
        decoration: FillDecoration(
          color: _fill.fade(
              (lit || desk && widget.tonal) && !flat && !_quietRow ? 1 : 0),
          borderRadius: radius,
        ),
        foregroundDecoration: FillDecoration(
          borderRadius: radius,
          // No outline: shut, it is a quiet line; open or pressed, its
          // fill holds what it shows.
          border: null,
        ),
        child: SizeChangedLayoutNotifier(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.top != null) widget.top!,
              if (widget.top == null || body != null || widget.text.isNotEmpty)
                LayoutBuilder(
                    builder: (context, box) => _line(context, box, open)),
              if (widget.top != null && desk && !open)
                const SizedBox(height: 6),
              if (body != null)
                Reveal(
                  show: open,
                  onSettled: () {
                    _setMoving(false);
                    if (mounted) setState(() {});
                  },
                  child: shown ?? const SizedBox(width: double.infinity),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Desktop chats show everything, so nothing here opens or closes.
  Widget _event() {
    final w = widget;
    final body = w.onGo == null && (w.more || w.pinned) ? w.body : null;
    final title = w.title.trim();
    final text = w.text.trim();
    // The body below repeats the first words.
    final says = [
      title,
      if (body == null) text,
    ].where((s) => s.isNotEmpty).join('. ').replaceAllMapped(RegExp(r'([.!?:])\. '), (m) => '${m[1]} ');
    final parts = <(String, TextStyle)>[
      if (w.name.isNotEmpty)
        (w.name, eventInk(AppColors.fg1, weight: FontWeight.w500)),
      if (w.kind.isNotEmpty) (w.kind, eventInk(Desk.time)),
      if (w.status.isNotEmpty)
        (
          w.status,
          eventInk(w.alarm ? AppColors.danger : AppColors.fg1,
              weight: FontWeight.w500)
        ),
      if (w.replyExpected)
        ('Reply expected', eventInk(AppColors.fg1, weight: FontWeight.w500)),
      if (says.isNotEmpty) (says, eventInk(AppColors.fg2)),
    ];
    final id = w.agentId?.trim() ?? '';
    return EventLine(
      lead: w.lead ??
          (id.isNotEmpty
              ? AgentMochi(id, size: 16)
              : AppIcon(w.icon ?? 'message',
                  size: 14,
                  color: w.alarm ? AppColors.danger : Desk.time)),
      leadWidth: w.leadWidth == 20 ? 16 : w.leadWidth,
      words: [
        for (final (i, (words, style)) in parts.indexed)
          TextSpan(text: i == 0 ? words : '  $words', style: style),
      ],
      time: w.time,
      trailing: [
        for (final a in w.actions) DeskAct(a.label, onTap: a.onTap),
      ],
      onTap: w.onGo,
      onCopy: w.onCopy,
      body: body == null ? null : Builder(builder: body),
    );
  }

  /// On the phone, outside a bubble: one of the transcript's quiet lines,
  /// on their edges and height, with no box, shut or open.
  bool get _quietRow =>
      kMobile &&
      !InBubble.of(context) &&
      widget.top == null &&
      !widget.edgeToEdge;

  Color get _fill => kMobile ? AppColors.surface2 : Desk.cardFill;
  Color get _quiet => kMobile ? AppColors.fg3 : Desk.readerHeaderText;

  Widget _body(WidgetBuilder body) {
    final desk = !kMobile;
    final kind = !desk && widget.phoneKind == null ? widget.kind : '';
    final voice = widget.top != null;
    // In a bubble the line has no side padding, so the words open where
    // the closed line's did.
    final side = InBubble.of(context) ? 0.0 : 12.0;
    final padding = widget.edgeToEdge
        ? EdgeInsets.zero
        : desk
            ? EdgeInsets.fromLTRB(voice || !_hasLead ? side : 41, 2,
                voice ? side : 40, 16)
            : _quietRow
                // Under the line's words, as a lane's note opens.
                ? EdgeInsets.fromLTRB(
                    _hasLead ? widget.leadWidth + 8 : 0, 0, 0, 8)
                : const EdgeInsets.fromLTRB(14, 0, 14, 14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.edgeToEdge && _folds)
          Container(
              height: 1, color: desk ? Desk.factsLine : AppColors.border),
        Padding(
          padding: padding,
          child: kind.isEmpty
              ? Builder(builder: body)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(kind,
                        style: sans(13.5, height: 20 / 13.5, color: _quiet)),
                    const SizedBox(height: 4),
                    Builder(builder: body),
                  ],
                ),
        ),
        if (_tall && !widget.pinned) _close(),
      ],
    );
  }

  Widget _close() => Align(
        alignment: Alignment.centerRight,
        child: DeskPress(
          label: 'Close',
          onTap: _toggle,
          builder: (_, s) => ConstrainedBox(
            constraints: BoxConstraints(minHeight: kMobile ? 48 : 36),
            child: _ring(
              s.focus,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('Close',
                      style: sans(13.5, height: 20 / 13.5, color: _quiet)),
                  const SizedBox(width: 8),
                  AppIcon('chevron-up',
                      size: 14, color: s.hover ? AppColors.fg1 : _quiet),
                ]),
              ),
            ),
          ),
        ),
      );

  Widget _ring(bool on, [Widget? child]) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(kCardRadius),
          color: on ? Desk.focusFill : null,
        ),
        child: child,
      );

  // The line -----------------------------------------------------------------

  double _width(BuildContext context, String text, TextStyle style) {
    if (text.isEmpty) return 0;
    final p = TextPainter(
      text: TextSpan(
          text: text, style: DefaultTextStyle.of(context).style.merge(style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = p.width;
    p.dispose();
    return w.ceilToDouble() + 1;
  }

  Widget _line(BuildContext context, BoxConstraints box, bool open) {
    final desk = !kMobile;
    final w = widget;
    final gap = desk ? 9.0 : 8.0;
    // In a bubble, or as a quiet line on the phone, the line starts where
    // the message's text does.
    final side = InBubble.of(context) || _quietRow ? 0.0 : 12.0;
    final voice = w.top != null;
    final size = desk ? 14.0 : 14.5;
    final strong = sans(size, height: 20 / size, color: AppColors.fg1)
        .copyWith(fontWeight: weightFor(FontWeight.w500));
    final name = desk ? strong.copyWith(fontWeight: FontWeight.w500) : strong;
    final quiet = sans(13.5, height: 20 / 13.5, color: _quiet, tabular: true);
    final status = sans(13.5,
        height: 20 / 13.5,
        weight: FontWeight.w500,
        color: w.alarm ? AppColors.danger : AppColors.fg1);
    final words = sans(size, height: 20 / size, color: AppColors.fg2);
    final chip = sans(12.5,
        height: 16 / 12.5, weight: FontWeight.w500, color: AppColors.fg1);

    final kind = desk ? w.kind : (w.phoneKind ?? '');
    final title = w.title.trim();
    final text = w.text.trim();
    // A blocked report shows its reason after the title.
    final closed = title.isEmpty
        ? text
        : text.isEmpty
            ? title
            : '$title${RegExp(r'[.!?:]$').hasMatch(title) ? '' : '.'} $text';
    final line = open
        ? (w.openText ?? (title.isNotEmpty ? title : (w.pinned ? text : '')))
        : closed;
    final reading = title.isEmpty && w.openText != null && open ? quiet : words;

    final max = box.maxWidth.isFinite ? box.maxWidth : 704.0;
    final nameW =
        math.min(_width(context, w.name, name), math.max(0.0, max - 92));
    var kindW = _width(context, kind, quiet);
    final statusW = _width(context, w.status, status);
    final chipW = w.replyExpected
        ? _width(context, 'Reply expected', chip) + 12 + 5 + 16
        : 0.0;
    final filesW =
        w.files > 0 ? _width(context, '${w.files}', quiet) + 14 + 4 : 0.0;
    final timeW = _width(context, w.time, quiet);
    final hasLead = _hasLead;
    final actions = [if (open) ...w.openActions, ...w.actions];
    double wide(FoldAction a) => !desk
        ? 48
        : a.quiet
            ? 28
            : 14 + 6 + 16 + _width(context, a.label, quiet);
    final actionsW = actions.fold(0.0, (sum, a) => sum + wide(a));
    double spaced(double part) => part > 0 ? part + gap : 0;

    final fixed = (hasLead ? w.leadWidth + gap : 0) +
        spaced(nameW) +
        spaced(statusW) +
        spaced(chipW) +
        spaced(filesW) +
        spaced(timeW) +
        actionsW;
    final room = max - 24 - fixed;
    final textW = _width(context, closed, words);
    final goes = w.onGo != null;
    final arrow = goes ||
        _foldable &&
            (_open || w.more || spaced(kindW) + textW > room);
    final arrowW = arrow ? 16 + (actionsW > 0 ? 0 : gap) : 0.0;
    // The first words give way first, then the kind or group.
    const least = 48.0;
    final forKind = room -
        arrowW -
        (line.isEmpty || goes && textW == 0 ? 0 : math.min(textW, least));
    if (spaced(kindW) > forKind) kindW = math.max(0, forKind - gap);
    if (kindW < 24 && kindW < _width(context, kind, quiet)) kindW = 0;
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final stacked = !voice &&
        line.isNotEmpty &&
        (scale >= 1.6 || room - arrowW < math.min(textW, least));

    Text label(String text, TextStyle style, {int? lines = 1}) => Text(text,
        maxLines: lines,
        overflow: lines == null ? null : TextOverflow.ellipsis,
        style: style);
    final wrap = open && line.isNotEmpty;
    final reader = label(line, reading, lines: wrap ? null : 1);

    final parts = <Widget>[
      if (hasLead) 
        SizedBox(
            width: w.leadWidth, height: 20, child: Center(child: _lead())),
      if (nameW > 0)
        ConstrainedBox(
            constraints: BoxConstraints(maxWidth: nameW),
            child: label(w.name, name)),
      if (nameW > 0 && statusW > 0) label(w.status, status),
      if (kindW > 0) SizedBox(width: kindW, child: label(kind, quiet)),
      if (nameW == 0 && statusW > 0) label(w.status, status),
      if (chipW > 0) _replyChip(chip),
      if (!stacked && line.isNotEmpty) Expanded(child: reader) else const Spacer(),
      if (filesW > 0)
        Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon('paperclip', size: 14, color: _quiet),
          const SizedBox(width: 4),
          Text('${w.files}', style: quiet),
        ]),
      if (timeW > 0) Text(w.time, style: quiet),
    ];
    Widget row = Row(children: [
      for (final (i, p) in parts.indexed) ...[
        if (i > 0 && p is! Spacer) SizedBox(width: gap),
        p,
      ],
    ]);
    if (stacked) {
      row = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          row,
          Padding(
            padding: EdgeInsets.only(left: hasLead ? w.leadWidth + gap : 0, top: 2),
            child: reader,
          ),
        ],
      );
    }

    final tap = goes ? w.onGo : (arrow ? _toggle : null);
    final height = _quietRow
        ? kQuietPhoneRow
        : voice
            ? (desk ? 32.0 : 48.0)
            : (desk ? 40.0 : 48.0);
    final pad = _quietRow ? kQuietTapPad : (voice && desk ? 6.0 : 9.0);
    final spoken = [
      w.name,
      w.kind,
      w.status,
      if (w.replyExpected) 'reply expected',
      if (w.files > 0) '${w.files} ${w.files == 1 ? 'file' : 'files'}',
      w.time,
    ].where((s) => s.isNotEmpty).join(', ');
    final said = open ? (w.openText ?? title) : closed;
    final voiceOver =
        [spoken, said].where((s) => s.isNotEmpty).join('. ');

    final body = ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: Row(children: [
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                side, pad, arrow || actionsW > 0 ? 0 : side, pad),
            child: row,
          ),
        ),
        if (actionsW == 0 && arrow) SizedBox(width: gap),
        for (final a in actions) SizedBox(width: wide(a)),
        if (arrow)
          Padding(
            padding: EdgeInsets.only(right: side),
            child: SizedBox(
              width: 16,
              child: Center(
                child: goes
                    ? AppIcon('chevron-right',
                        size: 14, color: _hover ? AppColors.fg1 : _quiet)
                    : DisclosureChevron(
                        open: open,
                        down: true,
                        size: 14,
                        color: _hover ? AppColors.fg1 : _quiet),
              ),
            ),
          ),
      ]),
    );

    if (tap == null && actions.isEmpty) {
      return Semantics(
          container: true, label: voiceOver, child: ExcludeSemantics(child: body));
    }
    // The press target sits behind the words, so Copy stays its own button.
    return MouseRegion(
      onEnter: tap == null ? null : (_) => setState(() => _hover = true),
      onExit: tap == null ? null : (_) => setState(() => _hover = false),
      child: Stack(children: [
        Positioned.fill(
          child: tap == null
              ? Semantics(container: true, label: voiceOver)
              : Semantics(
                  expanded: goes ? null : open,
                  onLongPress: w.onCopy,
                  child: Listener(
                    onPointerDown: (_) => _press(true),
                    onPointerUp: (_) => _press(false),
                    onPointerCancel: (_) => _press(false),
                    child: GestureDetector(
                      excludeFromSemantics: true,
                      onLongPress: w.onCopy,
                      child: DeskPress(
                        label: voiceOver,
                        onTap: tap,
                        onMenu: desk && w.onCopy != null
                            ? (_) => w.onCopy!()
                            : null,
                        builder: (_, s) => _ring(s.focus),
                      ),
                    ),
                  ),
                ),
        ),
        IgnorePointer(child: ExcludeSemantics(child: body)),
        if (actions.isNotEmpty)
          Positioned(
            right: side == 0
                ? (arrow ? 16 : 0)
                : arrow
                    ? 28
                    : (desk ? 4 : 0),
            top: 0,
            bottom: 0,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final a in actions)
                SizedBox(width: wide(a), child: _action(a, quiet)),
            ]),
          ),
      ]),
    );
  }

  void _press(bool now) {
    if (!kMobile || _down == now || !mounted) return;
    setState(() => _down = now);
  }

  Widget _lead() {
    if (widget.lead != null) return widget.lead!;
    final id = widget.agentId?.trim() ?? '';
    if (id.isNotEmpty) return AgentMochi(id, size: 20);
    return AppIcon(widget.icon ?? 'message',
        size: 16, color: widget.alarm ? AppColors.danger : AppColors.fg2);
  }

  Widget _replyChip(TextStyle style) => Container(
        constraints: const BoxConstraints(minHeight: 22),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: kMobile ? AppColors.surface3 : Desk.secondaryFill,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon('reply', size: 12, color: AppColors.fg1),
          const SizedBox(width: 5),
          Text('Reply expected', style: style),
        ]),
      );

  Widget _action(FoldAction a, TextStyle quiet) => Center(
        child: DeskPress(
          label: a.label,
          onTap: a.onTap,
          builder: (_, s) {
            final ink = s.hover ? AppColors.fg1 : _quiet;
            final box = kMobile ? 48.0 : 28.0;
            return SizedBox(
              height: box,
              child: _ring(
                s.focus,
                Center(
                  child: kMobile || a.quiet
                      ? SizedBox(
                          width: box,
                          child:
                              Center(child: AppIcon(a.icon, size: 14, color: ink)))
                      : Row(mainAxisSize: MainAxisSize.min, children: [
                          AppIcon(a.icon, size: 14, color: ink),
                          const SizedBox(width: 6),
                          Text(a.label, style: quiet.copyWith(color: ink)),
                        ]),
                ),
              ),
            );
          },
        ),
      );
}

/// Hover, press and keyboard outline for the small rows that already open.
class CardRowPress extends StatelessWidget {
  const CardRowPress(
      {super.key, required this.onTap, required this.child, this.expanded});
  final VoidCallback onTap;
  final Widget child;
  final bool? expanded;

  @override
  Widget build(BuildContext context) => Semantics(
        expanded: expanded,
        child: DeskPress(
          onTap: onTap,
          builder: (context, s) => AnimatedContainer(
            duration: deskFade(context),
            decoration: FillDecoration(
              color: Desk.cardFill.fade( !kMobile && s.hover ? 1 : 0),
              borderRadius: BorderRadius.circular(kCardRadius),
            ),
            foregroundDecoration: FillDecoration(
              borderRadius: BorderRadius.circular(kCardRadius),
              color: s.focus ? Desk.focusFill : null,
            ),
            child: child,
          ),
        ),
      );
}
