import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:markdown/markdown.dart' as md;

import 'message_items.dart' show visibleMessageWords;
import '../clock.dart' show wallClock;
import '../desk/desk_tip.dart';
import 'open_cards.dart' show InBubble;
import '../desk/reader/reader_markdown.dart';
import '../glass.dart';
import '../mochi.dart';
import '../platform.dart';
import '../desk_tokens.dart' show Desk;
import '../theme.dart';
import '../widgets.dart';
import 'agent_cluster.dart';
import '../tap_detector.dart';

/// GitHub markdown for chat; desktop tables and quotes keep a block gap above.
md.ExtensionSet get chatMarkdownExtensions =>
    kMobile ? md.ExtensionSet.gitHubFlavored : _deskChatExtensions;

final _deskChatExtensions = md.ExtensionSet([
  const _SpacedQuoteSyntax(),
  for (final s in md.ExtensionSet.gitHubFlavored.blockSyntaxes)
    s is md.TableSyntax ? const _SpacedTableSyntax() : s,
], md.ExtensionSet.gitHubFlavored.inlineSyntaxes);

// The markdown package has no padding outside a table or a quote's bar, so
// each empty block here adds one 5px gap.
md.Node _spacedBlock(md.Node block) => md.Element('section',
    [md.Element('section', []), md.Element('section', []), block]);

class _SpacedTableSyntax extends md.TableSyntax {
  const _SpacedTableSyntax();

  @override
  md.Node? parse(md.BlockParser parser) {
    final first = identical(parser.current, parser.lines.first);
    final table = super.parse(parser);
    return table == null || first ? table : _spacedBlock(table);
  }
}

class _SpacedQuoteSyntax extends md.BlockquoteSyntax {
  const _SpacedQuoteSyntax();

  @override
  md.Node parse(md.BlockParser parser) {
    final first = identical(parser.current, parser.lines.first);
    final quote = super.parse(parser);
    return first ? quote : _spacedBlock(quote);
  }
}

/// Provides the active peer agent colour to descendant [ChatBubble]s when
/// `chat.sent` is `"agent"`.
class ChatAgentScope extends InheritedWidget {
  const ChatAgentScope({
    super.key,
    required this.agentColor,
    required super.child,
  });

  final Color agentColor;

  static Color? colorOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatAgentScope>()?.agentColor;

  @override
  bool updateShouldNotify(ChatAgentScope oldWidget) =>
      agentColor != oldWidget.agentColor;
}

/// Provides a [ChatBubble]'s resolved background fill so nested text and media
/// can pick contrasting ink when `chat.sentText` is `"auto"`.
class ChatBubbleFill extends InheritedWidget {
  const ChatBubbleFill({super.key, required this.fill, required super.child});

  final Color fill;

  static Color? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatBubbleFill>()?.fill;

  @override
  bool updateShouldNotify(ChatBubbleFill oldWidget) => fill != oldWidget.fill;
}

/// Chat palette for agent and group chats, read from the active theme.
class ChatColors {
  static ThemeChatTokens get _tokens => ThemeManager.instance.resolved.chat;

  static bool get light => AppColors.bg.computeLuminance() > 0.18;

  /// Primary actions only (one per view): the theme accent, never a fixed hue.
  static Color get action => AppColors.accent;
  static Color get onAction => AppColors.accentFg;
  @Deprecated('Use action')
  static Color get blue => action;

  static Color sentFor([Color? agentColor]) {
    final t = _tokens;
    switch (t.sentRaw) {
      case 'agent':
        return agentColor ?? AppColors.accent;
      case 'accent':
        return AppColors.accent;
      case 'grey':
        return const Color(0xFF3A3A3C);
      default:
        return t.sentColor ?? const Color(0xFF3A3A3C);
    }
  }

  static Color get sent => sentFor();
  static Color sentIn(BuildContext context) =>
      sentFor(ChatAgentScope.colorOf(context));

  static Color sentTextFor([Color? bubbleFill]) {
    final t = _tokens;
    if (t.sentTextRaw == 'auto') {
      final bg = bubbleFill ?? sent;
      return bg.computeLuminance() > 0.179
          ? const Color(0xFF0A0A0A)
          : const Color(0xFFFFFFFF);
    }
    return t.sentTextColor ?? const Color(0xFFFFFFFF);
  }

  static Color get sentText => sentTextFor();
  // Your bubble is s2 in every theme, so its ink is the primary text token.
  static Color sentTextIn(BuildContext context) => AppColors.fg1;

  static Color get received => _tokens.received;
  static Color get receivedText => _tokens.receivedText;
  static Color get card => _tokens.card;
  static Color get cardButton => _tokens.cardButton;
  static Color get meta => _tokens.meta;
  static Color get glass => _tokens.glass;

  static double get fontSize => _tokens.fontSize.current;
  static double get radius => _tokens.bubbleRadius.current;

  /// Gap between bubbles in one run, and between runs.
  static double get runGap => _tokens.runGap;
  static double get groupGap => _tokens.groupGap;

  /// Widest a bubble may grow, as a share of the transcript width.
  static double get maxShare => _tokens.maxShare.current;
}

TextStyle chatText({required bool mine, BuildContext? context}) => !kMobile
    ? readerBody()
    : sans(ChatColors.fontSize,
        height: 1.3,
        color: mine
            ? (context != null
                ? ChatColors.sentTextIn(context)
                : ChatColors.sentText)
            : AppColors.fg1);

/// Markdown inside a bubble: the base sheet recoloured for the bubble fill.
MarkdownStyleSheet chatMarkdownStyle(BuildContext context,
    {required bool mine}) {
  if (!kMobile) {
    return readerMarkdown(agentMarkdownStyle(context),
        bubble: InBubble.of(context));
  }
  final base = mine ? markdownStyle(context) : agentMarkdownStyle(context);
  final prose = chatText(mine: mine, context: context);
  final soft = prose.copyWith(color: prose.color!.withValues(alpha: 0.72));
  final linkColor = mine ? ChatColors.sentTextIn(context) : ChatColors.action;
  return base.copyWith(
    p: prose,
    strong: prose.copyWith(fontWeight: weightFor(W.strong)),
    em: prose.copyWith(fontStyle: FontStyle.italic),
    a: prose.copyWith(
        color: linkColor,
        decoration: TextDecoration.underline,
        decorationColor: linkColor.withValues(alpha: 0.5)),
    listIndent: 18,
    listBulletPadding: const EdgeInsets.only(right: 6),
    listBullet: soft,
    blockquote: soft.copyWith(color: AppColors.fg2),
    blockquotePadding: const EdgeInsets.fromLTRB(10, 2, 0, 2),
    blockquoteDecoration: BoxDecoration(
      border: Border(left: BorderSide(color: AppColors.fg3, width: 2)),
    ),
    code: base.code
        ?.copyWith(fontSize: 12, backgroundColor: AppColors.surface3),
    // RC-14 phone tables: full-width hairline rows, tonal header plate, 40 h rows.
    tableHead: sans(13.5, weight: W.label, color: AppColors.fg2),
    tableBody: sans(13.5, color: AppColors.fg1),
    tableBorder: TableBorder(
        borderRadius: BorderRadius.circular(6),
        horizontalInside: BorderSide(color: AppColors.border, width: 1),
        bottom: BorderSide(color: AppColors.border, width: 1)),
    tableCellsPadding:
        const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
    tableHeadCellsPadding:
        const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
    tableHeadCellsDecoration: BoxDecoration(color: AppColors.surface2),
    tableCellsDecoration: const BoxDecoration(),
    tableColumnWidth: const FlexColumnWidth(),
    // The block draws its own card; a second one shows as strips around it.
    codeblockPadding: EdgeInsets.zero,
    codeblockDecoration: const BoxDecoration(),
    h1: prose.copyWith(fontSize: 19, fontWeight: FontWeight.w500),
    h2: prose.copyWith(fontSize: 16, fontWeight: FontWeight.w500),
    h3: prose.copyWith(fontSize: 16, fontWeight: FontWeight.w500),
  );
}

/// One chat bubble. [tail] draws the curl on the last bubble of a run.
/// Corners for one bubble of a run from one sender. Where two bubbles of
/// the run meet, the corners on the sender's side go nearly square, so the
/// run reads as one bubble that still holds separate messages.
BorderRadius runRadius({
  required bool mine,
  required bool first,
  required bool last,
  required double round,
  double joined = 4,
}) {
  final top = Radius.circular(first ? round : joined);
  final bottom = Radius.circular(last ? round : joined);
  final r = Radius.circular(round);
  return mine
      ? BorderRadius.only(topLeft: r, bottomLeft: r, topRight: top, bottomRight: bottom)
      : BorderRadius.only(topLeft: top, bottomLeft: bottom, topRight: r, bottomRight: r);
}

class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.mine,
    required this.child,
    this.tail = true,
    this.first = true,
    this.color,
    this.flat = false,
    this.reading = false,
    this.hug,
  });

  final bool mine;
  final bool tail;

  /// Whether this bubble starts its run. With [tail] (the run's last), it
  /// sets which corners join the bubbles above and below.
  final bool first;
  final Widget child;

  /// Variant C: a plain one-block body the agent bubble hugs to its text
  /// width instead of the run cap. See [chatHugText].
  final String? hug;

  /// Desktop: a plain 8 px card with no tail, 7/11 padding.
  final bool flat;

  /// Phone reading mode: no fill or padding, the text at the full width.
  final bool reading;

  /// Overrides the fill, for a tinted bubble such as an error.
  final Color? color;

  static const _tailW = 5.0;

  @override
  Widget build(BuildContext context) {
    // Desktop: agent replies are plain prose on the canvas; yours sits on s2.
    // Phone variant C: the agent's turn is a left bubble like yours on the right.
    if (!kMobile && !mine && color == null) {
      return ChatBubbleFill(
        fill: AppColors.bg,
        child: Builder(
          builder: (bubbleCtx) => DefaultTextStyle.merge(
            style: chatText(mine: false, context: bubbleCtx),
            textWidthBasis: TextWidthBasis.longestLine,
            child: child,
          ),
        ),
      );
    }
    // v19 phone: your bubble is surface2; agent prose has no bubble.
    final fill = color ??
        (kMobile
            // Board: your bubble is surface3 on the surface1 thread.
            ? (mine ? Desk.yourBubble : AppColors.surface2)
            : (mine ? AppColors.surface3 : ChatColors.received));
    final h = kMobile ? 15.0 : 11.0;
    final v = kMobile ? 10.0 : 6.0;
    final tailPad = kMobile ? 0.0 : _tailW;
    if (flat && !kMobile) {
      return ChatBubbleFill(
        fill: fill,
        child: Builder(
          builder: (bubbleCtx) => Container(
            padding: const EdgeInsets.fromLTRB(11, 7, 11, 7),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(R.of(8)),
            ),
            child: DefaultTextStyle.merge(
              style: chatText(mine: mine, context: bubbleCtx),
              textWidthBasis: TextWidthBasis.longestLine,
              child: child,
            ),
          ),
        ),
      );
    }
    // Desktop: your bubble is s2, radius 8, pad 12x8; ChatBubbleRow caps it.
    if (!kMobile && mine && color == null) {
      return ChatBubbleFill(
        fill: fill,
        child: Builder(
          builder: (bubbleCtx) => Container(
            constraints: const BoxConstraints(maxWidth: kUserBubbleMax),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(8),
            ),
            child: DefaultTextStyle.merge(
              style: chatText(mine: true, context: bubbleCtx),
              textWidthBasis: TextWidthBasis.longestLine,
              child: child,
            ),
          ),
        ),
      );
    }
    if (kMobile) {
      // Variant C: agent left on borderless s2, user right on s3 with a
      // squared tail corner on the run's last bubble.
      return ChatBubbleFill(
        fill: fill,
        child: Builder(
          builder: (bubbleCtx) {
            final agent = !mine && color == null;
            final prose = chatText(mine: mine, context: bubbleCtx);
            Widget body = Container(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: runRadius(
                    mine: mine, first: first, last: tail, round: 16),
              ),
              child: DefaultTextStyle.merge(
                style: prose,
                textWidthBasis: TextWidthBasis.parent,
                child: child,
              ),
            );
            final hugText = hug;
            if (agent && hugText != null) {
              body = _ChatHugBubble(
                  text: hugText, style: prose, child: body);
            }
            return body;
          },
        ),
      );
    }
    return ChatBubbleFill(
      fill: fill,
      child: Builder(
        builder: (bubbleCtx) => CustomPaint(
          painter: _BubblePainter(
              // Desktop bubbles are plain rounded rects, as in the desk.
              color: fill,
              mine: mine,
              tail: false,
              radius: ChatColors.radius,
              tailW: tailPad),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                h + (!mine ? tailPad : 0), v, h + (mine ? tailPad : 0), v),
            child: DefaultTextStyle.merge(
              style: chatText(mine: mine, context: bubbleCtx),
              textWidthBasis: TextWidthBasis.longestLine,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Sizes an agent bubble to its plain text when the text fits on one line;
/// wrapped or multi-line text keeps the run cap.
class _ChatHugBubble extends StatelessWidget {
  const _ChatHugBubble(
      {required this.text, required this.style, required this.child});

  final String text;
  final TextStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) {
        final max = box.maxWidth;
        if (!max.isFinite) return child;
        final inner = max - 28;
        if (inner <= 0) return child;
        final p = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: inner);
        final w = p.width + 28;
        return w >= max - 0.5 ? child : SizedBox(width: w, child: child);
      });
}

/// Variant C: the body a left bubble may hug to its text width — one plain
/// paragraph with no lists, quotes, tables, code fences or blank lines.
String? chatHugText(String body) {
  final t = body.trim();
  if (t.isEmpty || t.contains('\n\n') || t.contains('```')) return null;
  for (final line in t.split('\n')) {
    if (RegExp(r'^\s*(?:[-*+]\s|\d{1,9}[.)]\s|#{1,6}\s|>\s?|\|)')
        .hasMatch(line)) {
      return null;
    }
  }
  return t;
}

class _BubblePainter extends CustomPainter {
  _BubblePainter(
      {required this.color,
      required this.mine,
      required this.tail,
      required this.radius,
      this.tailW = ChatBubble._tailW});

  final double tailW;
  final Color color;
  final bool mine;
  final bool tail;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final t = tailW;
    final w = size.width;
    final h = size.height;
    final r = math.min(radius, h / 2);
    if (!tail) {
      final body =
          mine ? Rect.fromLTWH(0, 0, w - t, h) : Rect.fromLTWH(t, 0, w - t, h);
      canvas.drawRRect(
          RRect.fromRectAndRadius(body, Radius.circular(r)), paint);
      return;
    }
    // Drawn for a right-hand tail, mirrored for the left.
    final k = r * 0.45;
    final p = Path()
      ..moveTo(r, 0)
      ..lineTo(w - t - r, 0)
      ..cubicTo(w - t - k, 0, w - t, k, w - t, r)
      ..lineTo(w - t, h - r * 0.6)
      ..cubicTo(w - t, h - 2, w - 1, h - 0.5, w, h)
      ..cubicTo(w - 6, h + 0.5, w - t - 4, h - 1.5, w - t - 6, h - 3)
      ..cubicTo(w - t - 9, h - 0.5, w - t - 13, h, w - t - r, h)
      ..lineTo(r, h)
      ..cubicTo(k, h, 0, h - k, 0, h - r)
      ..lineTo(0, r)
      ..cubicTo(0, k, k, 0, r, 0)
      ..close();
    if (!mine) {
      canvas.save();
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
      canvas.drawPath(p, paint);
      canvas.restore();
    } else {
      canvas.drawPath(p, paint);
    }
  }

  @override
  bool shouldRepaint(_BubblePainter old) =>
      old.color != color ||
      old.mine != mine ||
      old.tail != tail ||
      old.radius != radius ||
      old.tailW != tailW;
}

/// Agent prose over 600 characters, or with a table or code block, reads
/// without a bubble at the full content width (spec CH-22).
bool readingMode(String body) =>
    body.length > 600 ||
    body.contains('```') ||
    RegExp(r'^\s*\|?\s*:?-{3,}:?\s*\|', multiLine: true).hasMatch(body);

/// Desktop: your bubble is at most this wide, and at most [kUserBubbleDeskShare]
/// of the column, so a long message reads as a wide block, not a tall strip.
const double kUserBubbleMax = 640;
const double kUserBubbleDeskShare = 0.78;

/// The desktop cap for your bubble in a column [width] wide.
double userBubbleCap(double width) => !width.isFinite
    ? kUserBubbleMax
    : (width * kUserBubbleDeskShare).clamp(0.0, kUserBubbleMax).toDouble();

/// Bubble caps as fractions of the content width (viewport minus 32).
const double kUserBubbleShare = 0.79;
const double kAgentBubbleShare = 0.88;

/// Caps a bubble's width (user 0.79, agent 0.88 of content) and aligns it.
class ChatBubbleRow extends StatelessWidget {
  const ChatBubbleRow({
    super.key,
    required this.mine,
    required this.child,
    this.avatar,
    this.avatarSlot = false,
    this.fill = false,
    this.trailing,
    this.trailingText,
  });

  final bool mine;
  final Widget child;

  /// An agent's round icons: at the lane's right edge, beside the bubble's
  /// last line when the bubble leaves room, else just under it.
  final Widget? trailing;

  /// The bubble's plain text, when it hugs it, so [trailing] knows how wide
  /// the bubble draws.
  final String? trailingText;

  /// Take the whole bubble lane, for cards, so they match a full bubble's width.
  final bool fill;

  /// A received run's sender, beside its last bubble (groups only).
  final Widget? avatar;

  /// Reserve the avatar column even when this bubble has none, so a run lines up.
  final bool avatarSlot;

  static double get avatarSize =>
      ThemeManager.instance.resolved.chat.avatarSize.current;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) {
        // Phone keeps the proportional caps. Desktop caps your bubble with
        // userBubbleCap; agent prose/cards use the column caps.
        final share =
            fill ? 1.0 : (mine ? kUserBubbleShare : kAgentBubbleShare);
        final max = !box.maxWidth.isFinite
            ? 520.0
            : !kMobile && mine && !fill
                ? userBubbleCap(box.maxWidth)
                // Variant C: the agent's bubble leaves a 24pt right gutter.
                : kMobile && !mine && !fill
                    ? math.max(box.maxWidth - 24, 0.0)
                    : box.maxWidth * share;
        final bubble = fill
            ? SizedBox(width: max, child: child)
            : ConstrainedBox(
                constraints: BoxConstraints(maxWidth: max), child: child);
        if (mine) {
          return Align(alignment: Alignment.centerRight, child: bubble);
        }
        if (!avatarSlot && avatar == null) {
          final side = trailing;
          if (side != null) {
            final hug = trailingText == null ? null : chatHugText(trailingText!);
            final scaler = MediaQuery.textScalerOf(context);
            final prose = chatText(mine: false, context: context);
            return MarksBeside(
              line: bubble,
              trailing: side,
              // A bubble that hugs one line of text draws that wide; one
              // that wraps fills its lane.
              drawn: hug == null
                  ? null
                  : (max) {
                      final p = TextPainter(
                        text: TextSpan(text: hug, style: prose),
                        textDirection: TextDirection.ltr,
                        textScaler: scaler,
                      )..layout(maxWidth: math.max(0.0, max - 28));
                      return math.min(max, p.width + 28);
                    },
              lane: max,
            );
          }
          return Align(alignment: Alignment.centerLeft, child: bubble);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            SizedBox(width: avatarSize, height: avatarSize, child: avatar),
            SizedBox(width: S.s6),
            Flexible(child: bubble),
          ],
        );
      });
}

/// Sender name above a received run in a group.
class ChatSenderName extends StatelessWidget {
  const ChatSenderName(this.name, {super.key, this.indent = 0});

  final String name;
  final double indent;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(left: indent + 14, bottom: S.s2, top: S.s2),
        child: Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(kMobile ? 12 : 11, color: AppColors.fg3)),
      );
}

const _dayNames = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'
];
const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
  'September', 'October', 'November', 'December'
];

/// "Wednesday 23 December 2026, 14:32".
String fullMoment(DateTime t) =>
    '${_dayNames[t.weekday - 1]} ${t.day} ${_monthNames[t.month - 1]} '
    '${t.year}, ${wallClock(t)}';

/// The selected words as the opening quote of an answer.
String quoteWords(String words) =>
    // A quote does not carry the items, so its links would open nothing.
    [for (final l in visibleMessageWords(words).trim().split('\n')) '> $l']
        .join('\n');

/// "Today, 26 November", "Thursday, 20 November", "3 March 2025".
String chatDayLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final days = DateTime(n.year, n.month, n.day)
      .difference(DateTime(t.year, t.month, t.day))
      .inDays;
  final date = '${t.day} ${_monthNames[t.month - 1]}';
  if (t.year != n.year) return '$date ${t.year}';
  final day = switch (days) {
    0 => 'Today',
    1 => 'Yesterday',
    _ => _dayNames[t.weekday - 1],
  };
  return '$day, $date';
}

/// The phone's short day: "Today", "Yesterday", a weekday this week, else
/// "3 Mar", with the year when it isn't this one.
String phoneDayLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final days = DateTime(n.year, n.month, n.day)
      .difference(DateTime(t.year, t.month, t.day))
      .inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days > 1 && days < 7) return _dayNames[t.weekday - 1];
  final date = '${t.day} ${_monthNames[t.month - 1].substring(0, 3)}';
  return t.year == n.year ? date : '$date ${t.year}';
}

/// The day marker, the same in sessions, DMs, groups and channels: on the
/// phone the short day, one quiet 12 point line; on the desktop
/// [ChatDayDivider].
class ChatDayLine extends StatelessWidget {
  const ChatDayLine(this.at, {super.key});
  final DateTime at;

  @override
  Widget build(BuildContext context) {
    // One wording for the day on every screen: "Today", "Yesterday", a
    // weekday, then a date.
    if (!kMobile) return ChatDayDivider(phoneDayLabel(at));
    return Semantics(
      header: true,
      child: SizedBox(
        height: 28,
        child: Center(
          child: Text(phoneDayLabel(at),
              key: const ValueKey('chat-day-line'),
              style: sans(12, color: AppColors.fg3, tabular: true)),
        ),
      ),
    );
  }
}

/// Desktop day marker: a 28-high line with the label alone, centred. No
/// rules: the space around it is the break.
class ChatDayDivider extends StatelessWidget {
  const ChatDayDivider(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: SizedBox(
            height: 28,
            child: Center(
              child: Text(label,
                  style: sans(11.5,
                      weight: W.label, color: AppColors.fg3, tabular: true)),
            ),
          ),
        ),
      );
}

/// Centred grey line: day stamps, "Read 18:59", handoffs, tool summaries.
class ChatSystemLine extends StatelessWidget {
  const ChatSystemLine(this.text,
      {super.key, this.align = Alignment.center, this.action});

  final String text;

  final Alignment align;

  /// Optional trailing tappable word in blue, such as "Show".
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final style = sans(kMobile ? 12 : 11, color: AppColors.fg3);
    return Align(
      alignment: align,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: S.s4, horizontal: S.s4),
        child: Text.rich(
          TextSpan(style: style, children: [
            TextSpan(text: text),
            if (action != null) ...[
              const TextSpan(text: ' · '),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: TapDetector(
                  onTap: action!.$2,
                  child: Text(action!.$1,
                      style: style.copyWith(color: ChatColors.action)),
                ),
              ),
            ],
          ]),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

/// Round translucent button used in the floating header.
class ChatGlassButton extends StatelessWidget {
  const ChatGlassButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.badge,
  });

  final String icon;
  final VoidCallback onTap;
  final String tooltip;
  final int? badge;

  @override
  Widget build(BuildContext context) {
    final size = kMobile ? 40.0 : 30.0;
    return IconName(
      tooltip,
      excludeFromSemantics: !kMobile,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Pressable(
          kind: PressKind.button,
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Stack(clipBehavior: Clip.none, children: [
              Glass(
                radius: null,
                child: SizedBox(
                  width: size,
                  height: size,
                  child: Center(
                    child: AppIcon(icon,
                        size: kMobile ? 18 : 15, color: AppColors.fg1),
                  ),
                ),
              ),
              if (badge != null && badge! > 0)
                Positioned(
                  right: -3,
                  top: -3,
                  child: Container(
                    constraints:
                        const BoxConstraints(minWidth: 17, minHeight: 17),
                    padding: EdgeInsets.symmetric(horizontal: S.s4),
                    decoration: BoxDecoration(
                        color: ChatColors.action,
                        borderRadius: BorderRadius.circular(R.of(9))),
                    alignment: Alignment.center,
                    child: Text('${badge!}',
                        style: sans(11,
                            weight: W.label, color: ChatColors.onAction)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The chat header: centred avatar over a name pill and one status line,
/// floating over the transcript. Back sits left, one action right.
///
/// Place it in a [Stack] above the transcript and pad the transcript's top by
/// [ChatHeader.overlap]; the header fades the canvas behind itself.
class ChatHeader extends StatelessWidget {
  const ChatHeader({
    super.key,
    required this.agentIds,
    required this.title,
    this.status,
    this.onTitleTap,
    this.titleHint,
    this.onBack,
    this.backCount,
    this.trailing,
    this.leading,
  });

  /// One id for a direct chat; a group renders them as a cluster.
  final List<String> agentIds;
  final String title;

  /// One line under the pill (state, typing). Text or a row with dots.
  final Widget? status;
  final VoidCallback? onTitleTap;
  final String? titleHint;

  /// Null hides the back pill.
  final VoidCallback? onBack;

  /// Unread elsewhere, shown in the back pill as on iOS.
  final int? backCount;
  final Widget? trailing;

  /// Desktop only: a left button where the back pill would be.
  final Widget? leading;

  static double get overlap => kMobile ? 92 : 94;

  static Widget statusText(String text) => Text(text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: sans(kMobile ? 12 : 11, color: AppColors.fg3));

  Widget _avatar() {
    const big = 36.0;
    if (agentIds.length < 2) {
      return AgentDisc(id: agentIds.isEmpty ? '' : agentIds.first, size: big);
    }
    return AgentCluster(ids: agentIds, size: big);
  }

  Widget _pill() => Glass(
        radius: BorderRadius.circular(R.pill),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: kMobile ? S.of(11) : S.of(10),
              vertical: kMobile ? S.s4 : S.of(3)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, weight: W.label, color: AppColors.fg1)),
            ),
            if (onTitleTap != null) ...[
              SizedBox(width: S.of(3)),
              AppIcon('chevron-right',
                  size: kMobile ? 11 : 10, color: AppColors.fg3),
            ],
          ]),
        ),
      );

  Widget _back() => Semantics(
        button: true,
        label: 'Back',
        child: Pressable(
          kind: PressKind.button,
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onBack,
            child: Glass(
              radius: BorderRadius.circular(R.of(20)),
              child: Container(
                height: 40,
                constraints: const BoxConstraints(minWidth: 40),
                padding: EdgeInsets.symmetric(
                    horizontal:
                        backCount != null && backCount! > 0 ? S.s12 : 0),
                alignment: Alignment.center,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  AppIcon('chevron-left', size: 18, color: AppColors.fg1),
                  if (backCount != null && backCount! > 0) ...[
                    SizedBox(width: S.s2),
                    Text('${backCount!}',
                        style: sans(15, color: AppColors.fg1)),
                  ],
                ]),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final bg = readingBg;
    final centre = Semantics(
      button: onTitleTap != null,
      label: title,
      hint: titleHint,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTitleTap,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Stack(
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            children: [
              _avatar(),
              Padding(
                padding:
                    EdgeInsets.only(top: 36.0 - (kMobile ? S.s4 : S.of(3))),
                child: _pill(),
              ),
            ],
          ),
          if (status != null) status!,
        ]),
      ),
    );
    final body = SizedBox(
      height: overlap - GlassTopFrame.fade,
      child: Padding(
        padding: EdgeInsets.fromLTRB(kMobile ? S.s16 : S.s12,
            kMobile ? S.s4 : S.s8, kMobile ? S.s16 : S.s12, 0),
        child: Stack(children: [
          Align(alignment: Alignment.topCenter, child: centre),
          if (onBack != null || leading != null)
            Positioned(left: 0, top: 0, child: leading ?? _back()),
          if (trailing != null) Positioned(right: 0, top: 0, child: trailing!),
        ]),
      ),
    );
    if (!kMobile) {
      return SizedBox(
        height: overlap,
        child: Align(alignment: Alignment.topCenter, child: body),
      );
    }
    return SizedBox(
        height: overlap, child: GlassTopFrame(color: bg, child: body));
  }
}

class AgentDisc extends StatelessWidget {
  const AgentDisc(
      {super.key, required this.id, required this.size, this.ring = false});

  final String id;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    // Once the roster is in, the character brings its own tile.
    if (agentTileFor(id) != null) {
      return Container(
        width: size,
        height: size,
        foregroundDecoration: ring
            ? ShapeDecoration(
                shape: agentTileBorder(size,
                    side: BorderSide(color: readingBg, width: 2)))
            : null,
        child: AgentMochi(id, size: size),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: avatarDecoration(size,
          color: kMobile ? ChatColors.cardButton : AppColors.surface3,
          side: ring ? BorderSide(color: readingBg, width: 2) : BorderSide.none),
      alignment: Alignment.center,
      child: AgentMochi(id, size: size * 0.6),
    );
  }
}

/// Groups consecutive messages into runs: same sender, under five minutes
/// apart. Returns, per index, whether it starts and whether it ends a run.
List<({bool first, bool last})> chatRuns<T>(
  List<T> items, {
  required String Function(T) sender,
  required DateTime? Function(T) at,
  bool Function(T)? breaks,

  /// Time apart that starts a new run; null keeps one speaker's messages in
  /// one run however long between them.
  Duration? gap = const Duration(minutes: 5),
}) {
  bool joins(int a, int b) {
    if (breaks != null && (breaks(items[a]) || breaks(items[b]))) return false;
    if (sender(items[a]) != sender(items[b])) return false;
    if (gap == null) return true;
    final ta = at(items[a]);
    final tb = at(items[b]);
    if (ta == null || tb == null) return true;
    return tb.difference(ta).abs() < gap;
  }

  return [
    for (var i = 0; i < items.length; i++)
      (
        first: i == 0 || !joins(i - 1, i),
        last: i == items.length - 1 || !joins(i, i + 1),
      )
  ];
}

/// Phone: a file, image or artifact card in a chat is no wider than an
/// agent's bubble (the lane less its 24pt right gutter), so it lines up
/// with the replies around it instead of running edge to edge. Desktop
/// cards keep their own caps.
class PhoneBubbleWidth extends StatelessWidget {
  const PhoneBubbleWidth({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!kMobile) return child;
    return LayoutBuilder(
      builder: (context, box) => Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: box.maxWidth.isFinite
                  ? math.max(box.maxWidth - 24, 0.0)
                  : double.infinity),
          child: child,
        ),
      ),
    );
  }
}

/// A bubble with its round icons at the right edge: level with the bubble's
/// last line when there is room beside it, else just under it at the right.
/// The same one place in DMs, groups and channels.
class MarksBeside extends MultiChildRenderObjectWidget {
  MarksBeside(
      {super.key,
      required Widget line,
      required Widget trailing,
      this.drawn,
      this.lane})
      : super(children: [line, trailing]);

  /// How wide the bubble draws in a lane [lane] wide, when the line's own
  /// box runs wider than what you see.
  final double Function(double lane)? drawn;
  final double? lane;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMarksBeside()
        ..drawn = drawn
        ..lane = lane;

  @override
  void updateRenderObject(BuildContext context, _RenderMarksBeside r) {
    r
      ..drawn = drawn
      ..lane = lane
      ..markNeedsLayout();
  }
}

class _MarksData extends ContainerBoxParentData<RenderBox> {}

class _RenderMarksBeside extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _MarksData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _MarksData> {
  double Function(double lane)? drawn;
  double? lane;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MarksData) child.parentData = _MarksData();
  }

  @override
  void performLayout() {
    final line = firstChild!, side = childAfter(line)!;
    final width = constraints.maxWidth;
    line.layout(constraints.loosen(), parentUsesSize: true);
    side.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
    (line.parentData! as _MarksData).offset = Offset.zero;
    final sd = side.parentData! as _MarksData;
    final shown = drawn == null || lane == null
        ? line.size.width
        : math.min(line.size.width, drawn!(lane!));
    // What the icons draw, though their row may fill the lane at the right.
    final tag = math.min(side.size.width,
        side.getMaxIntrinsicWidth(side.size.height));
    if (shown + 8 + tag <= width) {
      // Centred on the bubble's last line of text.
      final y = math.max(0.0, line.size.height - 19 - side.size.height / 2);
      sd.offset = Offset(width - side.size.width, y);
      size = constraints.constrain(Size(width, line.size.height));
    } else {
      sd.offset = Offset(width - side.size.width, line.size.height + 2);
      size = constraints.constrain(
          Size(width, line.size.height + 2 + side.size.height));
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
