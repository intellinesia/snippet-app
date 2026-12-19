import 'app_icons.dart';
import 'quiet_icons.dart';
import 'dart:async';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';
export 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/services.dart';

import 'platform.dart';
import 'shell_panel.dart' show openSessionInTab;
import 'package:flutter/gestures.dart'
    show kTouchSlop, kMiddleMouseButton, PointerDeviceKind;
import 'gesture_physics.dart';
import 'api.dart';
import 'canvas/canvas_link.dart';
import 'canvas/artifact_link_card.dart' show linkCardFor;
import 'canvas/canvas_nav.dart';
import 'chat_links.dart';
import 'chat/inline_refs.dart'
    show refBuilders, refInlineSyntaxes, withRefResolver;
import 'media_views.dart';
import 'theme.dart';
import 'empty_mochi.dart';
import 'components.dart';
import 'dialog_widgets.dart';
import 'markdown_widgets.dart';
import 'menu_widgets.dart';
import 'chat/chat_style.dart'
    show ChatBubble, ChatBubbleRow, chatMarkdownExtensions, chatMarkdownStyle;
import 'screens/artifact_viewer.dart' show openArtifact;
import 'screens/file_viewer.dart' show openFileForViewing, presentFileOnDesktop;
import 'screens/session.dart' show SessionScreen;
import 'panel.dart' show presentScreen;
import 'screens/mobile_chrome.dart';
import 'tap_detector.dart';
import 'text_size.dart';

export 'components.dart';
export 'empty_mochi.dart' show EmptyMood, EmptyMochi;
export 'dialog_widgets.dart';
export 'markdown_widgets.dart';
export 'menu_widgets.dart';

class AppLoading extends StatelessWidget {
  const AppLoading({super.key, this.label = 'Loading'});
  final String label;

  @override
  Widget build(BuildContext context) => PageLoader(label: label);
}

/// Phone-only haptics: light for taps, selection for toggles and tabs,
/// medium for long-press menus. No-ops elsewhere.
void tapHaptic() {
  if (kMobile) HapticFeedback.lightImpact();
}

void pickHaptic() {
  if (kMobile) HapticFeedback.selectionClick();
}

void holdHaptic() {
  if (kMobile) HapticFeedback.mediumImpact();
}

/// [onSelect] null disables the whole row (e.g. a locked field).
class Pills<T> extends StatelessWidget {
  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T>? onSelect;
  final String? Function(T)? iconFor;
  const Pills({
    super.key,
    required this.items,
    required this.selected,
    this.onSelect,
    this.iconFor,
  });

  Widget _label(T val, String label, TextStyle style) {
    final icon = iconFor?.call(val);
    final text = Text(label, style: style);
    if (icon == null) return text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(icon, size: (style.fontSize ?? 13) + 1, color: style.color),
        SizedBox(width: S.s6),
        text,
      ],
    );
  }

  Widget _segmented() => Container(
    padding: EdgeInsets.all(S.s4),
    decoration: BoxDecoration(
      color: AppColors.surface1,
      borderRadius: BorderRadius.circular(R.of(22)),
      boxShadow: [
        BoxShadow(
          color: AppColors.fg1.withValues(alpha: 0.08),
          spreadRadius: 1,
        ),
      ],
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (val, label) in items)
            TapDetector(
              onTap: onSelect == null
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      onSelect!(val);
                    },
              child: AnimatedContainer(
                duration: Motion.quick,
                padding: EdgeInsets.symmetric(
                  horizontal: S.of(13),
                  vertical: S.s8,
                ),
                decoration: BoxDecoration(
                  color: selected == val
                      ? AppColors.surface3
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(R.of(18)),
                ),
                child: _label(
                  val,
                  label,
                  sans(
                    14,
                    color: selected == val ? AppColors.fg1 : AppColors.fg3,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => kMobile
      ? _segmented()
      : Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final (val, label) in items)
              Pressable(
                enabled: onSelect != null,
                child: TapDetector(
                  onTap: onSelect == null
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          onSelect!(val);
                        },
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: S.of(10),
                      vertical: S.s4,
                    ),
                    decoration: BoxDecoration(
                      // Selection is a NEUTRAL surface step, not the accent. The
                      // accent is reserved for STATE (running, needs-attention), so
                      // an accent-filled chip reads as an alert rather than "this is
                      // on" — and it collides with the same hue already meaning
                      // status elsewhere. Matches IconBtn.active and the nav rows.
                      color: selected == val
                          ? AppColors.surface3
                          : AppColors.surface2,
                      borderRadius: BorderRadius.circular(R.sm),
                      border: Border.all(
                        color: selected == val
                            ? AppColors.border2
                            : AppColors.border,
                      ),
                    ),
                    child: _label(
                      val,
                      label,
                      sans(
                        12,
                        weight: W.label,
                        color: selected == val ? AppColors.fg1 : AppColors.fg2,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
}

// Palette link ink: the theme accent, same as ChatColors.action — never a
// fixed hue, so it stays readable and on-palette in every theme.
Color get _linkColor => AppColors.accent;

final _codedLink = RegExp(
  r'`(\[[^\]`]+\]\((?:session|artifact|agent|thread|task|canvas):[^)\s`]+\))`',
);
final _diffFenceOpenRe = RegExp(r'^([ \t]{0,3})(`{3,})(diff|patch)\s*$');
final _innerBacktickLineRe = RegExp(r'^[ +\-]?[ \t]*`{3,}');

String unwrapCodedLinks(String md) =>
    _widenDiffFences(md.replaceAllMapped(_codedLink, (m) => m.group(1)!));

/// Unified diffs of Markdown files often contain unchanged context lines like
/// ` ``` ` (1 leading space + 3 backticks), which CommonMark treats as closing
/// an outer 3-backtick ```diff fence mid-diff. Widening the outer diff fence
/// to outrank any inner backtick run keeps the entire diff inside one block.
String _widenDiffFences(String text) {
  if (!text.contains('```diff') && !text.contains('```patch')) return text;
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final open = _diffFenceOpenRe.firstMatch(lines[i]);
    if (open == null) continue;
    final indent = open.group(1)!;
    final fence = open.group(2)!;
    final lang = open.group(3)!;
    int? closeIdx;
    var maxInnerTicks = fence.length;
    for (var j = i + 1; j < lines.length; j++) {
      final line = lines[j];
      final trimmed = line.trim();
      // A true closing fence has no diff prefix ('+', '-', or context space paired with diff lines)
      // and matches the outer fence at the end of the diff section, or before a blank line + heading/prose.
      if (RegExp('^\\s*`{${fence.length},}\\s*\$').hasMatch(line) &&
          !line.startsWith(' ') &&
          !line.startsWith('+') &&
          !line.startsWith('-')) {
        final nextNonEmpty = lines
            .skip(j + 1)
            .map((l) => l.trimRight())
            .firstWhere((l) => l.isNotEmpty, orElse: () => '');
        final looksLikeMoreDiff =
            nextNonEmpty.startsWith('@@ ') ||
            nextNonEmpty.startsWith('diff --git ') ||
            nextNonEmpty.startsWith('+') ||
            nextNonEmpty.startsWith('-');
        if (!looksLikeMoreDiff) {
          closeIdx = j;
          break;
        }
      }
      if (_innerBacktickLineRe.hasMatch(line) || trimmed.startsWith('```')) {
        for (final m in RegExp(r'`{3,}').allMatches(line)) {
          if (m.group(0)!.length >= maxInnerTicks) {
            maxInnerTicks = m.group(0)!.length + 1;
          }
        }
      }
    }
    if (closeIdx != null && maxInnerTicks > fence.length) {
      final wider = '`' * maxInnerTicks;
      lines[i] = '$indent$wider$lang';
      lines[closeIdx] = '$indent$wider';
      i = closeIdx;
    }
  }
  return lines.join('\n');
}

void openMarkdownLink(String? href, [BuildContext? context, String? text]) {
  if (href == null || href.isEmpty) return;
  if (parseCanvasRef(href) case final ref?) {
    if (context == null) return;
    openCanvas(
      context,
      canvasId: ref.canvasId,
      frameId: ref.frameId,
      elId: ref.elId,
      rev: ref.rev,
    );
    return;
  }
  if (parseChatLink(href) case final link?) {
    if (context == null) return;
    final client = DaemonScope.maybeOf(context) ?? DaemonScope.current;
    if (client == null) {
      toast(context, 'Connect to the machine to open this link.', danger: true);
      return;
    }
    openChatLink(context, client, link, text);
    return;
  }
  final uri = Uri.tryParse(href);
  if (uri == null) return;
  if (uri.scheme == 'artifact') {
    if (context != null) _openArtifactLink(context, uri);
    return;
  }
  if (uri.scheme == 'session') {
    if (context != null) _openSessionLink(context, uri, text);
    return;
  }
  if (uri.scheme.isEmpty || uri.scheme == 'file') {
    if (context != null) _openFileLink(context, uri);
    return;
  }
  launchUrl(uri, mode: LaunchMode.externalApplication);
}

void _openFileLink(BuildContext context, Uri uri) {
  final raw = uri.scheme == 'file'
      ? uri.toFilePath()
      : Uri.decodeComponent(uri.path);
  if (raw.isEmpty) return;
  final client = DaemonScope.maybeOf(context) ?? DaemonScope.current;
  if (client == null) {
    toast(context, 'Connect to the machine to open this file.', danger: true);
    return;
  }
  final scope = DaemonScope.scopeOf(context);
  final ws = scope?.workspace ?? '';
  final path = raw.startsWith('/') || ws.isEmpty
      ? raw
      : '${ws.endsWith('/') ? ws : '$ws/'}$raw';
  final name = raw.split('/').last;
  if (openFileForViewing(context, client: client, path: path, name: name)) {
    return;
  }
  final open = scope?.onOpenFile;
  if (open != null) {
    open(path, name);
  } else {
    presentFileOnDesktop(context, client: client, path: path, name: name);
  }
}

void _openSessionLink(BuildContext context, Uri uri, String? text) {
  final id = Uri.decodeComponent(uri.path).trim();
  final client = DaemonScope.maybeOf(context) ?? DaemonScope.current;
  if (client == null || id.isEmpty) {
    toast(
      context,
      'Connect to the machine to open this session.',
      danger: true,
    );
    return;
  }
  final title = (text ?? '').trim();
  final open = context
      .findAncestorWidgetOfExactType<SessionScreen>()
      ?.onOpenSession;
  if (open != null) {
    open(id, title, null);
    return;
  }
  final tab = openSessionInTab;
  if (!kMobile && tab != null) {
    tab(client, id, title);
    return;
  }
  presentScreen(
    context,
    builder: (_, close) => SessionScreen(
      client: client,
      sessionId: id,
      title: title,
      onMenu: close,
    ),
  );
}

void _openArtifactLink(BuildContext context, Uri uri) {
  final path = Uri.decodeComponent(uri.path);
  final cut = path.lastIndexOf('/');
  if (cut <= 0) return;
  final session = path.substring(0, cut);
  final tail = path.substring(cut + 1);
  final at = tail.lastIndexOf('@');
  final id = at > 0 ? tail.substring(0, at) : tail;
  final version = at > 0 ? int.tryParse(tail.substring(at + 1)) : null;
  final client = DaemonScope.maybeOf(context) ?? DaemonScope.current;
  if (client == null || id.isEmpty) {
    toast(
      context,
      'Connect to the machine to open this artifact.',
      danger: true,
    );
    return;
  }
  openArtifact(
    context,
    client: client,
    session: session,
    id: id,
    version: version,
  );
}

/// Themed markdown stylesheet for agent messages.
/// Cached per-process to avoid rebuilding the full stylesheet on every Bubble
/// rebuild — the stylesheet is pure allocation and identical across the session
/// lifetime when the theme doesn't change.
MarkdownStyleSheet? _cachedMarkdownStyle;
int? _cachedMarkdownThemeIndex;

MarkdownStyleSheet markdownStyle(BuildContext context) {
  final themeIndex = ThemeManager.instance.index * 2 + (kMobile ? 1 : 0);
  if (_cachedMarkdownStyle != null && _cachedMarkdownThemeIndex == themeIndex) {
    return _cachedMarkdownStyle!;
  }
  _cachedMarkdownThemeIndex = themeIndex;
  _cachedMarkdownStyle = MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
    p: TS.body(),
    pPadding: EdgeInsets.zero,
    strong: TS.body(AppColors.fg1).copyWith(fontWeight: weightFor(W.strong)),
    em: TS.body().copyWith(fontStyle: FontStyle.italic),
    a: TS
        .body(_linkColor)
        .copyWith(
          decoration: TextDecoration.underline,
          decorationColor: _linkColor.withValues(alpha: 0.5),
        ),
    h1: TS.sectionTitle(),
    h1Padding: EdgeInsets.only(top: S.s12, bottom: S.s4),
    h2: TS.rowTitle().copyWith(fontWeight: weightFor(W.strong)),
    h2Padding: EdgeInsets.only(top: S.s12, bottom: S.s4),
    h3: TS.rowTitle(),
    h3Padding: EdgeInsets.only(top: S.s8, bottom: S.s2),
    listIndent: 20,
    listBulletPadding: EdgeInsets.only(right: S.s6),
    code: TS
        .code(AppColors.fg1)
        .copyWith(
          fontSize: kMobile ? 14 : 13,
          backgroundColor: AppColors.hover,
        ),
    codeblockPadding: EdgeInsets.zero,
    codeblockDecoration: const BoxDecoration(),
    blockquote: TS.body(AppColors.fg3),
    blockquotePadding: EdgeInsets.fromLTRB(S.s12, S.s2, 0, S.s2),
    blockquoteDecoration: BoxDecoration(
      border: Border(left: BorderSide(color: AppColors.lineStrong, width: 2)),
    ),
    listBullet: TS.body(AppColors.fg3),
    tableBody: TS.ui(),
    tableHead: TS.ui(AppColors.fg1).copyWith(fontWeight: weightFor(W.label)),
    tableHeadAlign: TextAlign.left,
    // FlexColumnWidth stretches every markdown table to the full message width.
    // Intrinsic columns keep phone tables content-sized; the markdown package
    // supplies horizontal scrolling when a long URL or code value needs it.
    tableColumnWidth: kMobile
        ? const IntrinsicColumnWidth()
        : const FlexColumnWidth(),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
  );
  return _cachedMarkdownStyle!;
}

/// The agent's replies: [markdownStyle] with the reading serif for prose on a
/// phone. Headings, code and tables keep the interface faces.
MarkdownStyleSheet? _cachedAgentMarkdownStyle;
int? _cachedAgentMarkdownThemeIndex;

MarkdownStyleSheet agentMarkdownStyle(BuildContext context) {
  final base = markdownStyle(context);
  final themeIndex = ThemeManager.instance.index;
  if (_cachedAgentMarkdownStyle != null &&
      _cachedAgentMarkdownThemeIndex == themeIndex) {
    return _cachedAgentMarkdownStyle!;
  }
  _cachedAgentMarkdownThemeIndex = themeIndex;
  final reading = TS.reading();
  // Desktop transcript: the 13/19, a step below white.
  final prose = kMobile
      ? reading
      : reading.copyWith(
          fontSize: 13,
          height: 19 / 13,
          color: Color.lerp(AppColors.fg1, AppColors.fg2, 0.35),
        );
  _cachedAgentMarkdownStyle = base.copyWith(
    p: prose,
    strong: prose.copyWith(fontWeight: weightFor(W.strong)),
    em: prose.copyWith(fontStyle: FontStyle.italic),
    a: prose.copyWith(
      color: _linkColor,
      decoration: TextDecoration.underline,
      decorationColor: _linkColor.withValues(alpha: 0.5),
    ),
    listBullet: prose.copyWith(color: AppColors.fg3),
    blockquote: prose.copyWith(
      color: AppColors.fg3,
      fontStyle: FontStyle.italic,
    ),
    code: kMobile
        ? TS
              .code(Color.lerp(AppColors.fg1, AppColors.run, 0.3))
              .copyWith(fontSize: 13, backgroundColor: AppColors.surface2)
        : TS
              .code(AppColors.fg1)
              .copyWith(fontSize: 13, backgroundColor: AppColors.surface1),
  );
  return _cachedAgentMarkdownStyle!;
}

/// The reading styles with a document heading scale, for whole markdown files.
MarkdownStyleSheet documentMarkdownStyle(BuildContext context) =>
    agentMarkdownStyle(context).copyWith(
      h1: sans(26, height: 32 / 26, spacing: -0.5, color: AppColors.fg1),
      h1Padding: EdgeInsets.only(top: S.s4, bottom: S.s6),
      h2: sans(20, height: 26 / 20, spacing: -0.3, color: AppColors.fg1),
      h2Padding: EdgeInsets.only(top: S.of(18), bottom: S.s4),
      h3: sans(17, height: 23 / 17, color: AppColors.fg1),
      h3Padding: EdgeInsets.only(top: S.of(14), bottom: S.s2),
      h4: sans(15, height: 20 / 15, color: AppColors.fg2),
    );

/// Dimmed markdown for live model thinking/reasoning — same structure as
/// [markdownStyle], quieter palette so it reads as an aside, not the answer.
MarkdownStyleSheet? _cachedThinkingMarkdownStyle;
int? _cachedThinkingMarkdownThemeIndex;

MarkdownStyleSheet thinkingMarkdownStyle(BuildContext context) {
  final themeIndex = ThemeManager.instance.index;
  if (_cachedThinkingMarkdownStyle != null &&
      _cachedThinkingMarkdownThemeIndex == themeIndex) {
    return _cachedThinkingMarkdownStyle!;
  }
  _cachedThinkingMarkdownThemeIndex = themeIndex;
  final dim = AppColors.fg3;
  final dim2 = AppColors.fg3;
  _cachedThinkingMarkdownStyle = MarkdownStyleSheet.fromTheme(Theme.of(context))
      .copyWith(
        p: sans(13, height: 1.45, color: dim),
        pPadding: EdgeInsets.zero,
        em: sans(
          13,
          height: 1.45,
          color: dim,
        ).copyWith(fontStyle: FontStyle.italic),
        strong: sans(13, height: 1.45, color: dim, weight: W.label),
        a: sans(13, height: 1.45, color: _linkColor).copyWith(
          decoration: TextDecoration.underline,
          decorationColor: _linkColor.withValues(alpha: 0.5),
        ),
        h1: sans(kMobile ? 16 : 14, weight: W.label, height: 1.3, color: dim),
        h1Padding: EdgeInsets.only(top: S.s4, bottom: S.s2),
        h2: sans(kMobile ? 14 : 13, weight: W.label, height: 1.3, color: dim),
        h2Padding: EdgeInsets.only(top: S.s4, bottom: S.s2),
        h3: sans(kMobile ? 14 : 13, weight: W.label, height: 1.3, color: dim),
        h3Padding: EdgeInsets.only(top: S.s2, bottom: S.of(1)),
        code: mono(12, color: dim2),
        codeblockPadding: EdgeInsets.zero,
        codeblockDecoration: const BoxDecoration(),
        blockquote: sans(13, height: 1.45, color: dim2),
        blockquoteDecoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(R.xs),
          border: Border(left: BorderSide(color: AppColors.border, width: 2)),
        ),
        listBullet: sans(13, height: 1.45, color: dim),
        tableBody: sans(12, color: dim),
        tableColumnWidth: kMobile
            ? const IntrinsicColumnWidth()
            : const FlexColumnWidth(),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
      );
  return _cachedThinkingMarkdownStyle!;
}

/// Live thinking/reasoning stream — full markdown, dimmed.

/// Solar glyphs leave about 2 of their 24 units clear on each side, so a lift
/// keeps the ink level with the text beside it at 16 to 24 pt.
const double _iconOptical = 1.16;

/// One step down the size scale for the drawn glyph, so icons read lighter
/// beside their labels. The layout box and tap area keep the requested size.
double iconStep(double size) {
  const steps = <int, double>{
    30: 26,
    28: 24,
    26: 22,
    24: 20,
    22: 19,
    20: 18,
    19: 17,
    18: 16,
    17: 15,
    16: 14,
    15: 13,
    14: 13,
    13: 12,
    12: 11,
    11: 10,
    10: 9,
  };
  return steps[size.round()] ?? size * 0.88;
}

/// One icon set (Solar) drawn from the bundled Solar fonts, in an explicit
/// square so glyphs never push their neighbours around.
class AppIcon extends StatelessWidget {
  final String name;
  final double size;
  final Color? color;

  /// Optical size correction for a glyph that over- or under-fills its box.
  final double visualScale;

  /// Fill weight for selected or active states.
  final bool filled;
  const AppIcon(
    this.name, {
    super.key,
    this.size = 18,
    this.color,
    this.visualScale = 1.0,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    final scaled = scaledChrome(context, size);
    if (name.startsWith('provider:')) {
      return ProviderLogo(
        name.substring(9),
        size: size * visualScale,
        color: color,
      );
    }
    // Quiet v4 glyphs are outline-only SVGs; `filled` does not apply —
    // selected states come from plates and tonal fills, never glyph fill.
    final quiet =
        quietIconFor(name) ?? (kMobile ? quietPhoneAliases[name] : null);
    if (quiet != null) {
      final ink = color ?? AppColors.fg2;
      return SizedBox.square(
        dimension: scaled,
        child: Center(
          child: SvgPicture.asset(
            quietIconAsset(quiet),
            width: scaled * visualScale,
            height: scaled * visualScale,
            colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
            // A missing asset falls back to the Solar glyph rather than
            // leaving a hole (e.g. tests without the asset bundle).
            errorBuilder: (_, __, ___) => Icon(
              appIcons[name] ?? appIcons['circle']!,
              size: iconStep(scaled) * visualScale * _iconOptical,
              color: ink,
            ),
          ),
        ),
      );
    }
    return SizedBox.square(
      dimension: scaled,
      child: Center(
        child: Icon(
          (filled ? appIconsFilled[name] : null) ??
              appIcons[name] ??
              appIcons['circle']!,
          size: iconStep(scaled) * visualScale * _iconOptical,
          color: color ?? AppColors.fg2,
        ),
      ),
    );
  }
}

/// Glowing status dot.
class StatusDot extends StatefulWidget {
  final String status; // online | running | offline | checking
  final double size;
  final Color? color;
  const StatusDot({
    super.key,
    this.status = 'online',
    this.size = 9,
    this.color,
  });
  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot>
    with SingleTickerProviderStateMixin {
  /// Assigned in initState, NOT as a lazy `late final` initialiser.
  ///
  /// A lazy initialiser is evaluated on FIRST ACCESS, and for a static status
  /// ('online'/'offline') `build` never reads it — so `dispose` became the first
  /// access and constructed an AnimationController on an element that was
  /// already unmounting, throwing "the widget's element tree is no longer
  /// stable". Creating it eagerly removes the ordering dependency entirely.
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
  }

  /// Reduced motion stops the breath but keeps the lit dot: the state is still
  /// readable from colour alone, so nothing is lost by holding it steady.
  bool get _pulses => widget.status == 'checking' || widget.status == 'running';

  void _sync() {
    if (!_pulses || reduceMotion(context)) {
      if (_c.isAnimating) _c.stop();
      _c.value = 1;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status) _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Color get _color =>
      widget.color ??
      switch (widget.status) {
        'online' => AppColors.ok,
        'running' => AppColors.run,
        'offline' => AppColors.danger,
        _ => AppColors.fg3,
      };

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final c = _color;
    final dot = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: c,
        shape: BoxShape.circle,
        // Desktop is flat: no glow around status dots.
        boxShadow: widget.status == 'offline' || !kMobile
            ? null
            : [
                BoxShadow(
                  color: c.withValues(alpha: 0.6),
                  blurRadius: 8,
                  spreadRadius: 1,
                ),
              ],
      ),
    );
    if (_pulses) {
      return RepaintBoundary(
        child: FadeTransition(
          opacity: Tween(begin: 0.45, end: 1.0).animate(_c),
          child: dot,
        ),
      );
    }
    return dot;
  }
}

/// Card: s1 on phones; the raised s2 surface on desktop.
class AppCard extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? padding;
  const AppCard({super.key, required this.child, this.onTap, this.padding});
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    return Pressable(
      enabled: onTap != null,
      kind: PressKind.card,
      radius: kMobile ? R.card : Raised.radius,
      child: Material(
        color: kMobile ? AppColors.surface1 : Raised.fill,
        shape: RoundedRectangleBorder(
          borderRadius:
              BorderRadius.circular(kMobile ? R.card : Raised.radius),
          side: kMobile
              ? BorderSide.none
              : BorderSide(color: Raised.line, width: AppColors.hairline),
        ),
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  tapHaptic();
                  onTap!();
                },
          borderRadius:
              BorderRadius.circular(kMobile ? R.card : Raised.radius),
          child: Padding(
            padding: padding ?? EdgeInsets.all(S.of(14)),
            child: child,
          ),
        ),
      ),
    );
  }
}

enum BtnVariant {
  primary,
  secondary,

  /// A surface STEP, no border.
  ///
  /// The design language has no borders and reserves the accent hue for state,
  /// so neither [primary] (accent fill) nor [secondary] (hairline) is right for
  /// a plain action. This is the doc's chip/active ladder doing the work.
  surface,
  outline,
  ghost,
  danger,
}

class Btn extends StatelessWidget {
  final String label;
  final BtnVariant variant;
  final bool small;
  final bool full;
  final bool disabled;
  final String? icon;
  final String? iconRight;
  final VoidCallback? onTap;

  /// Working: the label stays as it is and a small spinner takes the icon's
  /// place, so the button never swaps to "Saving…"; taps wait until done.
  final bool busy;
  const Btn(
    this.label, {
    super.key,
    this.variant = BtnVariant.primary,
    this.small = false,
    this.full = false,
    this.disabled = false,
    this.icon,
    this.iconRight,
    this.onTap,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    // Busy keeps the button's own colours: it is working, not unavailable.
    final (Color bg, Color fg, Color? bd) = disabled && !busy
        ? switch (variant) {
            BtnVariant.outline => (
              Colors.transparent,
              AppColors.fg3,
              AppColors.border,
            ),
            BtnVariant.ghost => (Colors.transparent, AppColors.fg3, null),
            _ => (AppColors.surface3, AppColors.fg2, null),
          }
        : switch (variant) {
            BtnVariant.primary => (
              AppColors.accentFill,
              AppColors.accentFg,
              null,
            ),
            BtnVariant.secondary => (
              AppColors.surface2,
              AppColors.fg1,
              AppColors.border,
            ),
            // Ladder, not a line: the fill is the separation.
            BtnVariant.surface => (AppColors.surface3, AppColors.fg2, null),
            BtnVariant.outline => (
              Colors.transparent,
              AppColors.fg1,
              AppColors.border,
            ),
            BtnVariant.ghost => (Colors.transparent, AppColors.fg2, null),
            // Fill alone, like the other quiet buttons; no red outline.
            BtnVariant.danger => (AppColors.dangerBg, AppColors.danger, null),
          };
    // Desktop hover is a step in the button's own hue, never a grey wash over
    // a coloured fill.
    final hover = switch (variant) {
      BtnVariant.primary => AppColors.accentFg.withValues(alpha: 0.10),
      BtnVariant.danger => AppColors.danger.withValues(alpha: 0.10),
      BtnVariant.ghost || BtnVariant.outline => AppColors.surface2,
      _ => AppColors.fg1.withValues(alpha: 0.06),
    };
    // Compact on desktop (mouse); desktop keeps 28 so a toolbar does not grow.
    // Phone: the regular face is 40 inside a 48 target, like the kit's pills.
    final h = small ? (kMobile ? 36.0 : 28.0) : (kMobile ? 40.0 : 28.0);
    final targetPad = kMobile && !small ? 4.0 : 0.0;
    final radius = kMobile ? R.pill : (small ? R.sm : R.md);
    final child = Row(
      mainAxisSize: full ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy) ...[
          Spinner(size: small ? 12 : 14, color: fg),
          SizedBox(width: S.s8),
        ] else if (icon != null) ...[
          AppIcon(icon!, size: small ? 15 : 17, color: fg),
          SizedBox(width: S.s8),
        ],
        Flexible(
          child: Text(
            label,
            style: kMobile
                ? sans(small ? 13 : 15, weight: W.strong, color: fg)
                : sans(small ? 12 : 13, weight: W.label, color: fg),
          ),
        ),
        if (iconRight != null) ...[
          SizedBox(width: S.s8),
          AppIcon(iconRight!, size: small ? 15 : 17, color: fg),
        ],
      ],
    );
    final enabled = !disabled && !busy && onTap != null;
    void tap() {
      tapHaptic();
      onTap!();
    }

    final face = Material(
      color: bg,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: enabled ? tap : null,
        borderRadius: BorderRadius.circular(radius),
        hoverColor: hover,
        highlightColor: hover,
        focusColor: hover,
        child: Container(
          constraints: BoxConstraints(minHeight: h),
          width: full ? double.infinity : null,
          alignment: full ? Alignment.center : null,
          padding: EdgeInsets.symmetric(
            horizontal: small ? S.s12 : S.s16,
            vertical: 4,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border:
                bd != null && !(kMobile && variant == BtnVariant.secondary)
                ? Border.all(color: bd)
                : null,
          ),
          child: child,
        ),
      ),
    );
    return Pressable(
      enabled: enabled,
      child: targetPad == 0
          ? face
          // One labelled node at the full target, not a face inside a hit box.
          : MergeSemantics(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: enabled ? tap : null,
                child: Padding(
                    padding: EdgeInsets.symmetric(vertical: targetPad),
                    child: face),
              ),
            ),
    );
  }
}

/// A button's words while it works: the label stays exactly as it is and a
/// small spinner sits before it, never a swap to "Saving..." or "Approving".
class BusyLabel extends StatelessWidget {
  const BusyLabel(this.label, {super.key, required this.busy, this.style});
  final String label;
  final bool busy;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, maxLines: 1, style: style);
    if (!busy) return text;
    final size = ((style?.fontSize ?? 13) * 0.9).clamp(10.0, 16.0);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Spinner(size: size, color: style?.color ?? AppColors.fg2),
      const SizedBox(width: 6),
      Flexible(child: text),
    ]);
  }
}

/// Accent pill action (Claude-style primary affordance).
class PillBtn extends StatelessWidget {
  final String label;
  final String? icon;
  final VoidCallback? onTap;
  const PillBtn(this.label, {super.key, this.icon, this.onTap});
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    return Opacity(
      opacity: onTap == null ? 0.45 : 1,
      child: Pressable(
        enabled: onTap != null,
        child: Material(
          color: AppColors.accentFill,
          borderRadius: BorderRadius.circular(kMobile ? R.pill : R.md),
          child: InkWell(
            onTap: onTap == null
                ? null
                : () {
                    tapHaptic();
                    onTap!();
                  },
            borderRadius: BorderRadius.circular(kMobile ? R.pill : R.md),
            child: Container(
              height: kMobile ? 48 : 28,
              padding: EdgeInsets.symmetric(
                horizontal: kMobile ? S.s20 : S.s12,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    AppIcon(
                      icon!,
                      size: kMobile ? 18 : 16,
                      color: AppColors.accentFg,
                    ),
                    SizedBox(width: S.s8),
                  ],
                  Text(
                    label,
                    style: sans(
                      kMobile ? 14 : 13,
                      weight: W.label,
                      color: AppColors.accentFg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How a surface answers a press: buttons shrink most, cards a little with a
/// surface lift, rows only tint (a scaling full-width row looks wrong).
enum PressKind { button, card, row }

/// Press feedback shared by buttons, cards, tiles and rows.
///
/// A `Listener` observes the pointer without joining the gesture arena, so the
/// child's own tap, ripple and long-press are untouched. Press-in is a fast
/// ease-out; release springs back with a hint of overshoot. Dragging past touch
/// slop (a scroll) releases it. Reduced motion drops the scale, keeps the tint.
class Pressable extends StatefulWidget {
  final Widget child;

  /// Off for inert controls, and for a surface where motion would distract.
  final bool enabled;
  final PressKind kind;

  /// Pressed scale; defaults by [kind] and platform.
  final double? scale;

  /// Corner radius of the press tint. Cards and rows tint, buttons do not.
  final double radius;

  /// Fires a selection click on press-in (phone only).
  final bool haptic;

  /// Hold time before the press shows; for long-press targets, so a tap or
  /// The start of a scroll never flinches.
  final Duration delay;

  /// Long-press targets: a still hold lifts the surface before the menu opens.
  final bool lift;

  const Pressable({
    super.key,
    required this.child,
    this.enabled = true,
    this.kind = PressKind.button,
    this.scale,
    this.radius = 0,
    this.haptic = false,
    this.delay = Duration.zero,
    this.lift = false,
  });

  static const _pressIn = Duration(milliseconds: 90);
  static const _pressOut = Duration(milliseconds: 220);
  static const _down = SpringDescription(mass: 1, stiffness: 1100, damping: 66);
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 600,
    damping: 40,
  );
  static const _liftSpring = SpringDescription(
    mass: 1,
    stiffness: 520,
    damping: 36,
  );
  static const _liftDelay = Duration(milliseconds: 420);
  static const liftScale = 1.03;

  // Desktop is flat: a pointer click tints, it never shrinks the control.
  static double scaleFor(PressKind kind) => kMobile ? 0.98 : 1.0;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> with TickerProviderStateMixin {
  late final AnimationController _scale;
  late final AnimationController _tint;
  Offset? _origin;
  Timer? _hold;
  Timer? _liftTimer;
  bool _down = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _scale = AnimationController(
      vsync: this,
      value: 1,
      lowerBound: 0.5,
      upperBound: 1.5,
    );
    _tint = AnimationController(
      vsync: this,
      duration: Pressable._pressIn,
      reverseDuration: Pressable._pressOut,
      upperBound: 2,
    );
  }

  // Phone rows keep the press scale but no square tint (radius 0 showed a rectangle).
  bool get _tints =>
      widget.kind != PressKind.button &&
      !(kMobile && widget.kind == PressKind.row);

  void _press(PointerDownEvent e) {
    if (_disposed || !mounted || !widget.enabled || _down) return;
    _down = true;
    _origin = e.position;
    if (widget.delay == Duration.zero) {
      _show();
    } else {
      _hold = Timer(widget.delay, () {
        if (!_disposed && mounted && _down) _show();
      });
    }
    if (widget.lift && kMobile) {
      _liftTimer = Timer(Pressable._liftDelay, () {
        if (!_disposed && mounted && _down) _lift();
      });
    }
  }

  void _lift() {
    if (_disposed || !mounted) return;
    if (!reduceMotion(context)) {
      springTo(
        _scale,
        Pressable.liftScale,
        _scale.velocity,
        spring: Pressable._liftSpring,
        epsilon: 0.001,
      );
    }
    if (_tints) _tint.animateTo(2, duration: Pressable._pressIn);
  }

  void _show() {
    if (_disposed || !mounted) return;
    if (widget.haptic && kMobile) HapticFeedback.selectionClick();
    final to = kMobile ? widget.scale ?? Pressable.scaleFor(widget.kind) : 1.0;
    if (!reduceMotion(context) && to < 1) {
      springTo(_scale, to, 0, spring: Pressable._down, epsilon: 0.001);
    }
    if (_tints) _tint.animateTo(1, duration: Pressable._pressIn);
  }

  void _release() {
    _hold?.cancel();
    _liftTimer?.cancel();
    if (!_down) return;
    _down = false;
    _origin = null;
    if (_disposed || !mounted) return;
    if (_scale.value != 1) {
      final v = _scale.velocity;
      springTo(_scale, 1, v, spring: Pressable._spring, epsilon: 0.001);
    }
    if (_tints) _tint.animateBack(0, duration: Pressable._pressOut);
  }

  void _move(PointerMoveEvent e) {
    if (_disposed || !mounted) return;
    final o = _origin;
    if (_down && o != null && (e.position - o).distance > kTouchSlop) {
      _release();
    }
  }

  @override
  void didUpdateWidget(Pressable old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) _release();
  }

  @override
  void dispose() {
    _disposed = true;
    _down = false;
    _origin = null;
    _hold?.cancel();
    _liftTimer?.cancel();
    _scale.dispose();
    _tint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget out = widget.child;
    if (_tints) {
      out = Stack(
        fit: StackFit.passthrough,
        children: [
          out,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _tint,
                builder: (_, __) => DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.fg1.withValues(alpha: 0.05 * _tint.value),
                    borderRadius: BorderRadius.circular(widget.radius),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Listener(
      onPointerDown: _press,
      onPointerMove: _move,
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: AnimatedBuilder(
        animation: _scale,
        child: out,
        // Always wrapped: adding the Transform on press remounted the child
        // and dropped the tap in flight.
        builder: (_, child) =>
            Transform.scale(scale: _scale.value, child: child),
      ),
    );
  }
}

/// Opens [child] downward on a spring with the top edge fixed. Content stays
/// hidden for the first quarter of the growth, then fades in; on collapse it
/// fades by the square of the height so it is gone before the box closes.
class SpringExpand extends StatefulWidget {
  const SpringExpand({super.key, required this.open, required this.child});

  final bool open;
  final Widget child;

  static const spring = SpringDescription(mass: 1, stiffness: 320, damping: 34);

  @override
  State<SpringExpand> createState() => _SpringExpandState();
}

class _SpringExpandState extends State<SpringExpand>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: widget.open ? 1 : 0,
  );

  @override
  void didUpdateWidget(SpringExpand old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    final to = widget.open ? 1.0 : 0.0;
    if (reduceMotion(context)) {
      _c.value = to;
    } else {
      springTo(
        _c,
        to,
        _c.velocity,
        spring: SpringExpand.spring,
        epsilon: 0.001,
      );
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: widget.child,
    builder: (context, child) {
      final h = _c.value.clamp(0.0, 1.0);
      if (h == 0 && !widget.open) {
        return const SizedBox(width: double.infinity);
      }
      final fade = widget.open ? ((h - 0.25) / 0.75).clamp(0.0, 1.0) : h * h;
      return ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: h,
          child: Opacity(
            opacity: fade,
            child: Transform.translate(
              offset: Offset(0, widget.open ? -4 * (1 - fade) : 0),
              child: child,
            ),
          ),
        ),
      );
    },
  );
}

/// The one expand and collapse: the size eases open on [Motion.enter] over
/// [Motion.base] while the content fades in just behind it, and closes faster
/// over [Motion.close]. The child leaves the tree once collapsed. Reduced
/// motion keeps the fade and drops the size change.
/// A slot that something comes and goes from (an offline banner, a notice)
/// without making the content under it jump: it fades and the space grows or
/// closes smoothly. Pass null for nothing.
class SmoothSlot extends StatelessWidget {
  const SmoothSlot({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final reduced = reduceMotion(context);
    return AnimatedSize(
      duration: reduced ? Duration.zero : Motion.base,
      curve: Motion.enter,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : Motion.fast,
        child: child ?? const SizedBox(width: double.infinity),
      ),
    );
  }
}

class Reveal extends StatefulWidget {
  const Reveal({
    super.key,
    required this.show,
    required this.child,
    this.axis = Axis.vertical,
    this.fade = true,
  });

  final bool show;
  final Widget child;

  /// Horizontal slides a side column in from its leading edge.
  final Axis axis;
  final bool fade;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(
        vsync: this,
        value: widget.show ? 1 : 0,
        duration: Motion.base,
        reverseDuration: Motion.close,
      )..addStatusListener((s) {
        if (s == AnimationStatus.dismissed && mounted) setState(() {});
      });
  late final CurvedAnimation _size = CurvedAnimation(
    parent: _c,
    curve: Motion.enter,
    reverseCurve: Motion.enter.flipped,
  );
  // In behind the size on open, out in the first half on close.
  late final CurvedAnimation _fade = CurvedAnimation(
    parent: _c,
    curve: const Interval(0.25, 1, curve: Curves.easeOut),
    reverseCurve: const Interval(0.5, 1, curve: Curves.easeIn),
  );

  @override
  void didUpdateWidget(Reveal old) {
    super.didUpdateWidget(old);
    if (widget.show == old.show) return;
    _c.duration = Motion.base;
    _c.reverseDuration = Motion.close;
    widget.show ? _c.forward() : _c.reverse();
  }

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.show && _c.isDismissed) {
      return widget.axis == Axis.vertical
          ? const SizedBox(width: double.infinity)
          : const SizedBox.shrink();
    }
    Widget child = IgnorePointer(ignoring: !widget.show, child: widget.child);
    if (widget.fade) child = FadeTransition(opacity: _fade, child: child);
    if (reduceMotion(context)) return child;
    return SizeTransition(
      sizeFactor: _size,
      axis: widget.axis,
      // A side column slides out past its leading edge.
      alignment: widget.axis == Axis.vertical
          ? AlignmentDirectional.topStart
          : AlignmentDirectional.centerEnd,
      child: child,
    );
  }
}

/// Eases a box to its child's new size: Show more and Show less on clamped
/// text, a list that grows. Prefer [Reveal] for a part that appears.
class SizeEase extends StatelessWidget {
  const SizeEase({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: reduceMotion(context) ? Duration.zero : Motion.base,
    reverseDuration: reduceMotion(context) ? Duration.zero : Motion.close,
    curve: Motion.enter,
    alignment: AlignmentDirectional.topStart,
    child: child,
  );
}

/// The disclosure arrow for anything that expands: a right chevron turning
/// down, or with [down] a down chevron turning up. Never swap icons instead.
class DisclosureChevron extends StatelessWidget {
  const DisclosureChevron({
    super.key,
    required this.open,
    this.down = false,
    this.size = 14,
    this.color,
  });

  final bool open;
  final bool down;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: open ? (down ? 0.5 : 0.25) : 0,
    duration: reduceMotion(context) ? Duration.zero : Motion.fast,
    curve: Motion.enter,
    child: AppIcon(
      down ? 'chevron-down' : 'chevron-right',
      size: size,
      color: color ?? AppColors.fg3,
    ),
  );
}

/// A tappable row or tile whose fill eases between rest, hover and selected,
/// so pointer movement over a list reads as one smooth sweep.
class HoverSurface extends StatefulWidget {
  const HoverSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTapDown,
    this.onLongPress,
    this.radius = 8,
    this.selected = false,
    this.rest,
    this.selectedColor,
    this.hoverColor,
  });

  final Widget child;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback? onLongPress;
  final double radius;
  final bool selected;
  final Color? rest;
  final Color? selectedColor;
  final Color? hoverColor;

  @override
  State<HoverSurface> createState() => _HoverSurfaceState();
}

/// True while a middle click is being delivered as a tap, so the shell opens
/// The target in a new tab instead of the active one.
bool middleClickOpen = false;

class _HoverSurfaceState extends State<HoverSurface> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final rest = widget.rest ?? Colors.transparent;
    final color = widget.selected
        ? (widget.selectedColor ?? AppColors.surface2)
        : _hover && widget.onTap != null
        ? (widget.hoverColor ?? AppColors.surface1)
        : rest;
    final r = BorderRadius.circular(widget.radius);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (v) => setState(
        () => _focus =
            v &&
            FocusManager.instance.highlightMode ==
                FocusHighlightMode.traditional,
      ),
      child: Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          MouseRegion(
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: Listener(
              onPointerDown: widget.onTap == null
                  ? null
                  : (e) {
                      if (e.kind == PointerDeviceKind.mouse &&
                          e.buttons & kMiddleMouseButton != 0) {
                        middleClickOpen = true;
                        widget.onTap!();
                        middleClickOpen = false;
                      }
                    },
              child: Pressable(
                kind: PressKind.row,
                radius: widget.radius,
                lift: widget.onLongPress != null,
                enabled: widget.onTap != null || widget.onLongPress != null,
                child: AnimatedContainer(
                  duration: reduceMotion(context)
                      ? Duration.zero
                      : Motion.quick,
                  curve: Curves.easeOut,
                  decoration: BoxDecoration(color: color, borderRadius: r),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: r,
                      hoverColor: Colors.transparent,
                      onTap: widget.onTap == null
                          ? null
                          : () {
                              tapHaptic();
                              widget.onTap!();
                            },
                      onLongPress: widget.onLongPress == null
                          ? null
                          : () {
                              holdHaptic();
                              widget.onLongPress!();
                            },
                      onSecondaryTapDown: widget.onSecondaryTapDown,
                      child: widget.child,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_focus)
            Positioned(
              left: -4,
              top: -4,
              right: -4,
              bottom: -4,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.radius + 2),
                    border: Border.all(color: AppColors.fg1, width: 2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class IconBtn extends StatelessWidget {
  final String name;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool active;
  final String? tooltip;
  const IconBtn(
    this.name, {
    super.key,
    this.onTap,
    this.size = 38,
    this.iconSize = 19,
    this.active = false,
    this.tooltip,
  });
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    if (ShellPanelRoot.hides(context, name, tooltip)) {
      return const SizedBox.shrink();
    }
    // A touch target may not be smaller than a fingertip just because the ink
    // is small: on a phone the layout box grows to [M.minTarget] while the glyph
    // keeps its size, so a 22px clear button is still comfortably tappable. On
    // desktop the pointer is precise, so `size` is taken at its word.
    final rawBox = kMobile
        ? (onTap != null && size < M.minTarget ? M.minTarget : size)
        : (size > 28 ? 28.0 : size);
    if (!kMobile) {
      final box = scaledChrome(context, rawBox);
      final rawInk =
          rawBox < iconSize + 10 ? rawBox : (iconSize + 10).clamp(24.0, 30.0);
      final btn = _DesktopIconBtn(
        name: name,
        onTap: onTap,
        box: box,
        ink: scaledChrome(context, rawInk.toDouble()),
        iconSize: iconSize,
        active: active,
      );
      return tooltip != null ? Tooltip(message: tooltip!, child: btn) : btn;
    }
    void tap() {
      tapHaptic();
      onTap!();
    }

    // The face (fill and ink) is `size`; only the invisible hit box grows.
    final face = Material(
      // Selection is surface-only, matching the sidebar/rail selection
      // language. The accent is reserved for state, not for "this is on".
      color: active ? AppColors.surface2 : Colors.transparent,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        onTap: onTap == null ? null : tap,
        borderRadius: BorderRadius.circular(R.md),
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: AppIcon(
              name,
              size: iconSize,
              color: active ? AppColors.fg1 : AppColors.fg2,
            ),
          ),
        ),
      ),
    );
    final btn = Pressable(
      enabled: onTap != null,
      child: rawBox == size
          ? face
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap == null ? null : tap,
              child: SizedBox(
                  width: rawBox, height: rawBox, child: Center(child: face)),
            ),
    );
    // One node for screen readers: the tooltip's label at the full target.
    return MergeSemantics(
        child: tooltip != null ? Tooltip(message: tooltip!, child: btn) : btn);
  }
}

class _DesktopIconBtn extends StatefulWidget {
  const _DesktopIconBtn({
    required this.name,
    required this.onTap,
    required this.box,
    required this.ink,
    required this.iconSize,
    required this.active,
  });
  final String name;
  final VoidCallback? onTap;
  final double box;
  final double ink;
  final double iconSize;
  final bool active;

  @override
  State<_DesktopIconBtn> createState() => _DesktopIconBtnState();
}

class _DesktopIconBtnState extends State<_DesktopIconBtn> {
  bool _hover = false;
  bool _focus = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final fill = _down
        ? AppColors.surface3
        : widget.active || ((_hover || _focus) && enabled)
        ? AppColors.surface2
        : Colors.transparent;
    final lit = widget.active || (_hover && enabled);
    return FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onTap?.call(),
        ),
      },
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      child: Semantics(
        button: true,
        enabled: enabled,
        child: Pressable(
          enabled: enabled,
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onTapDown: enabled ? (_) => setState(() => _down = true) : null,
            onTapUp: enabled ? (_) => setState(() => _down = false) : null,
            onTapCancel: enabled ? () => setState(() => _down = false) : null,
            child: SizedBox(
              width: widget.box,
              height: widget.box,
              child: Center(
                child: AnimatedContainer(
                  duration: Motion.quick,
                  width: widget.ink,
                  height: widget.ink,
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(R.sm),
                  ),
                  child: Center(
                    child: AppIcon(
                      widget.name,
                      size: widget.iconSize,
                      // Keep resting icons quiet; they light on hover.
                      color: lit ? AppColors.fg1 : AppColors.fg3,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Internal attachment and transcription markers are agent-facing metadata, not
/// user-facing chat text.
final RegExp _attachMarkerRe = RegExp(
  r'\[attached (image|file) —([^\]]*)\]',
  multiLine: true,
);
final RegExp _audioTranscriptHeaderRe = RegExp(
  r'\[Audio transcript for ([^\]\r\n]+)\]\r?\n',
  multiLine: true,
);
final RegExp _audioUnavailableRe = RegExp(
  r'\[Audio transcription unavailable: ([^\]\r\n]*)\]',
  multiLine: true,
);

class AudioTranscriptItem {
  final String text;
  final bool unavailable;
  final String? sourcePath;
  const AudioTranscriptItem(this.text, {this.unavailable = false, this.sourcePath});
}

/// Extract the daemon's audio transcript block(s) without exposing its internal
/// attachment path. A message may contain more than one audio attachment.
List<AudioTranscriptItem> audioTranscriptItems(String raw) {
  final headers = _audioTranscriptHeaderRe.allMatches(raw).toList();
  final items = <AudioTranscriptItem>[];
  for (var i = 0; i < headers.length; i++) {
    final start = headers[i].end;
    final end = i + 1 < headers.length ? headers[i + 1].start : raw.length;
    final text = raw.substring(start, end).trim();
    if (text.isNotEmpty) {
      items.add(AudioTranscriptItem(text, sourcePath: headers[i].group(1)?.trim()));
    }
  }
  for (final match in _audioUnavailableRe.allMatches(raw)) {
    final error = match.group(1)?.trim() ?? 'unknown error';
    items.add(AudioTranscriptItem(error, unavailable: true));
  }
  return items;
}

bool isAudioAttachmentPath(String value) {
  final path = value.trim().toLowerCase();
  return const [
    '.aac',
    '.flac',
    '.m4a',
    '.mp3',
    '.oga',
    '.ogg',
    '.opus',
    '.wav',
    '.webm',
  ].any(path.endsWith);
}

/// Remove internal attachment/transcription metadata from the message body while
/// leaving the audio transcript available to the dedicated transcript card.
String hideAttachmentMarkers(String raw) {
  var shown = splitPastedBlocks(raw).$2;
  final headers = _audioTranscriptHeaderRe.allMatches(shown).toList();
  for (var i = headers.length - 1; i >= 0; i--) {
    final start = headers[i].start;
    final end = i + 1 < headers.length ? headers[i + 1].start : shown.length;
    shown = shown.replaceRange(start, end, '');
  }
  return shown
      .replaceAll(_audioUnavailableRe, '')
      .replaceAll(_attachMarkerRe, '')
      .trim();
}

/// Read-only attachment summary on a sent message — icon + count, no emoji.
/// Images and files each get their own compact pill (matches desktop).
class AttachmentPill extends StatelessWidget {
  final int audio, images, files;
  const AttachmentPill({
    super.key,
    required this.audio,
    required this.images,
    required this.files,
  });
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    Widget pill(String icon, String label, {bool isAudio = false}) => Container(
      padding: EdgeInsets.symmetric(horizontal: S.s8, vertical: S.of(3)),
      decoration: BoxDecoration(
        color: isAudio ? AppColors.accentBg : AppColors.surface2,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(
          color: isAudio ? AppColors.accentLine : AppColors.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(
            icon,
            size: 11,
            color: isAudio ? AppColors.accent : AppColors.fg3,
          ),
          SizedBox(width: S.s4),
          Text(
            label,
            style: sans(11, color: isAudio ? AppColors.accent : AppColors.fg2),
          ),
        ],
      ),
    );
    final pills = <Widget>[];
    if (audio > 0) {
      pills.add(
        pill('mic', audio == 1 ? 'audio' : '$audio audio', isAudio: true),
      );
    }
    if (images > 0) {
      pills.add(pill('image', images == 1 ? 'image' : '$images images'));
    }
    if (files > 0) {
      pills.add(pill('file', files == 1 ? 'file' : '$files files'));
    }
    if (pills.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 8, runSpacing: 6, children: pills);
  }
}

/// A compact, readable transcript attached to the audio pill. It is collapsed by
/// default so the conversation stays compact, but can be expanded without hiding
/// The original audio attachment.
class AudioTranscriptCard extends StatefulWidget {
  final List<AudioTranscriptItem> items;
  const AudioTranscriptCard({super.key, required this.items});

  @override
  State<AudioTranscriptCard> createState() => _AudioTranscriptCardState();
}

class _AudioTranscriptCardState extends State<AudioTranscriptCard> {
  bool _expanded = false;

  String _lineFor(AudioTranscriptItem item) => item.unavailable
      ? 'Could not transcribe this audio: ${item.text}'
      : item.text;

  String get _preview {
    final first = widget.items.isEmpty ? '' : _lineFor(widget.items.first);
    return first.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  bool get _canExpand {
    if (widget.items.length > 1) return true;
    if (widget.items.isEmpty) return false;
    return _lineFor(widget.items.first).contains('\n') || _preview.length > 110;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    if (kMobile) {
      final first = widget.items.isEmpty ? '' : _lineFor(widget.items.first);
      final body = widget.items.map(_lineFor).join('\n');
      final quote = first.replaceAll(RegExp(r'\s+'), ' ').trim();
      return Padding(
        padding: EdgeInsets.only(top: S.s4),
        child: Container(
          width: double.infinity,
          height: _expanded ? 180 : 76,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        AppIcon('file-text', size: 14, color: AppColors.fg2),
                        const SizedBox(width: 8),
                        Text(
                          'Voice transcript',
                          style: sans(
                            13.5,
                            weight: FontWeight.w500,
                            color: AppColors.fg1,
                          ),
                        ),
                        const Spacer(),
                        AppIcon(
                          _expanded ? 'chevron-up' : 'chevron-down',
                          size: 14,
                          color: AppColors.fg2,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!_expanded)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(
                    '"$quote"',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13, color: AppColors.fg2),
                  ),
                )
              else
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: SingleChildScrollView(
                      child: Text(
                        body,
                        style: sans(15, height: 1.45, color: AppColors.fg1),
                      ),
                    ),
                  ),
                ),
              if (_expanded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Material(
                      color: AppColors.surface2,
                      borderRadius: BorderRadius.circular(6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: body));
                          toast(context, 'Copied');
                        },
                        child: SizedBox(
                          height: 36,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AppIcon('copy', size: 14, color: AppColors.fg1),
                                const SizedBox(width: 6),
                                Text(
                                  'Copy text',
                                  style: sans(
                                    13,
                                    weight: FontWeight.w500,
                                    color: AppColors.fg1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(top: S.s4),
      child: InkWell(
        onTap: _canExpand ? () => setState(() => _expanded = !_expanded) : null,
        borderRadius: BorderRadius.circular(R.sm),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: kMobile ? 48 : 0),
          child: AnimatedSize(
            duration: Motion.base,
            curve: Motion.enter,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!_expanded)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          _preview.isEmpty ? 'Transcript' : _preview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: kMobile
                              ? sans(
                                  13,
                                  height: 18 / 12.5,
                                  color: AppColors.fg2,
                                )
                              : sans(12, height: 1.4, color: AppColors.fg2),
                        ),
                      ),
                      if (_canExpand) ...[
                        SizedBox(width: S.s8),
                        AppIcon('chevron-down', size: 13, color: AppColors.fg3),
                      ],
                    ],
                  )
                else ...[
                  for (var i = 0; i < widget.items.length; i++) ...[
                    if (i > 0) SizedBox(height: S.s6),
                    Text(
                      _lineFor(widget.items[i]),
                      style: sans(
                        kMobile ? 13 : 12,
                        height: kMobile ? 19 / 13 : 1.4,
                        color: widget.items[i].unavailable
                            ? AppColors.fg3
                            : AppColors.fg2,
                      ),
                    ),
                  ],
                  SizedBox(height: S.s4),
                  Row(
                    children: [
                      const Spacer(),
                      AppIcon('chevron-up', size: 13, color: AppColors.fg3),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One chat message — flat (no bubble/box). YOUR messages get a left accent bar
/// + label; the agent's are plain full-width markdown under a dim label. The bar
/// vs no-bar is the primary you/agent distinction.
/// A reply's long-press sheet on phones: copy it whole, or open it to select.
void _messageActions(BuildContext context, String text) {
  final preview = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  showAppSheet(
    context,
    title: 'Message',
    subtitle: preview.length > 60
        ? '${preview.substring(0, 60)}\u2026'
        : preview,
    child: SheetActions([
      SheetAction('clipboard', 'Copy', () {
        Navigator.pop(context);
        Clipboard.setData(ClipboardData(text: text));
        toast(context, 'Copied');
      }, detail: 'Copy the whole message'),
      SheetAction('edit', 'Select text', () {
        Navigator.pop(context);
        showAppSheet(
          context,
          title: 'Select text',
          maxWidth: 620,
          maxHeight: 640,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: S.s4),
            child: SelectionArea(
              child: MarkdownBody(
                data: unwrapCodedLinks(text),
                styleSheet: markdownStyle(context),
                builders: {'pre': PreBlockBuilder()},
              ),
            ),
          ),
        );
      }, detail: 'Open it to select part of the text'),
    ]),
  );
}

/// Draws a transcript's replies and sent messages as chat bubbles, the way
/// agent chat does (Lead).
class ChatBubbleScope extends InheritedWidget {
  const ChatBubbleScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatBubbleScope>() != null;

  @override
  bool updateShouldNotify(ChatBubbleScope oldWidget) => false;
}

class Bubble extends StatelessWidget {
  final bool mine;
  final String text;

  /// Live bubbles are intentionally not selectable while their text is changing.
  /// Set this to false for streaming/optimistic content; durable transcript
  /// bubbles use the default per-message selection container.
  final bool selectable;

  /// Override the built-in mobile/desktop long-press copy affordance when a
  /// caller supplies its own message action bar.
  final VoidCallback? onLongPress;

  /// When given, a sent message's attachments render as real media (image
  /// thumbnails, file cards, playable voice notes) instead of count pills.
  final DaemonClient? client;

  /// Phone: an agent reply read without a bubble, at the full content width.
  final bool plain;

  /// The event's `attachments` field; null or empty reads [text] markers.
  final Object? attachments;
  const Bubble({
    super.key,
    required this.mine,
    required this.text,
    this.attachments,
    this.plain = false,
    this.selectable = true,
    this.onLongPress,
    this.client,
  });
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final (pasted, body) = splitPastedBlocks(text);
    final items = messageAttachments(attachments, body);
    final transcripts = audioTranscriptItems(body);
    final shown = hideAttachmentMarkers(body);
    final pastedCards = [
      for (final block in pasted)
        Padding(
          padding: EdgeInsets.only(top: S.s6),
          child: PastedTextCard(text: block),
        ),
    ];
    final audio = items.where((a) => a.isAudio).length;
    final images = items.where((a) => a.isImage).length;
    final files = items.length - images - audio;
    Widget buildMarkdown(
      String raw, {
      required MarkdownStyleSheet styleSheet,
      md.ExtensionSet? extensionSet,
    }) {
      final unwrapped = unwrapCodedLinks(raw);
      final segments = splitCanvasMarkdown(unwrapped);
      if (segments.isEmpty) return const SizedBox.shrink();
      if (segments.length == 1 && segments.first is CanvasTextSegment) {
        return MarkdownBody(
          data: (segments.first as CanvasTextSegment).text,
          selectable: false,
          extensionSet: extensionSet,
          inlineSyntaxes: refInlineSyntaxes,
          styleSheet: styleSheet,
          builders: {'pre': PreBlockBuilder(), ...refBuilders},
          onTapLink: (txt, href, title) => openMarkdownLink(href, context, txt),
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0)
              SizedBox(
                height:
                    !kMobile &&
                        (segments[i] is! CanvasTextSegment ||
                            segments[i - 1] is! CanvasTextSegment)
                    ? (segments[i] is! CanvasTextSegment &&
                              segments[i - 1] is! CanvasTextSegment
                          ? 8
                          : 10)
                    : S.s6,
              ),
            switch (segments[i]) {
              CanvasTextSegment(:final text) => MarkdownBody(
                data: text,
                selectable: false,
                extensionSet: extensionSet,
                inlineSyntaxes: refInlineSyntaxes,
                styleSheet: styleSheet,
                builders: {'pre': PreBlockBuilder(), ...refBuilders},
                onTapLink: (txt, href, title) =>
                    openMarkdownLink(href, context, txt),
              ),
              CanvasCardSegment() ||
              ArtifactCardSegment() => linkCardFor(segments[i], client),
            },
          ],
        ],
      );
    }

    final textBody = shown.isNotEmpty
        ? withRefResolver(
            context,
            client,
            buildMarkdown(
              shown,
              // Your message reads in the primary ink, not the body grey.
              styleSheet: markdownStyle(context).copyWith(
                p: markdownStyle(context).p?.copyWith(color: AppColors.fg1),
              ),
            ),
          )
        : null;
    final voice = <Widget>[
      if (audio > 0) AttachmentPill(audio: audio, images: 0, files: 0),
      if (transcripts.isNotEmpty) AudioTranscriptCard(items: transcripts),
      if (audio > 0 && transcripts.isEmpty)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon('activity', size: 12, color: AppColors.fg3),
            SizedBox(width: S.s6),
            Text('Transcribing audio…', style: TS.meta()),
          ],
        ),
    ];
    final extras = <Widget>[
      if (images > 0 || files > 0)
        AttachmentPill(audio: 0, images: images, files: files),
    ];
    final media = client == null
        ? null
        : _sentMedia(context, client!, transcripts);
    final mineText = textBody == null
        ? const SizedBox.shrink()
        : (selectable ? SelectionArea(child: textBody) : textBody);
    final agentContent = buildMarkdown(
      shown,
      extensionSet: chatMarkdownExtensions,
      styleSheet: agentMarkdownStyle(context),
    );

    final agent = selectable
        ? SelectionArea(child: agentContent)
        : agentContent;

    final chatBubbles = ChatBubbleScope.of(context);
    if (chatBubbles && !mine && shown.isNotEmpty) {
      final reply = buildMarkdown(
        shown,
        extensionSet: chatMarkdownExtensions,
        styleSheet: chatMarkdownStyle(context, mine: false),
      );
      final body = selectable && !kMobile ? SelectionArea(child: reply) : reply;
      // Long prose reads without a bubble, at the full content width.
      final bubble = shown.length > 600 || plain
          ? SizedBox(width: double.infinity, child: body)
          : ChatBubbleRow(
              mine: false,
              child: ChatBubble(mine: false, child: body),
            );
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.s2),
        child: onLongPress != null
            ? GestureDetector(onLongPress: onLongPress, child: bubble)
            : (selectable
                  ? _LongPressCopy(text: shown, child: bubble)
                  : bubble),
      );
    }

    if (!mine && kMobile && selectable) {
      // Phones: no Copy row under every reply. Long-press offers copying the
      // whole message or selecting within it (a long-press can't do both).
      return Padding(
        padding: EdgeInsets.only(right: S.s8, top: S.s4, bottom: S.s4),
        child: Pressable(
          enabled: shown.isNotEmpty || onLongPress != null,
          scale: 0.98,
          delay: const Duration(milliseconds: 160),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: onLongPress != null
                ? () {
                    holdHaptic();
                    onLongPress!();
                  }
                : (shown.isEmpty
                      ? null
                      : () {
                          holdHaptic();
                          _messageActions(context, shown);
                        }),
            child: agentContent,
          ),
        ),
      );
    }

    if (!mine) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.only(right: S.s8, top: S.s4, bottom: S.s4),
          child: onLongPress != null
              ? GestureDetector(onLongPress: onLongPress, child: agent)
              : (selectable && shown.isNotEmpty
                    ? _LongPressCopy(text: shown, child: agent)
                    : agent),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final inset = kMobile
            ? 48.0
            : (box.maxWidth.isFinite ? box.maxWidth * 0.18 : 140.0).clamp(
                24.0,
                140.0,
              );
        return Padding(
          padding: EdgeInsets.only(left: inset, top: S.s4, bottom: S.s4),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (media != null)
                  for (final m in media) ...[m, SizedBox(height: S.s6)],
                if (shown.isNotEmpty && chatBubbles)
                  ChatBubble(
                    mine: true,
                    child: buildMarkdown(
                      shown,
                      styleSheet: chatMarkdownStyle(context, mine: true),
                    ),
                  )
                else if (shown.isNotEmpty)
                  Container(
                    padding: kMobile
                        ? const EdgeInsets.fromLTRB(15, 10, 15, 10)
                        : const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    decoration: BoxDecoration(
                      color: AppColors.surface3,
                      borderRadius: kMobile
                          ? BorderRadius.circular(22)
                          : BorderRadius.circular(R.of(8)),
                    ),
                    child: DefaultTextStyle.merge(
                      textWidthBasis: TextWidthBasis.longestLine,
                      child: mineText,
                    ),
                  ),
                if (media == null || media.isEmpty) ...[
                  for (final v in voice) ...[SizedBox(height: S.s6), v],
                  for (final extra in extras) ...[
                    SizedBox(height: S.s6),
                    extra,
                  ],
                ],
                ...pastedCards,
              ],
            ),
          ),
        );
      },
    );
  }
}

extension on Bubble {
  /// The attachments of a sent message as media, in the order images, files,
  /// voice notes; empty when the message has none.
  List<Widget> _sentMedia(
    BuildContext context,
    DaemonClient client,
    List<AudioTranscriptItem> transcripts,
  ) {
    if (!SentAttachmentMedia.hasAttachments(text, field: attachments)) {
      return const [];
    }
    return [
      SentAttachmentMedia(
        client: client,
        text: text,
        attachments: attachments,
        crossAxisAlignment: CrossAxisAlignment.end,
      ),
    ];
  }
}

class _LongPressCopy extends StatefulWidget {
  const _LongPressCopy({required this.text, required this.child});
  final String text;
  final Widget child;

  @override
  State<_LongPressCopy> createState() => _LongPressCopyState();
}

class _LongPressCopyState extends State<_LongPressCopy> {
  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.text));
    toast(context, 'Copied');
  }

  @override
  Widget build(BuildContext context) =>
      GestureDetector(onLongPress: _copy, child: widget.child);
}

/// Dim note / error card (labelled, danger-tinted).
class NoteLine extends StatelessWidget {
  final String text;
  final bool error;
  final String? icon;

  /// What went wrong, as the card's header (errors only).
  final String? label;
  final int count;
  const NoteLine(
    this.text, {
    super.key,
    this.error = false,
    this.icon,
    this.label,
    this.count = 1,
  });
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    if (!error && kMobile && icon != null) {
      // Phone spec: icon 16 at x21, text 12 fg2 at x48, rows at least 40.
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: [
            const SizedBox(width: 5),
            AppIcon(icon!, size: 16, color: AppColors.fg3),
            const SizedBox(width: 11),
            Flexible(
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: sans(12, height: 1.4, color: AppColors.fg2),
              ),
            ),
          ],
        ),
      );
    }
    if (!error) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.of(3)),
        child: icon == null
            ? Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: sans(
                  kMobile ? 13 : 13,
                  height: 1.4,
                  color: AppColors.fg3,
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: S.of(2.5)),
                    child: AppIcon(icon!, size: 13, color: AppColors.fg3),
                  ),
                  SizedBox(width: S.of(7)),
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: sans(
                        kMobile ? 13 : 13,
                        height: 1.4,
                        color: AppColors.fg3,
                      ),
                    ),
                  ),
                ],
              ),
      );
    }
    final limit =
        text.toLowerCase().contains('session limit') ||
        text.toLowerCase().contains('usage limit') ||
        text.toLowerCase().contains('rate limit');
    // Quiet: a stop that needs the user is amber, never red.
    final tone = AppColors.run;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.s4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: S.s12, vertical: S.s8),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.of(14)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: S.s2),
                child: !limit && !kMobile
                    // Desktop needs-you is a 6px amber dot, never a hand.
                    ? SizedBox.square(
                        dimension: 14,
                        child: Center(
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: tone,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      )
                    : AppIcon(
                        limit ? 'clock' : 'hand',
                        size: 14,
                        color: tone,
                        filled: !limit,
                      ),
              ),
              SizedBox(width: S.s8),
              Flexible(
                child: SelectableText.rich(
                  TextSpan(
                    children: [
                      if (label != null)
                        TextSpan(
                          text: '$label  ',
                          style: TextStyle(
                            color: AppColors.fg1,
                            fontWeight: weightFor(W.label),
                          ),
                        ),
                      TextSpan(text: text),
                    ],
                  ),
                  minLines: 1,
                  maxLines: 5,
                  style: sans(
                    kMobile ? 13 : 13,
                    height: 1.4,
                    color: AppColors.fg2,
                  ),
                ),
              ),
              if (count > 1) ...[
                SizedBox(width: S.s8),
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: S.s6,
                    vertical: S.of(1),
                  ),
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                  child: Text(
                    '×$count',
                    style: mono(11, weight: W.label, color: tone),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class Progress extends StatelessWidget {
  final double pct; // 0..100
  final Color? color;
  final double height;
  const Progress({super.key, required this.pct, this.color, this.height = 7});
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    return ClipRRect(
      borderRadius: BorderRadius.circular(R.pill),
      child: LinearProgressIndicator(
        value: (pct / 100).clamp(0, 1),
        minHeight: height,
        backgroundColor: AppColors.surface2,
        valueColor: AlwaysStoppedAnimation(color ?? AppColors.accent),
      ),
    );
  }
}

class WarnChip extends StatelessWidget {
  final String label;
  const WarnChip({super.key, this.label = 'No key'});
  @override
  Widget build(BuildContext context) =>
      Tag(label, tone: Tone.run, icon: 'alert-triangle');
}

/// A section label above a group of rows.
///
/// `fg2` at weight 500, matching BOTH other section-header treatments in the app
/// (`ShellSectionHeader` in the sidebar, `_StatusHeader` on the task board).
/// This rendered at `fg4` — the placeholder/disabled rung — which measured
/// 2.98:1 against the panel background, below the 4.5 AA floor, and read as
/// disabled chrome rather than a label. `shell_nav.dart` had already documented
/// and fixed exactly this mistake for its own header; this one was missed.
class SectionLabel extends StatelessWidget {
  final String text;
  const SectionLabel(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s2),
    child: Text(text.toUpperCase(), style: TS.overline()),
  );
}

/// The one empty, filtered or failed block: a grey mochi on a disc, a title,
/// an optional line and one action, placed a little above centre.
///
/// The mood comes from [icon] and [title] unless given, and the character is
/// stable per title so each place keeps its own mochi. Short boxes shrink the
/// disc, then drop it, so a narrow sidebar never clips the text.
class EmptyState extends StatelessWidget {
  final String icon;
  final String title;
  final String? body;
  final Widget? action;
  final EmptyMood? mood;
  final String? character;
  const EmptyState({
    super.key,
    this.icon = '',
    required this.title,
    this.body,
    this.action,
    this.mood,
    this.character,
  });
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final m = mood ?? emptyMoodFor(icon, title);
    final cid = character ?? emptyCharacterFor(title);
    final phone = kMobile;
    final big = m == EmptyMood.fresh;
    final full = phone ? (big ? 168.0 : 148.0) : (big ? 120.0 : 96.0);
    Widget block(BoxConstraints c) {
      final bounded = c.maxHeight.isFinite;
      // Text and action need roughly this much at the reader's text size
      // (the action clamps at 1.35x); the disc takes what is left.
      final ts = MediaQuery.textScalerOf(context);
      final textH =
          ts.scale(phone ? 150.0 : 110.0) +
          (action != null ? 60 * ts.clamp(maxScaleFactor: 1.35).scale(1) : 0);
      var disc = full;
      if (bounded && c.maxHeight < disc + textH + 40) disc = full * 0.66;
      // Phone: a half disc before none, so a keyboard-short box keeps it.
      if (phone && bounded && c.maxHeight < disc + textH + 24) {
        disc = full * 0.5;
      }
      if (bounded && c.maxHeight < disc + textH + 24) disc = 0;
      if (c.maxWidth < 220) disc = disc == 0 ? 0 : full * 0.6;
      final inner = Padding(
        padding: EdgeInsets.symmetric(
          vertical: phone ? 32 : 28,
          horizontal: phone ? 32 : 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (disc > 0) ...[
              Container(
                width: disc,
                height: disc,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.surface1,
                  shape: BoxShape.circle,
                ),
                child: EmptyMochi(character: cid, size: disc * 0.68, mood: m),
              ),
              SizedBox(height: phone ? 24 : 18),
            ],
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: phone
                    ? sans(big ? 22 : 19, height: 1.25, color: AppColors.fg1)
                    : sans(15, weight: FontWeight.w500, color: AppColors.fg1),
              ),
            ),
            if (body != null) ...[
              SizedBox(height: phone ? 8 : 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: phone ? 290 : 320),
                child: Text(
                  body!,
                  textAlign: TextAlign.center,
                  style: phone
                      ? sans(15, height: 1.4, color: AppColors.fg3)
                      : sans(13, height: 17.6 / 13, color: AppColors.fg3),
                ),
              ),
            ],
            if (action != null) ...[SizedBox(height: phone ? 24 : 16), action!],
          ],
        ),
      );
      if (!bounded) return Center(child: inner);
      return Align(
        alignment: const Alignment(0, -0.18),
        child: SingleChildScrollView(child: inner),
      );
    }

    return LayoutBuilder(builder: (_, c) => block(c));
  }
}

/// A one-line empty note for a section inside a list: a small grey mochi
/// beside the text, with an optional trailing action.
class EmptyRow extends StatelessWidget {
  const EmptyRow(
    this.text, {
    super.key,
    this.character,
    this.mood,
    this.action,
    this.size,
  });
  final String text;
  final String? character;
  final EmptyMood? mood;
  final Widget? action;
  final double? size;
  @override
  Widget build(BuildContext context) {
    final s = size ?? (kMobile ? 40.0 : 28.0);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: kMobile ? 20 : 12,
        vertical: kMobile ? 10 : 6,
      ),
      child: Row(
        children: [
          EmptyMochi(
            character: character ?? emptyCharacterFor(text),
            size: s,
            mood: mood ?? emptyMoodFor('', text),
          ),
          SizedBox(width: kMobile ? 14 : 10),
          Expanded(
            child: Text(
              text,
              style: sans(kMobile ? 15 : 13, color: AppColors.fg3),
            ),
          ),
          if (action != null) ...[const SizedBox(width: 8), action!],
        ],
      ),
    );
  }
}

/// An image that would not load, sized to the box it replaces: a grey mochi,
/// a short line and Try again when there is room, a quiet glyph when not.
class ImageFailed extends StatelessWidget {
  const ImageFailed({
    super.key,
    this.message = 'Couldn\u2019t load image',
    this.onRetry,
    this.fill,
  });
  final String message;
  final VoidCallback? onRetry;

  /// Background; defaults to surface1 so the box keeps its place quietly.
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final phone = kMobile;
    return Semantics(
      label: message,
      child: ColoredBox(
        color: fill ?? AppColors.surface1,
        child: LayoutBuilder(
          builder: (_, c) {
            final w = c.maxWidth, h = c.maxHeight;
            if (h < 64 || w < 72) {
              return Center(
                child: AppIcon(
                  'image',
                  size: h < 36 ? 13 : 18,
                  color: AppColors.fg3,
                ),
              );
            }
            final roomy = h >= 150 && w >= 150;
            final retry = onRetry != null && h >= (roomy ? 150 : 104);
            final mochi = roomy ? (phone ? 56.0 : 48.0) : 0.0;
            return Center(
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (mochi > 0)
                      EmptyMochi(
                        character: '36',
                        size: mochi,
                        mood: EmptyMood.error,
                      )
                    else
                      AppIcon('image', size: 20, color: AppColors.fg3),
                    SizedBox(height: mochi > 0 ? 10 : 6),
                    Text(
                      roomy ? message : 'Couldn\u2019t load',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: sans(
                        phone ? 14 : 12.5,
                        height: 1.3,
                        color: AppColors.fg3,
                      ),
                    ),
                    if (retry) ...[
                      SizedBox(height: phone ? 10 : 8),
                      _RetryPill(onTap: onRetry!),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _RetryPill extends StatelessWidget {
  const _RetryPill({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final phone = kMobile;
    final r = BorderRadius.circular(phone ? 18 : 7);
    return Semantics(
      button: true,
      label: 'Try again',
      excludeSemantics: true,
      child: Material(
        color: AppColors.surface3,
        borderRadius: r,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: Container(
            height: phone ? 36 : 28,
            padding: EdgeInsets.symmetric(horizontal: phone ? 16 : 12),
            child: Center(
              widthFactor: 1,
              child: Text(
                'Try again',
                maxLines: 1,
                style: phone
                    ? sans(14, color: AppColors.fg1)
                    : sans(12.5, weight: FontWeight.w500, color: AppColors.fg1),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The one button an empty or error block offers. Phones: a 48-high pill in
/// surface3. Desktop: a 34-high surface2 button. The label clamps the text
/// scaler at 1.35 and grows in width rather than wrapping.
class StateButton extends StatelessWidget {
  const StateButton(this.label, {super.key, required this.onTap});
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final phone = kMobile;
    final r = BorderRadius.circular(phone ? 24 : 8);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: phone ? AppColors.surface3 : AppColors.surface2,
          shape: RoundedRectangleBorder(
            borderRadius: r,
            side: phone
                ? BorderSide.none
                : BorderSide(color: AppColors.line, width: 1),
          ),
          child: InkWell(
            borderRadius: r,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: phone ? 48 : 34),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: phone ? 24 : 14),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: phone
                        ? sans(15.5, color: AppColors.fg1)
                        : sans(
                            13,
                            weight: FontWeight.w500,
                            color: AppColors.fg1,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Custom app bar matching the handoff (back + title/mono-subtitle + right + ⋯).
/// A page header's primary action: a labelled button on desktop, an icon
/// button on phones, where a filled text button crowded the title.
class HeaderAction extends StatelessWidget {
  final String label;
  final String icon;
  final VoidCallback? onTap;
  const HeaderAction(
    this.label, {
    super.key,
    this.icon = 'plus',
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => kMobile
      ? RoundBtn(
          icon: icon,
          size: 34,
          iconSize: 15,
          tooltip: label,
          onTap: onTap,
        )
      : Btn(
          label,
          icon: icon,
          small: true,
          variant: BtnVariant.secondary,
          onTap: onTap,
        );
}

class ShellPanelRoot extends InheritedWidget {
  const ShellPanelRoot({super.key, this.label = '', required super.child});

  final String label;

  static ShellPanelRoot? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ShellPanelRoot>();

  static bool inPanel(BuildContext context) => !kMobile && of(context) != null;

  static bool isRoot(BuildContext context) {
    if (of(context) == null) return false;
    final route = ModalRoute.of(context);
    return route != null ? route.isFirst : !Navigator.of(context).canPop();
  }

  static bool repeatsLabel(BuildContext context, String title) {
    final label = of(context)?.label.trim().toLowerCase() ?? '';
    return !kMobile &&
        label.isNotEmpty &&
        title.trim().toLowerCase() == label &&
        isRoot(context);
  }

  static bool hides(BuildContext context, String name, String? tooltip) =>
      !kMobile && of(context) != null && name == 'x' && tooltip == 'Close';

  @override
  bool updateShouldNotify(ShellPanelRoot old) => false;
}

/// The page head at the root of a desktop tab: start-aligned title, optional
/// meta line and actions on the right, matching the rail tab pages (Wakes).
class DeskTabHeader extends StatelessWidget {
  const DeskTabHeader({
    super.key,
    this.title = '',
    this.subtitle,
    this.actions = const [],
  });
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final sub = subtitle?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title.isNotEmpty)
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(
                      16,
                      weight: FontWeight.w600,
                      color: AppColors.fg1,
                    ),
                  ),
                if (sub.isNotEmpty) ...[
                  if (title.isNotEmpty) const SizedBox(height: 4),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12.5, color: AppColors.fg3),
                  ),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[const SizedBox(width: 8), ...actions],
        ],
      ),
    );
  }
}

class SnAppBar extends StatelessWidget {
  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final bool keepBack;
  final Widget? leading;
  final List<Widget> actions;
  final double? titleSize;
  final bool compact;

  /// Which surface the bar sits on. Defaults to the ambient scaffold colour,
  /// which is what the desktop panels re-theme.
  final Color? background;

  /// Draws the 1px bottom hairline.
  ///
  /// The design language uses NO borders — separation comes from the surface
  /// ladder — so a page that pairs a chrome bar with a canvas body passes
  /// `false` and lets the step do the work. Defaulted to true rather than
  /// flipped globally: the existing call sites share the scaffold's own colour,
  /// where the hairline is currently the only separation they have. Removing it
  /// for them is a follow-up, not something to fold into one page's fix.
  final bool bordered;
  const SnAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.keepBack = false,
    this.leading,
    this.actions = const [],
    this.titleSize,
    this.compact = false,
    this.background,
    this.bordered = true,
  });
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final onBack =
        this.onBack != null && !kMobile && ShellPanelRoot.isRoot(context)
        ? null
        : this.onBack;
    final actions = ShellPanelRoot.inPanel(context)
        ? this.actions
              .where(
                (a) =>
                    !(a is IconBtn &&
                        ShellPanelRoot.hides(context, a.name, a.tooltip)),
              )
              .toList()
        : this.actions;
    final repeats =
        subtitle == null &&
        onBack == null &&
        leading == null &&
        ShellPanelRoot.repeatsLabel(context, title);
    // At a desktop tab's root the bar is the tab page head, not a window bar.
    if (!kMobile &&
        onBack == null &&
        leading == null &&
        ShellPanelRoot.isRoot(context)) {
      return DeskTabHeader(title: title, subtitle: subtitle, actions: actions);
    }
    if (kMobile && onBack != null && leading == null) {
      return MobileBackBar(
        title: title,
        subtitle: subtitle,
        onBack: onBack,
        keepBack: keepBack,
        trailing: [
          for (final a in actions)
            if (a is IconBtn)
              Padding(
                padding: EdgeInsets.only(left: S.s8),
                child: RoundBtn(
                  icon: a.name,
                  tooltip: a.tooltip ?? a.name,
                  onTap: a.onTap,
                ),
              )
            else
              a,
        ],
      );
    }
    return Container(
      height: repeats ? 44 : (compact ? 52 : 64),
      padding: EdgeInsets.fromLTRB(
        onBack != null || leading != null
            ? (kMobile ? S.s6 : S.s4)
            : (kMobile ? M.gutter : S.s12),
        0,
        kMobile ? S.of(10) : S.s8,
        0,
      ),
      decoration: BoxDecoration(
        // Follows the ambient shell surface — desktop panels re-theme this to
        // surface1 so the bar never reads as a darker strip (mobile: still bg).
        color: background ?? Theme.of(context).scaffoldBackgroundColor,
        border: bordered && !kMobile
            ? Border(bottom: BorderSide(color: AppColors.border))
            : null,
      ),
      child: Row(
        children: [
          if (leading != null)
            leading!
          else if (onBack != null)
            IconBtn(
              'chevron-left',
              size: kMobile ? M.minTarget : 36,
              iconSize: kMobile ? 22 : 20,
              tooltip: 'Back',
              onTap: onBack,
            ),
          if (leading != null || onBack != null) SizedBox(width: S.s2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!repeats)
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: kMobile && (titleSize ?? 0) >= 22
                        ? TS.pageTitle()
                        : kMobile
                        ? sans(
                            titleSize ?? 18,
                            spacing: -0.3,
                            color: AppColors.fg1,
                          )
                        : display((titleSize ?? 15).clamp(0, 15).toDouble()),
                  ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: kMobile
                        ? sans(12, color: AppColors.fg3)
                        : TS.codeSmall(),
                  ),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// Labeled input: focus → accent border + ring.

class AppSwitch extends StatelessWidget {
  final bool on;
  final ValueChanged<bool> onChanged;

  /// Whole-track size. The thumb and its inset derive from this, so the
  /// proportions hold at any size.
  final double width;
  final double height;
  final double thumb;

  const AppSwitch({
    super.key,
    required this.on,
    required this.onChanged,
    this.width = 44,
    this.height = 26,
    this.thumb = 20,
  });

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    const inset = 3.0;
    return Semantics(
      toggled: on,
      child: TapDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onChanged(!on);
        },
        // The visible track is small; this keeps the tappable area comfortable
        // without scaling the drawing.
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: width,
          height: height + 12,
          child: Center(
            child: AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.enter,
              width: width,
              height: height,
              decoration: BoxDecoration(
                color: on
                    ? (AppColors.quietDesk
                        ? AppColors.surface3
                        : AppColors.accentFill)
                    : AppColors.surface3,
                borderRadius: BorderRadius.circular(height / 2),
              ),
              child: AnimatedAlign(
                duration: Motion.fast,
                curve: Motion.enter,
                alignment: on ? Alignment.centerRight : Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: inset),
                  child: Container(
                    width: thumb,
                    height: thumb,
                    decoration: BoxDecoration(
                      color: on
                          ? (AppColors.quietDesk
                              ? AppColors.fg1
                              : AppColors.accentFg)
                          : (kMobile
                              ? AppColors.fg3
                              : AppColors.quietDesk
                                  ? AppColors.fg3
                                  : Colors.white),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AppToggle extends StatelessWidget {
  final bool on;
  final ValueChanged<bool> onChanged;
  final String label;
  final String? sub;

  /// A row inside a grouped card, without a card of its own.
  final bool flat;
  const AppToggle({
    super.key,
    required this.on,
    required this.onChanged,
    required this.label,
    this.sub,
    this.flat = false,
  });
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    return Pressable(
      kind: PressKind.row,
      radius: R.md,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onChanged(!on);
        },
        borderRadius: BorderRadius.circular(R.md),
        child: Container(
          padding: flat
              ? EdgeInsets.symmetric(vertical: S.of(10))
              : kMobile
              ? EdgeInsets.symmetric(horizontal: S.s4, vertical: S.s12)
              : EdgeInsets.symmetric(horizontal: S.of(14), vertical: S.s12),
          decoration: flat || kMobile
              ? null
              : BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(R.md),
                ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: kMobile
                          ? sans(15, height: 20 / 15, color: AppColors.fg1)
                          : TS.label(AppColors.fg1),
                    ),
                    if (sub != null) ...[
                      SizedBox(height: S.of(3)),
                      Text(
                        sub!,
                        style: kMobile
                            ? sans(13, height: 18 / 13, color: AppColors.fg3)
                            : TS.caption(),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: S.s12),
              AppSwitch(on: on, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}

String? providerLogoAsset(String? provider) {
  final p = (provider ?? '').toLowerCase();
  final key = switch (p) {
    'claude-code' || 'claude' => 'claude',
    'anthropic' || 'anthropic-compatible' => 'anthropic',
    'openai' || 'chatgpt' || 'codex' || 'openai-compatible' => 'openai',
    'gemini' || 'google' => 'gemini',
    'antigravity' => 'antigravity',
    'devin' || 'windsurf' => 'devin',
    'xai' || 'grok' => 'xai',
    'openrouter' => 'openrouter',
    'opencode-zen' || 'opencode-go' || 'opencode' => 'opencode',
    // Profile names such as claude-opus, opus, sonnet or gpt-5 read as their provider.
    _
        when p.startsWith('claude') ||
            p.startsWith('opus') ||
            p.startsWith('sonnet') ||
            p.startsWith('haiku') =>
      'claude',
    _
        when p.startsWith('gpt') ||
            p.startsWith('codex') ||
            p.startsWith('o1') ||
            p.startsWith('o3') ||
            p.startsWith('o4') =>
      'openai',
    _ when p.startsWith('gemini') => 'gemini',
    _ when p.startsWith('agy') || p.startsWith('antigravity') => 'antigravity',
    _ when p.startsWith('grok') => 'xai',
    _ => null,
  };
  if (key == null) return null;
  return 'assets/providers/$key.${key == 'antigravity' ? 'png' : 'svg'}';
}

/// Marks that ship in their own colours; the rest are single-colour and follow the theme.
bool providerLogoIsColour(String? provider) {
  final a = providerLogoAsset(provider) ?? '';
  return a.endsWith('claude.svg') ||
      a.endsWith('gemini.svg') ||
      a.endsWith('antigravity.png');
}

class ProviderLogo extends StatelessWidget {
  const ProviderLogo(this.provider, {super.key, this.size = 16, this.color});

  final String? provider;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final asset = providerLogoAsset(provider);
    // Monochrome, in the text token of the line it sits on.
    final tint = color ?? AppColors.fg2;
    if (asset == null) return AppIcon('cpu', size: size, color: tint);
    final scaled = scaledChrome(context, size);
    final inner = scaled * 0.86;
    return Semantics(
      label: provider,
      child: SizedBox.square(
        dimension: scaled,
        child: Center(
          child: asset.endsWith('.png')
              ? Image.asset(
                  asset,
                  width: inner,
                  height: inner,
                  color: tint,
                  colorBlendMode: BlendMode.srcIn,
                  filterQuality: FilterQuality.high,
                )
              : SvgPicture.asset(
                  asset,
                  width: inner,
                  height: inner,
                  colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
                ),
        ),
      ),
    );
  }
}

/// Short git status letter and token colour for a file-browser / tree entry.
({String letter, Color color})? fsGitStatusMeta(String? status) =>
    switch (status) {
      'modified' => (
        letter: 'M',
        color: kMobile ? AppColors.fg2 : AppColors.run,
      ),
      'added' => (letter: 'A', color: AppColors.ok),
      'untracked' => (letter: 'U', color: AppColors.fg3),
      'deleted' => (letter: 'D', color: AppColors.danger),
      'renamed' => (letter: 'R', color: AppColors.accent),
      _ => null,
    };

class FsGitStatusLabel extends StatelessWidget {
  final String? status;
  const FsGitStatusLabel(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final meta = fsGitStatusMeta(status);
    if (meta == null) return const SizedBox.shrink();
    return Text(
      meta.letter,
      style: mono(11, weight: W.label, color: meta.color),
    );
  }
}
