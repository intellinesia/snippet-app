import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api.dart' show DaemonClient;
import '../desk_tokens.dart';
import '../theme.dart';
import '../widgets.dart';
import 'desk_press.dart';
import 'desk_rail.dart' show deskFocusRing;
import '../fill_decoration.dart';

/// The calm two-line rows of the Tasks and Sessions lists: a small glyph on
/// the title's line, the title with its time at the right, and under it a
/// coloured status, a few words that fade at the edge, and a very small face.

/// What a row's small glyph says.
enum DeskGlyph { working, needs, blocked, todo, done, cancelled, failed }

/// Status colours. The desktop greys carry most of the page; these few say
/// where each row stands at a glance.
class DeskStatusInk {
  static Color get working =>
      Desk.light ? const Color(0xFF2B63C8) : const Color(0xFF86B4F5);
  static Color get needs => Desk.needsLabel;
  static Color get blocked => AppColors.danger;
  static Color get done =>
      Desk.light ? const Color(0xFF2E7A4C) : const Color(0xFF86CFA0);
  static Color get quiet => Desk.secondText;

  static Color of(DeskGlyph g) => switch (g) {
        DeskGlyph.working => working,
        DeskGlyph.needs => needs,
        DeskGlyph.blocked || DeskGlyph.failed => blocked,
        DeskGlyph.done => done,
        DeskGlyph.todo || DeskGlyph.cancelled => quiet,
      };
}

/// The glyph's box: one size so every title starts on the same line.
const double kDeskGlyph = 16;

/// A count for a heading or a tab: "99+" past 99, or when more are still
/// to load past the ones counted.
String deskCount(int n, {bool more = false}) =>
    n > 99 || (more && n >= 99) ? '99+' : more ? '$n+' : '$n';

/// The small status glyph. Working turns slowly unless motion is reduced.
class DeskStatusGlyph extends StatefulWidget {
  const DeskStatusGlyph(this.glyph, {super.key, this.color, this.size = 14});
  final DeskGlyph glyph;
  final Color? color;
  final double size;

  @override
  State<DeskStatusGlyph> createState() => _DeskStatusGlyphState();
}

class _DeskStatusGlyphState extends State<DeskStatusGlyph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 2));

  bool get _turns => widget.glyph == DeskGlyph.working;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(DeskStatusGlyph old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final go = _turns && !reduceMotion(context) && TickerMode.valuesOf(context).enabled;
    if (go && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!go && _spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? DeskStatusInk.of(widget.glyph);
    final paint = CustomPaint(
      size: Size.square(widget.size),
      painter: _GlyphPainter(widget.glyph, color, _turns ? _spin : null),
    );
    return SizedBox.square(
        key: ValueKey('glyph-${widget.glyph.name}'),
        dimension: kDeskGlyph,
        child: Center(child: RepaintBoundary(child: paint)));
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color, this.spin) : super(repaint: spin);
  final DeskGlyph glyph;
  final Color color;
  final Animation<double>? spin;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 1;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = color;
    final box = Rect.fromCircle(center: c, radius: r);
    switch (glyph) {
      case DeskGlyph.working:
        // A faint ring with a bright arc going round it.
        canvas.drawCircle(c, r, line..color = color.withValues(alpha: 0.25));
        line.color = color;
        final at = (spin?.value ?? 0) * 2 * math.pi - math.pi / 2;
        canvas.drawArc(box, at, math.pi * 0.7, false, line);
      case DeskGlyph.needs:
        canvas.drawCircle(c, r, line);
        canvas.drawCircle(c, r * 0.42, fill);
      case DeskGlyph.blocked:
        canvas.drawCircle(c, r, line);
        canvas.drawLine(
            c + Offset(-r * 0.45, 0), c + Offset(r * 0.45, 0), line);
      case DeskGlyph.todo:
        // Dashed: not started.
        const dashes = 8;
        for (var i = 0; i < dashes; i++) {
          final a = i * 2 * math.pi / dashes;
          canvas.drawArc(box, a, math.pi / dashes * 0.9, false, line);
        }
      case DeskGlyph.done:
        canvas.drawCircle(c, r + 0.5, fill);
        final tick = Path()
          ..moveTo(c.dx - r * 0.42, c.dy + r * 0.02)
          ..lineTo(c.dx - r * 0.1, c.dy + r * 0.34)
          ..lineTo(c.dx + r * 0.45, c.dy - r * 0.3);
        canvas.drawPath(
            tick,
            Paint()
              ..color = Desk.light ? Colors.white : const Color(0xFF111214)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round);
      case DeskGlyph.cancelled:
      case DeskGlyph.failed:
        canvas.drawCircle(c, r, line);
        final d = r * 0.36;
        canvas.drawLine(c + Offset(-d, -d), c + Offset(d, d), line);
        canvas.drawLine(c + Offset(d, -d), c + Offset(-d, d), line);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color || old.spin != spin;
}

/// A row's status line: the status in its colour, then a few words.
class DeskStatusLine extends StatelessWidget {
  const DeskStatusLine({
    super.key,
    required this.status,
    required this.color,
    this.detail = '',
    this.detailColor,
    this.lead,
  });

  final String status;
  final Color color;
  final String detail;
  final Color? detailColor;

  /// Before the status, such as a session's very small face.
  final Widget? lead;

  static TextStyle style(Color c, {bool strong = false}) =>
      sans(13, height: 18 / 13, color: c, weight: strong ? W.label : null);

  @override
  Widget build(BuildContext context) {
    final words = detailColor ?? Desk.secondText;
    final text = Text.rich(
      TextSpan(children: [
        if (status.isNotEmpty)
          TextSpan(text: status, style: style(color, strong: true)),
        if (status.isEmpty && detail.isNotEmpty)
          TextSpan(text: detail, style: style(words))
        else if (detail.isNotEmpty) ...[
          TextSpan(text: '  ·  ', style: style(words.withValues(alpha: 0.6))),
          TextSpan(text: detail, style: style(words)),
        ],
      ]),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
    );
    final faded = _Faded(child: text);
    if (lead == null) return faded;
    return Row(children: [
      lead!,
      const SizedBox(width: 6),
      Expanded(child: faded),
    ]);
  }
}

/// Fades the end of a one-line child when it runs past its box.
class _Faded extends StatelessWidget {
  const _Faded({required this.child});
  final Text child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (!box.hasBoundedWidth) return child;
        final tp = TextPainter(
            text: child.textSpan ?? TextSpan(text: child.data),
            maxLines: 1,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context))
          ..layout();
        final over = tp.width > box.maxWidth;
        tp.dispose();
        if (!over) return child;
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            colors: const [Colors.white, Colors.white, Colors.transparent],
            stops: [0, math.max(0, 1 - 28 / rect.width), 1],
          ).createShader(rect),
          child: child,
        );
      });
}

/// A plain section heading: its name, a count and an arrow that opens and
/// closes it.
class DeskFoldHeading extends StatelessWidget {
  const DeskFoldHeading({
    super.key,
    required this.label,
    required this.count,
    required this.open,
    required this.onTap,
  });

  final String label;
  final String count;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = Desk.listTitle;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Semantics(
        header: true,
        expanded: open,
        child: Align(
          alignment: Alignment.centerLeft,
          child: DeskPress(
            label: '$label, $count',
            onTap: onTap,
            builder: (context, state) => AnimatedContainer(
              duration: deskFade(context),
              constraints: const BoxConstraints(minHeight: 30),
              padding: const EdgeInsets.fromLTRB(10, 0, 8, 0),
              decoration: FillDecoration(
                  color: state.hover
                      ? Desk.hoverFill
                      : Desk.hoverFill.withValues(alpha: 0),
                  borderRadius: BorderRadius.circular(Desk.pillRadius(30))),
              foregroundDecoration:
                  deskFocusRing(state.focus, Desk.pillRadius(30)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(label, style: sans(13.5, weight: W.label, color: ink)),
                Text('  ·  ',
                    style: sans(13.5, color: Desk.secondText.withValues(
                        alpha: 0.7))),
                Text(count,
                    style: sans(13.5, tabular: true, color: Desk.secondText)),
                const SizedBox(width: 6),
                AnimatedRotation(
                  turns: open ? 0.25 : 0,
                  duration: deskFade(context),
                  child: AppIcon('chevron-right',
                      size: 14, color: Desk.secondText),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small spinner row while older rows load at the end of a section.
class DeskLoadingRow extends StatelessWidget {
  const DeskLoadingRow({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading older',
        liveRegion: true,
        child: SizedBox(
          height: 36,
          child: Center(
            child: SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                  strokeWidth: 1.5, color: Desk.secondText),
            ),
          ),
        ),
      );
}

/// The inference profile a session runs on, as its provider's small mark.
///
/// No profile means the machine's default, so it shows the default's mark.
/// A profile that is no longer set up shows the mark its name suggests,
/// faded; a profile whose provider has no mark shows a plain chip.
class DeskProfileMark extends StatefulWidget {
  const DeskProfileMark(
      {super.key, required this.client, this.profile, this.size = kDeskGlyph});
  final DaemonClient? client;
  final String? profile;

  /// The square it sits in; the mark fills all but a sliver of it.
  final double size;

  @override
  State<DeskProfileMark> createState() => _DeskProfileMarkState();

  /// Profile name to provider, and the default's name, per machine.
  static final _known =
      <String, ({Map<String, String> providers, String? active})>{};

  @visibleForTesting
  static void forget() => _known.clear();

  /// What a row shows for [profile]: the provider to draw, whether the
  /// profile is gone, and the words to say.
  static ({String? provider, bool gone, String spoken}) resolve(
      String? baseUrl, String? profile) {
    final name = profile?.trim() ?? '';
    final known = baseUrl == null ? null : _known[baseUrl];
    if (known == null) {
      return (
        provider: name.isEmpty ? null : name,
        gone: false,
        spoken: name.isEmpty ? 'Default profile' : name
      );
    }
    if (name.isEmpty) {
      final active = known.active;
      return (
        provider: active == null ? null : known.providers[active],
        gone: false,
        spoken: 'Default profile${active == null ? '' : ', $active'}'
      );
    }
    final provider = known.providers[name];
    if (provider != null) return (provider: provider, gone: false, spoken: name);
    return (provider: name, gone: true, spoken: '$name, no longer set up');
  }
}

class _DeskProfileMarkState extends State<DeskProfileMark> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DeskProfileMark old) {
    super.didUpdateWidget(old);
    if (old.client != widget.client) _load();
  }

  Future<void> _load() async {
    final client = widget.client;
    if (client == null ||
        DeskProfileMark._known.containsKey(client.baseUrl)) {
      return;
    }
    try {
      final cfg = await client.getConfig();
      DeskProfileMark._known[client.baseUrl] = (
        providers: {for (final p in cfg.profiles) p.name: p.provider},
        active: cfg.active ??
            cfg.profiles.where((p) => p.active).firstOrNull?.name,
      );
      if (mounted) setState(() {});
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final r = DeskProfileMark.resolve(widget.client?.baseUrl, widget.profile);
    final ink = Desk.secondText.withValues(alpha: r.gone ? 0.45 : 1);
    final mark = providerLogoAsset(r.provider) == null
        ? Container(
            key: const ValueKey('profile-mark-plain'),
            width: widget.size * 0.75,
            height: widget.size * 0.75,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: ink, width: 1.4)),
          )
        : ProviderLogo(r.provider,
            key: const ValueKey('profile-mark'),
            size: widget.size == kDeskGlyph ? 14 : widget.size,
            color: ink);
    return Semantics(
      label: 'Model ${r.spoken}',
      child: SizedBox.square(
          dimension: widget.size, child: Center(child: mark)),
    );
  }
}
